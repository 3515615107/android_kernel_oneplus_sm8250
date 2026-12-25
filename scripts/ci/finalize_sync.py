#!/usr/bin/env python3
"""Finalize an automated upstream sync after optional build verification.

This script runs in a clean job without executing any third-party build code.
It can create the pull request, fast-forward the base branch, or discard a
temporary sync branch after a failed verification build.
"""

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

RETRYABLE_HTTP_CODES = {429, 500, 502, 503, 504}


def api(method: str, url: str, token: str, data=None, retries: int = 3):
    payload = json.dumps(data).encode() if data is not None else None
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "opencode-sync-workflow",
    }
    if payload is not None:
        headers["Content-Type"] = "application/json"

    for attempt in range(retries):
        request = urllib.request.Request(url, data=payload, method=method, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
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


def print_http_error(exc: urllib.error.HTTPError):
    try:
        message = exc.read().decode(errors="replace")
    except Exception:
        message = str(exc)
    print(message or str(exc), file=sys.stderr)


def encoded_branch(branch: str) -> str:
    return urllib.parse.quote(branch, safe="/")


def get_ref(repo: str, branch: str, token: str) -> str:
    data = api(
        "GET",
        f"https://api.github.com/repos/{repo}/git/ref/heads/{encoded_branch(branch)}",
        token,
    )
    return data["object"]["sha"]


def update_ref(repo: str, branch: str, sha: str, token: str):
    return api(
        "PATCH",
        f"https://api.github.com/repos/{repo}/git/refs/heads/{encoded_branch(branch)}",
        token,
        data={"sha": sha, "force": False},
    )


def delete_ref(repo: str, branch: str, token: str):
    try:
        api(
            "DELETE",
            f"https://api.github.com/repos/{repo}/git/refs/heads/{encoded_branch(branch)}",
            token,
        )
    except urllib.error.HTTPError as exc:
        if exc.code in (404, 422):
            exc.close()
            return False
        raise
    return True


def create_pr(repo: str, token: str, base: str, head: str) -> str:
    build_verify = os.environ.get("BUILD_VERIFY", "").lower() == "true"
    base_sha = os.environ.get("BASE_SHA", "")
    sync_sha = os.environ.get("SYNC_SHA", "")
    build_line = "- Build verification passed.\n" if build_verify else "- Build verification skipped.\n"
    range_line = ""
    if base_sha and sync_sha:
        range_line = f"- Commit range: `{base_sha[:12]}..{sync_sha[:12]}`\n"

    body = (
        "Automated upstream sync.\n\n"
        "- Kernel: LineageOS/android_kernel_oneplus_sm8250\n"
        "- Submodules: KernelSU (BakaSU), AnyKernel3, Baseband-guard, Lineage_Hide, meta-hybrid_mount\n"
        + range_line
        + build_line
    )
    data = api(
        "POST",
        f"https://api.github.com/repos/{repo}/pulls",
        token,
        data={
            "title": "chore: sync upstream and submodules",
            "head": head,
            "base": base,
            "body": body,
        },
    )
    return data["html_url"]


def main() -> int:
    repo = os.environ["GITHUB_REPOSITORY"]
    token = os.environ["GH_TOKEN"]
    base = os.environ.get("BASE_BRANCH", "lineage-24.0")
    branch = os.environ["SYNC_BRANCH"]
    sync_sha = os.environ.get("SYNC_SHA", "")
    build_verify = os.environ.get("BUILD_VERIFY", "").lower() == "true"
    create_pr_flag = os.environ.get("CREATE_PR", "").lower() == "true"
    build_result = os.environ.get("BUILD_RESULT", "").lower()

    if build_verify and build_result != "success":
        cleanup_ok = True
        try:
            removed = delete_ref(repo, branch, token)
            if removed:
                print(f"Build verification result was '{build_result}'; discarded {branch}.")
            else:
                print(f"Build verification result was '{build_result}'; {branch} was already absent.")
        except Exception as exc:
            cleanup_ok = False
            print(f"warning: failed to delete temporary branch {branch}: {exc}", file=sys.stderr)
        if build_result == "skipped":
            print("ERROR: build verification was required but the build job was skipped.", file=sys.stderr)
            return 1
        return 0 if cleanup_ok else 1

    try:
        if create_pr_flag:
            url = create_pr(repo, token, base, branch)
            print("Created PR:", url)
        else:
            remote_sha = get_ref(repo, branch, token)
            if sync_sha and remote_sha != sync_sha:
                print(
                    f"ERROR: temporary branch {branch} points to {remote_sha}, expected {sync_sha}.",
                    file=sys.stderr,
                )
                return 1
            update_ref(repo, base, remote_sha, token)
            print(f"Fast-forwarded {base} to {remote_sha}.")
            try:
                delete_ref(repo, branch, token)
            except Exception as exc:
                print(f"warning: failed to delete temporary branch {branch}: {exc}", file=sys.stderr)
    except urllib.error.HTTPError as exc:
        print_http_error(exc)
        return 1
    except Exception as exc:
        print(f"failed to finalize upstream sync: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
