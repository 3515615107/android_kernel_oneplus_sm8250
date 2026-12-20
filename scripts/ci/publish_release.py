#!/usr/bin/env python3
"""Publish the AnyKernel3 zip as a direct GitHub Release asset.

GitHub Actions artifacts are always wrapped in an outer zip archive, which
turns an uploaded .zip file into a nested archive.  A release asset is served
as-is, so the downloaded file is directly flashable.
"""

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request


def api(method: str, url: str, token: str, data=None, headers=None):
    req_headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "opencode-release-publisher",
    }
    if headers:
        req_headers.update(headers)
    body = None
    if data is not None:
        if isinstance(data, (bytes, bytearray)):
            body = data
        else:
            body = json.dumps(data).encode()
            req_headers.setdefault("Content-Type", "application/json")
    request = urllib.request.Request(url, data=body, method=method, headers=req_headers)
    with urllib.request.urlopen(request, timeout=180) as response:
        raw = response.read()
        return json.loads(raw) if raw else None


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <asset-file>", file=sys.stderr)
        return 2

    asset_path = sys.argv[1]
    asset_name = os.path.basename(asset_path)
    repo = os.environ["GITHUB_REPOSITORY"]
    token = os.environ["GH_TOKEN"]
    tag = os.environ.get("RELEASE_TAG", "ci-latest")
    sha = os.environ.get("GITHUB_SHA", "")
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    run_id = os.environ.get("GITHUB_RUN_ID", "")
    run_url = f"{server}/{repo}/actions/runs/{run_id}" if run_id else ""

    body = (
        f"Automated kernel build for `{sha[:12]}`.\n\n"
        f"- Workflow run: {run_url}\n"
        "- Supported devices: instantnoodle, instantnoodlep, kebab, lemonades\n"
    )

    try:
        release = api("GET", f"https://api.github.com/repos/{repo}/releases/tags/{tag}", token)
        for asset in release.get("assets", []):
            if asset.get("name") == asset_name:
                api(
                    "DELETE",
                    f"https://api.github.com/repos/{repo}/releases/assets/{asset['id']}",
                    token,
                )
        release = api(
            "PATCH",
            f"https://api.github.com/repos/{repo}/releases/{release['id']}",
            token,
            data={"body": body, "prerelease": True},
        )
    except urllib.error.HTTPError as exc:
        if exc.code != 404:
            print(exc.read().decode(errors="replace"), file=sys.stderr)
            return 1
        release = api(
            "POST",
            f"https://api.github.com/repos/{repo}/releases",
            token,
            data={
                "tag_name": tag,
                "target_commitish": sha or "lineage-24.0",
                "name": "CI Latest Kernel Build",
                "body": body,
                "draft": False,
                "prerelease": True,
            },
        )

    upload_url = release["upload_url"].split("{", 1)[0]
    upload_url += "?name=" + urllib.parse.quote(asset_name)
    with open(asset_path, "rb") as fh:
        payload = fh.read()

    asset = api(
        "POST",
        upload_url,
        token,
        data=payload,
        headers={
            "Content-Type": "application/zip",
            "Content-Length": str(len(payload)),
        },
    )
    download_url = asset.get("browser_download_url", "")
    print("Published release asset:", download_url)

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write("### Kernel build artifact\n\n")
            fh.write(f"- Release: {release.get('html_url', '')}\n")
            fh.write(f"- Direct download: {download_url}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
