#!/bin/sh
# Build the KOReader installer package for WeRead 1.9.7 or 1.8.8 entirely from
# this repository and Google's API 24 ARM system image
# (docs/公开版设计.md). No Kobo is needed to build.
#
#   sh src/package/build-package.sh 1.9.7
#
# Inputs (bootstrap.sh prepares them):
#   KOBO_TOOLS   toolchain directory (default ./tools): ziglang/, jdk17/,
#                android/{android.jar,d8.jar,aapt2}, fbink/, aosp/, sysroot/,
#                dl/e2fsprogs-1.47.1.tar.xz
#   KOBO_GOOGLE  extracted Google image (default ./build/google): system/
#                (system.img contents) and ramdisk/ (ramdisk.img contents)
#   KOBO_KEYSTORE  your signing key for the launcher and Codex's probe apps
#                (alias "lab", store/key password in KOBO_KEY_PASSWORD,
#                default "kobolabtest"); created on first use in
#                build/keys/lab.jks. Never share it; it is not needed by
#                anyone else.
# Output: releases/wereadkobo-VERSION-DATE-local.zip. The user supplies the WeRead APK at installation.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
top=$(CDPATH= cd -- "$here/../.." && pwd)
ver=${1:?version 1.9.7 or 1.8.8}
case "$ver" in
 1.9.7) tag=v197
        switches="anim-disabled appimage-disabled fontmap-disabled gcms-disabled heapmax8-disabled logsync-disabled memclass-disabled memtrim-disabled pagefix-disabled svcoff-disabled";;
 1.8.8) tag=v188
        switches="anim-disabled appimage-disabled gcms-disabled heapmax8-disabled logsync-disabled memclass-disabled memtrim-disabled svcoff-disabled";;
 *) echo "PACKAGE_UNKNOWN_VERSION $ver (1.9.7 or 1.8.8)" >&2;exit 2;;
esac
sha256(){ if command -v sha256sum >/dev/null 2>&1;then sha256sum "$1" | cut -c1-64;else shasum -a 256 "$1" | cut -c1-64;fi; }
export KOBO_TOOLS=${KOBO_TOOLS:-$top/tools}
G=${KOBO_GOOGLE:-$top/build/google}
for p in "$G/system/lib/libc.so" "$G/system/app/webview/webview.apk" "$G/ramdisk/file_contexts.bin" "$KOBO_TOOLS/ziglang/zig";do
 [ -e "$p" ] || { echo "PACKAGE_INPUT_MISSING $p (run bootstrap.sh)" >&2;exit 4; };done
jdk=$KOBO_TOOLS/jdk17;[ -d "$jdk/Contents/Home" ] && jdk=$jdk/Contents/Home
w=$top/build/package-$tag;rm -rf "$w";mkdir -p "$w"
log(){ echo "PACKAGE_STEP $*"; }

# 1. Signing key (yours) and its certificate for packages.xml.
pass=${KOBO_KEY_PASSWORD:-kobolabtest}
key=${KOBO_KEYSTORE:-$top/build/keys/lab.jks}
if [ ! -f "$key" ];then
 mkdir -p "$(dirname "$key")"
 "$jdk/bin/keytool" -genkeypair -keystore "$key" -storepass "$pass" -keypass "$pass" -alias lab -keyalg RSA -keysize 2048 \
  -validity 10000 -dname 'CN=Kobo Lab Test, O=Local Experiment' >/dev/null 2>&1
 log "created signing key $key"
fi
"$jdk/bin/keytool" -exportcert -keystore "$key" -storepass "$pass" -alias lab -file "$w/lab-cert.der" >/dev/null 2>&1
cert=$(od -An -v -tx1 "$w/lab-cert.der" | tr -d ' \n')

