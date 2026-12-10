#!/usr/bin/env python3
# =============================================================================
# HYDRA-UMC-IOS-CONTROL - bump_version.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# GPL-3.0-or-later - see LICENSE
# =============================================================================
"""Raises the version in swiftui/project.yml, which names it twice (what the phone shows and what Xcode builds), and the build number.

`python tools/hydra_project_tool.py bump` runs this and then moves the manifest to the same version."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
from bump_manifest_version import next_version  # noqa: E402


def bumped(text: str, version: str, new: str) -> str:
    """project.yml with both versions moved from `version` to `new` and the build number raised by one."""
    for key in ("CFBundleShortVersionString", "MARKETING_VERSION"):
        text, found = re.subn(rf'({key}:\s*"){re.escape(version)}(")', rf"\g<1>{new}\g<2>", text)
        if found != 1:
            raise ValueError(f"swiftui/project.yml does not say {key}: \"{version}\" exactly once")
    for key in ("CFBundleVersion", "CURRENT_PROJECT_VERSION"):
        text = re.sub(rf'({key}:\s*")(\d+)(")', lambda m: f"{m.group(1)}{int(m.group(2)) + 1}{m.group(3)}", text)
    return text


def main() -> int:
    version = json.loads((ROOT / "hydra-umc.project.json").read_text(encoding="utf-8"))["version"]
    project = ROOT / "swiftui" / "project.yml"
    new = next_version(version)
    try:
        project.write_text(bumped(project.read_text(encoding="utf-8"), version, new), encoding="utf-8")
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}")
        return 1
    print(f"swiftui/project.yml: {version} -> {new}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
