// The test programs and the goldens on Linux x86_64 and macOS arm64: builds everything, then runs it. Plan linux-macos,
// LMX5.8. On Windows the same programs run in the suites of run-parity-tests.ps1, run-kernel-locks.ps1, run-ensure-range-locks.ps1.
//
//   bun run-tests.ts
//
// Each program gets one line; the output of a red one is printed whole. Exit codes: 1 not built or not this platform   2 red
import { spawnSync } from "node:child_process"
import { join, resolve } from "node:path"

const SCRIPTS_DIR = import.meta.dir
const ROOT = resolve(SCRIPTS_DIR, "..")
const FIXTURES = join(ROOT, "tests", "fixtures")
const SINE = join(FIXTURES, "sine440_1s_mono_44k.wav")
const BUILD_DIRS: Readonly<Record<string, string>> = { "linux-x64": "linux-x86_64", "darwin-arm64": "macos-arm64" }
/** Name of the program after "SpectrumCore" and its arguments. */
const PROGRAMS: readonly (readonly [string, ...string[]])[] = [
  ["FftTests"], ["CliTests"], ["KernelTests"], ["BinMappingTests", SINE], ["StreamTests", SINE],
  ["AudioReaderTests", FIXTURES], ["WavMapTests", FIXTURES],
]

const runTests = (aBuildDir: string): number => {
  const build = spawnSync(process.execPath, [join(SCRIPTS_DIR, "build-spectrum.ts"), "--tests"], { stdio: "inherit" })
  if (build.status !== 0) return 1
  const commands = [
    ...PROGRAMS.map(([aName, ...aArgs]) => ({ name: aName, command: join(ROOT, "build", aBuildDir, `SpectrumCore${aName}`), args: aArgs })),
    { name: "goldens", command: process.execPath, args: [join(SCRIPTS_DIR, "check-golden.ts")] },
  ]
  let red = 0
  for (const { name, command, args } of commands) {
    const startedAt = performance.now()
    const run = spawnSync(command, args, { encoding: "utf8", maxBuffer: 64 << 20 })
    const output = `${run.stdout ?? ""}${run.stderr ?? ""}`.trim()
    const green = run.error === undefined && run.status === 0
    if (!green) {
      red++
      console.log(output)
    }
    const outcome = green ? output.split("\n").at(-1) ?? "" : `RED: ${run.error?.message ?? run.signal ?? `exit code ${run.status}`}`
    console.log(`[spectrum-tests] ${name} (${((performance.now() - startedAt) / 1000).toFixed(1)} s): ${outcome}`)
  }
  console.log(`[spectrum-tests] ${commands.length - red} of ${commands.length} green`)
  return red === 0 ? 0 : 2
}

if (import.meta.main) {
  const buildDir = BUILD_DIRS[`${process.platform}-${process.arch}`]
  if (buildDir === undefined) {
    console.log("[spectrum-tests] Linux x86_64 and macOS arm64 only; on Windows: run-parity-tests.ps1 -Suite all")
    process.exitCode = 1
  } else {
    process.exitCode = runTests(buildDir)
  }
}