# 2. Builds.
log "runtime layer";KOBO_BUILD_OUT=$w/runtime KOBO_GOOGLE_SYSTEM=$G/system sh "$top/src/runtime/build.sh" > "$w/runtime.log" 2>&1
log "launcher $ver";KOBO_BUILD_OUT=$w/resident KOBO_KEYSTORE=$key KOBO_PROBE_STORE_PASSWORD=$pass sh "$top/src/resident-$tag/build.sh" > "$w/resident.log" 2>&1
log "display and system libraries";KOBO_SKIP_KMOD=1 sh "$top/src/BUILD.sh" "$w/fast" > "$w/fast.log" 2>&1
log "JIT shim";mkdir -p "$w/shim";sh "$top/src/resident-$tag/shim/build-shim.sh" "$w/shim/libkobo_jit_config.so" > "$w/shim.log" 2>&1
log "host tools";KOBO_BUILD_OUT=$w/tools sh "$top/src/tools/build-host-tools.sh" > "$w/tools.log" 2>&1
"$KOBO_TOOLS/ziglang/zig" cc -target arm-linux-musleabi -mcpu=cortex_a9 -static -O2 -Wall -Wextra "$top/src/diag/kobo-pageprefetch.c" -o "$w/tools/kobo-pageprefetch"
log "probe app";mkdir -p "$w/probe"
KOBO_JAVA_HOME=$jdk KOBO_ANDROID_JAR=$KOBO_TOOLS/android/android.jar KOBO_D8_JAR=$KOBO_TOOLS/android/d8.jar KOBO_AAPT2=$KOBO_TOOLS/android/aapt2 \
 KOBO_LAB_KEYSTORE=$key KOBO_BUILD_OUT=$w/probe sh "$top/upstream/codex-kobo-android/installation-prototype/build.sh" > "$w/probe.log" 2>&1
r=$w/resident/artifacts
if [ -n "${KOBO_PINYIN_SOURCE:-}" ];then
 log "optional AOSP PinyinIME"
 KOBO_BUILD_OUT=$w/pinyin KOBO_KEYSTORE=$key KOBO_PROBE_STORE_PASSWORD=$pass \
  sh "$top/src/resident-v197/pinyin/build.sh" > "$w/pinyin.log" 2>&1
fi

# 3. Launcher files (BASE/...).
h=$w/host;mkdir -p "$h/resident-$tag" "$h/fast-$tag/hwc-lib"
cp "$w/runtime/lab/fd-clean-exec" "$h/fd-clean-exec"
printf 'libra2-4.1.15-00838-g349fbf5767c-632x840\n' > "$h/device-profile"
printf '30\n' > "$h/display-cadence";printf 'reagl-text\n' > "$h/display-profile"
R=$h/resident-$tag
for f in KoboProbe-resident.apk dns-proxy-resident host-default-network-resident install-framework-probe-resident-$tag.dex live-display-resident \
 resident-dns-check resident-sched touch-forward-resident weread-app-entry-resident.dex weread-process-entry-resident.dex;do cp "$r/$f" "$R/$f";done
if [ -n "${KOBO_PINYIN_SOURCE:-}" ];then
 cp "$r/pinyin-process-broker" "$w/pinyin/PinyinIME.apk" "$w/pinyin/libjni_pinyinime.so" "$w/pinyin/PinyinIME.NOTICE" "$R/"
fi
cp "$w/tools/e2fsck" "$w/tools/tune2fs" "$w/tools/kobo-pageprefetch" "$R/"
d=$top/src/resident-$tag/device
for f in launch-resident.sh resident-ctl.sh run-resident-session.sh run-native-weread-resident.sh resident-loop.sh plugin-main-resident.lua \
 plugin-meta.lua check-shutdown.sh compile-menu.sh relaunch.sh io-tune $tag-wal.sh $tag-wal.lua boot-prefetch.list;do cp "$d/$f" "$R/$f";done
