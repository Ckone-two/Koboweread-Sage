#!/bin/sh
# Build the Android kernel modules for the Kobo Sage (Allwinner B300 /
# sun8iw15p1, kernel 4.9.56, firmware 4.38.23852) into kernels/4.9.56/:
#   sh src/kmod-sage/build.sh
# Prebuilt, device-tested copies are already in kernels/4.9.56/; this script
# is how they were made (and the GPL source for them). Linux x86_64 host with
# make, gcc, bc, git, bzip2 (or python3), curl. Steps:
#   1. Kobo's published GPL source for the Sage (github.com/kobolabs/b300-sage,
#      pinned commit, split sage.tar.bz2): only linux-4.9/ is unpacked.
#   2. Linaro GCC 5.3.1 (2016.05), the compiler of Kobo's kernel. Linaro's own
#      download site is gone; the Internet Archive keeps the file (fixed SHA-256).
#   3. The device's own /proc/config.gz (kernel.config). The kernel objects are
#      compiled (vmlinux need not link) and the symbol CRCs are read from them;
#      module_layout must equal the CRC in Kobo's own 8821cs.ko (0xa085e153),
#      otherwise nothing is written.
#   4. binder_linux.ko (protocol 7, from src/kmod-mtk/binder32), kobo_madvise.ko
#      and kobo_pagecache.ko, each checked: vermagic, every imported symbol
#      exported by the kernel, every CRC equal.
# ashmem and zram are built into this kernel and are used as they are.
# A rebuild gives the same code (objdump -d) as the copies in kernels/4.9.56/;
# the files differ only in embedded build paths and srcversion.
# Work files go to KOBO_SAGE_WORK (default build/kmod-sage, about 5 GB).
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
top=$(CDPATH= cd -- "$here/../.." && pwd)
W=${KOBO_SAGE_WORK:-$top/build/kmod-sage}
mkdir -p "$W"
for c in make gcc bc git curl;do command -v $c >/dev/null || { echo "KMOD_SAGE_NEEDS $c" >&2;exit 2;};done
src_repo=https://github.com/kobolabs/b300-sage.git
src_commit=892d4a319b2424fbd7db41f479e5373232030e7e
tc_name=gcc-linaro-5.3.1-2016.05-x86_64_arm-linux-gnueabihf
tc_url=https://web.archive.org/web/2020/https://releases.linaro.org/components/toolchain/binaries/5.3-2016.05/arm-linux-gnueabihf/$tc_name.tar.xz
tc_sha=987941c9fffdf56ffcbe90e8984673c16648c477b537fcf43add22fa62f161cd
layout=a085e153
vermagic="4.9.56 SMP preempt mod_unload modversions ARMv7 p2v8 "
sha(){ if command -v sha256sum >/dev/null;then sha256sum "$1";else shasum -a 256 "$1";fi | cut -d' ' -f1; }
# 1. Kernel source.
SRC=$W/linux-4.9
if [ ! -f "$SRC/Makefile" ];then
 [ -d "$W/b300-sage/.git" ] || git clone -q "$src_repo" "$W/b300-sage"
 git -C "$W/b300-sage" checkout -q "$src_commit"
 if command -v bzip2 >/dev/null;then unbz="bzip2 -dc";else unbz="python3 -I -c 'import bz2,shutil,sys;shutil.copyfileobj(bz2.BZ2File(sys.stdin.buffer),sys.stdout.buffer)'";fi
 cat "$W"/b300-sage/sage.tar.bz2.part* | eval "$unbz" | tar -x -C "$W" --wildcards '*linux-4.9/*'
 found=$(find "$W" -maxdepth 4 -type f -path '*linux-4.9/Makefile' ! -path "$SRC/*" | head -1)
 [ -n "$found" ] && mv "$(dirname "$found")" "$SRC"
 [ -f "$SRC/Makefile" ] || { echo KMOD_SAGE_NO_KERNEL_SOURCE >&2;exit 3; }
fi
# 2. Toolchain.
TC=$W/$tc_name
if [ ! -x "$TC/bin/arm-linux-gnueabihf-gcc" ];then
 curl -fsSL --retry 3 -o "$W/$tc_name.tar.xz" "$tc_url"
 [ "$(sha "$W/$tc_name.tar.xz")" = $tc_sha ] || { echo KMOD_SAGE_TOOLCHAIN_HASH >&2;exit 3; }
 tar -xJf "$W/$tc_name.tar.xz" -C "$W"
