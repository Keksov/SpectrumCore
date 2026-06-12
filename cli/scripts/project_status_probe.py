#!/usr/bin/env python3
"""
Create compact status artifacts for large Copilot session digests and repository files.

Key goals:
1) Parse a very large digest markdown into manageable entry chunks.
2) Scan cli/lib files while respecting .gitignore rules.
3) Produce machine-readable summaries that can be consumed incrementally.

Default output directory:
    c:/projects/KKMindWave/SpectrumCore/cli/tmp/project_status_probe
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import time
from collections import Counter
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

DEFAULT_REPO_ROOT = Path(r"c:\projects\KKMindWave\SpectrumCore")
DEFAULT_DIGEST = DEFAULT_REPO_ROOT / "cli" / "tmp" / "copilot_session_digest" / "chunk-0001_final.md"
DEFAULT_OUT_DIR = DEFAULT_REPO_ROOT / "cli" / "tmp" / "project_status_probe"

ENTRY_HEADER_RE = re.compile(r"^##\s+(\d+)\s+\|\s+(User|Assistant)\s+\|\s+(.+?)\s*$")
SOURCE_RE = re.compile(r"^Source:\s*(.+?)\s+line\s+(\d+)\s*$")

WORD_RE = re.compile(r"[A-Za-zА-Яа-я0-9_\-]{3,}")
TODO_RE = re.compile(r"\b(TODO|FIXME|TBD|HACK|XXX|BUG)\b")

STOPWORDS = {
    "the",
    "and",
    "for",
    "with",
    "this",
    "that",
    "from",
    "have",
    "will",
    "into",
    "phase",
    "plan",
    "user",
    "assistant",
    "что",
    "это",
    "как",
    "для",
    "или",
    "все",
    "всё",
    "надо",
    "нужно",
    "сейчас",
    "план",
    "phase",
}


@dataclass
class DigestEntry:
    seq: int
    role: str
    timestamp: str
    source_type: str | None
    source_line: int | None
    line_start: int
    line_end: int
    text: str


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build compact project-status artifacts from digest markdown and repository files."
    )
    parser.add_argument("--repo-root", default=str(DEFAULT_REPO_ROOT), help="Repository root path.")
    parser.add_argument("--digest", default=str(DEFAULT_DIGEST), help="Path to chunk-0001_final.md.")
    parser.add_argument("--scan-dirs", default="cli,lib", help="Comma-separated directories to scan.")
    parser.add_argument("--out-dir", default=str(DEFAULT_OUT_DIR), help="Output directory.")
    parser.add_argument(
        "--digest-chunk-entries",
        type=int,
        default=40,
        help="Digest entries per chunk artifact (default: 40).",
    )
    parser.add_argument(
        "--max-file-bytes",
        type=int,
        default=512_000,
        help="Read up to N bytes per text file for quick analysis (default: 512000).",
    )
    parser.add_argument("--encoding", default="utf-8", help="Text encoding for file reads.")
    parser.add_argument("--force", action="store_true", help="Replace output directory if it exists.")
    parser.add_argument("--dry-run", action="store_true", help="Do not write output files.")
    return parser.parse_args()


def ensure_out_dir(path: Path, force: bool, dry_run: bool) -> None:
    if dry_run:
        return
    if path.exists():
        if not force:
            raise FileExistsError(f"Output directory exists: {path}. Use --force to replace it.")
        shutil.rmtree(path)
    path.mkdir(parents=True, exist_ok=False)


def write_json(path: Path, payload: Any, dry_run: bool) -> None:
    if dry_run:
        return
    with path.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=2)


def write_jsonl(path: Path, rows: list[dict[str, Any]], dry_run: bool) -> None:
    if dry_run:
        return
    with path.open("w", encoding="utf-8", newline="\n") as fh:
        for row in rows:
            fh.write(json.dumps(row, ensure_ascii=False) + "\n")


def write_text(path: Path, text: str, dry_run: bool) -> None:
    if dry_run:
        return
    with path.open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


def safe_read_text(path: Path, encoding: str) -> str:
    return path.read_text(encoding=encoding, errors="replace")


def tokenize(text: str) -> list[str]:
    tokens: list[str] = []
    for match in WORD_RE.findall(text.lower()):
        if match in STOPWORDS:
            continue
        if match.isdigit():
            continue
        tokens.append(match)
    return tokens


def parse_digest_entries(digest_path: Path, encoding: str) -> list[DigestEntry]:
    lines = safe_read_text(digest_path, encoding).splitlines()
    entries: list[DigestEntry] = []

    idx = 0
    while idx < len(lines):
        line = lines[idx]
        header_match = ENTRY_HEADER_RE.match(line)
        if not header_match:
            idx += 1
            continue

        seq = int(header_match.group(1))
        role = header_match.group(2).lower()
        timestamp = header_match.group(3).strip()
        line_start = idx + 1

        source_type: str | None = None
        source_line: int | None = None
        source_idx = idx + 1
        if source_idx < len(lines):
            source_match = SOURCE_RE.match(lines[source_idx].strip())
            if source_match:
                source_type = source_match.group(1).strip()
                source_line = int(source_match.group(2))

        content_start = idx + 1
        while content_start < len(lines) and not lines[content_start].strip():
            content_start += 1
        if content_start < len(lines) and SOURCE_RE.match(lines[content_start].strip()):
            content_start += 1
            while content_start < len(lines) and not lines[content_start].strip():
                content_start += 1

        end_idx = content_start
        while end_idx < len(lines) and not ENTRY_HEADER_RE.match(lines[end_idx]):
            end_idx += 1

        body_lines = lines[content_start:end_idx]
        text = "\n".join(body_lines).strip()

        entries.append(
            DigestEntry(
                seq=seq,
                role=role,
                timestamp=timestamp,
                source_type=source_type,
                source_line=source_line,
                line_start=line_start,
                line_end=end_idx,
                text=text,
            )
        )
        idx = end_idx

    return entries


def digest_key_flags(text: str) -> dict[str, bool]:
    lower = text.lower()
    return {
        "mentions_plan": "план" in lower or "plan" in lower,
        "mentions_phase": "phase" in lower or "фаза" in lower,
        "mentions_avtx": "avtx" in lower,
        "mentions_ffmpeg": "ffmpeg" in lower,
        "mentions_audacity": "audacity" in lower,
        "mentions_spectrumcore": "spectrumcore" in lower,
        "mentions_todo": "todo" in lower,
    }


def build_digest_artifacts(
    entries: list[DigestEntry],
    out_dir: Path,
    chunk_entries: int,
    dry_run: bool,
) -> dict[str, Any]:
    digest_dir = out_dir / "digest"
    if not dry_run:
        digest_dir.mkdir(parents=True, exist_ok=True)

    role_counts = Counter(e.role for e in entries)
    source_type_counts = Counter((e.source_type or "unknown") for e in entries)

    flags_counter = Counter()
    token_counter = Counter()
    for e in entries:
        flags = digest_key_flags(e.text)
        for name, value in flags.items():
            if value:
                flags_counter[name] += 1
        token_counter.update(tokenize(e.text))

    chunks_meta: list[dict[str, Any]] = []
    i = 0
    chunk_id = 1
    while i < len(entries):
        block = entries[i : i + chunk_entries]
        if not block:
            break
        chunk_name = f"digest-chunk-{chunk_id:04d}.jsonl"
        rows: list[dict[str, Any]] = []
        for e in block:
            rows.append(
                {
                    "seq": e.seq,
                    "role": e.role,
                    "timestamp": e.timestamp,
                    "sourceType": e.source_type,
                    "sourceLine": e.source_line,
                    "lineStart": e.line_start,
                    "lineEnd": e.line_end,
                    "chars": len(e.text),
                    "preview": e.text[:700],
                    "flags": digest_key_flags(e.text),
                }
            )
        write_jsonl(digest_dir / chunk_name, rows, dry_run=dry_run)
        chunks_meta.append(
            {
                "chunkId": chunk_id,
                "file": chunk_name,
                "entryCount": len(block),
                "seqStart": block[0].seq,
                "seqEnd": block[-1].seq,
            }
        )
        chunk_id += 1
        i += chunk_entries

    overview = {
        "entryCount": len(entries),
        "roleCounts": dict(role_counts),
        "sourceTypeCounts": dict(source_type_counts),
        "keyFlagCounts": dict(flags_counter),
        "topTokens": token_counter.most_common(120),
        "firstEntry": asdict(entries[0]) if entries else None,
        "lastEntry": asdict(entries[-1]) if entries else None,
        "chunks": chunks_meta,
    }

    recent_entries = [
        {
            "seq": e.seq,
            "role": e.role,
            "timestamp": e.timestamp,
            "sourceType": e.source_type,
            "preview": e.text[:500],
        }
        for e in entries[-30:]
    ]

    write_json(digest_dir / "digest-overview.json", overview, dry_run=dry_run)
    write_json(digest_dir / "digest-recent.json", recent_entries, dry_run=dry_run)

    return overview


def git_ls_files(repo_root: Path, scan_dirs: list[str]) -> list[Path]:
    cmd = [
        "git",
        "-C",
        str(repo_root),
        "ls-files",
        "--cached",
        "--others",
        "--exclude-standard",
        "--",
        *scan_dirs,
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        raise RuntimeError(
            "git ls-files failed: " + (proc.stderr.strip() or proc.stdout.strip() or "unknown error")
        )

    rel_paths: list[str] = []
    for line in proc.stdout.splitlines():
        rel = line.strip()
        if not rel:
            continue
        rel_paths.append(rel)

    # Enforce .gitignore rules strictly (even for tracked paths).
    # check-ignore --no-index evaluates ignore patterns regardless of index state.
    ignored: set[str] = set()
    if rel_paths:
        check_cmd = [
            "git",
            "-C",
            str(repo_root),
            "check-ignore",
            "--no-index",
            "-z",
            "--stdin",
        ]
        check_input = ("\0".join(rel_paths) + "\0").encode("utf-8", errors="replace")
        check_proc = subprocess.run(
            check_cmd,
            input=check_input,
            capture_output=True,
            check=False,
        )
        if check_proc.returncode not in (0, 1):
            raise RuntimeError(
                "git check-ignore failed: "
                + (
                    check_proc.stderr.decode("utf-8", errors="replace").strip()
                    or check_proc.stdout.decode("utf-8", errors="replace").strip()
                    or "unknown error"
                )
            )
        ignored = {
            item.decode("utf-8", errors="replace").replace("\\", "/").rstrip("\r")
            for item in check_proc.stdout.split(b"\0")
            if item
        }

    files: list[Path] = []
    for rel in rel_paths:
        if rel in ignored:
            continue
        files.append(repo_root / rel)
    return files


def is_binary_file(path: Path) -> bool:
    try:
        with path.open("rb") as fh:
            chunk = fh.read(4096)
    except OSError:
        return True
    if not chunk:
        return False
    return b"\x00" in chunk


def analyze_text_file(path: Path, repo_root: Path, max_bytes: int, encoding: str) -> dict[str, Any]:
    rel = path.relative_to(repo_root).as_posix()
    try:
        stat = path.stat()
    except OSError as exc:
        return {
            "path": rel,
            "error": str(exc),
        }

    record: dict[str, Any] = {
        "path": rel,
        "sizeBytes": stat.st_size,
        "mtime": stat.st_mtime,
        "ext": path.suffix.lower(),
    }

    if is_binary_file(path):
        record["binary"] = True
        return record

    record["binary"] = False
    try:
        with path.open("r", encoding=encoding, errors="replace") as fh:
            text = fh.read(max_bytes + 1)
    except OSError as exc:
        record["error"] = str(exc)
        return record

    truncated = len(text) > max_bytes
    if truncated:
        text = text[:max_bytes]

    lines = text.splitlines()
    todo_lines = [
        ln
        for ln in lines
        if TODO_RE.search(ln)
        and "TODO_RE" not in ln
        and "todoCountSampled" not in ln
        and "TODO/FIXME" not in ln
    ]
    headings = [ln.strip() for ln in lines if ln.startswith("#")][:20]
    mentions = {
        "audacity": "audacity" in text.lower(),
        "ffmpeg": "ffmpeg" in text.lower(),
        "avtx": "avtx" in text.lower(),
        "spectrum": "spectrum" in text.lower(),
        "spectrogram": "spectrogram" in text.lower(),
        "terminal": "terminal" in text.lower(),
    }

    record.update(
        {
            "lineCountSampled": len(lines),
            "truncated": truncated,
            "todoCountSampled": len(todo_lines),
            "headingSample": headings,
            "mentions": mentions,
        }
    )
    return record


def build_repo_artifacts(
    repo_root: Path,
    scan_dirs: list[str],
    out_dir: Path,
    max_file_bytes: int,
    encoding: str,
    dry_run: bool,
) -> dict[str, Any]:
    repo_dir = out_dir / "repo"
    if not dry_run:
        repo_dir.mkdir(parents=True, exist_ok=True)

    files = git_ls_files(repo_root, scan_dirs)
    files = [f for f in files if f.exists() and f.is_file()]

    records: list[dict[str, Any]] = []
    for path in files:
        records.append(analyze_text_file(path, repo_root, max_bytes=max_file_bytes, encoding=encoding))

    ext_counts = Counter(r.get("ext", "") for r in records)
    mention_counts = Counter()
    todo_total = 0
    binary_count = 0
    largest = sorted(
        records,
        key=lambda r: int(r.get("sizeBytes") or 0),
        reverse=True,
    )[:120]
    recent = sorted(
        records,
        key=lambda r: float(r.get("mtime") or 0.0),
        reverse=True,
    )[:120]

    for r in records:
        if r.get("binary"):
            binary_count += 1
        todo_total += int(r.get("todoCountSampled") or 0)
        for key, value in (r.get("mentions") or {}).items():
            if value:
                mention_counts[key] += 1

    summary = {
        "scannedDirs": scan_dirs,
        "fileCount": len(records),
        "binaryFileCount": binary_count,
        "todoCountSampled": todo_total,
        "extCounts": dict(ext_counts),
        "mentionFileCounts": dict(mention_counts),
        "largestFiles": largest,
        "recentFiles": recent,
    }

    write_json(repo_dir / "repo-summary.json", summary, dry_run=dry_run)
    write_json(repo_dir / "repo-files.json", records, dry_run=dry_run)
    return summary


def build_status_snapshot(
    digest_overview: dict[str, Any],
    repo_summary: dict[str, Any],
    out_dir: Path,
    dry_run: bool,
) -> str:
    first_entry = (digest_overview.get("firstEntry") or {})
    last_entry = (digest_overview.get("lastEntry") or {})

    lines: list[str] = []
    lines.append("# Project Status Snapshot")
    lines.append("")
    lines.append("## Digest")
    lines.append(f"- Entries: {digest_overview.get('entryCount', 0)}")
    lines.append(f"- First entry: seq {first_entry.get('seq')} ({first_entry.get('timestamp')})")
    lines.append(f"- Last entry: seq {last_entry.get('seq')} ({last_entry.get('timestamp')})")
    lines.append(f"- Role counts: {json.dumps(digest_overview.get('roleCounts', {}), ensure_ascii=False)}")
    lines.append(
        f"- Key flags: {json.dumps(digest_overview.get('keyFlagCounts', {}), ensure_ascii=False)}"
    )
    lines.append("")
    lines.append("## Repository Scan")
    lines.append(f"- Scanned dirs: {', '.join(repo_summary.get('scannedDirs', []))}")
    lines.append(f"- File count: {repo_summary.get('fileCount', 0)}")
    lines.append(f"- Binary files: {repo_summary.get('binaryFileCount', 0)}")
    lines.append(f"- TODO/FIXME sampled count: {repo_summary.get('todoCountSampled', 0)}")
    lines.append(
        f"- Mention file counts: {json.dumps(repo_summary.get('mentionFileCounts', {}), ensure_ascii=False)}"
    )
    lines.append("")
    lines.append("## Top Tokens")
    top_tokens = digest_overview.get("topTokens", [])[:25]
    for token, count in top_tokens:
        lines.append(f"- {token}: {count}")
    lines.append("")
    lines.append("## Interpretation")
    lines.append(
        "- Use digest/digest-recent.json for latest trajectory and digest chunks for incremental deep review."
    )
    lines.append(
        "- Use repo/repo-summary.json and repo/repo-files.json to focus on hotspots (largest/recent/todo-heavy files)."
    )
    lines.append(
        "- This snapshot is intended for staged analysis when raw markdown and source corpus are too large for one pass."
    )

    report = "\n".join(lines) + "\n"
    write_text(out_dir / "status-snapshot.md", report, dry_run=dry_run)
    return report


def main() -> int:
    args = parse_args()
    started = time.time()

    repo_root = Path(args.repo_root)
    digest_path = Path(args.digest)
    out_dir = Path(args.out_dir)
    scan_dirs = [item.strip() for item in args.scan_dirs.split(",") if item.strip()]

    if not repo_root.exists() or not repo_root.is_dir():
        raise FileNotFoundError(f"Repository root not found: {repo_root}")
    if not digest_path.exists() or not digest_path.is_file():
        raise FileNotFoundError(f"Digest file not found: {digest_path}")
    if args.digest_chunk_entries <= 0:
        raise ValueError("--digest-chunk-entries must be > 0")
    if args.max_file_bytes <= 0:
        raise ValueError("--max-file-bytes must be > 0")

    ensure_out_dir(out_dir, force=args.force, dry_run=args.dry_run)

    entries = parse_digest_entries(digest_path, args.encoding)
    digest_overview = build_digest_artifacts(
        entries=entries,
        out_dir=out_dir,
        chunk_entries=args.digest_chunk_entries,
        dry_run=args.dry_run,
    )
    repo_summary = build_repo_artifacts(
        repo_root=repo_root,
        scan_dirs=scan_dirs,
        out_dir=out_dir,
        max_file_bytes=args.max_file_bytes,
        encoding=args.encoding,
        dry_run=args.dry_run,
    )
    report = build_status_snapshot(
        digest_overview=digest_overview,
        repo_summary=repo_summary,
        out_dir=out_dir,
        dry_run=args.dry_run,
    )

    finished = time.time()
    manifest = {
        "repoRoot": str(repo_root),
        "digestPath": str(digest_path),
        "scanDirs": scan_dirs,
        "outputDir": str(out_dir),
        "digestChunkEntries": args.digest_chunk_entries,
        "maxFileBytes": args.max_file_bytes,
        "dryRun": bool(args.dry_run),
        "startedAtEpoch": started,
        "finishedAtEpoch": finished,
        "durationSec": round(finished - started, 3),
        "entryCount": len(entries),
        "fileCount": int(repo_summary.get("fileCount", 0)),
    }
    write_json(out_dir / "manifest.json", manifest, dry_run=args.dry_run)

    print("project_status_probe completed")
    print(f"  digest entries: {len(entries)}")
    print(f"  scanned files: {repo_summary.get('fileCount', 0)}")
    print(f"  output: {out_dir}")
    print(f"  dry-run: {args.dry_run}")
    print(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
