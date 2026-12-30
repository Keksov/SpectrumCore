// Builds the spectrum worker. On Linux x86_64 and macOS arm64 also the one-shot CLI and the C libraries they link in, FFTW
// and the avtx bridge. Plan linux-macos, LMX5.4-5.6 and LMX8.3 (LMX-D8, LMX-D13). On Windows the libraries come from
// build_fftw_static_win64.bat and build_avtx_bridge_win64.bat, the CLI from cli\build_x64.bat; there the worker is also put
// into the hosts (bundle-worker.ts), unless SPECTRUMCORE_SKIP_BUNDLE=1.
//
//   bun build-spectrum.ts [--tests]        --tests: the test programs too (not on Windows: they have their .bat files)
//
// The programs go to build/<platform>/, where the hosts look for the worker (GnauralCore/server/spectrogram-bridge.ts).
// The C code has the options of the Windows build (FFTW: float, no threads, no SIMD) and no fused multiply-add: one source
// of difference in the numbers less. A ready library is kept until its sources or options change.
// Exit codes: 1 wrong arguments   2 not a platform of this script   3 no tool   4 not built   5 FFTW not downloaded
//   6 built, but not put into every host
import { spawnSync } from "node:child_process"
import { createHash } from "node:crypto"
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs"
import { delimiter, join, resolve } from "node:path"
import { bundleWorker, WINDOWS_LIBRARIES } from "./bundle-worker.ts"

const SCRIPTS_DIR = import.meta.dir
const ROOT = resolve(SCRIPTS_DIR, "..")
const TOOLCHAIN_DIR = resolve(ROOT, "..", "VendorsCore", "fpc", "fpc-main")
const LIB_BUILD_DIR = join(ROOT, "lib", "build")
const AVTX_DIR = join(ROOT, "lib", "vendor", "avtx")

const FFTW = {
  name: "fftw-3.3.11",
  url: "https://fftw.org/fftw-3.3.11.tar.gz",
  sha256: "5630c24cdeb33b131612f7eb4b1a9934234754f9f388ff8617458d0be6f239a1",
} as const
const CMAKE_COMMON = ["-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-DBUILD_SHARED_LIBS=OFF", "-DCMAKE_C_FLAGS=-ffp-contract=off"]
const FFTW_OPTIONS = [
  "-DCMAKE_POLICY_VERSION_MINIMUM=3.5", "-DBUILD_TESTS=OFF", "-DENABLE_FLOAT=ON", "-DENABLE_THREADS=OFF", "-DENABLE_OPENMP=OFF",
  "-DDISABLE_FORTRAN=ON",
]

interface Target {
  /** build/<dir>, lib/build/*-<dir>, fpc-<dir>.cfg; the hosts' name of the platform (GnauralCore/server/platform-dir.ts). */
  readonly dir: string
  /** FPC's own name of the platform: bin/<name>, units/<name>. */
  readonly fpc: string
}
const WINDOWS: Target = { dir: "win64", fpc: "x86_64-win64" }
const TARGETS: Readonly<Record<string, Target>> = {
  "win32-x64": WINDOWS,
  "linux-x64": { dir: "linux-x86_64", fpc: "x86_64-linux" },
  "darwin-arm64": { dir: "macos-arm64", fpc: "aarch64-darwin" },
}
const WORKER = "src/apps/SpectrumCoreFftwWorkerProbe.pas"
const PROGRAMS = [WORKER, "src/apps/SpectrumCore.pas"]
const TESTS = [
  "tests/SpectrumCoreAudioReaderTests.pas", "tests/SpectrumCoreBinMappingTests.pas", "tests/SpectrumCoreCliTests.pas",
  "tests/SpectrumCoreFftTests.pas", "tests/SpectrumCoreStreamTests.pas", "tests/SpectrumCoreWavMapTests.pas",
  "tests/kernel/SpectrumCoreKernelTests.pas",
]

class BuildError extends Error {
  constructor(readonly exitCode: number, aMessage: string) {
    super(aMessage)
  }
}

const say = (aText: string): void => { console.log(`[spectrum-build] ${aText}`) }

const run = (aCommand: string, aArgs: readonly string[], aCwd: string, aEnv = process.env): void => {
  const result = spawnSync(aCommand, aArgs, { cwd: aCwd, env: aEnv, encoding: "utf8", maxBuffer: 64 << 20 })
  if (result.error === undefined && result.status === 0) return
  console.log(`${result.stdout ?? ""}${result.stderr ?? ""}`.split("\n").slice(-40).join("\n"))
  const missing = (result.error as NodeJS.ErrnoException | undefined)?.code === "ENOENT"
  throw new BuildError(missing ? 3 : 4, `${aCommand} ${aArgs[0] ?? ""}: ${result.error?.message ?? result.signal ?? `exit code ${result.status}`}`)
}

