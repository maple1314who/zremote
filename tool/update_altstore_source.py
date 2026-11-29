#!/usr/bin/env python3
"""Refresh docs/update/altstore.json from a GitHub release's unsigned IPA.

Usage:
  GH_TOKEN=... python3 tool/update_altstore_source.py --tag v0.0.1 \
      [--repo maple1314who/zremote]

The source JSON is served by GitHub Pages (docs/update/). AltStore / SideStore
reads it on-device, then signs the IPA with the user's own Apple ID.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

DEFAULT_REPO = "maple1314who/zremote"
SOURCE = Path("docs/update/altstore.json")
MAX_VERSIONS = 20


def gh_api(path: str) -> dict:
    out = subprocess.check_output(["gh", "api", path], text=True)
    return json.loads(out)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tag", required=True)
    parser.add_argument(
        "--repo",
        default=os.environ.get("GITHUB_REPOSITORY", DEFAULT_REPO),
    )
    args = parser.parse_args()

    if not SOURCE.exists():
        print(f"missing {SOURCE}", file=sys.stderr)
        return 1

    release = gh_api(f"repos/{args.repo}/releases/tags/{args.tag}")
    ipa = next(
        (
            asset
            for asset in release.get("assets", [])
            if str(asset.get("name", "")).endswith(".ipa")
        ),
        None,
    )
    if ipa is None:
        print(f"no IPA asset in {args.tag}; source left unchanged", file=sys.stderr)
        return 0

    version = args.tag[1:] if args.tag.startswith("v") else args.tag
    data = json.loads(SOURCE.read_text(encoding="utf-8"))
    app = (data.get("apps") or [None])[0]
    if not isinstance(app, dict):
        print("source template has no apps[0]", file=sys.stderr)
        return 1

    entry = {
        "version": version,
        "date": release.get("published_at"),
        "localizedDescription": (
            release.get("body") or f"LRemote {version}"
        ).strip(),
        "downloadURL": ipa.get("browser_download_url"),
        "size": ipa.get("size"),
    }
    digest = ipa.get("digest")
    if isinstance(digest, str) and digest.startswith("sha256:"):
        entry["sha256"] = digest[7:]

    versions = [
        v
        for v in app.get("versions", [])
        if not (isinstance(v, dict) and v.get("version") == version)
    ]
    versions.insert(0, entry)
    app["versions"] = versions[:MAX_VERSIONS]

    SOURCE.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"updated {SOURCE} with {version} ({entry['size']} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
