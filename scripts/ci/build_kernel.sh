#!/usr/bin/env bash
# Build the OnePlus SM8250 (kebab / instantnoodle) kernel for CI or local use.
#
# Optional features are controlled by environment variables (true/false):
#   ENABLE_KERNELSU        KernelSU (BakaSU) + SUSFS inline hook
#   ENABLE_SELINUX_HIDE    KernelSU selinux_hide expand
#   ENABLE_LINEAGE_HIDE    Lineage Hide (SUSFS)
#   ENABLE_BASEBAND_GUARD  Baseband-guard LSM
#   ENABLE_HYBRIDMOUNT     Hybrid Mount VFS
#   ENABLE_PTRACE_HIDE     optional ptrace_hide patch (default false)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

is_true() {
    case "${1:-false}" in
        1|true|TRUE|True|yes|YES|on|ON) return 0 ;;
        *) return 1 ;;
    esac
}

ENABLE_KERNELSU="${ENABLE_KERNELSU:-true}"
ENABLE_SELINUX_HIDE="${ENABLE_SELINUX_HIDE:-true}"
ENABLE_LINEAGE_HIDE="${ENABLE_LINEAGE_HIDE:-true}"
ENABLE_BASEBAND_GUARD="${ENABLE_BASEBAND_GUARD:-true}"
ENABLE_HYBRIDMOUNT="${ENABLE_HYBRIDMOUNT:-true}"
ENABLE_PTRACE_HIDE="${ENABLE_PTRACE_HIDE:-false}"

echo "Build options:"
echo "  KernelSU (BakaSU) + SUSFS : $ENABLE_KERNELSU"
echo "  selinux_hide expand       : $ENABLE_SELINUX_HIDE"
echo "  Lineage Hide              : $ENABLE_LINEAGE_HIDE"
echo "  Baseband-guard            : $ENABLE_BASEBAND_GUARD"
echo "  Hybrid Mount VFS          : $ENABLE_HYBRIDMOUNT"
echo "  ptrace_hide patch         : $ENABLE_PTRACE_HIDE"

# KernelSU in this tree uses the SUSFS inline hook integration.
if is_true "$ENABLE_KERNELSU"; then
    if ! is_true "$ENABLE_SELINUX_HIDE"; then
        echo "Note: selinux_hide expand disabled."
    fi
    if ! is_true "$ENABLE_LINEAGE_HIDE"; then
        echo "Note: Lineage Hide disabled."
    fi
fi

if [ ! -f .config ]; then
    echo "ERROR: .config is missing; expected the tracked kernel config in the repo root." >&2
    exit 1
fi

SCRIPTS_CONFIG="$ROOT/scripts/config"
SET_CONFIG="$SCRIPTS_CONFIG --file $ROOT/.config"

# --- SUSFS patch (downloaded and applied fresh on every build) --------------
bash "$ROOT/scripts/ci/apply_susfs.sh"

# --- Lineage_Hide scripts (applied fresh on every build) --------------------
LINEAGE_HIDE_DIR="${LINEAGE_HIDE_DIR:-$ROOT/Lineage_Hide}"
apply_lineage_hide_script() {
    local script="$1"
    if [ ! -f "$script" ]; then
        echo "ERROR: Lineage_Hide script not found: $script" >&2
        exit 1
    fi
    echo "Applying $(basename "$script") ..."
    bash "$script" "$ROOT"
}

if is_true "$ENABLE_KERNELSU" && is_true "$ENABLE_SELINUX_HIDE"; then
    apply_lineage_hide_script "$LINEAGE_HIDE_DIR/patchs/selinux_hide_expand.sh"
fi
if is_true "$ENABLE_KERNELSU" && is_true "$ENABLE_LINEAGE_HIDE"; then
    apply_lineage_hide_script "$LINEAGE_HIDE_DIR/patchs/add_sus_lineage_hide.sh"
fi

# --- Optional ptrace_hide patch (source tree starts without it) -------------
if is_true "$ENABLE_PTRACE_HIDE"; then
    if grep -q "PT_HIDE_TRACEME_DONE" kernel/ptrace.c; then
        echo "ptrace_hide patch already applied."
    else
        echo "Applying patches/ptrace_hide.patch ..."
        patch -p1 < "$ROOT/patches/ptrace_hide.patch"
    fi
fi

# --- Kconfig toggles --------------------------------------------------------
if is_true "$ENABLE_KERNELSU"; then
    $SET_CONFIG -e KSU
    $SET_CONFIG -e KSU_SUSFS
    $SET_CONFIG -d KSU_TRACEPOINT_HOOK
    $SET_CONFIG -d KSU_MANUAL_HOOK
else
    $SET_CONFIG -d KSU
    $SET_CONFIG -d KSU_SUSFS
    $SET_CONFIG -d KSU_TRACEPOINT_HOOK
    $SET_CONFIG -d KSU_MANUAL_HOOK
    $SET_CONFIG -d KSU_SELINUX_HIDE_EXPAND
    $SET_CONFIG -d KSU_SUSFS_LINEAGE_HIDE
fi

if is_true "$ENABLE_KERNELSU" && is_true "$ENABLE_SELINUX_HIDE"; then
    $SET_CONFIG -e KSU_SELINUX_HIDE_EXPAND
