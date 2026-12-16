#!/bin/bash
# Builds the Zephyr SDK's AArch64 toolchain again with C++ threads, for a Qt
# with FEATURE_thread=ON (build-qt-zephyr-rpi4.sh, WITH_THREADS=1).
#
# The SDK builds libstdc++ without threads ("Thread model: single"), so it
# has no std::thread, std::mutex or std::condition_variable.  This builds gcc
# 14.3.0 of the SDK (zephyrproject-rtos/gcc, branch zephyr-gcc-14.3.0) with
# --enable-threads=c11 --enable-libstdcxx-time=c11: libstdc++'s threads then
# run on Zephyr's C11 threads (CONFIG_COMMON_LIBC_THRD).  The configure line
# is the SDK's own (aarch64-zephyr-elf-gcc -v) plus those two options.
#
# patches/: zephyrproject-rtos/gcc#27, which added the two options to
# zephyr-gcc-12.2.0 and was reverted (#30), ported to 14.3.0.
# c11-include/: Zephyr's <threads.h> made usable while libstdc++ is built
# (see the header of c11-include/threads.h).
#
# The result is a directory to give as ZEPHYR_SDK_INSTALL_DIR: the SDK with
# gnu/aarch64-zephyr-elf replaced by a copy over which gcc, libgcc and
# libstdc++ are installed; everything else links to the SDK.
#
# Environment:
#   ZEPHYR_SDK_INSTALL_DIR  the Zephyr SDK 1.0.1 to start from
#                           (default ~/org/zephyrproject/zephyr-sdk-1.0.1)
#   OUT                     the new SDK directory
#                           (default ~/zephyr-sdk-1.0.1-c11-threads)
#   GCC_SRC                 a zephyrproject-rtos/gcc checkout to use; by
#                           default it is cloned into $OUT.build/gcc
#
# Needs the host's gcc, g++, make, flex, GMP, MPFR and MPC development files
# (flex: a gcc checkout from git, unlike a release tarball, has no generated
# lexer, gcc/gengtype-lex.cc, and the build stops without it).  About
# 15 minutes on 20 cores.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
SDK="${ZEPHYR_SDK_INSTALL_DIR:-$HOME/org/zephyrproject/zephyr-sdk-1.0.1}"
OUT="${OUT:-$HOME/zephyr-sdk-1.0.1-c11-threads}"
WORK="$OUT.build"
GCC_URL=https://github.com/zephyrproject-rtos/gcc.git
# The tip of zephyr-gcc-14.3.0 on 2026-12-07, which patches/ apply to.
GCC_BASE=35930988cbdc3c8dbf577372e5c567acb749ac4d
TARGET=aarch64-zephyr-elf

die() { echo "toolchain-threads: $*" >&2; exit 1; }

for tool in gcc g++ make flex; do
    command -v "$tool" > /dev/null || die "'$tool' not found on the host"
done

SDK_TC="$SDK/gnu/$TARGET"
[ -x "$SDK_TC/bin/$TARGET-gcc" ] || die "no $TARGET toolchain under $SDK/gnu"
sdk_gcc_version="$("$SDK_TC/bin/$TARGET-gcc" -dumpversion)"
[ "$sdk_gcc_version" = "14.3.0" ] || die "the SDK's gcc is $sdk_gcc_version; patches/ are for 14.3.0"
[ "$(cat "$SDK/sdk_version")" = "1.0.1" ] || die "$SDK is not the Zephyr SDK 1.0.1"

mkdir -p "$WORK"
if [ -z "${GCC_SRC:-}" ]; then
    GCC_SRC="$WORK/gcc"
    if [ ! -d "$GCC_SRC/.git" ]; then
        git init -q "$GCC_SRC"
        git -C "$GCC_SRC" fetch -q --depth 1 "$GCC_URL" "$GCC_BASE"
        git -C "$GCC_SRC" checkout -q --detach FETCH_HEAD
        git -C "$GCC_SRC" -c user.name=toolchain-threads -c user.email=none \
            am -q "$HERE"/patches/*.patch
    fi
fi
grep -q 'c11' "$GCC_SRC/config/gthr.m4" || die "$GCC_SRC has no --enable-threads=c11 (patches/ not applied)"

# A copy of the SDK's toolchain to install over, and links for the rest.
rm -rf "$OUT"
mkdir -p "$OUT/gnu"
cp -a "$SDK_TC" "$OUT/gnu/$TARGET"
for e in "$SDK"/*; do
    [ "$(basename "$e")" = gnu ] || ln -s "$e" "$OUT/$(basename "$e")"
done
for e in "$SDK"/gnu/*; do
    [ "$(basename "$e")" = "$TARGET" ] || ln -s "$e" "$OUT/gnu/$(basename "$e")"
done

P="$OUT/gnu/$TARGET"
export PATH="$P/bin:$PATH"
# gcc 14's sources predate the C23 / C++20 defaults of newer host compilers.
export CC="gcc -std=gnu17" CXX="g++ -std=gnu++17"
TFLAGS="-g -Os -ffunction-sections -fdata-sections -isystem $HERE/c11-include"
rm -rf "$WORK/build" && mkdir -p "$WORK/build" && cd "$WORK/build"
"$GCC_SRC/configure" \
    --target=$TARGET --prefix="$P" --exec_prefix="$P" \
    --with-local-prefix="$P/$TARGET" \
    --with-newlib --enable-threads=c11 --enable-libstdcxx-time=c11 --disable-shared \
    --with-pkgversion='Zephyr SDK 1.0.1 + C11 gthreads' \
    --enable-__cxa_atexit --disable-libgomp --disable-libmudflap --disable-libmpx \
    --disable-libssp --disable-libquadmath --disable-libquadmath-support \
    --disable-libstdcxx-verbose --with-default-libc=picolibc --enable-cstdio=stdio_pure \
    --enable-lto --enable-target-optspace --disable-plugin --disable-nls \
    --enable-multiarch --enable-multilib-space --enable-languages=c,c++ \
    --with-gnu-ld --with-gnu-as --enable-initfini-array \
    CFLAGS_FOR_TARGET="$TFLAGS" CXXFLAGS_FOR_TARGET="$TFLAGS"
make -j"$(nproc)" all-gcc all-target-libgcc all-target-libstdc++-v3
make install-gcc install-target-libgcc install-target-libstdc++-v3

model="$("$P/bin/$TARGET-gcc" -v 2>&1 | sed -n 's/^Thread model: //p')"
[ "$model" = "c11" ] || die "the new gcc says 'Thread model: $model'"
echo "toolchain-threads: done. ZEPHYR_SDK_INSTALL_DIR=$OUT (Thread model: c11)"
