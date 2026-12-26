#!/usr/bin/env python3
"""Publish the AnyKernel3 zip as a direct GitHub Release asset.

GitHub Actions artifacts are always wrapped in an outer zip archive, which
turns an uploaded .zip file into a nested archive. A release asset is served
as-is, so the downloaded file is directly flashable.
"""

import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

RETRYABLE_HTTP_CODES = {429, 500, 502, 503, 504}


def api(method: str, url: str, token: str, data=None, headers=None, retries: int = 3):
    req_headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "opencode-release-publisher",
    }
    if headers:
        req_headers.update(headers)

    for attempt in range(retries):
        body = None
        if data is not None:
            if isinstance(data, (bytes, bytearray)):
                body = data
            else:
                body = json.dumps(data).encode()
                req_headers.setdefault("Content-Type", "application/json")
        request = urllib.request.Request(url, data=body, method=method, headers=req_headers)
        try:
            with urllib.request.urlopen(request, timeout=180) as response:
                raw = response.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as exc:
            if exc.code in RETRYABLE_HTTP_CODES and attempt + 1 < retries:
                exc.close()
                time.sleep(2 * (attempt + 1))
                continue
            raise
        except (urllib.error.URLError, TimeoutError):
            if attempt + 1 < retries:
                time.sleep(2 * (attempt + 1))
                continue
            raise
    raise RuntimeError("unreachable")


def upload_asset(release, name: str, payload: bytes, token: str):
    upload_url = release["upload_url"].split("{", 1)[0]
    upload_url += "?name=" + urllib.parse.quote(name)
    return api(
        "POST",
        upload_url,
        token,
        data=payload,
        headers={
            "Content-Type": "application/zip",
            "Content-Length": str(len(payload)),
        },
    )


def delete_asset(repo: str, asset_id: int, token: str):
    api(
        "DELETE",
        f"https://api.github.com/repos/{repo}/releases/assets/{asset_id}",
        token,
    )


def print_http_error(exc: urllib.error.HTTPError):
    try:
        message = exc.read().decode(errors="replace")
    except Exception:
        message = str(exc)
    print(message or str(exc), file=sys.stderr)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <asset-file>", file=sys.stderr)
        return 2

    asset_path = sys.argv[1]
    asset_name = os.path.basename(asset_path)
    if not os.path.isfile(asset_path):
        print(f"ERROR: artifact not found: {asset_path}", file=sys.stderr)
        return 1

    with open(asset_path, "rb") as fh:
        payload = fh.read()
    digest = hashlib.sha256(payload).hexdigest()

    repo = os.environ["GITHUB_REPOSITORY"]
    token = os.environ["GH_TOKEN"]
    tag = os.environ.get("RELEASE_TAG", "ci-latest")
    sha = os.environ.get("BUILD_SHA") or os.environ.get("GITHUB_SHA", "")
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    run_id = os.environ.get("GITHUB_RUN_ID", "")
    run_url = f"{server}/{repo}/actions/runs/{run_id}" if run_id else ""

    body = (
        f"Automated kernel build for `{sha[:12]}`.\n\n"
        f"- Workflow run: {run_url}\n"
        "- Supported devices: instantnoodle, instantnoodlep, kebab, lemonades\n"
        f"- Size: {len(payload)} bytes\n"
        f"- SHA-256: `{digest}`\n"
    )

    try:
        try:
            release = api("GET", f"https://api.github.com/repos/{repo}/releases/tags/{tag}", token)
            release = api(
                "PATCH",
                f"https://api.github.com/repos/{repo}/releases/{release['id']}",
                token,
                data={"body": body, "prerelease": True},
            )
        except urllib.error.HTTPError as exc:
            if exc.code != 404:
                raise
            exc.close()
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

        old_asset = next(
            (asset for asset in release.get("assets", []) if asset.get("name") == asset_name),
            None,
        )
        temp_asset = None
        if old_asset is None:
            asset = upload_asset(release, asset_name, payload, token)
        else:
            # Upload the replacement under a temporary name first, so a failed
            # upload never leaves the release without a downloadable kernel.
            temp_name = f"{asset_name}.upload-{run_id or int(time.time())}"
            temp_asset = upload_asset(release, temp_name, payload, token)
            try:
                delete_asset(repo, old_asset["id"], token)
            except Exception:
                try:
                    delete_asset(repo, temp_asset["id"], token)
                except Exception as cleanup_exc:
                    print(f"warning: failed to remove temporary asset: {cleanup_exc}", file=sys.stderr)
                raise

            try:
                asset = api(
                    "PATCH",
                    f"https://api.github.com/repos/{repo}/releases/assets/{temp_asset['id']}",
                    token,
                    data={"name": asset_name},
                )
                temp_asset = None
            except urllib.error.HTTPError as rename_exc:
                print_http_error(rename_exc)
                print("warning: asset rename failed; uploading directly", file=sys.stderr)
                asset = upload_asset(release, asset_name, payload, token)
                try:
                    delete_asset(repo, temp_asset["id"], token)
                except Exception as cleanup_exc:
                    print(f"warning: failed to remove temporary asset: {cleanup_exc}", file=sys.stderr)
                temp_asset = None

        if asset.get("size") != len(payload):
            raise RuntimeError(
                f"uploaded asset size mismatch: expected {len(payload)}, got {asset.get('size')}"
            )
        uploaded_digest = (asset.get("digest") or "").lower()
        if uploaded_digest and uploaded_digest != f"sha256:{digest}":
            raise RuntimeError(
                f"uploaded asset digest mismatch: expected sha256:{digest}, got {uploaded_digest}"
            )
    except urllib.error.HTTPError as exc:
        print_http_error(exc)
        return 1
    except Exception as exc:
        print(f"failed to publish release asset: {exc}", file=sys.stderr)
        return 1

    download_url = asset.get("browser_download_url", "")
    print("Published release asset:", download_url)
    print("SHA-256:", digest)

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write("### Kernel build artifact\n\n")
            fh.write(f"- Release: {release.get('html_url', '')}\n")
            fh.write(f"- Direct download: {download_url}\n")
            fh.write(f"- SHA-256: `{digest}`\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
