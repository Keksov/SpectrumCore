// The spectrum of this machine against the goldens of Windows, value for value: every case of spec/parity-matrix.json is run
// through the one-shot CLI and compared with tests/golden. Plan linux-macos, LMX5.1, LMX5.7.
//
//   bun check-golden.ts [<one-shot CLI>]        by default the one in build/<platform>/
//
// There is no tolerance: a binary case stands for its sha256, a text case for its text. What differs between machines by
// design is left out: the path of the input file (its name stays) and the line ends. On a difference the text cases print how
// far the numbers are; the binary goldens keep no values, for those take the blob of a Windows run.
// Exit codes: 1 wrong arguments or no CLI   2 differences
import { createHash } from "node:crypto"
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs"
import { availableParallelism, tmpdir } from "node:os"
import { join, resolve } from "node:path"

const ROOT = resolve(import.meta.dir, "..")
const BUILD_DIRS: Readonly<Record<string, string>> = { "win32-x64": "win64", "linux-x64": "linux-x86_64", "darwin-arm64": "macos-arm64" }

export interface GoldenCase {
  readonly id: string
  readonly target: "binary" | "oneshot"
  readonly fixture: string
  readonly args: readonly string[]
  readonly golden: string
}
interface Matrix {
  readonly fixturesDir: string
  readonly goldenDir: string
  readonly cases: readonly GoldenCase[]
}

/** The text with the input file by its name only (paths of both systems, JSON escapes included) and with \n. */
export const neutralText = (aText: string): string => aText
  .replace(/^\uFEFF/u, "").replaceAll("\r\n", "\n").trimEnd()
  .replace(/("inputFile"\s*:\s*")(?:[^"\\]|\\.)*?((?:[^"\\/])*")/gu, "$1$2")

const numbersOf = (aText: string): readonly number[] => (aText.match(/-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/gu) ?? []).map(Number)

/** null -- the same; otherwise what differs. */
export const compareText = (aExpected: string, aActual: string): string | null => {
  const expected = neutralText(aExpected)
  const actual = neutralText(aActual)
  if (expected === actual) return null
  const a = numbersOf(expected)
  const b = numbersOf(actual)
  if (a.length !== b.length) return `${b.length} numbers instead of ${a.length}`
  let count = 0
  let worst = 0
  let at = 0
  for (let i = 0; i < a.length; i++) {
    const difference = Math.abs(a[i]! - b[i]!)
    if (difference === 0) continue
    count++
    if (difference > worst) [worst, at] = [difference, i]
  }
  return count === 0 ? "the numbers agree, the text around them does not" : `${count} of ${a.length} numbers differ, at most by ${worst} (${b[at]} instead of ${a[at]})`
}

/** The manifest of a binary case holds the sha256 of its blob; the blob's own name is the run's, not the golden's. */
export const compareManifest = (aExpected: string, aActual: string, aBlob: Uint8Array): string | null => {
  const withoutBlobName = (aText: string): string => aText.replace(/("blob"\s*:\s*)"[^"]*"/u, "$1\"\"")
  const expected = JSON.parse(neutralText(aExpected)) as { readonly sha256: string }
  const actual = createHash("sha256").update(aBlob).digest("hex")
  if (actual !== expected.sha256) return `sha256 of the blob: ${actual} instead of ${expected.sha256}`
  return compareText(withoutBlobName(aExpected), withoutBlobName(aActual))
}

const runCase = async (aCli: string, aMatrix: Matrix, aCase: GoldenCase, aOutDir: string): Promise<string | null> => {
  const golden = readFileSync(join(ROOT, aMatrix.goldenDir, aCase.golden), "utf8")
  const output = join(aOutDir, aCase.id)
  const binary = aCase.target === "binary"
  const command = [aCli, "--input", join(ROOT, aMatrix.fixturesDir, aCase.fixture), ...aCase.args, ...(binary ? ["--format", "binary", "--out", output] : [])]
  const child = Bun.spawn(command, { stdout: "pipe", stderr: "pipe", windowsHide: true })
  const [text, errors, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited])
  if (code !== 0) return `exit code ${code}: ${errors.trim().slice(0, 300)}`
  return binary ? compareManifest(golden, readFileSync(`${output}.json`, "utf8"), readFileSync(`${output}.bin`)) : compareText(golden, text)
}

const checkGoldens = async (aCli: string): Promise<number> => {
  const matrix = JSON.parse(readFileSync(join(ROOT, "spec", "parity-matrix.json"), "utf8")) as Matrix
  const outDir = mkdtempSync(join(tmpdir(), "spectrum-golden-"))
  const failures: string[] = []
  try {
    const queue = [...matrix.cases]
    await Promise.all(Array.from({ length: Math.min(4, availableParallelism()) }, async () => {
      for (let item = queue.shift(); item !== undefined; item = queue.shift()) {
        const difference = await runCase(aCli, matrix, item, outDir)
        if (difference !== null) failures.push(`${item.id}: ${difference}`)
      }
    }))
  } finally {
    rmSync(outDir, { recursive: true, force: true })
  }
  for (const line of failures) console.log(`[golden] DIFFERS ${line}`)
  console.log(`[golden] ${matrix.cases.length - failures.length} of ${matrix.cases.length} cases are the same as on Windows`)
  return matrix.cases.length > 0 && failures.length === 0 ? 0 : 2
}

if (import.meta.main) {
  const [given, ...extra] = process.argv.slice(2)
  const suffix = process.platform === "win32" ? ".exe" : ""
  const cli = resolve(given ?? join(ROOT, "build", BUILD_DIRS[`${process.platform}-${process.arch}`] ?? "", `SpectrumCore${suffix}`))
  if (extra.length > 0 || !existsSync(cli)) {
    console.log(extra.length > 0 ? "Usage: bun check-golden.ts [<one-shot CLI>]" : `[golden] no ${cli}: build it first`)
    process.exitCode = 1
  } else {
    process.exitCode = await checkGoldens(cli)
  }
}
