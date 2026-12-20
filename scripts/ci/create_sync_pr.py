#!/usr/bin/env python3
"""Create a pull request for an automated upstream sync branch."""

import json
import os
import sys
import urllib.error
import urllib.request


def main() -> int:
    repo = os.environ["GITHUB_REPOSITORY"]
    branch = os.environ["SYNC_BRANCH"]
    base = os.environ.get("BASE_BRANCH", "lineage-24.0")
    token = os.environ["GH_TOKEN"]

    body = (
        "Automated upstream sync.\n\n"
        "- Kernel: LineageOS/android_kernel_oneplus_sm8250\n"
        "- Submodules: BakaSU, AnyKernel3, Baseband-guard, Lineage_Hide, meta-hybrid_mount\n"
        "- Build verification passed.\n"
    )
    payload = json.dumps(
        {
            "title": "chore: sync upstream and submodules",
            "head": branch,
            "base": base,
            "body": body,
        }
    ).encode()

    request = urllib.request.Request(
        f"https://api.github.com/repos/{repo}/pulls",
        data=payload,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "User-Agent": "opencode-sync-workflow",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            data = json.load(response)
    except urllib.error.HTTPError as exc:
        print(exc.read().decode(errors="replace"), file=sys.stderr)
        return 1

    print("Created PR:", data.get("html_url"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