const sha256 = (aData: string | Uint8Array): string => createHash("sha256").update(aData).digest("hex")

/** Configure, build and install into a fresh folder; `stamp` names everything the library depends on. */
const cmakeLibrary = (aDir: string, aSource: string, aArchive: string, aStamp: string, aOptions: readonly string[], aPrepare: () => void): string => {
  const library = join(aDir, "install", "lib", aArchive)
  const stampFile = join(aDir, "stamp.txt")
  if (existsSync(library) && existsSync(stampFile) && readFileSync(stampFile, "utf8") === aStamp) return join(aDir, "install", "lib")
  aPrepare()
  for (const part of ["cmake", "install", "stamp.txt"]) rmSync(join(aDir, part), { recursive: true, force: true })
  mkdirSync(aDir, { recursive: true })
  const install = join(aDir, "install")
  run("cmake", ["-S", aSource, "-B", join(aDir, "cmake"), ...CMAKE_COMMON, ...aOptions, `-DCMAKE_INSTALL_PREFIX=${install}`, "-DCMAKE_INSTALL_LIBDIR=lib"], ROOT)
  run("cmake", ["--build", join(aDir, "cmake")], ROOT)
  run("cmake", ["--install", join(aDir, "cmake")], ROOT)
  if (!existsSync(library)) throw new BuildError(4, `no ${library} after the build`)
  writeFileSync(stampFile, aStamp)
  say(`Built ${library}`)
  return join(install, "lib")
}

/** The archive of the FFTW authors, checked against the pinned hash: a copy of another content is never unpacked. */
const fftwArchive = async (): Promise<string> => {
  const file = join(LIB_BUILD_DIR, "downloads", `${FFTW.name}.tar.gz`)
  if (existsSync(file) && sha256(readFileSync(file)) === FFTW.sha256) return file
  say(`Downloading ${FFTW.url}`)
  let data: Uint8Array
  try {
    const response = await fetch(FFTW.url, { signal: AbortSignal.timeout(120_000) })
    if (!response.ok) throw new Error(`HTTP ${response.status}`)
    data = new Uint8Array(await response.arrayBuffer())
  } catch (error) {
    throw new BuildError(5, `${FFTW.url}: ${error instanceof Error ? error.message : String(error)}. Put the archive to ${file} by hand`)
  }
  if (sha256(data) !== FFTW.sha256) throw new BuildError(5, `${FFTW.url}: sha256 ${sha256(data)}, expected ${FFTW.sha256}`)
  mkdirSync(join(LIB_BUILD_DIR, "downloads"), { recursive: true })
  writeFileSync(`${file}.part`, data)
  renameSync(`${file}.part`, file)
  return file
}

const buildFftw = async (aTarget: Target): Promise<string> => {
  const dir = join(LIB_BUILD_DIR, `fftw-static-${aTarget.dir}`)
  const stamp = [FFTW.sha256, ...CMAKE_COMMON, ...FFTW_OPTIONS].join("\n")
  if (existsSync(join(dir, "stamp.txt")) && readFileSync(join(dir, "stamp.txt"), "utf8") === stamp) {
    return cmakeLibrary(dir, "", "libfftw3f.a", stamp, FFTW_OPTIONS, () => undefined)
  }
  const archive = await fftwArchive()
  return cmakeLibrary(dir, join(dir, FFTW.name), "libfftw3f.a", stamp, FFTW_OPTIONS, () => {
    mkdirSync(dir, { recursive: true })
    rmSync(join(dir, FFTW.name), { recursive: true, force: true })
    run("tar", ["-xzf", archive, "-C", dir], ROOT)
  })
}

const filesUnder = (aDir: string): readonly string[] =>
  readdirSync(aDir, { recursive: true, withFileTypes: true }).filter((aItem) => aItem.isFile()).map((aItem) => join(aItem.parentPath, aItem.name)).sort()

const buildAvtx = (aTarget: Target): string => {
  const sources = filesUnder(AVTX_DIR).map((aFile) => sha256(readFileSync(aFile)))
  return cmakeLibrary(join(LIB_BUILD_DIR, `avtx-bridge-${aTarget.dir}`), join(AVTX_DIR, "bridge"), "libavtx_bridge.a", [...sources, ...CMAKE_COMMON].join("\n"), [], () => undefined)
}

/** macOS keeps the system libraries of the linker in the SDK, whose place only xcrun knows. */
const sdkArgs = (): readonly string[] => {
  if (process.platform !== "darwin") return []
  const result = spawnSync("xcrun", ["--show-sdk-path"], { encoding: "utf8" })
  const path = result.status === 0 ? result.stdout.trim() : ""
  if (path === "") throw new BuildError(3, "xcrun names no macOS SDK. Install the Command Line Tools: xcode-select --install")
  return [`-XR${path}`]
}

