#!/usr/bin/env python3
"""Developer Utility Tool: Log Analyzer

Usage examples:
  python tools/log_analyzer/log_analyzer.py -i app.log
  python tools/log_analyzer/log_analyzer.py -i app.log server.log --min-severity warn
  python tools/log_analyzer/log_analyzer.py -i *.log --include timeout --json
"""

from __future__ import annotations

import argparse
import json
import re
from collections import Counter
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Iterable, Optional

SEVERITY_ORDER = {
    "trace": 0,
    "debug": 1,
    "info": 2,
    "warn": 3,
    "error": 4,
    "fatal": 5,
}

SEVERITY_PATTERNS = [
    ("fatal", re.compile(r"\b(fatal|critical|panic)\b", re.IGNORECASE)),
    ("error", re.compile(r"\b(error|exception|failed|failure|crash)\b", re.IGNORECASE)),
    ("warn", re.compile(r"\b(warn|warning|deprecated)\b", re.IGNORECASE)),
    ("info", re.compile(r"\binfo\b", re.IGNORECASE)),
    ("debug", re.compile(r"\bdebug\b", re.IGNORECASE)),
    ("trace", re.compile(r"\btrace\b", re.IGNORECASE)),
]

TIMESTAMP_PATTERNS = [
    ("%Y-%m-%d %H:%M:%S", re.compile(r"\b\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\b")),
    ("%Y-%m-%dT%H:%M:%S", re.compile(r"\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\b")),
    ("%Y-%m-%dT%H:%M:%S.%f", re.compile(r"\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d+\b")),
]


@dataclass
class LogEntry:
    file: str
    line_no: int
    line: str
    severity: str
    source: str
    timestamp: Optional[datetime]


def detect_severity(line: str) -> str:
    for sev, pattern in SEVERITY_PATTERNS:
        if pattern.search(line):
            return sev
    return "info"


def detect_source(line: str) -> str:
    bracket = re.search(r"\[([^\]]+)\]", line)
    if bracket:
        return bracket.group(1)

    java_like = re.search(r"\b([a-zA-Z_][\w$]*(?:\.[a-zA-Z_][\w$]*)+)\b", line)
    if java_like:
        return java_like.group(1)

    token = line.strip().split()
    if token:
        return token[0][:40]
    return "unknown"


def parse_timestamp(line: str) -> Optional[datetime]:
    for fmt, pattern in TIMESTAMP_PATTERNS:
        match = pattern.search(line)
        if match:
            try:
                return datetime.strptime(match.group(0), fmt)
            except ValueError:
                continue
    return None


def severity_allowed(entry_sev: str, min_severity: str) -> bool:
    return SEVERITY_ORDER[entry_sev] >= SEVERITY_ORDER[min_severity]


def parse_iso_like(value: str) -> datetime:
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d"):
        try:
            return datetime.strptime(value, fmt)
        except ValueError:
            continue
    raise ValueError(f"Unsupported date format: {value}")


def iter_entries(files: Iterable[Path]) -> Iterable[LogEntry]:
    for file in files:
        try:
            with file.open("r", encoding="utf-8", errors="replace") as f:
                for idx, line in enumerate(f, start=1):
                    text = line.rstrip("\n")
                    yield LogEntry(
                        file=str(file),
                        line_no=idx,
                        line=text,
                        severity=detect_severity(text),
                        source=detect_source(text),
                        timestamp=parse_timestamp(text),
                    )
        except OSError as exc:
            print(f"[WARN] Could not read {file}: {exc}")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Analyze logs and summarize issues quickly.")
    parser.add_argument("-i", "--input", nargs="+", required=True, help="Input log file(s).")
    parser.add_argument("--min-severity", choices=list(SEVERITY_ORDER.keys()), default="trace")
    parser.add_argument("--include", default="", help="Include only lines containing this keyword.")
    parser.add_argument("--exclude", default="", help="Exclude lines containing this keyword.")
    parser.add_argument("--from", dest="from_ts", default="", help="Start time (YYYY-MM-DD or YYYY-MM-DD HH:MM:SS).")
    parser.add_argument("--to", dest="to_ts", default="", help="End time (YYYY-MM-DD or YYYY-MM-DD HH:MM:SS).")
    parser.add_argument("--top", type=int, default=10, help="Top N sources/messages to show.")
    parser.add_argument("--json", action="store_true", help="Output JSON summary.")
    return parser


def main() -> int:
    args = build_parser().parse_args()

    files = [Path(p) for p in args.input]
    missing = [str(p) for p in files if not p.exists()]
    if missing:
        print(f"[ERROR] Missing files: {', '.join(missing)}")
        return 2

    from_dt = parse_iso_like(args.from_ts) if args.from_ts else None
    to_dt = parse_iso_like(args.to_ts) if args.to_ts else None

    filtered: list[LogEntry] = []
    for e in iter_entries(files):
        if not severity_allowed(e.severity, args.min_severity):
            continue
        if args.include and args.include.lower() not in e.line.lower():
            continue
        if args.exclude and args.exclude.lower() in e.line.lower():
            continue
        if from_dt and (e.timestamp is None or e.timestamp < from_dt):
            continue
        if to_dt and (e.timestamp is None or e.timestamp > to_dt):
            continue
        filtered.append(e)

    severity_counts = Counter(e.severity for e in filtered)
    source_counts = Counter(e.source for e in filtered)
    message_counts = Counter(e.line[:120] for e in filtered)

    summary = {
        "files": [str(f) for f in files],
        "total_entries": len(filtered),
        "severity_counts": dict(sorted(severity_counts.items(), key=lambda kv: SEVERITY_ORDER[kv[0]], reverse=True)),
        "top_sources": source_counts.most_common(args.top),
        "top_messages": message_counts.most_common(args.top),
        "sample_issues": [
            {
                "file": e.file,
                "line_no": e.line_no,
                "severity": e.severity,
                "source": e.source,
                "line": e.line,
            }
            for e in filtered[: min(20, len(filtered))]
        ],
    }

    if args.json:
        print(json.dumps(summary, indent=2))
        return 0

    print("=== Log Analyzer Summary ===")
    print(f"Files: {', '.join(summary['files'])}")
    print(f"Total matching entries: {summary['total_entries']}")
    print("\nSeverity counts:")
    for sev in ("fatal", "error", "warn", "info", "debug", "trace"):
        print(f"  {sev:<5} {severity_counts.get(sev, 0)}")

    print("\nTop sources:")
    for src, count in summary["top_sources"]:
        print(f"  {src:<40} {count}")

    print("\nTop messages:")
    for msg, count in summary["top_messages"]:
        print(f"  ({count}) {msg}")

    print("\nSample issues:")
    for item in summary["sample_issues"][:10]:
        print(f"  [{item['severity'].upper()}] {item['file']}:{item['line_no']} :: {item['line']}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
