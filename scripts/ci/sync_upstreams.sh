#!/usr/bin/env bash
# Bring the kernel tree and the submodule fork branches up to date with their
# upstream repositories.  Changes are committed locally only; pushing is done
# by the workflow after optional build verification.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

is_true() {
    case "${1:-false}" in
        1|true|TRUE|True|yes|YES|on|ON) return 0 ;;
        *) return 1 ;;
    esac
}

BASE_BRANCH="${BASE_BRANCH:-lineage-24.0}"
SYNC_KERNEL="${SYNC_KERNEL:-true}"
SYNC_SUBMODULES="${SYNC_SUBMODULES:-true}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
# Also make commits created inside submodules work without per-submodule config.
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-github-actions[bot]}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-41898282+github-actions[bot]@users.noreply.github.com}"
export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-github-actions[bot]}"
export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-41898282+github-actions[bot]@users.noreply.github.com}"

if [ "$(git branch --show-current)" != "$BASE_BRANCH" ]; then
    git checkout -B "$BASE_BRANCH"
fi

BASE_SHA="$(git rev-parse HEAD)"
KERNEL_UPSTREAM_REPO="https://github.com/LineageOS/android_kernel_oneplus_sm8250.git"

# Merge a fast-forwardable or cleanly mergeable upstream branch into a
# submodule fork branch.  Abort without touching the remote on conflicts.
sync_merge_submodule() {
    local path="$1"
    local fork_url="$2"
    local upstream_url="$3"
    local upstream_ref="$4"
    local branch="$5"
    local upstream_sha

    echo "== Syncing $path ($branch <= upstream/$upstream_ref)"
    git -C "$path" fetch --no-tags "$fork_url" "+refs/heads/$branch:refs/remotes/sync-fork/$branch"
    git -C "$path" checkout -B "$branch" "refs/remotes/sync-fork/$branch"
    git -C "$path" fetch --no-tags "$upstream_url" "refs/heads/$upstream_ref"
    upstream_sha="$(git -C "$path" rev-parse FETCH_HEAD)"

    if ! git -C "$path" merge-base --is-ancestor "$upstream_sha" HEAD; then
        if ! git -C "$path" merge --no-edit --no-gpg-sign "$upstream_sha"; then
            git -C "$path" merge --abort || true
            echo "::error::Merge conflict in $path while merging $upstream_url $upstream_ref; resolve manually." >&2
            exit 1
        fi
    fi
}

sync_upstream_branch() {
    local path="$1"
    local upstream_url="$2"
    local branch="$3"

    echo "== Syncing $path ($branch <= upstream/$branch)"
    git -C "$path" fetch --no-tags "$upstream_url" "+refs/heads/$branch:refs/remotes/sync-upstream/$branch"
    git -C "$path" checkout -B "$branch" "refs/remotes/sync-upstream/$branch"
}

sync_personal_branch() {
    local path="$1"
    local fork_url="$2"
    local branch="$3"

    echo "== Syncing $path ($branch <= personal fork)"
    git -C "$path" fetch --no-tags "$fork_url" "+refs/heads/$branch:refs/remotes/sync-fork/$branch"
    git -C "$path" checkout -B "$branch" "refs/remotes/sync-fork/$branch"
}

sync_hybridmount() {
    local path="fs/hybridmount"
    local fork_url="https://github.com/3515615107/meta-hybrid_mount.git"
    local upstream_url="https://github.com/Hybrid-Mount/meta-hybrid_mount.git"
    local branch="kernel-4.19-vfs"
    local upstream_sha
    local tmp
    local changed=false

    echo "== Syncing $path ($branch <= upstream/dev module/vfs/src)"
    git -C "$path" fetch --no-tags "$fork_url" "+refs/heads/$branch:refs/remotes/sync-fork/$branch"
    git -C "$path" checkout -B "$branch" "refs/remotes/sync-fork/$branch"
    git -C "$path" fetch --no-tags "$upstream_url" "refs/heads/dev"
    upstream_sha="$(git -C "$path" rev-parse FETCH_HEAD)"

    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' RETURN
    for f in hybridmount.c hybridmount.h Kconfig LICENSE; do
        git -C "$path" show "$upstream_sha:module/vfs/src/$f" > "$tmp/$f"
    done
    for f in hybridmount.c hybridmount.h Kconfig LICENSE; do
        if ! cmp -s "$tmp/$f" "$path/$f"; then
            cp "$tmp/$f" "$path/$f"
            changed=true
        fi
    done
    rm -rf "$tmp"
    trap - RETURN

    if is_true "$changed"; then
        git -C "$path" add hybridmount.c hybridmount.h Kconfig LICENSE
        git -C "$path" commit -m "kernel-4.19: refresh VFS sources from upstream dev"
    fi
}

if is_true "$SYNC_KERNEL"; then
    echo "== Syncing kernel ($BASE_BRANCH <= upstream/lineage-24.0)"
    git fetch --no-tags "$KERNEL_UPSTREAM_REPO" \
        "refs/heads/$BASE_BRANCH:refs/remotes/upstream-sync/$BASE_BRANCH"
    upstream_sha="$(git rev-parse "refs/remotes/upstream-sync/$BASE_BRANCH")"
    if ! git merge-base --is-ancestor "$upstream_sha" HEAD; then
        if ! git merge --no-edit --no-gpg-sign "$upstream_sha"; then
            git merge --abort || true
            echo "::error::Merge conflict while merging LineageOS upstream; resolve manually." >&2
            exit 1
        fi
    fi
fi

if is_true "$SYNC_SUBMODULES"; then
    # KernelSU points directly at upstream Baka-SU/BakaSU (no personal fork).
    sync_upstream_branch KernelSU \
        "https://github.com/Baka-SU/BakaSU.git" \
        main

    sync_merge_submodule AnyKernel3 \
        "https://github.com/3515615107/AnyKernel3.git" \
        "https://github.com/osm0sis/AnyKernel3.git" \
        master sm8250

    sync_merge_submodule Baseband-guard \
        "https://github.com/3515615107/Baseband-guard.git" \
        "https://github.com/vc-teahouse/Baseband-guard.git" \
        main main

    # The personal Lineage_Hide fork is the maintained continuation source;
    # update directly from its main branch instead of merging the old upstream.
    sync_personal_branch Lineage_Hide \
        "https://github.com/3515615107/Lineage_Hide.git" \
        main

    sync_hybridmount

    git add KernelSU AnyKernel3 Baseband-guard fs/hybridmount Lineage_Hide
    if ! git diff --cached --quiet; then
        git commit -m "chore: sync submodules with upstream"
    fi
fi

NEW_SHA="$(git rev-parse HEAD)"
if [ "$NEW_SHA" != "$BASE_SHA" ]; then
    changed=true
else
    changed=false
fi

echo "changed=$changed" >> "$GITHUB_OUTPUT"
echo "base_sha=$BASE_SHA" >> "$GITHUB_OUTPUT"
echo "new_sha=$NEW_SHA" >> "$GITHUB_OUTPUT"

if is_true "$changed"; then
    echo "Upstream sync changed: $BASE_SHA -> $NEW_SHA"
    git log --oneline --decorate "$BASE_SHA..$NEW_SHA"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
        {
            echo "### Upstream sync changes"
            echo '```'
            git log --oneline --decorate "$BASE_SHA..$NEW_SHA"
            echo '```'
        } >> "$GITHUB_STEP_SUMMARY"
    fi
else
    echo "Everything is already up to date."
fi
