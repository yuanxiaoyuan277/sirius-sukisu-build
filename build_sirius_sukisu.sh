#!/usr/bin/env bash
# 为 MI8SE (sirius) / MIUI14 移植包 / 4.9.309-lineageos-g699cbf293dfd 构建 SukiSU Nova 内核
# 源码：Kscope-Devices/android_kernel_xiaomi_sirius @ 699cbf293dfd（与设备内核 git hash 完全一致）
set -euo pipefail

KERNEL_REPO="${KERNEL_REPO:-https://github.com/Kscope-Devices/android_kernel_xiaomi_sirius}"
KERNEL_COMMIT="${KERNEL_COMMIT:-699cbf293dfd}"
DEFCONFIG="${DEFCONFIG:-sirius_defconfig}"
SUKISU_SETUP="https://raw.githubusercontent.com/SukiSU-Nova/SukiSU-Nova/main/kernel/setup.sh"

echo "==> 依赖"
sudo apt-get update -qq
sudo apt-get install -y -qq bc bison flex libssl-dev libelf-dev zip unzip git \
  gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
  gcc-arm-linux-gnueabi binutils-arm-linux-gnueabi \
  make python3 cpio rsync clang-12 || true

export ARCH=arm64 SUBARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
export CROSS_COMPILE_ARM32=arm-linux-gnueabi-

echo "==> 拉源码并切提交 $KERNEL_COMMIT"
git clone "$KERNEL_REPO" kernel
cd kernel
git checkout "$KERNEL_COMMIT"
git log -1 --oneline

echo "==> 集成 SukiSU Nova (builtin 分支：手工 hook)"
curl -LSs "$SUKISU_SETUP" | bash -s builtin

echo "==> 配置 $DEFCONFIG"
make O=out ARCH=arm64 "$DEFCONFIG"
for c in KSU KSU_MANUAL_SU KALLSYMS KALLSYMS_ALL KPROBES EXT4_FS KSU_TAMPER_SYSCALL_TABLE KSU_LSM_SECURITY_HOOKS; do
  ./scripts/config --file out/.config -e "CONFIG_$c" || true
done
./scripts/config --file out/.config -d CONFIG_KSU_HACK_ARM64_BRANCH_LINK || true
make O=out ARCH=arm64 olddefconfig
echo "=== KSU 相关配置复核 ==="
grep -E "CONFIG_KSU|CONFIG_KALLSYMS_ALL|CONFIG_KPROBES|CONFIG_KPM" out/.config || true

echo "==> 编译（GCC，关闭 -Werror 兼容新工具链）"
if ! make -j"$(nproc)" O=out ARCH=arm64 CROSS_COMPILE=$CROSS_COMPILE \
      KCFLAGS="-Wno-error -Wno-overflow -Wno-array-bounds -Wno-stringop-overflow -Wno-format-overflow -Wno-maybe-uninitialized -Wno-misleading-indentation" \
      > /tmp/build.log 2>&1; then
  echo "!! GCC 失败，日志尾部:"; tail -30 /tmp/build.log
  echo "==> 改用 clang-12"
  rm -rf out
  make O=out ARCH=arm64 "$DEFCONFIG"
  for c in KSU KSU_MANUAL_SU KALLSYMS KALLSYMS_ALL KPROBES EXT4_FS KSU_TAMPER_SYSCALL_TABLE KSU_LSM_SECURITY_HOOKS; do
    ./scripts/config --file out/.config -e "CONFIG_$c" || true
  done
  ./scripts/config --file out/.config -d CONFIG_KSU_HACK_ARM64_BRANCH_LINK || true
  make O=out ARCH=arm64 olddefconfig
  make -j"$(nproc)" O=out ARCH=arm64 CC=clang-12 \
    CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-gnu- \
    CROSS_COMPILE_ARM32=arm-linux-gnueabi- \
    AR=llvm-ar-12 NM=llvm-nm-12 OBJCOPY=llvm-objcopy-12 OBJDUMP=llvm-objdump-12 STRIP=llvm-strip-12 LD=ld.lld-12 \
    KCFLAGS="-Wno-error -Wno-overflow -Wno-array-bounds" > /tmp/build2.log 2>&1 || {
      echo "!! clang 也失败:"; tail -40 /tmp/build2.log; exit 1; }
fi

IMG=out/arch/arm64/boot/Image
if [ ! -f "$IMG" ]; then
  echo "!! 未产出 Image，boot 目录内容:"; ls -lh out/arch/arm64/boot/ 2>/dev/null || true
  exit 1
fi
ls -lh "$IMG"

echo "==> 打包 AnyKernel3"
gzip -9 -c "$IMG" > Image.gz
git clone --depth=1 https://github.com/osm0sis/AnyKernel3.git anykernel
cd anykernel && rm -rf .git
cp ../Image.gz ./kernel
cat > anykernel.sh <<'AK3'
properties() { '
kernel.string=SukiSU-Nova builtin | sirius 4.9.309
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=sirius
device.name2=xmsirius
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
'; }
BLOCK=/dev/block/bootdevice/by-name/boot
[ -e "$BLOCK" ] || BLOCK=/dev/block/by-name/boot
. tools/ak3-core.sh
split_boot
flash_boot
AK3
zip -r9 "../AnyKernel3-sirius-sukisu.zip" . -x '*.git*' >/dev/null
cd ..
ls -lh AnyKernel3-sirius-sukisu.zip
# 同时放到 workspace 根目录，供 upload-artifact / release 使用
if [ -n "${GITHUB_WORKSPACE:-}" ]; then
  cp AnyKernel3-sirius-sukisu.zip "$GITHUB_WORKSPACE/"
  cp Image.gz "$GITHUB_WORKSPACE/" 2>/dev/null || true
  ls -lh "$GITHUB_WORKSPACE/AnyKernel3-sirius-sukisu.zip"
fi
