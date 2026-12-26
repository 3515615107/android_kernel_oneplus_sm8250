#!/usr/bin/env bash
# Download and apply the SUSFS kernel patch and KernelSU inline hook patches
# from one consistent upstream commit on every build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

SUSFS_REPO_URL="${SUSFS_REPO_URL:-https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd.git}"
SUSFS_REF="${SUSFS_REF:-mainline}"
SUSFS_COMPAT_PATCH="$ROOT/scripts/ci/susfs_4.19_sm8250_compat.patch"

if git_dir="$(git rev-parse --git-dir 2>/dev/null)"; then
    case "$git_dir" in
        /*) ;;
        *) git_dir="$ROOT/$git_dir" ;;
    esac
else
    git_dir="$ROOT/.git"
fi
SUSFS_MARKER="$git_dir/susfs_patch_applied"

validate_susfs() {
    local required
    for required in fs/susfs.c include/linux/susfs.h include/linux/susfs_def.h; do
        [ -f "$required" ] || return 1
    done
    grep -q 'CONFIG_KSU_SUSFS' fs/Makefile 2>/dev/null || return 1
    grep -q 'ksu_handle_execveat_sucompat' fs/exec.c 2>/dev/null || return 1
    grep -q 'ksu_handle_faccessat' fs/open.c 2>/dev/null || return 1
}

# Re-running the same checkout is supported, but never hide an incomplete patch.
if [ -f "$SUSFS_MARKER" ] && validate_susfs; then
    echo "SUSFS patch already applied (completion marker present); skipping."
    exit 0
fi
if [ -f fs/susfs.c ] || [ -f include/linux/susfs.h ] || [ -f include/linux/susfs_def.h ] || grep -q 'CONFIG_KSU_SUSFS' fs/Makefile 2>/dev/null; then
    echo "ERROR: SUSFS sources or hooks exist without a valid completion marker. Use a clean checkout or remove the partial patch first." >&2
    exit 1
fi

if [ ! -f "$SUSFS_COMPAT_PATCH" ]; then
    echo "ERROR: missing SUSFS compatibility patch: $SUSFS_COMPAT_PATCH" >&2
    exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Resolve the branch once so both downloads always come from the same commit.
# Set SUSFS_COMMIT to pin a specific commit when reproducible builds are needed.
if [ -n "${SUSFS_COMMIT:-}" ]; then
    commit="$SUSFS_COMMIT"
else
    commit=""
    for attempt in 1 2 3; do
        commit="$(git ls-remote "$SUSFS_REPO_URL" "refs/heads/$SUSFS_REF" | awk 'NR == 1 {print $1}')"
        if [ -n "$commit" ]; then
            break
        fi
        sleep 2
    done
    if [ -z "$commit" ]; then
        echo "ERROR: failed to resolve $SUSFS_REF from $SUSFS_REPO_URL" >&2
        exit 1
    fi
fi

raw_base="https://raw.githubusercontent.com/JackA1ltman/NonGKI_Kernel_Build_2nd/$commit"
SUSFS_PATCH_URL="${SUSFS_PATCH_URL:-$raw_base/Patches/Patch/susfs_patch_to_4.19.patch}"
SUSFS_INLINE_HOOK_URL="${SUSFS_INLINE_HOOK_URL:-$raw_base/Patches/susfs_inline_hook_patches.sh}"

echo "SUSFS commit: $commit"
echo "Downloading SUSFS patch and inline hook script..."
curl -fSL --retry 8 --retry-delay 5 --retry-all-errors --connect-timeout 15 \
    "$SUSFS_PATCH_URL" -o "$tmp/susfs_patch.patch"
curl -fSL --retry 8 --retry-delay 5 --retry-all-errors --connect-timeout 15 \
    "$SUSFS_INLINE_HOOK_URL" -o "$tmp/susfs_inline_hook_patches.sh"

if [ ! -s "$tmp/susfs_patch.patch" ] || [ ! -s "$tmp/susfs_inline_hook_patches.sh" ]; then
    echo "ERROR: SUSFS download produced an empty file." >&2
    exit 1
fi

patch_sha="$(sha256sum "$tmp/susfs_patch.patch" | awk '{print $1}')"
hooks_sha="$(sha256sum "$tmp/susfs_inline_hook_patches.sh" | awk '{print $1}')"
echo "SUSFS patch SHA-256: $patch_sha"
echo "Inline hooks SHA-256: $hooks_sha"

# Do not let stale rejects from an interrupted earlier run affect validation.
find . -depth -type f \( -name '*.rej' -o -name '*.orig' \) ! -path './.git/*' -delete

echo "Applying SUSFS kernel patch..."
if ! patch -p1 --forward --fuzz=3 --no-backup-if-mismatch < "$tmp/susfs_patch.patch"; then
    rejects="$(find . -type f -name '*.rej' ! -path './.git/*' -print | sort)"
    if [ "$rejects" = "./fs/namespace.c.rej" ] && grep -q 'susfs_alloc_non_unshare_ksu_vfsmnt' fs/namespace.c.rej; then
        echo "Ignoring known 4.19/sm8250 rejected hunk in fs/namespace.c (applied via compat patch)."
        rm -f fs/namespace.c.rej
    else
        echo "ERROR: SUSFS patch failed with unexpected rejects:" >&2
        printf '%s\n' "$rejects" >&2
        for f in $rejects; do cat "$f" >&2; done
        echo "ERROR: if the upstream patch changed, update $SUSFS_COMPAT_PATCH." >&2
        exit 1
    fi
fi

echo "Applying sm8250 4.19 SUSFS compatibility hunk..."
if ! patch -p1 --forward --no-backup-if-mismatch < "$SUSFS_COMPAT_PATCH"; then
    echo "ERROR: the SUSFS compatibility hunk no longer applies; update $SUSFS_COMPAT_PATCH for the current upstream patch." >&2
    if [ -f fs/namespace.c.rej ]; then
        cat fs/namespace.c.rej >&2
    fi
    exit 1
fi

echo "Applying SUSFS inline hook patches..."
if ! bash "$tmp/susfs_inline_hook_patches.sh"; then
    echo "ERROR: susfs_inline_hook_patches.sh failed." >&2
    exit 1
fi

# Validate the generated sources before marking this checkout as complete.
if ! validate_susfs; then
    echo "ERROR: SUSFS patch or inline hooks are incomplete." >&2
    exit 1
fi

mkdir -p "$git_dir"
printf '%s\n' "$commit" > "$SUSFS_MARKER"
echo "SUSFS patch applied successfully at commit $commit."

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "### SUSFS patch"
        echo ""
        echo "- Upstream commit: \`$commit\`"
        echo "- Patch SHA-256: \`$patch_sha\`"
        echo "- Inline hooks SHA-256: \`$hooks_sha\`"
    } >> "$GITHUB_STEP_SUMMARY"
fi
