#!/bin/sh
set -eu
: "${KOBO_ZIG_ROOT:?}" "${KOBO_FBINK_ROOT:?}" "${KOBO_ANDROID_ROOT:?}" "${KOBO_BUILD_OUT:?}" "${KOBO_JAVA_HOME:?}" "${KOBO_ANDROID_JAR:?}" "${KOBO_D8_JAR:?}"
src=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
out=$KOBO_BUILD_OUT
KOBO_LIBRA2_RESOLUTION=native sh "$src/libra2-prototype/build-native.sh"
"$KOBO_ZIG_ROOT/zig" cc -target arm-linux-gnueabi -mcpu=cortex_a9 -O2 -shared -fPIC -nostdlib -fno-stack-protector -DKOBO_LIBRA2_NATIVE "$src/installation-prototype/property-server.c" "$KOBO_ANDROID_ROOT/system/lib/libc.so" -o "$out/property-server.so"
KOBO_BUILD_OUT="$out/entry" sh "$src/weread-prototype/build-entry.sh"
mkdir -p "$out/check-classes" "$out/check-dex"
# Kobo Sage (KOBO_PROFILE=sage): the session's display check expects the Sage virtual
# framebuffer, 720x960 at the same 320 dpi (360x480 dp), instead of Libra's 1264x1680.
check_src=$src/libra2-prototype/NativeResolutionCheck.java
case "${KOBO_PROFILE:-libra2}" in
 libra2) :;;
 sage) mkdir -p "$out/check-src"
  sed -e 's/size.x!=1264 || size.y!=1680/size.x!=720 || size.y!=960/' -e 's/LIBRA2_NATIVE_DISPLAY_CHECK_PASSED size=1264x1680 dpi=320 equivalent_dp=632x840/SAGE_NATIVE_DISPLAY_CHECK_PASSED size=720x960 dpi=320 equivalent_dp=360x480/' \
   "$check_src" > "$out/check-src/NativeResolutionCheck.java"
  grep -q 'size.x!=720 || size.y!=960' "$out/check-src/NativeResolutionCheck.java" && ! grep -q 1264 "$out/check-src/NativeResolutionCheck.java" || exit 3
  check_src=$out/check-src/NativeResolutionCheck.java;;
 *) exit 2;;
esac
"$KOBO_JAVA_HOME/bin/javac" -encoding UTF-8 -source 8 -target 8 -bootclasspath "$KOBO_ANDROID_JAR" -d "$out/check-classes" "$check_src"
"$KOBO_JAVA_HOME/bin/java" -cp "$KOBO_D8_JAR" com.android.tools.r8.D8 --min-api 24 --lib "$KOBO_ANDROID_JAR" --output "$out/check-dex" "$out/check-classes/"*.class
cp "$out/check-dex/classes.dex" "$out/native-check.dex"
