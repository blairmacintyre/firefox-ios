#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

"""Copy the webxr-ios-js polyfill into the app bundle.

Two patches:
- The polyfill only installs itself when the user agent looks like the 2020
  WebXR Viewer. WebXR Browser loads it on demand from `WebXRStub.js`, so the
  user-agent check is replaced with `true`.
- `onUpdate` says which frame the page drew (the `timestamp` of the frame data
  it rendered with). The polyfill sometimes renders a frame twice, and without
  this native can't tell which camera image matches the graphics.

Usage: scripts/webxr/update_polyfill.py [path/to/webxr-2.0.js]
Default source: ../webxr-ios-js/dist/webxr-2.0.js next to this repository.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1].parent
DEFAULT_SOURCE = ROOT.parent / "webxr-ios-js" / "dist" / "webxr-2.0.js"
DESTINATION = ROOT / "firefox-ios" / "Client" / "Frontend" / "WebXR" / "Resources" / "WebXRPolyfill.js"
USER_AGENT_CHECK = re.compile(r"const isWebXRViewer = [^;]*;")
ON_UPDATE = "window.webkit.messageHandlers.onUpdate.postMessage({});"
ON_UPDATE_WITH_TIMESTAMP = (
    "window.webkit.messageHandlers.onUpdate.postMessage("
    "{ timestamp: this._rawARData ? this._rawARData.timestamp : null });"
)


def main() -> int:
    source = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_SOURCE
    text = source.read_text(encoding="utf-8")
    text, count = USER_AGENT_CHECK.subn("const isWebXRViewer = true;", text)
    if count != 1:
        print(f"expected one isWebXRViewer declaration in {source}, found {count}", file=sys.stderr)
        return 1
    if text.count(ON_UPDATE) != 1:
        print(f"expected one onUpdate post in {source}, found {text.count(ON_UPDATE)}", file=sys.stderr)
        return 1
    text = text.replace(ON_UPDATE, ON_UPDATE_WITH_TIMESTAMP)
    DESTINATION.parent.mkdir(parents=True, exist_ok=True)
    DESTINATION.write_text(text, encoding="utf-8")
    print(f"wrote {DESTINATION.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
