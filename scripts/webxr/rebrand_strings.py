#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

"""Rebrand user-visible English strings from "Firefox" to "WebXR Browser".

Idempotent. After merging upstream, resolve conflicts in the touched files by
taking upstream's version, then rerun this script.

Rewrites:
- values in firefox-ios/**/{en,en-US}.lproj/*.strings
- `value: "..."` defaults in firefox-ios/Shared/Strings.swift
- InfoPlist.strings entries that also exist in the target's Info.plist take the
  Info.plist value, so Info.plist is the single source for those strings.

Values that name a Mozilla service or legal document are left untouched; those
features are disabled in WebXR Browser.

Usage: scripts/webxr/rebrand_strings.py [--check]
"""

import plistlib
import re
import sys
from pathlib import Path

APP_NAME = "WebXR Browser"
ROOT = Path(__file__).resolve().parents[2]
FIREFOX_IOS = ROOT / "firefox-ios"

PROTECTED = re.compile(
    r"Firefox (Sync|Suggest|[Aa]ccounts?|Relay|Monitor|Focus|View|Terms|Privacy|for (iOS|Android|desktop))"
    r"|Mozilla Firefox|firefox\.com|Firefox on (your )?(computer|desktop)|open Firefox and go to"
)

INFOPLIST_SOURCES = {
    "Client": FIREFOX_IOS / "Client/Info.plist",
    "ActionExtension": FIREFOX_IOS / "Extensions/ActionExtension/Info.plist",
}

STRING_LITERAL = r'(?:[^"\\]|\\.)*'
STRINGS_ENTRY = re.compile(
    r'^(\s*(?:"(' + STRING_LITERAL + r')"|([\w.-]+))\s*=\s*")(' + STRING_LITERAL + r')("\s*;)', re.M
)
SWIFT_VALUE = re.compile(r'(\bvalue: ")(' + STRING_LITERAL + r')(")')


def rebrand(value: str) -> str:
    if "Firefox" not in value or PROTECTED.search(value):
        return value
    return value.replace("Firefox", APP_NAME)


def escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def infoplist_overrides(path: Path) -> dict:
    for marker, plist_path in INFOPLIST_SOURCES.items():
        if marker in path.parts:
            with open(plist_path, "rb") as f:
                plist = plistlib.load(f)
            return {k: v for k, v in plist.items() if isinstance(v, str) and "$(" not in v}
    return {}


def process_strings(path: Path) -> str:
    text = path.read_text(encoding="utf-8")
    overrides = infoplist_overrides(path) if path.name == "InfoPlist.strings" else {}

    def replace(m):
        key, value = m.group(2) or m.group(3), m.group(4)
        value = escape(overrides[key]) if key in overrides else rebrand(value)
        return m.group(1) + value + m.group(5)

    return STRINGS_ENTRY.sub(replace, text)


def process_swift(path: Path) -> str:
    text = path.read_text(encoding="utf-8")
    return SWIFT_VALUE.sub(lambda m: m.group(1) + rebrand(m.group(2)) + m.group(3), text)


def targets():
    for lproj in ("en.lproj", "en-US.lproj"):
        for path in sorted(FIREFOX_IOS.glob(f"**/{lproj}/*.strings")):
            if not {"build", "firefox-ios-tests"} & set(path.relative_to(FIREFOX_IOS).parts):
                yield path, process_strings
    yield FIREFOX_IOS / "Shared/Strings.swift", process_swift


def main() -> int:
    check = "--check" in sys.argv[1:]
    changed = []
    for path, process in targets():
        new = process(path)
        if new != path.read_text(encoding="utf-8"):
            changed.append(path.relative_to(ROOT))
            if not check:
                path.write_text(new, encoding="utf-8")
    for path in changed:
        print(("needs rebrand: " if check else "rebranded: ") + str(path))
    return 1 if check and changed else 0


if __name__ == "__main__":
    sys.exit(main())
