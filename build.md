### 切换home目录
```shell
cd ~
```

### 下载编译工具链
```shell
wget "https://github.com/bachnxuan/aosp_clang_mirror/releases/download/clang-r596125-15071444/clang-r596125.tar.gz"
mkdir clang-r596125
tar -zxf clang-r596125.tar.gz -C clang-r596125
```

### 克隆内核源码
```shell
git clone --depth 1 -b lineage-24.0 "https://github.com/LineageOS/android_kernel_oneplus_sm8250.git"
```

### 克隆ak3内核打包工具
```shell
git clone "https://github.com/osm0sis/AnyKernel3.git"
```

### 手机“MT终端”操作
```shell
zcat "/proc/config.gz" > "/sdcard/config" && scp -P <port> "/sdcard/config" <whoami>@<ip>:~"/android_kernel_oneplus_sm8250/arch/arm64/configs/oneplus_defconfig"
```

### 切换工作目录到内核源码
```shell
cd android_kernel_oneplus_sm8250
```

### 设置环境变量开始构建
```shell
export PATH="$HOME/clang-r596125/bin:$PATH"
rm -rf out
mkdir out
args=(-j$(nproc --all) O=out ARCH=arm64 LLVM=1 DEPMOD=depmod DTC_EXT="/usr/bin/dtc" CLANG_LTO_FULL=1 CLANG_BOLT=1 CLANG_PGO=1 CLANG_MLGO=1)
make ${args[@]} oneplus_defconfig
# make ${args[@]} menuconfig
make ${args[@]} Image.gz
```

### 用ak3内核打包工具压缩内核
```shell
cat "out/arch/arm64/boot/Image" > ~/AnyKernel3/Image
cd ~/AnyKernel3
sed -i 's/do.devicecheck=1/do.devicecheck=0/g' anykernel.sh
sed -i 's/BLOCK=\/dev\/block\/platform\/omap\/omap_hsmmc.0\/by-name\/boot\;/BLOCK=boot\;/g' anykernel.sh
sed -i 's/IS_SLOT_DEVICE=0\;/IS_SLOT_DEVICE=1;/g' anykernel.sh
zip -r9v ~/kernel.zip *
```

### 手机“MT终端”操作
```shell
scp -P <port> <whoami>@<ip>:~"/kernel.zip" "/sdcard"
```


### bug修复提示

- 项录还原
```shell
git reset --hard HEAD
git clean -fdx
```

- 使用稳定的提交
```shell
git fetch --unshallow
git reset --hard xxxxxxxxxxxx
git clean -fdx
```