# Kobo Sage (KOBO_PROFILE=sage): 720x960 virtual framebuffer, two halves of
# 960 rows at 720*4 bytes, instead of the Libra 2's 1264x1680 (5056 x 3360).
if [ "${KOBO_PROFILE:-libra2}" = sage ];then
 printf 'sage-4.9.56-720x960\n' > "$h/device-profile"
 # Sized at session start: 720x960, or 1440x1920 with the native set (M5 3).
 perl -0 "$top/src/sage-tools/run-native-fb-size.pl" < "$R/run-native-weread-resident.sh" > "$w/run-native-sage.sh" || { echo PACKAGE_SAGE_FB_SIZE_FAILED >&2;exit 5; }
 cp "$w/run-native-sage.sh" "$R/run-native-weread-resident.sh"
fi
F=$h/fast-$tag
cp "$w/fast/animation-scales.dex" "$w/fast/audit-runtime-fds" "$w/fast/libkobo_fb-hwc.so" "$w/fast/loop-cache" "$F/"
cp "$w/tools/kobo-mkswap" "$w/tools/kobo-squeeze" "$w/shim/libkobo_jit_config.so" "$F/"
cp "$d/native-memory-watchdog-fast.sh" "$d/compile-speed-profile.sh" "$F/"
cp "$w/fast/hwcomposer.default.so" "$F/hwc-lib/"
for f in audio.primary.goldfish.so audio_policy.default.so gralloc.default.so;do cp "$G/system/lib/hw/$f" "$F/hwc-lib/";done
for s in $switches;do : > "$F/$s";done
mkdir -p "$h/kernels";cp -R "$top/kernels/"* "$h/kernels/"
# The installed copy lives in kobo-weread-home (same length as kobo-android-lab:
# paths compiled into the programs are replaced byte for byte).
lab=/mnt/onboard/.adds/kobo-android-lab;new=/mnt/onboard/.adds/kobo-weread-home
find "$h" -type f | while read -r f;do perl -0777 -pi -e "s#\Q$lab\E#$new#g" "$f";done
! grep -rl 'kobo-android-lab' "$h" || { echo PACKAGE_PATH_LEFT >&2;exit 5; }
p=$R/plugin-main-resident.lua
V=$ver perl -pi -e 's/name = "wereadv\d+"/name = "wereadkobo"/; s/kobo_resident_v\d+_quit_wrapped/kobo_wereadkobo_quit_wrapped/g; s/items\.weread_v\d+ /items.weread_kobo /; s/"微信读书 \Q$ENV{V}\E（启动器）"/"微信读书 $ENV{V}（安装版）"/' "$p"
grep -q 'name = "wereadkobo"' "$p" && grep -q 'items.weread_kobo' "$p" || { echo PACKAGE_PLUGIN_RENAME_FAILED >&2;exit 5; }
# .sha256 for the same files as the lab installation (sessions verify them).
for f in KoboProbe-resident.apk boot-prefetch.list dns-proxy-resident host-default-network-resident install-framework-probe-resident-$tag.dex \
 kobo-pageprefetch live-display-resident resident-dns-check resident-loop.sh resident-sched run-native-weread-resident.sh touch-forward-resident \
 weread-process-entry-resident.dex weread-app-entry-resident.dex plugin-main-resident.lua e2fsck tune2fs;do sha256 "$R/$f" > "$R/$f.sha256";done
if [ -n "${KOBO_PINYIN_SOURCE:-}" ];then
 for f in pinyin-process-broker PinyinIME.apk libjni_pinyinime.so;do sha256 "$R/$f" > "$R/$f.sha256";done
fi
for f in animation-scales.dex audit-runtime-fds kobo-mkswap kobo-squeeze libkobo_fb-hwc.so libkobo_jit_config.so native-memory-watchdog-fast.sh \
 hwc-lib/hwcomposer.default.so;do sha256 "$F/$f" > "$F/$f.sha256";done
