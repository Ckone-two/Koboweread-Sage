#!/bin/sh
# Fast-entry copy of Codex's native-memory-watchdog.sh: same thresholds, actions
# and log lines, but /proc is read with the shell's builtin read instead of awk,
# so the 0.5 s loop forks only its sleep (it runs for the whole session, and in
# the resident launcher also while Android waits in the background).
set -eu
r=/tmp/kobo-android-runtime
owner=$1
case "$owner" in ''|*[!0-9]*) exit 2;;esac
start_of(){ read -r st 2>/dev/null < "/proc/$1/stat" || return 1;set -- ${st##*) };echo "${20}"; }
# Not via $(…): a command substitution would fork again.
owner_start(){ owner_now=;read -r st 2>/dev/null < "/proc/$owner/stat" || return 0;set -- ${st##*) };owner_now=${20}; }
mem_available(){ available=;while read -r key value unit;do [ "$key" = MemAvailable: ] && { available=$value;return 0; };done < /proc/meminfo; }
# Every 0.5 s in front; every 5 s while the resident session waits in the
# background (memory hardly moves then), unless resident-v197/bgquiet-disabled.
public=/mnt/onboard/.adds/kobo-android-lab/resident-v197-state
quiet_flag=/mnt/onboard/.adds/kobo-android-lab/resident-v197/bgquiet-disabled
in_background(){ [ ! -e "$quiet_flag" ] && [ -f "$public" ] || return 1;while IFS= read -r line;do [ "$line" = state=background ] && return 0;done < "$public";return 1; }
# The 0.5 s sleep was a fork twice a second for the whole session (2026-12-10):
# read -t on a private FIFO waits without one (busybox 1.31 takes fractions).
nap_ok=0
if [ ! -e /mnt/onboard/.adds/kobo-android-lab/resident-v197/nap-disabled ];then
 nf=$r/lab/watchdog-nap.$$;rm -f "$nf"
 if mkfifo "$nf" 2>/dev/null;then
  exec 9<>"$nf";rm -f "$nf"
  read -r nt0 nrest < /proc/uptime;read -t 0.1 nrest <&9 2>/dev/null || :;read -r nt1 nrest < /proc/uptime
  nt0=${nt0%.*}${nt0#*.};nt1=${nt1%.*}${nt1#*.}
  if [ $((nt1-nt0)) -ge 8 ];then nap_ok=1;fi
 fi
fi
nap(){ if [ "$nap_ok" = 1 ];then read -t "$1" nrest <&9 2>/dev/null || :;else sleep "$1";fi; }
started=$(start_of "$owner")
minimum=999999999;low=0;samples=0
trap 'echo "NATIVE_MEMORY_MONITOR_STOP minimum_available_kib=$minimum samples=$samples";exit 0' TERM INT
owner_start
while [ "$owner_now" = "$started" ];do
 mem_available
 case "$available" in ''|*[!0-9]*) exit 3;;esac
 [ "$available" -ge "$minimum" ] || minimum=$available
 samples=$((samples+1))
 if [ $((samples%10)) = 1 ];then echo "NATIVE_MEMORY_SAMPLE available_kib=$available minimum_kib=$minimum";fi
 if [ "$available" -lt 49152 ];then low=$((low+1));else low=0;fi
 if [ "$low" -ge 2 ];then
  echo "NATIVE_MEMORY_ABORT available_kib=$available threshold_kib=49152"
  # No stock process, OOM policy, kernel setting or unrelated application is changed.
  for p in /proc/[0-9]*;do
   [ "$(readlink "$p/root" 2>/dev/null || true)" = "$r" ] || continue
   [ "$(readlink "$p/exe" 2>/dev/null || true)" = "$r/system/bin/app_process32" ] || continue
   kill -TERM "${p##*/}" 2>/dev/null || true
  done
  exit 4
 fi
 # 2 s in front (2026-12-10): busybox's read takes one byte per read(2), and
 # /proc/meminfo is generated again for each, so a 0.5 s pass cost ~1.5 % CPU.
 # Two low samples in a row still stop Android within 4 s.
 if in_background;then nap 5;else nap 2;fi
 owner_start
done
echo "NATIVE_MEMORY_MONITOR_STOP minimum_available_kib=$minimum samples=$samples"