/** The two libraries and MSYS2's import library of the C runtime. */
const windowsLibraryDirs = (): readonly string[] => {
  const needed = [
    [join(LIB_BUILD_DIR, "fftw-static-win64", "install", "lib"), "libfftw3f.a", "build_fftw_static_win64.bat builds it"],
    [join(LIB_BUILD_DIR, "avtx-bridge-win64", "install", "lib"), "libavtx_bridge.a", "build_avtx_bridge_win64.bat builds it"],
    [join(process.env.MSYS2_ROOT_OVERRIDE || "C:\\bin\\msys64", "mingw64", "lib"), "libucrt.a", "it comes with MSYS2; another place of it: MSYS2_ROOT_OVERRIDE"],
  ] as const
  for (const [dir, name, hint] of needed) if (!existsSync(join(dir, name))) throw new BuildError(3, `no ${join(dir, name)}: ${hint}`)
  return needed.map(([aDir]) => aDir)
}

const buildPrograms = (aTarget: Target, aLibraryDirs: readonly string[], aPrograms: readonly string[]): void => {
  const windows = aTarget === WINDOWS
  const binDir = join(TOOLCHAIN_DIR, "bin", aTarget.fpc)
  const compiler = (windows && process.env.FPC_EXE_x64) || join(binDir, windows ? "fpc.exe" : "fpc")
  if (!existsSync(compiler)) throw new BuildError(3, `no ${compiler}. The toolchain is put there by the bootstrap of the workspace`)
  const outDir = join(ROOT, "build", aTarget.dir)
  // On Windows other programs are built without the define into build/win64/dcu, and FPC would take their units from there (F-0060).
  const units = join(outDir, windows ? "native" : "", "dcu")
  mkdirSync(units, { recursive: true })
  const config = windows ? "fpc-x64.cfg" : `fpc-${aTarget.dir}.cfg`
  const env = { ...process.env, PATH: `${binDir}${delimiter}${process.env.PATH ?? ""}` }
  const sdk = sdkArgs()
  for (const program of aPrograms) {
    const output = join(outDir, program.replace(/^.*\/|\.pas$/gu, "") + (windows ? ".exe" : ""))
    // Without it a failure that the compiler does not report would leave the previous program in place of the new one.
    try {
      rmSync(output, { force: true })
    } catch (error) {
      throw new BuildError(4, `${output} is not replaceable, a running program holds it? ${error instanceof Error ? error.message : String(error)}`)
    }
    run(compiler, ["-n", ...sdk, `@${config}`, "-dSPECTRUMCORE_ENABLE_NATIVE_LINK", `-FU${units}`, ...aLibraryDirs.map((aDir) => `-Fl${aDir}`), join("..", program)], SCRIPTS_DIR, env)
    if (!existsSync(output)) throw new BuildError(4, `no ${output} after the build`)
    say(`Built ${output}`)
  }
}

const buildOnWindows = (): void => {
  buildPrograms(WINDOWS, windowsLibraryDirs(), [WORKER])
  const bindings = join(ROOT, "src", "bindings", "uos", "win64")
  for (const name of WINDOWS_LIBRARIES) copyFileSync(join(bindings, name), join(ROOT, "build", WINDOWS.dir, name))
  if (process.env.SPECTRUMCORE_SKIP_BUNDLE === "1") {
    say("Not put into the hosts: SPECTRUMCORE_SKIP_BUNDLE=1")
    return
  }
  try {
    bundleWorker()
  } catch (error) {
    throw new BuildError(6, error instanceof Error ? error.message : String(error))
  }
}

const build = async (aWithTests: boolean): Promise<void> => {
  const target = TARGETS[`${process.platform}-${process.arch}`]
  if (target === undefined) throw new BuildError(2, `${process.platform}-${process.arch}: this script builds on ${Object.keys(TARGETS).join(", ")}`)
  if (target === WINDOWS) {
    if (aWithTests) throw new BuildError(1, "on Windows the test programs are built by the suites of run-parity-tests.ps1")
    buildOnWindows()
    return
  }
  const libraries = [await buildFftw(target), buildAvtx(target)]
  buildPrograms(target, libraries, aWithTests ? [...PROGRAMS, ...TESTS] : PROGRAMS)
}

if (import.meta.main) {
  const [option, ...extra] = process.argv.slice(2)
  if (extra.length > 0 || (option !== undefined && option !== "--tests")) {
    say("Usage: bun build-spectrum.ts [--tests]")
    process.exitCode = 1
  } else {
    try {
      await build(option === "--tests")
    } catch (error) {
      if (!(error instanceof BuildError)) throw error
      say(`Failed: ${error.message}`)
      process.exitCode = error.exitCode
    }
  }
}