# Kobo Sage: loop direct I/O helper for the session (fast-v197/loop-dio-enabled).
if [ "${KOBO_PROFILE:-libra2}" = sage ];then
 "$top/tools/ziglang/zig" cc -target arm-linux-musleabi -mcpu=cortex_a9 -static -O2 -Wall -Wextra "$top/src/sage-tools/loop-dio.c" -o "$F/loop-dio"
 sha256 "$F/loop-dio" > "$F/loop-dio.sha256"
 # Display density chosen on the host (fast-v197/lcd-density): the image's property server
 # with the fixed 320 replaced by data/local/tmp/kobo-lcd-density (run-resident-session.sh binds it).
 perl -0 "$top/src/sage-tools/property-server-density.pl" < "$top/upstream/codex-kobo-android/installation-prototype/property-server.c" > "$w/property-server-density.c"
 "$top/tools/ziglang/zig" cc -target arm-linux-gnueabi -mcpu=cortex_a9 -O2 -shared -fPIC -nostdlib -fno-stack-protector -DKOBO_LIBRA2_NATIVE \
  "$w/property-server-density.c" "$G/system/lib/libc.so" -o "$F/property-server-density.so"
 sha256 "$F/property-server-density.so" > "$F/property-server-density.so.sha256"
 # Its display check, accepting the configured density instead of 320 (bound together).
 mkdir -p "$w/natcheck/src" "$w/natcheck/c" "$w/natcheck/d"
 perl -0 "$top/src/sage-tools/native-check-density.pl" < "$top/upstream/codex-kobo-android/libra2-prototype/NativeResolutionCheck.java" > "$w/natcheck/src/NativeResolutionCheck.java"
 "$jdk/bin/javac" -nowarn -encoding UTF-8 -source 8 -target 8 -bootclasspath "$KOBO_TOOLS/android/android.jar" -d "$w/natcheck/c" "$w/natcheck/src/NativeResolutionCheck.java"
 "$jdk/bin/java" -cp "$KOBO_TOOLS/android/d8.jar" com.android.tools.r8.D8 --min-api 24 --lib "$KOBO_TOOLS/android/android.jar" --output "$w/natcheck/d" "$w/natcheck/c/"*.class
 cp "$w/natcheck/d/classes.dex" "$F/native-check-density.dex"
 sha256 "$F/native-check-density.dex" > "$F/native-check-density.dex.sha256"
 # Default density on the Sage: 224 (514x685 dp; WeRead size 18 reads like a Kindle Oasis 3,
 # user's choice 2026-12-05). Delete fast-v197/lcd-density for the image's fixed 320.
 echo 224 > "$F/lcd-density"
 # Sage defaults: the set used daily on a Sage (December 2026). Native 1440x1920 with
 # 128 MB zram, eco mode keeping all four cores online, 3 minutes idle before sleep,
 # standby between page turns once 6 s quiet, the Wi-Fi off after 60 s without traffic
 # on a reading page and back on elsewhere, no display reopen after standby. Upgrades
 # keep what is installed (src/installer/install.sh).
 : > "$F/sage-native-enabled";echo 128 > "$F/zram-builtin-mb";: > "$F/eco-enabled";echo 4 > "$F/eco-cpus"
 echo 180 > "$F/idle-suspend-seconds";echo 6 > "$F/standby-seconds";echo 60 > "$F/wifi-auto-off";: > "$F/wifi-by-screen"
 : > "$R/standby-reopen-disabled"
 # M5 3: the native 1440x1920 set (fast-v197/sage-native, used when fast-v197/sage-native-enabled
 # exists; density = lcd-density x 2). Same sources and flags as src/BUILD.sh,
 # src/resident-v197/build.sh and libra2-prototype/build-native.sh, plus -DKOBO_SAGE_NATIVE.
 zig=$top/tools/ziglang/zig;inc=$KOBO_TOOLS/ziglang/lib/libc/include;sysroot=$KOBO_TOOLS/sysroot;fbink=$KOBO_TOOLS/fbink
 o=$top/upstream/codex-kobo-android;N=$F/sage-native;nf="-DKOBO_TARGET_LIBRA2 -DKOBO_TARGET_SAGE -DKOBO_SAGE_NATIVE"
 bionic_inc="-isystem $inc/arm-linux-musl -isystem $inc/generic-musl -isystem $inc/arm-linux-any -isystem $inc/any-linux-any"
 mkdir -p "$N/hwc-lib"
 (cd "$top/src/fbshim" && "$zig" cc $nf -target arm-linux-gnueabi -mcpu=cortex_a9 -O2 -shared -fPIC -nostdlib -fno-stack-protector \
  -isystem "$inc/arm-linux-any" -isystem "$inc/any-linux-any" kobo-virtual-fb.c "$sysroot/system/lib/libc.so" \
  -Wl,--version-script=fb.exports -o "$N/libkobo_fb-hwc.so")
 (cd "$top/src/hwc" && "$zig" cc $nf -target arm-linux-gnueabi -mcpu=cortex_a9 -mfloat-abi=softfp -O2 -Wall -Wextra \
  -shared -fPIC -nostdlib -fno-stack-protector -fno-unwind-tables -fno-asynchronous-unwind-tables -fvisibility=hidden \
  -I"$KOBO_TOOLS/aosp/include" -Iinclude-shim $bionic_inc hwcomposer.c "$sysroot/system/lib/libc.so" "$sysroot/system/lib/libhardware.so" \
  -Wl,-soname,hwcomposer.default.so -o "$N/hwc-lib/hwcomposer.default.so")
 for f in audio.primary.goldfish.so audio_policy.default.so gralloc.default.so;do cp "$F/hwc-lib/$f" "$N/hwc-lib/";done
 "$zig" cc $nf -target arm-linux-gnueabi -mcpu=cortex_a9 -O2 -shared -fPIC -nostdlib -fno-stack-protector \
  -isystem "$inc/arm-linux-any" -isystem "$inc/any-linux-any" "$o/framework-prototype/virtual-fb-probe.c" "$G/system/lib/libc.so" -o "$N/virtual-fb-probe.so"
 "$zig" cc -target arm-linux-musleabi -mcpu=cortex_a9 -static -O2 -Wall -Wextra $nf \
  -I"$o/display-bridge-prototype" "$top/src/resident-$tag/native/touch-forward.c" -o "$N/touch-forward-resident"
 "$zig" cc -target arm-linux-musleabi -mcpu=cortex_a9 -static -O2 $nf -DFBINK_FOR_KOBO -DFBINK_MINIMAL -DFBINK_WITH_IMAGE -DFBINK_WITH_DRAW -DFBINK_WITH_BITMAP \
  -I"$o/display-bridge-prototype" -I"$fbink" -I"$fbink/i2c-tools/include" "$top/src/resident-$tag/native/live-display-fast.c" "$fbink/fbink.c" "$fbink/cutef8/dfa.c" \
  "$fbink/cutef8/utf8.c" "$fbink/qimagescale/qimagescale.c" "$fbink/i2c-tools/lib/smbus.c" -lm -o "$N/live-display-resident"
 # Built after the path rewrite above: rewrite these too (same length, byte for byte).
 find "$N" -type f | while read -r f;do perl -0777 -pi -e "s#\Q$lab\E#$new#g" "$f";done
 ! grep -rl 'kobo-android-lab' "$N" || { echo PACKAGE_PATH_LEFT >&2;exit 5; }
 # The process broker that also gives the launcher the jit-config shim (smaller ART heap).
 perl -0 "$top/src/sage-tools/process-broker-small-heap.pl" < "$o/installation-prototype/process-broker.c" > "$w/process-broker-small-heap.c" || { echo PACKAGE_SAGE_NATIVE_FAILED >&2;exit 5; }
 "$zig" cc -target arm-linux-musleabi -mcpu=cortex_a9 -static -O2 -Wall -Wextra -I"$o/installation-prototype" "$w/process-broker-small-heap.c" -o "$N/install-process-broker"
 for f in libkobo_fb-hwc.so hwc-lib/hwcomposer.default.so virtual-fb-probe.so touch-forward-resident live-display-resident install-process-broker;do sha256 "$N/$f" > "$N/$f.sha256";done
 strings "$N/live-display-resident" | grep -q 'source=%dx%d' && ! cmp -s "$N/live-display-resident" "$R/live-display-resident" || { echo PACKAGE_SAGE_NATIVE_FAILED >&2;exit 5; }
