// Puts the spectrum worker, its decoder libraries (Windows) and a sha256 manifest into the hosts: copying a host's folder
// is how the product is distributed (WP-D8). The binaries there are gitignored, only the manifest is committed (WP-D3).
// build-spectrum.ts calls it after a Windows build; by hand it is safe at any time.
//
//   bun bundle-worker.ts [--dest-dir <dir>] [--source-dir <dir>] [--platform <name>] [--worker-protocol <n>]
//
// Where to, the first that applies (GCY-D36, CBW-D3):
//   --dest-dir                    exactly that folder
//   SPECTRUMCORE_BUNDLE_DESTDIR   exactly that folder; a NOTE says so, for a value left behind would redirect silently
//   ../hosts.json                 <serverDir>/vendor/spectrumcore/<platform> of every host; one that is not cloned is skipped
//   none of them                  SpectrumCore on its own: MindWaveCore/server beside it, else nowhere
// A destination that fails (its running server holds the worker) does not stop the others; the last line names each of them.
// A host with no copy still finds SpectrumCore/build/<platform> (GnauralCore/server/spectrogram-bridge.ts).
// Exit codes: 1 a failure, the last line says which.
import { createHash } from "node:crypto"
import { copyFileSync, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs"
import { join, resolve } from "node:path"
import { parseArgs } from "node:util"

const ROOT = resolve(import.meta.dir, "..")
const WORKSPACE = resolve(ROOT, "..")
const PLATFORMS: Readonly<Record<string, string>> = { "win32-x64": "win64", "linux-x64": "linux-x86_64", "darwin-arm64": "macos-arm64" }
/** The libraries Windows has no system copy of. */
export const WINDOWS_LIBRARIES = ["LibSndFile-64.dll", "LibMpg123-64.dll", "LibOpusFile-64.dll", "libopus.dll", "libogg.dll"] as const

export interface BundleOptions {
  readonly platform?: string | undefined
  readonly sourceDir?: string | undefined
  readonly destDir?: string | undefined
  readonly workerProtocol?: number | undefined
}
interface Destination {
  readonly label: string
  readonly dir: string
}

const say = (aText: string): void => { console.log(aText) }
const errorText = (aError: unknown): string => (aError instanceof Error ? aError.message : String(aError))

/** Decided before anything is copied: a broken registry copies nothing. */
const destinations = (aDestDir: string | undefined, aPlatform: string): readonly Destination[] => {
  if (aDestDir) return [{ label: "explicit --dest-dir", dir: resolve(aDestDir) }]
  const redirected = process.env.SPECTRUMCORE_BUNDLE_DESTDIR
  if (redirected) {
    say(`NOTE: SPECTRUMCORE_BUNDLE_DESTDIR is set - syncing only into ${redirected}; the host registry is not read`)
    return [{ label: "SPECTRUMCORE_BUNDLE_DESTDIR", dir: resolve(redirected) }]
  }
  const inHost = (aServerDir: string): string => join(aServerDir, "vendor", "spectrumcore", aPlatform)
  const registryPath = join(WORKSPACE, "hosts.json")
  if (!existsSync(registryPath)) {
    const server = join(WORKSPACE, "MindWaveCore", "server")
    const present = existsSync(server)
    say(`NOTE: no host registry at ${registryPath} (SpectrumCore outside a KKMindWave workspace?); ${present ? `syncing into ${server}` : "nothing to sync into"}`)
    return present ? [{ label: "MindWaveCore (no registry)", dir: inHost(server) }] : []
  }
  let hosts: unknown
  try {
    hosts = (JSON.parse(readFileSync(registryPath, "utf8")) as { hosts?: unknown } | null)?.hosts
  } catch (error) {
    throw new Error(`hosts.json is not valid JSON: ${registryPath} (${errorText(error)})`)
  }
  if (!Array.isArray(hosts) || hosts.length === 0) throw new Error(`hosts.json lists no host: ${registryPath}`)
  return hosts.flatMap((aHost: { id?: unknown; serverDir?: unknown } | null, aIndex): readonly Destination[] => {
    const { id, serverDir } = aHost ?? {}
    if (typeof id !== "string" || typeof serverDir !== "string" || id.trim() === "" || serverDir.trim() === "") {
      throw new Error(`hosts.json: hosts[${aIndex}] has no id/serverDir string (${registryPath})`)
    }
    const server = resolve(WORKSPACE, serverDir)
    if (existsSync(server)) return [{ label: `host ${id}`, dir: inHost(server) }]
    say(`NOTE: host ${id}: server folder ${server} not found (repo not cloned?) - skipped`)
    return []
  })
}

/** Throws when a destination failed; the message names each of them. */
export const bundleWorker = (aOptions: BundleOptions = {}): void => {
  const platform = aOptions.platform ?? PLATFORMS[`${process.platform}-${process.arch}`]
  if (platform === undefined) throw new Error(`no worker for ${process.platform}-${process.arch}`)
  const sourceDir = resolve(aOptions.sourceDir ?? join(ROOT, "build", platform))
  const targets = destinations(aOptions.destDir, platform)

  const windows = platform.startsWith("win")
  const names = windows ? ["SpectrumCoreFftwWorkerProbe.exe", ...WINDOWS_LIBRARIES] : ["SpectrumCoreFftwWorkerProbe"]
  const files = names.map((aName) => {
    const path = join(sourceDir, aName)
    if (!existsSync(path)) throw new Error(`missing artifact: ${path} (build the worker first: scripts/build-spectrum.ts)`)
    return { name: aName, bytes: statSync(path).size, sha256: createHash("sha256").update(readFileSync(path)).digest("hex") }
  })
  // One layout for ever, for the file is committed: a line changes only when its value does.
  const manifest = {
    schemaVersion: 1,
    platform,
    workerProtocol: aOptions.workerProtocol ?? 1,
    generatedAtUtc: new Date().toISOString().replace(/\.\d+Z$/u, "Z"),
    sourceDir,
    files,
  }
  const text = `${JSON.stringify(manifest, null, 2)}\n`.replaceAll("\n", "\r\n")

  const failed: string[] = []
  for (const { label, dir } of targets) {
    say(`Bundling into ${label}: ${dir}`)
    try {
      mkdirSync(dir, { recursive: true })
      for (const { name, bytes } of files) {
        copyFileSync(join(sourceDir, name), join(dir, name))
        say(`  bundled ${name} (${bytes} bytes)`)
      }
      writeFileSync(join(dir, "manifest.json"), text)
      say(`  wrote manifest: ${join(dir, "manifest.json")}`)
    } catch (error) {
      say(`  FAILED: ${errorText(error)}`)
      failed.push(`${label} (${dir})`)
    }
  }
  if (failed.length > 0) {
    throw new Error(`bundle sync failed for: ${failed.join("; ")} (a running server of that host may hold the worker exe - stop it and re-run)`)
  }
  say(targets.length === 0 ? "Done. Nothing to sync." : `Done. Synced ${targets.length} destination(s).`)
}

if (import.meta.main) {
  try {
    const { values } = parseArgs({
      args: process.argv.slice(2),
      options: { platform: { type: "string" }, "source-dir": { type: "string" }, "dest-dir": { type: "string" }, "worker-protocol": { type: "string" } },
    })
    const protocol = values["worker-protocol"]
    if (protocol !== undefined && !/^\d+$/u.test(protocol)) throw new Error(`--worker-protocol is a number, not ${protocol}`)
    bundleWorker({
      platform: values.platform, sourceDir: values["source-dir"], destDir: values["dest-dir"],
      workerProtocol: protocol === undefined ? undefined : Number(protocol),
    })
  } catch (error) {
    say(errorText(error))
    process.exitCode = 1
  }
}
