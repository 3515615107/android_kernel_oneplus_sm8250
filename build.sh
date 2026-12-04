#!/bin/sh
set -euo pipefail
export PATH="$HOME/clang-r596125/bin:$PATH"
args=(-j$(nproc --all) O=out ARCH=arm64 LLVM=1 DEPMOD=depmod DTC_EXT="/usr/bin/dtc" CLANG_LTO_FULL=1 CLANG_BOLT=1 CLANG_PGO=1 CLANG_MLGO=1)
make ${args[@]} oneplus_defconfig
make ${args[@]} Image.gz