fi

# 4. Android image tree from the recipe.
log "image";mkdir -p "$w/payload"
python3 -I "$top/src/recipe/assemble-rootfs.py" --recipe "$top/recipe/$tag" --google-system "$G/system" --ramdisk "$G/ramdisk" \
 --webview-apk "$G/system/app/webview/webview.apk" --lab "$w/runtime/lab" --lab-cert "$cert" --payload \
 --build "launcher=$R/KoboProbe-resident.apk" --build "installed-probe=$w/probe/kobo-installed-probe.apk" \
 --build "jit-config=$w/shim/libkobo_jit_config.so" --out "$w/payload/rootfs.tar" > "$w/image.log"
python3 -I -c '
import lzma,shutil,sys
with open(sys.argv[1],"rb") as i, lzma.open(sys.argv[2],"wb",preset=6,check=lzma.CHECK_CRC32) as o: shutil.copyfileobj(i,o,1<<20)
' "$w/payload/rootfs.tar" "$w/payload/rootfs.tar.xz"
rm "$w/payload/rootfs.tar"

# 5. Installer payload and plugin (written for 1.8.8; 1.9.7 changes version and tag).
k=$w/wereadkobo.koplugin;pl=$k/payload;mkdir -p "$pl"
(cd "$h" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --numeric-owner -czf "$pl/host.tar.gz" .) 2>/dev/null || (cd "$h" && tar --owner=0 --group=0 --numeric-owner -czf "$pl/host.tar.gz" .)
mv "$w/payload/rootfs.tar.xz" "$w/payload/apk-meta" "$w/payload/dirtimes" "$pl/"
for kd in "$top/kernels/"*/;do echo "$(basename "$kd") $(cat "$kd/firmware")";done > "$pl/kernels.list"
cp "$top/src/installer/install.sh" "$pl/";cp "$h/fd-clean-exec" "$pl/"
printf '%s\n' "$cert" > "$pl/launcher-cert"
echo "$ver-$(date +%Y%m%d)-local" > "$pl/package-version"
cp "$top/src/installer/plugin/main.lua" "$top/src/installer/plugin/_meta.lua" "$k/";cp "$top/src/installer/README.txt" "$k/README.txt"
# The Kobo home-screen entry (NickelMenu), to copy to .adds/nm/weread (README).
[ ! -f "$top/src/resident-$tag/device/nickelmenu-weread" ] || cp "$top/src/resident-$tag/device/nickelmenu-weread" "$k/nickelmenu-weread"
sed '/^安装$/a\
请自行下载 weread-1.8.8.apk，放进 wereadkobo.koplugin 目录，与 main.lua 同级。
' "$k/README.txt" > "$k/README.txt.new"
mv "$k/README.txt.new" "$k/README.txt"
if [ $tag != v188 ];then
 for f in "$pl/install.sh" "$k/main.lua" "$k/_meta.lua" "$k/README.txt";do V=$ver T=$tag perl -pi -e 's/1\.8\.8/$ENV{V}/g; s/v188/$ENV{T}/g' "$f";done
fi
(cd "$pl" && for f in host.tar.gz rootfs.tar.xz apk-meta dirtimes kernels.list install.sh fd-clean-exec launcher-cert package-version;do echo "$(sha256 "$f")  $f";done > SHA256SUMS)
chmod 0755 "$pl/install.sh" "$pl/fd-clean-exec"
mkdir -p "$top/releases";zip=$top/releases/wereadkobo-$ver-$(date +%Y%m%d)-local.zip;n=2
while [ -e "$zip" ];do zip=$top/releases/wereadkobo-$ver-$(date +%Y%m%d)-local-$n.zip;n=$((n+1));done
(cd "$w" && zip -q -r -X "$zip" wereadkobo.koplugin)
echo "PACKAGE_DONE $zip"