else
    $SET_CONFIG -d KSU_SELINUX_HIDE_EXPAND
fi

if is_true "$ENABLE_KERNELSU" && is_true "$ENABLE_LINEAGE_HIDE"; then
    $SET_CONFIG -e KSU_SUSFS_LINEAGE_HIDE
else
    $SET_CONFIG -d KSU_SUSFS_LINEAGE_HIDE
fi

if is_true "$ENABLE_BASEBAND_GUARD"; then
    $SET_CONFIG -e BBG
else
    $SET_CONFIG -d BBG
    # Keep the ordered LSM list consistent when BBG is compiled out.
    sed -i 's/,baseband_guard//g; s/baseband_guard,//g' .config
fi

if is_true "$ENABLE_HYBRIDMOUNT"; then
    $SET_CONFIG -e HYBRIDMOUNT
else
    $SET_CONFIG -d HYBRIDMOUNT
fi

# --- Standalone YukiZygisk requires visible KernelSU symbols -----------------
$SET_CONFIG -d KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS

# --- Toolchain + make flags -------------------------------------------------
CLANG_DIR="${CLANG_DIR:-$ROOT/clang-r596125}"
if [ ! -x "$CLANG_DIR/bin/clang" ]; then
    echo "ERROR: clang toolchain not found at $CLANG_DIR (expected bin/clang)." >&2
    exit 1
fi
export PATH="$CLANG_DIR/bin:$PATH"

# Use ccache as a transparent clang wrapper when CI provides a cache.
if command -v ccache >/dev/null 2>&1 && [ -n "${CCACHE_DIR:-}" ]; then
    mkdir -p "$CCACHE_DIR" "$ROOT/.ccache-shim"
    ln -sf "$(command -v ccache)" "$ROOT/.ccache-shim/clang"
    ln -sf "$(command -v ccache)" "$ROOT/.ccache-shim/clang++"
    export CCACHE_PATH="$CLANG_DIR/bin"
    export PATH="$ROOT/.ccache-shim:$PATH"
    ccache --max-size="${CCACHE_MAXSIZE:-3G}" >/dev/null 2>&1 || true
    echo "ccache enabled: dir=$CCACHE_DIR path=$CCACHE_PATH"
fi

JOBS="${JOBS:-$(nproc)}"
MAKE_ARGS=(
    -j"$JOBS"
    ARCH=arm64
    LLVM=1
    DEPMOD=depmod
    DTC_EXT="/usr/bin/dtc"
    CLANG_LTO_FULL=1
    CLANG_BOLT=1
    CLANG_PGO=1
    CLANG_MLGO=1
)

echo "Resolving .config with olddefconfig ..."
make "${MAKE_ARGS[@]}" olddefconfig

# Sanity check the requested toggles survived Kconfig resolution.
check_y() {
    grep -qx "CONFIG_$1=y" .config || {
        echo "ERROR: CONFIG_$1=y was not enabled by Kconfig." >&2
        exit 1
    }
}
check_not_y() {
    if grep -qx "CONFIG_$1=y" .config; then
        echo "ERROR: CONFIG_$1=y should have been disabled." >&2
        exit 1
    fi
}

if is_true "$ENABLE_KERNELSU"; then
    check_y KSU
    check_y KSU_SUSFS
else
    check_not_y KSU
    check_not_y KSU_SUSFS
fi
check_not_y KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS
if is_true "$ENABLE_KERNELSU" && is_true "$ENABLE_SELINUX_HIDE"; then
    check_y KSU_SELINUX_HIDE_EXPAND
else
    check_not_y KSU_SELINUX_HIDE_EXPAND
fi
if is_true "$ENABLE_KERNELSU" && is_true "$ENABLE_LINEAGE_HIDE"; then
    check_y KSU_SUSFS_LINEAGE_HIDE
else
    check_not_y KSU_SUSFS_LINEAGE_HIDE
fi
if is_true "$ENABLE_BASEBAND_GUARD"; then
    check_y BBG
else
    check_not_y BBG
fi
if is_true "$ENABLE_HYBRIDMOUNT"; then
    check_y HYBRIDMOUNT
else
    check_not_y HYBRIDMOUNT
fi

echo "Building Image.gz ..."
make "${MAKE_ARGS[@]}" Image.gz

if [ ! -f arch/arm64/boot/Image ]; then
    echo "ERROR: arch/arm64/boot/Image was not produced." >&2
    exit 1
fi

mkdir -p artifacts

# --- AnyKernel3 package -----------------------------------------------------
# Overlay the OnePlus SM8250 AnyKernel3 configuration on the upstream template.
cp "$ROOT/scripts/ci/anykernel.sh" "$ROOT/AnyKernel3/anykernel.sh"
cp "$ROOT/arch/arm64/boot/Image" "$ROOT/AnyKernel3/Image"

ZIP="$ROOT/artifacts/android_kernel_oneplus_sm8250_kebab_ak3.zip"
rm -f "$ZIP"
(
    cd "$ROOT/AnyKernel3"
    zip -ry9 "$ZIP" *
)

echo "Build complete:"
ls -lh "$ZIP"
