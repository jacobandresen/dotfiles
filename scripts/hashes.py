#!/usr/bin/env python3
"""Pinned downloads (hashes.json); run this file to move Ollama and Docker Compose to their latest release."""

import json
from pathlib import Path
import re
import sys
import urllib.request

HASHES_FILE = Path(__file__).with_name("hashes.json")
PINS = json.loads(HASHES_FILE.read_text())


def latest_release(repo):
    request = urllib.request.Request(f"https://api.github.com/repos/{repo}/releases/latest",
                                     headers={"User-Agent": "dotfiles-dependency-updater"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def main():
    pins = json.loads(HASHES_FILE.read_text())
    for name in ("ollama", "compose"):
        pin = pins[name]
        release = latest_release(pin["repo"])
        digests = {asset["name"]: asset.get("digest") or "" for asset in release["assets"]}
        pin["version"] = release["tag_name"]
        for asset in pin["assets"].values():
            digest = re.fullmatch(r"sha256:([0-9a-f]{64})", digests.get(asset["name"], ""))
            if not digest:
                raise RuntimeError(f"{pin['repo']} {pin['version']} has no SHA-256 digest for {asset['name']}")
            asset["sha256"] = digest[1]
        print(f"{name} {pin['version']}")
    HASHES_FILE.write_text(json.dumps(pins, indent=2) + "\n")


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError, RuntimeError) as error:
        sys.exit(f"error: {error}")
