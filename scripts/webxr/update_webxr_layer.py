#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

"""Build the 2026 webxr-ios-js layer (protocol v2) and copy it into the app bundle.

Usage: scripts/webxr/update_webxr_layer.py [--no-build] [path/to/webxr-ios-js]
Default source: ../webxr-ios-js-fork next to this repository, branch webxr2026.
"""

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1].parent
DEFAULT_SOURCE = ROOT.parent / "webxr-ios-js-fork"
DESTINATION = ROOT / "firefox-ios" / "Client" / "Frontend" / "WebXR" / "Resources" / "WebXRLayer.js"


def main() -> int:
    args = [arg for arg in sys.argv[1:] if arg != "--no-build"]
    source = Path(args[0]) if args else DEFAULT_SOURCE
    if "--no-build" not in sys.argv:
        subprocess.run(["npm", "run", "build"], cwd=source, check=True)
    built = source / "dist" / "webxr-ios.js"
    text = built.read_text(encoding="utf-8")
    # The source map isn't bundled.
    text = "\n".join(line for line in text.splitlines() if not line.startswith("//# sourceMappingURL=")) + "\n"
    DESTINATION.write_text(text, encoding="utf-8")
    print(f"wrote {DESTINATION.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
