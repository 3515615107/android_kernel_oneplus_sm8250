#!/usr/bin/env bash
# Download and apply the SUSFS kernel patch and KernelSU inline hook patches
# fresh on every build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

SUSFS_PATCH_URL="${SUSFS_PATCH_URL:-https://raw.githubusercontent.com/JackA1ltman/NonGKI_Kernel_Build_2nd/mainline/Patches/Patch/susfs_patch_to_4.19.patch}"
SUSFS_INLINE_HOOK_URL="${SUSFS_INLINE_HOOK_URL:-https://raw.githubusercontent.com/JackA1ltman/NonGKI_Kernel_Build_2nd/mainline/Patches/susfs_inline_hook_patches.sh}"
SUSFS_COMPAT_PATCH="$ROOT/scripts/ci/susfs_4.19_sm8250_compat.patch"

# CI builds from a clean checkout; skip if the same working tree is reused.
if [ -f include/linux/susfs.h ] && grep -q 'CONFIG_KSU_SUSFS' fs/Makefile 2>/dev/null; then
    echo "SUSFS patch already applied; skipping."
    exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading SUSFS patch and inline hook script..."
curl -fSL --retry 3 "$SUSFS_PATCH_URL" -o "$tmp/susfs_patch.patch"
curl -fSL --retry 3 "$SUSFS_INLINE_HOOK_URL" -o "$tmp/susfs_inline_hook_patches.sh"

echo "Applying SUSFS kernel patch..."
if ! patch -p1 --forward --fuzz=3 --no-backup-if-mismatch < "$tmp/susfs_patch.patch"; then
    rejects="$(find . -name '*.rej' -print)"
    if [ "$rejects" = "./fs/namespace.c.rej" ] && grep -q 'susfs_alloc_non_unshare_ksu_vfsmnt' fs/namespace.c.rej; then
        echo "Ignoring known 4.19/sm8250 rejected hunk in fs/namespace.c (applied via compat patch)."
        rm -f fs/namespace.c.rej
    else
        echo "ERROR: SUSFS patch failed with unexpected rejects:" >&2
        printf '%s\n' "$rejects" >&2
        for f in $rejects; do cat "$f" >&2; done
        exit 1
    fi
fi

echo "Applying sm8250 4.19 SUSFS compatibility hunk..."
patch -p1 --forward --no-backup-if-mismatch < "$SUSFS_COMPAT_PATCH"

echo "Applying SUSFS inline hook patches..."
bash "$tmp/susfs_inline_hook_patches.sh"

if [ ! -f fs/susfs.c ] || [ ! -f include/linux/susfs.h ] || ! grep -q 'CONFIG_KSU_SUSFS' fs/Makefile; then
    echo "ERROR: SUSFS patch did not apply completely." >&2
    exit 1
fi

echo "SUSFS patch applied successfully."