fi
export PATH=$TC/bin:$PATH ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
# Host gcc 10+ defaults to -fno-common: the 4.9 dtc then has yylloc twice.
HC="HOSTCFLAGS=-Wall -O2 -fomit-frame-pointer -std=gnu89 -fcommon"
# 3. Kernel objects and their CRCs.
O=$W/kobj;mkdir -p "$O"
cp "$here/kernel.config" "$O/.config"
make -s -C "$SRC" O="$O" "$HC" olddefconfig
[ "$(make -s -C "$SRC" O="$O" kernelrelease)" = 4.9.56 ] || { echo KMOD_SAGE_NOT_4.9.56 >&2;exit 4; }
make -C "$SRC" O="$O" "$HC" -k -j"$(nproc 2>/dev/null || echo 4)" vmlinux > "$W/objects.log" 2>&1 || echo "vmlinux did not build completely (fine while the CRCs check out), see $W/objects.log"
find "$O" -name '*.o' ! -name built-in.o ! -name '*.mod.o' -print0 | xargs -0 arm-linux-gnueabihf-nm 2>/dev/null |
 awk '$3 ~ /^__crc_/ {sub(/^__crc_/, "", $3); print $1, $3}' | sort -u -k2,2 > "$W/crcs.txt"
awk '{printf "0x%s\t%s\tvmlinux\tEXPORT_SYMBOL\n", $1, $2}' "$W/crcs.txt" > "$W/vmlinux.symvers"
got=$(awk '$2=="module_layout"{print $1}' "$W/crcs.txt")
[ "$got" = $layout ] || { echo "KMOD_SAGE_LAYOUT_MISMATCH got=${got:-none} want=$layout" >&2;exit 5; }
# 4. Modules.
OUT=$top/kernels/4.9.56;mkdir -p "$OUT"
build(){ # name source-dir
 M=$W/m/$1;rm -rf "$M";mkdir -p "$M";cp -R "$2/." "$M/"
 make -C "$SRC" O="$O" M="$M" KBUILD_EXTRA_SYMBOLS="$W/vmlinux.symvers" modules > "$M.log" 2>&1 || { cat "$M.log";exit 6; }
 ko=$M/$1.ko
 vm=$(python3 -I "$here/ko-versions.py" "$ko" module_layout | sed -n 's/^# vermagic=//p')
 [ "$vm" = "$vermagic" ] || { echo "KMOD_SAGE_VERMAGIC $1 [$vm]" >&2;exit 7; }
 arm-linux-gnueabihf-nm -u "$ko" | awk '{print $2}' | sort > "$M/undef.txt"
 missing=$(awk '{print $2}' "$W/crcs.txt" | sort | comm -13 - "$M/undef.txt")
 [ -z "$missing" ] || { echo "KMOD_SAGE_UNEXPORTED $1: $missing" >&2;exit 7; }
 bad=$(python3 -I "$here/ko-versions.py" "$ko" | grep -v '^#' | while read -r crc sym;do
  c=$(awk -v s="$sym" '$2==s{print $1}' "$W/crcs.txt");[ "0x$c" = "$crc" ] || echo "$sym";done)
 [ -z "$bad" ] || { echo "KMOD_SAGE_CRC $1: $bad" >&2;exit 7; }
 arm-linux-gnueabihf-strip --strip-debug -o "$OUT/$1.ko" "$ko"
 echo "KMOD_SAGE_OK $1"
}
# binder32 builds binder_linux.ko (its Makefile: deps.o + binder.o).
build binder_linux "$top/src/kmod-mtk/binder32"
T=$W/m/src;rm -rf "$T";mkdir -p "$T/madvise" "$T/pagecache"
printf 'obj-m := kobo_madvise.o\n' > "$T/madvise/Makefile";cp "$top/upstream/codex-kobo-android/module-prototype/vm-helper/kobo_madvise.c" "$T/madvise/"
printf 'obj-m := kobo_pagecache.o\n' > "$T/pagecache/Makefile";cp "$top/src/kmod/pagecache/kobo_pagecache.c" "$T/pagecache/"
build kobo_madvise "$T/madvise"
build kobo_pagecache "$T/pagecache"
(cd "$OUT" && for f in binder_linux.ko kobo_madvise.ko kobo_pagecache.ko;do printf '%s  %s\n' "$(sha "$f")" "$f";done > SHA256SUMS)
printf '4.38.23852\n' > "$OUT/firmware"
cat "$OUT/SHA256SUMS"
echo "KMOD_SAGE_DONE $OUT"
