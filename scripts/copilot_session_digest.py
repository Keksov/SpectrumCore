#!/usr/bin/env python3
"""
Stream a large VS Code Copilot chat session JSONL and export a compact digest.

Default output directory:
    c:/projects/KKMindWave/SpectrumCore/cli/tmp/copilot_session_digest

Supported input schemas:
1) Transcript-style events:
   - type = user.message / assistant.message
2) chatSessions state log style:
   - kind/k/v records with requests snapshots

Filter mode implemented:
- max-clean
  - Keep user text and final assistant text only
  - Drop tool execution noise and technical intermediate events
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import time
from collections import Counter
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

DEFAULT_OUT_DIR = Path(r"c:\projects\KKMindWave\SpectrumCore\cli\tmp")
OUTPUT_SUBDIR = "copilot_session_digest"

_TEXT_KEYS = (
    "value",
    "content",
    "text",
    "message",
    "invocationMessage",
    "pastTenseMessage",
)

_EXCLUDED_CONTROL_MESSAGE = re.compile(r"@agent\s+try\s+again", re.IGNORECASE)
_TERMINAL_NOTIFICATION_PREFIX = re.compile(
    r"^\s*\[Terminal\s+[0-9a-fA-F-]{36}\s+notification:[^\]]+\]",
    re.IGNORECASE,
)
_TERMINAL_OUTPUT_PREFIX = re.compile(r"^\s*Terminal output:\s*", re.IGNORECASE)
_OUTPUT_OF_TERMINAL_PREFIX = re.compile(
    r"^\s*Output of terminal\s+[0-9a-fA-F-]{36}:",
    re.IGNORECASE,
)


@dataclass
class ChunkMeta:
    chunk_id: int
    jsonl_file: str
    markdown_file: str
    record_count: int = 0
    first_seq: int | None = None
    last_seq: int | None = None
    first_timestamp: str | None = None
    last_timestamp: str | None = None
    jsonl_bytes: int = 0
    markdown_bytes: int = 0


class ErrorWriter:
    def __init__(self, file_path: Path, dry_run: bool) -> None:
        self._file_path = file_path
        self._dry_run = dry_run
        self._fh = None

    def __enter__(self) -> "ErrorWriter":
        if not self._dry_run:
            self._fh = self._file_path.open("w", encoding="utf-8", newline="\n")
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        if self._fh is not None:
            self._fh.close()

    def write(self, payload: dict[str, Any]) -> None:
        if self._dry_run:
            return
        assert self._fh is not None
        self._fh.write(json.dumps(payload, ensure_ascii=False) + "\n")


class DualChunkWriter:
    def __init__(self, out_dir: Path, max_chunk_bytes: int, dry_run: bool) -> None:
        self._out_dir = out_dir
        self._max_chunk_bytes = max_chunk_bytes
        self._dry_run = dry_run

        self._chunk_id = 0
        self._json_fh = None
        self._md_fh = None
        self._current: ChunkMeta | None = None
        self.chunks: list[ChunkMeta] = []

    def _open_next_chunk(self) -> None:
        self._close_current()
        self._chunk_id += 1

        json_name = f"chunk-{self._chunk_id:04d}.jsonl"
        md_name = f"chunk-{self._chunk_id:04d}.md"
        self._current = ChunkMeta(
            chunk_id=self._chunk_id,
            jsonl_file=json_name,
            markdown_file=md_name,
        )

        if not self._dry_run:
            self._json_fh = (self._out_dir / json_name).open("w", encoding="utf-8", newline="\n")
            self._md_fh = (self._out_dir / md_name).open("w", encoding="utf-8", newline="\n")
            md_header = f"# Session Digest Chunk {self._chunk_id:04d}\n\n"
            self._md_fh.write(md_header)
            self._current.markdown_bytes += len(md_header.encode("utf-8"))

    def _close_current(self) -> None:
        if self._json_fh is not None:
            self._json_fh.close()
            self._json_fh = None
        if self._md_fh is not None:
            self._md_fh.close()
            self._md_fh = None
        if self._current is not None:
            self.chunks.append(self._current)
            self._current = None

    def close(self) -> None:
        self._close_current()

    @staticmethod
    def _to_markdown(record: dict[str, Any]) -> str:
        role_label = "User" if record["role"] == "user" else "Assistant"
        timestamp = record.get("timestamp") or "unknown-time"
        source_type = record.get("sourceType") or "unknown-type"
        source_line = record.get("sourceLine")
        content = str(record.get("content") or "").rstrip()
        return (
            f"## {record['seq']:06d} | {role_label} | {timestamp}\n"
            f"Source: {source_type} line {source_line}\n\n"
            f"{content}\n\n"
        )

    def write_record(self, record: dict[str, Any]) -> None:
        if self._current is None:
            self._open_next_chunk()

        json_line = json.dumps(record, ensure_ascii=False) + "\n"
        json_bytes = len(json_line.encode("utf-8"))

        if (
            self._current is not None
            and self._current.record_count > 0
            and self._current.jsonl_bytes + json_bytes > self._max_chunk_bytes
        ):
            self._open_next_chunk()

        assert self._current is not None

        md_block = self._to_markdown(record)
        md_bytes = len(md_block.encode("utf-8"))

        if not self._dry_run:
            assert self._json_fh is not None
            assert self._md_fh is not None
            self._json_fh.write(json_line)
            self._md_fh.write(md_block)

        self._current.record_count += 1
        self._current.jsonl_bytes += json_bytes
        self._current.markdown_bytes += md_bytes

        seq = int(record["seq"])
        ts = record.get("timestamp")
        if self._current.first_seq is None:
            self._current.first_seq = seq
            self._current.first_timestamp = ts
        self._current.last_seq = seq
        self._current.last_timestamp = ts


def extract_content(data: dict[str, Any]) -> str:
    value = data.get("content")
    if not isinstance(value, str):
        return ""
    return value.strip()


def is_excluded_control_message(text: str) -> bool:
    normalized = " ".join(text.strip().split())
    return bool(_EXCLUDED_CONTROL_MESSAGE.search(normalized))


def is_excluded_terminal_output_message(text: str) -> bool:
    normalized = text.strip()
    if not normalized:
        return False
    return bool(
        _TERMINAL_NOTIFICATION_PREFIX.match(normalized)
        or _TERMINAL_OUTPUT_PREFIX.match(normalized)
        or _OUTPUT_OF_TERMINAL_PREFIX.match(normalized)
    )


def extract_message_text(message: Any) -> str:
    if isinstance(message, str):
        return message.strip()
    if isinstance(message, dict):
        for key in ("text", "value", "content", "message"):
            value = message.get(key)
            if isinstance(value, str) and value.strip():
                return value.strip()
    return ""


def _collect_text_fragments(
    node: Any,
    out: list[str],
    include_tool_invocation_serialized: bool,
    include_tool_calls: bool,
    include_terminal_output: bool,
) -> None:
    if isinstance(node, dict):
        node_kind = node.get("kind")
        if node_kind == "toolInvocationSerialized" and not include_tool_invocation_serialized:
            return
        if node_kind == "toolCalls" and not include_tool_calls:
            return
        if node_kind == "terminal" and not include_terminal_output:
            return
        # textEditGroup contains raw workspace edits emitted by tool calls.
        # Keep it out of digest unless tool-call payload inclusion is requested.
        if node_kind == "textEditGroup" and not include_tool_calls:
            return

        for key in _TEXT_KEYS:
            value = node.get(key)
            if isinstance(value, str):
                text = value.strip()
                if text:
                    out.append(text)
        for key, value in node.items():
            if key in _TEXT_KEYS:
                continue
            if key == "toolCalls" and not include_tool_calls:
                continue
            if key == "edits" and not include_tool_calls:
                continue
            if key.startswith("toolCall") and not include_tool_calls:
                continue
            if isinstance(value, (dict, list)):
                _collect_text_fragments(
                    value,
                    out,
                    include_tool_invocation_serialized,
                    include_tool_calls,
                    include_terminal_output,
                )
    elif isinstance(node, list):
        for item in node:
            _collect_text_fragments(
                item,
                out,
                include_tool_invocation_serialized,
                include_tool_calls,
                include_terminal_output,
            )


def extract_response_text(
    response: Any,
    include_tool_invocation_serialized: bool = False,
    include_tool_calls: bool = False,
    include_terminal_output: bool = False,
) -> str:
    fragments: list[str] = []
    _collect_text_fragments(
        response,
        fragments,
        include_tool_invocation_serialized,
        include_tool_calls,
        include_terminal_output,
    )

    deduped: list[str] = []
    seen = set()
    for frag in fragments:
        if frag not in seen:
            seen.add(frag)
            deduped.append(frag)

    if not deduped:
        return ""

    merged = "\n\n".join(deduped).strip()
    if len(merged) > 24000:
        merged = merged[:24000] + "\n\n...[truncated]"
    return merged


def normalize_timestamp(value: Any) -> str | None:
    if isinstance(value, str):
        text = value.strip()
        return text or None
    if isinstance(value, (int, float)):
        numeric = float(value)
        # VS Code request timestamps are typically epoch milliseconds.
        if numeric > 10_000_000_000:
            numeric = numeric / 1000.0
        try:
            return datetime.fromtimestamp(numeric, tz=timezone.utc).isoformat()
        except Exception:
            return None
    return None


def classify_record(event_type: str | None, data: Any) -> tuple[bool, str | None, str | None, str]:
    if not isinstance(data, dict):
        data = {}

    if event_type == "user.message":
        content = extract_content(data)
        if content:
            return True, "user", content, "kept"
        return False, None, None, "drop:user-empty"

    if event_type == "assistant.message":
        content = extract_content(data)
        has_tool_requests = bool(data.get("toolRequests"))
        if content and not has_tool_requests:
            return True, "assistant", content, "kept"
        if not content:
            return False, None, None, "drop:assistant-empty"
        return False, None, None, "drop:assistant-technical"

    return False, None, None, f"drop:non-dialog:{event_type or 'missing-type'}"


def ensure_output_dir(run_dir: Path, force: bool, dry_run: bool) -> None:
    if dry_run:
        return
    if run_dir.exists():
        if not force:
            raise FileExistsError(
                f"Output directory exists: {run_dir}. Use --force to replace it."
            )
        shutil.rmtree(run_dir)
    run_dir.mkdir(parents=True, exist_ok=False)


def write_json(file_path: Path, payload: Any, dry_run: bool) -> None:
    if dry_run:
        return
    with file_path.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=2)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Create compact digest chunks from a large Copilot chat session JSONL."
    )
    parser.add_argument("--input", required=True, help="Path to source chat session JSONL file.")
    parser.add_argument(
        "--out-dir",
        default=str(DEFAULT_OUT_DIR),
        help="Output parent directory (default: cli/tmp).",
    )
    parser.add_argument(
        "--chunk-mb",
        type=float,
        default=4.0,
        help="Target max JSONL bytes per chunk in MB (default: 4.0).",
    )
    parser.add_argument("--encoding", default="utf-8", help="Input text encoding.")
    parser.add_argument("--mode", choices=["max-clean"], default="max-clean")
    parser.add_argument(
        "--include-tool-invocation-serialized",
        action="store_true",
        help=(
            "Include response fragments where item kind is toolInvocationSerialized "
            "(default: excluded)."
        ),
    )
    parser.add_argument(
        "--include-tool-calls",
        action="store_true",
        help="Include response fragments from toolCalls blocks (default: excluded).",
    )
    parser.add_argument(
        "--include-terminal-output",
        action="store_true",
        help=(
            "Include terminal notification/output blocks from chat messages and response items "
            "(default: excluded)."
        ),
    )
    parser.add_argument("--dry-run", action="store_true", help="Do not write output files.")
    parser.add_argument("--force", action="store_true", help="Replace output subdirectory.")
    return parser.parse_args()


def main() -> int:
    args = parse_args()

    input_path = Path(args.input)
    if not input_path.exists() or not input_path.is_file():
        raise FileNotFoundError(f"Input file not found: {input_path}")
    if args.chunk_mb <= 0:
        raise ValueError("--chunk-mb must be > 0")

    max_chunk_bytes = int(args.chunk_mb * 1024 * 1024)
    run_dir = Path(args.out_dir) / OUTPUT_SUBDIR
    ensure_output_dir(run_dir=run_dir, force=args.force, dry_run=args.dry_run)

    counters = Counter()
    type_counts = Counter()
    drop_reasons = Counter()
    kept_by_role = Counter()
    progress_map: dict[str, dict[str, Any]] = {}

    # Fallback aggregation for chatSessions schema.
    request_snapshots: dict[str, dict[str, Any]] = {}
    request_order = 0

    seq = 0
    started_at = time.time()
    writer = DualChunkWriter(run_dir, max_chunk_bytes=max_chunk_bytes, dry_run=args.dry_run)

    def append_record(role: str, content: str, timestamp: str | None, source_line: int, source_type: str) -> None:
        nonlocal seq
        text = (content or "").strip()
        if not text:
            return
        if is_excluded_control_message(text):
            counters["excluded_control_messages"] += 1
            return
        if not args.include_terminal_output and is_excluded_terminal_output_message(text):
            counters["excluded_terminal_messages"] += 1
            return

        seq += 1
        counters["kept"] += 1
        kept_by_role[role] += 1

        record = {
            "seq": seq,
            "timestamp": timestamp,
            "role": role,
            "content": text,
            "sourceLine": source_line,
            "sourceType": source_type,
        }
        writer.write_record(record)

        date_key = timestamp[:10] if timestamp and len(timestamp) >= 10 else "unknown-date"
        day_entry = progress_map.setdefault(
            date_key,
            {
                "date": date_key,
                "firstSeq": seq,
                "lastSeq": seq,
                "count": 0,
                "firstTimestamp": timestamp,
                "lastTimestamp": timestamp,
            },
        )
        day_entry["lastSeq"] = seq
        day_entry["count"] += 1
        day_entry["lastTimestamp"] = timestamp

    def upsert_request_snapshot(req: dict[str, Any], line_num: int) -> None:
        nonlocal request_order

        req_id = req.get("requestId")
        if not isinstance(req_id, str) or not req_id:
            req_id = f"line{line_num}-anon-{request_order + 1}"

        prev = request_snapshots.get(req_id)
        if prev is None:
            request_order += 1
            prev = {"order": request_order}

        ts = normalize_timestamp(req.get("timestamp")) or prev.get("timestamp")
        user_text = extract_message_text(req.get("message")) or prev.get("user", "")
        assistant_text = (
            extract_response_text(
                req.get("response"),
                include_tool_invocation_serialized=args.include_tool_invocation_serialized,
                include_tool_calls=args.include_tool_calls,
                include_terminal_output=args.include_terminal_output,
            )
            or prev.get("assistant", "")
        )

        request_snapshots[req_id] = {
            "order": prev["order"],
            "requestId": req_id,
            "timestamp": ts,
            "line": line_num,
            "user": user_text,
            "assistant": assistant_text,
        }

    with ErrorWriter(run_dir / "errors.jsonl", dry_run=args.dry_run) as error_writer:
        with input_path.open("r", encoding=args.encoding, errors="replace", newline="\n") as source:
            for line_num, raw_line in enumerate(source, start=1):
                counters["total_lines"] += 1
                if "\ufffd" in raw_line:
                    counters["decode_replacement_lines"] += 1

                line = raw_line.strip()
                if not line:
                    counters["dropped"] += 1
                    drop_reasons["drop:blank-line"] += 1
                    continue

                try:
                    event = json.loads(line)
                except json.JSONDecodeError as exc:
                    counters["parse_errors"] += 1
                    counters["dropped"] += 1
                    drop_reasons["drop:json-parse-error"] += 1
                    error_writer.write({"sourceLine": line_num, "error": str(exc), "rawPreview": line[:500]})
                    continue

                if not isinstance(event, dict):
                    counters["dropped"] += 1
                    drop_reasons["drop:non-object-event"] += 1
                    error_writer.write(
                        {
                            "sourceLine": line_num,
                            "error": "Event is not a JSON object",
                            "rawPreview": line[:500],
                        }
                    )
                    continue

                # Primary transcript schema.
                event_type = event.get("type")
                if event_type is not None:
                    type_counts[str(event_type)] += 1
                    keep, role, content, drop_reason = classify_record(event_type, event.get("data"))
                    if keep:
                        timestamp = normalize_timestamp(event.get("timestamp"))
                        append_record(role=role or "assistant", content=content or "", timestamp=timestamp, source_line=line_num, source_type=str(event_type))
                    else:
                        counters["dropped"] += 1
                        drop_reasons[drop_reason] += 1
                    continue

                # chatSessions schema fallback capture.
                kind = event.get("kind")
                k_path = event.get("k")

                # Initial full session state snapshot.
                if kind == 0 and isinstance(event.get("v"), dict):
                    state = event["v"]
                    reqs = state.get("requests")
                    if isinstance(reqs, list):
                        counters["chatSessions_initial_requests"] += 1
                        for req in reqs:
                            if isinstance(req, dict):
                                upsert_request_snapshot(req, line_num)
                    continue

                if kind == 2 and k_path == ["requests"] and isinstance(event.get("v"), list):
                    counters["chatSessions_request_snapshots"] += 1
                    for req in event["v"]:
                        if not isinstance(req, dict):
                            continue
                        upsert_request_snapshot(req, line_num)
                    continue

                counters["dropped"] += 1
                drop_reasons[f"drop:unsupported-schema:{kind}"] += 1

    # If transcript schema produced nothing, emit from chatSessions request snapshots.
    if counters["kept"] == 0 and request_snapshots:
        counters["chatSessions_fallback_used"] = 1
        for item in sorted(
            request_snapshots.values(),
            key=lambda x: (x.get("timestamp") or "", int(x.get("order") or 0)),
        ):
            append_record(
                role="user",
                content=item.get("user") or "",
                timestamp=item.get("timestamp"),
                source_line=int(item.get("line") or 0),
                source_type="chatSessions.request",
            )
            append_record(
                role="assistant",
                content=item.get("assistant") or "",
                timestamp=item.get("timestamp"),
                source_line=int(item.get("line") or 0),
                source_type="chatSessions.response",
            )

    writer.close()

    finished_at = time.time()
    duration_sec = round(finished_at - started_at, 3)

    manifest = {
        "sourceFile": str(input_path),
        "sourceSizeBytes": input_path.stat().st_size,
        "outputDirectory": str(run_dir),
        "mode": args.mode,
        "chunkMb": args.chunk_mb,
        "maxChunkBytes": max_chunk_bytes,
        "dryRun": bool(args.dry_run),
        "includeToolInvocationSerialized": bool(args.include_tool_invocation_serialized),
        "includeToolCalls": bool(args.include_tool_calls),
        "includeTerminalOutput": bool(args.include_terminal_output),
        "startedAtEpoch": started_at,
        "finishedAtEpoch": finished_at,
        "durationSec": duration_sec,
        "stats": {
            "totalLines": counters["total_lines"],
            "kept": counters["kept"],
            "dropped": counters["dropped"],
            "parseErrors": counters["parse_errors"],
            "decodeReplacementLines": counters["decode_replacement_lines"],
            "excludedControlMessages": counters["excluded_control_messages"],
            "excludedTerminalMessages": counters["excluded_terminal_messages"],
            "chunks": len(writer.chunks),
            "chatSessionsInitialRequests": counters["chatSessions_initial_requests"],
            "chatSessionsRequestSnapshots": counters["chatSessions_request_snapshots"],
            "chatSessionsFallbackUsed": counters["chatSessions_fallback_used"],
        },
        "chatSessionsSnapshotRequestsCaptured": len(request_snapshots),
        "keptByRole": dict(kept_by_role),
        "dropReasons": dict(drop_reasons),
        "eventTypeCounts": dict(type_counts),
    }

    index_payload = {
        "chunkCount": len(writer.chunks),
        "recordCount": counters["kept"],
        "chunks": [asdict(chunk) for chunk in writer.chunks],
    }

    sorted_progress = [progress_map[key] for key in sorted(progress_map)]

    write_json(run_dir / "manifest.json", manifest, dry_run=args.dry_run)
    write_json(run_dir / "index.json", index_payload, dry_run=args.dry_run)
    write_json(run_dir / "progress-map.json", sorted_progress, dry_run=args.dry_run)

    print("copilot_session_digest completed")
    print(f"  input: {input_path}")
    print(f"  output: {run_dir}")
    print(f"  dry-run: {args.dry_run}")
    print(f"  total lines: {counters['total_lines']}")
    print(f"  kept: {counters['kept']}")
    print(f"  dropped: {counters['dropped']}")
    print(f"  parse errors: {counters['parse_errors']}")
    print(f"  chunks: {len(writer.chunks)}")
    print(f"  duration sec: {duration_sec}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
