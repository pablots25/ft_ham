#!/usr/bin/env python3
"""Sets MARKETING_VERSION in ft8_ham.xcodeproj and keeps development builds apart.

* Debug configurations get "X.Y.Z-debug".
* Release configurations get "X.Y.Z$(FTHAM_DEV_SUFFIX_$(ACTION))" plus
  FTHAM_DEV_SUFFIX_build = "-dev". A Release build made with Run, Test or
  Profile (ACTION=build) reports "X.Y.Z-dev" to Crashlytics and Analytics, so
  it never mixes with the shipped version. Archive (ACTION=archive/install)
  leaves the suffix empty and gets exactly "X.Y.Z".

The project is not in git, so every local copy gets the suffix the first time
it goes through scripts/bump_version.sh.

Usage: python3 scripts/set_marketing_version.py <project.pbxproj> <X.Y.Z>
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

SUFFIX_MACRO = "$(FTHAM_DEV_SUFFIX_$(ACTION))"
SUFFIX_SETTING = 'FTHAM_DEV_SUFFIX_build = "-dev";'
VERSION = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")

DEBUG_LINE = re.compile(r'^([ \t]*)MARKETING_VERSION = "[0-9]+\.[0-9]+\.[0-9]+-debug";$', re.MULTILINE)
# A plain release version, or one that already carries the suffix macro.
RELEASE_LINE = re.compile(
    r'^([ \t]*)MARKETING_VERSION = (?:[0-9]+\.[0-9]+\.[0-9]+|"[0-9]+\.[0-9]+\.[0-9]+'
    + re.escape(SUFFIX_MACRO)
    + r'");$',
    re.MULTILINE,
)


def _ensure_suffix_setting(text: str, line_start: int, indent: str) -> tuple[str, int]:
    """Adds FTHAM_DEV_SUFFIX_build to the buildSettings block around `line_start`.

    Returns the new text and how many characters were inserted before
    `line_start`.
    """
    block_start = text.rfind("buildSettings = {", 0, line_start)
    block_end = text.find("};", line_start)
    if block_start != -1 and SUFFIX_SETTING in text[block_start:block_end]:
        return text, 0
    inserted = f"{indent}{SUFFIX_SETTING}\n"
    return text[:line_start] + inserted + text[line_start:], len(inserted)


def set_marketing_version(text: str, version: str) -> tuple[str, int, int]:
    """Returns the updated project text and how many Debug and Release lines it set."""
    if not VERSION.match(version):
        raise ValueError(f"version must be X.Y.Z (got {version!r})")

    text, debug_count = DEBUG_LINE.subn(lambda m: f'{m.group(1)}MARKETING_VERSION = "{version}-debug";', text)

    release_count = 0
    position = 0
    while True:
        match = RELEASE_LINE.search(text, position)
        if not match:
            break
        indent, line_start = match.group(1), match.start()
        new_line = f'{indent}MARKETING_VERSION = "{version}{SUFFIX_MACRO}";'
        text = text[:line_start] + new_line + text[match.end():]
        text, shift = _ensure_suffix_setting(text, line_start, indent)
        position = line_start + shift + len(new_line)
        release_count += 1

    return text, debug_count, release_count


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    path, version = Path(argv[1]), argv[2]
    try:
        text, debug_count, release_count = set_marketing_version(path.read_text(encoding="utf-8"), version)
    except ValueError as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    if release_count == 0:
        print(f"Error: no Release MARKETING_VERSION found in {path}", file=sys.stderr)
        return 1
    if debug_count == 0:
        print(f"Warning: no Debug MARKETING_VERSION (X.Y.Z-debug) found in {path}", file=sys.stderr)
    path.write_text(text, encoding="utf-8")
    print(f"MARKETING_VERSION set to {version} (Release builds outside Archive: {version}-dev, Debug: {version}-debug)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
