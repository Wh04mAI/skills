#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# ///
"""
Pick which model family should review a diff, by the paths the diff touches.

Usage:
    select-reviewer.py <writer> <diff_file>

writer:    the model family that wrote the change (claude | codex | deepseek,
           or any other short name — an unknown writer excludes nobody).
diff_file: a unified diff, as BMad's review step stages it for its lenses.

Prints JSON: {candidates, reviewer, fallback_used, vote_breakdown, files, reasoning}.
`candidates` is every reviewer other than the writer, best first. The caller
runs the first one whose CLI is installed on this host.

Mapping resolution: <repo-root>/_bmad/custom/team-reviewer-mapping.toml (the
project's own mapping) wins over the reviewer-mapping.toml next to this
script. The project file replaces the mapping wholesale — no merging.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import tomllib
from collections import Counter
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
MAPPING_PATH = SCRIPT_DIR / "reviewer-mapping.toml"
PROJECT_OVERRIDE_REL = Path("_bmad") / "custom" / "team-reviewer-mapping.toml"
KNOWN_REVIEWERS = ["codex", "claude", "deepseek"]
# `--- a/path` and `+++ b/path` lines; /dev/null marks an added or deleted file.
PATH_LINE = re.compile(r"^(?:---|\+\+\+) (?:[ab]/)?(.+?)(?:\t.*)?$")


def load_mapping() -> dict:
    try:
        repo_root = subprocess.run(
            ["git", "rev-parse", "--show-toplevel"],
            capture_output=True, text=True, check=True,
        ).stdout.strip()
        override = Path(repo_root) / PROJECT_OVERRIDE_REL
        if override.is_file():
            with override.open("rb") as f:
                return tomllib.load(f)
    except (subprocess.CalledProcessError, FileNotFoundError):
        pass
    with MAPPING_PATH.open("rb") as f:
        return tomllib.load(f)


def diff_paths(diff_file: Path) -> list[str]:
    paths: list[str] = []
    for line in diff_file.read_text(encoding="utf-8", errors="replace").splitlines():
        m = PATH_LINE.match(line)
        if not m:
            continue
        path = m.group(1).strip()
        if path != "/dev/null" and path not in paths:
            paths.append(path)
    return paths


def glob_to_regex(pattern: str) -> re.Pattern[str]:
    """Translate a path glob: `**/` is zero or more directories, a trailing
    `**` is anything, `*` and `?` stay inside one path segment."""
    out = []
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out.append("(?:.*/)?")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*")
            i += 2
        elif pattern[i] == "*":
            out.append("[^/]*")
            i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    return re.compile("".join(out) + r"\Z")


def match_file(path: str, mapping: dict) -> dict | None:
    for entry in mapping["mappings"]:
        for pattern in entry["patterns"]:
            if glob_to_regex(pattern).match(path):
                return entry
    return None


def select(writer: str, diff_file: Path) -> dict:
    mapping = load_mapping()
    files = diff_paths(diff_file)

    votes: Counter[str] = Counter()
    co_votes: Counter[str] = Counter()
    for path in files:
        match = match_file(path, mapping)
        if match is None:
            continue
        votes[match["reviewer"]] += 1
        if "co_reviewer" in match:
            co_votes[match["co_reviewer"]] += 1

    primary = votes.most_common(1)[0][0] if votes else "codex"

    # Best first: the path-routed primary, then the second opinion its paths
    # name, then the primary's fallback chain, then everyone else.
    ordered = [primary]
    ordered += [r for r, _ in co_votes.most_common()]
    ordered += mapping.get("fallback_chains", {}).get(primary, [])
    ordered += KNOWN_REVIEWERS

    candidates: list[str] = []
    for reviewer in ordered:
        if reviewer != writer and reviewer not in candidates:
            candidates.append(reviewer)

    reviewer = candidates[0] if candidates else None
    fallback_used = reviewer != primary
    return {
        "candidates": candidates,
        "reviewer": reviewer,
        "fallback_used": fallback_used,
        "vote_breakdown": dict(votes),
        "files": len(files),
        "reasoning": (
            f"paths route to {primary} ({dict(votes) or 'no path matched; default'}); "
            + (f"writer is {writer}, so {reviewer} reviews" if fallback_used else "no fallback needed")
        ),
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("writer", help="model family that wrote the change")
    ap.add_argument("diff_file", type=Path, help="unified diff under review")
    args = ap.parse_args()
    print(json.dumps(select(args.writer.strip().lower(), args.diff_file), indent=2))


if __name__ == "__main__":
    main()
