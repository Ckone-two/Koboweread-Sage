# Resident launcher loop, sourced by run-native-weread-resident.sh after the
# framework is ready. Android stays up between foreground periods:
#  foreground: display bridge (pauses KOReader) + touch/key forwarding;
#  background: KOReader runs, Android threads at SCHED_IDLE, CPU governor restored.
# Leaving foreground: exit gesture, power key, or the launcher's button.
# Shutdown: launcher button, KOReader menu/hooks, KOReader gone, or any failure.
# Every return falls through to the inner script's verified cleanup.
base=/mnt/onboard/.adds/kobo-android-lab
rdir=$root/lab/resident
marker_dir=$root/data/local/tmp/kobo-resident
app_request=$root/data/data/com.kobo.lab.smoke/files/resident-request
host_request=$rdir/request
public_state=$base/resident-v197-state
suspend_request=$base/resident-v197-suspend-request
gov=/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor
launch_pid=;dns_check_pid=;readahead_pid=;seg_state=;seg_pid=;anr_times=;log_offset=0;log_tick=0;reader_missing=0;mode=starting;since=0;reader_cache=
# Waiting without a fork (2026-12-10, P2 battery): the reading-time CPU bench
# (60 s on a still page) found 754 forks a minute, mostly these loops' sleeps,
# uptime awks and greps, and 13 % busy. Busybox ash's read -t takes fractions
# of a second (1.31 on the Sage): read on a private FIFO nobody writes to.
# Checked once by timing it; sleep where it does not wait.
nap_ok=0
nap_init(){ # fifo path
 rm -f "$1";mkfifo "$1" 2>/dev/null || return 0
 exec 9<>"$1";rm -f "$1"
 read -r nt0 nrest < /proc/uptime;read -t 0.1 nrest <&9 2>/dev/null || :;read -r nt1 nrest < /proc/uptime
 nt0=${nt0%.*}${nt0#*.};nt1=${nt1%.*}${nt1#*.}
 if [ $((nt1-nt0)) -ge 8 ] 2>/dev/null;then nap_ok=1;fi
 echo "RESIDENT_NAP fork_free=$nap_ok"
}
nap(){ if [ "$nap_ok" = 1 ];then read -t "$1" nrest <&9 2>/dev/null || :;else sleep "$1";fi; }
uptime_s(){ read -r up nrest < /proc/uptime;up=${up%.*}; }
resident_state(){
 mode=$1;since=$(awk '{print $1}' /proc/uptime)
 printf 'state=%s\nsince_uptime=%s\nboot_id=%s\nowner=%s\n' "$mode" "$since" "$(cat /proc/sys/kernel/random/boot_id)" "$$" > "$public_state.new"
 mv "$public_state.new" "$public_state"
 echo "RESIDENT_STATE state=$mode uptime=$since"
 # WeRead syncs when it comes up: no network prompt for its failures.
 net_grace_until=$((${since%.*}+30))
 # Also called after resident_main, where set -e applies (run-native-weread-resident.sh):
 # the event log must never end the session.
 plog_tick force || :
}
# One-word request from a regular, unlinked, fixed-owner file; removed once read.
take_request(){ # path owner_uid
 [ -e "$1" ] || [ -L "$1" ] || return 1
 if [ -L "$1" ] || [ ! -f "$1" ] || [ "$(stat -c %u "$1")" != "$2" ] || [ "$(stat -c %s "$1")" -gt 32 ];then rm -f "$1";echo RESIDENT_REQUEST_REJECTED;return 1;fi
 request_word=$(head -n 1 "$1" | tr -cd 'a-z0-9-');rm -f "$1";return 0
}
# The bridge resumes KOReader itself; this is only for a bridge that died
# without its restore path. It signals KOReader's own processes only.
resume_reader(){
 for p in /proc/[0-9]*;do [ "$(readlink "$p/exe" 2>/dev/null)" = /mnt/onboard/.adds/koreader/luajit ] && kill -CONT "${p##*/}" 2>/dev/null;done;return 0
}
# KOReader's processes as "pid:starttime" entries. One /proc scan (a readlink
# fork per process) fills the cache; later checks read /proc/PID/stat with the
# shell's builtin read, so a background residency does not fork every 2 s.
# A vanished or reused PID (start time differs) triggers a fresh scan.
reader_scan(){
 reader_cache=
 for p in /proc/[0-9]*;do
  [ "$(readlink "$p/exe" 2>/dev/null)" = /mnt/onboard/.adds/koreader/luajit ] || continue
  read -r st 2>/dev/null < "$p/stat" || continue
  set -- ${st##*) };reader_cache="$reader_cache ${p##*/}:${20}"
 done
}
reader_cached_ok(){
 [ -n "$reader_cache" ] || return 1
 for e in $reader_cache;do
  read -r st 2>/dev/null < "/proc/${e%%:*}/stat" || return 1
  set -- ${st##*) };[ "${20}" = "${e#*:}" ] || return 1
 done
}
reader_alive(){ reader_cached_ok && return 0;reader_scan;[ -n "$reader_cache" ]; }
readers_stopped(){
 reader_alive || return 1
 for e in $reader_cache;do
  read -r st 2>/dev/null < "/proc/${e%%:*}/stat" || return 1
  set -- ${st##*) };[ "$1" = T ] || return 1
 done
}
# Only data written since the previous scan (plus a 256-byte overlap so a line
# split between two scans is still seen); the log grows for the whole residency.
scan_log(){
 size=$(stat -c %s "$root/lab/android.log")
 [ "$size" -gt "$log_offset" ] || return 0
 from=$((log_offset>256?log_offset-256:0))
 tail -c +"$((from+1))" "$root/lab/android.log" | head -c "$((size-from))" > "$rdir/log-chunk"
 log_offset=$size
 # One grep for the whole chunk; the detailed ones below only on a hit.
 grep -Eq 'ANR in |FATAL EXCEPTION|START u0 |Displayed com[.]tencent' "$rdir/log-chunk" || return 0
 # Only WeRead's main process stops Android. A subprocess that stops
 # responding (e.g. com.tencent.weread.eink:seg) is logged and left to
 # ActivityManager, which handles that process on its own.
 # A main-process ANR does not stop Android either. Measured (tests/v197-anr.sh):
 # with no dialog to show, ActivityManager kills WeRead itself ("user request
 # after error") and the launcher comes back, from which WeRead opens again in
 # a running Android instead of after a full restart. Three main-process ANRs
 # within 10 minutes still stop Android (something is wrong beyond one stall).
 # Off (any main-process ANR stops Android): resident-v197/anrcontinue-disabled.
 if grep -Eq 'ANR in com[.]tencent[.]weread[.]eink([^:]|$)' "$rdir/log-chunk";then
  [ ! -e "$base/resident-v197/anrcontinue-disabled" ] || { echo RESIDENT_WEREAD_ANR;return 129; }
  now=$(awk '{print int($1)}' /proc/uptime);recent=
  for t in $anr_times;do [ $((now-t)) -lt 600 ] && recent="$recent $t";done
  anr_times="$recent $now";set -- $anr_times
  [ $# -lt 3 ] || { echo "RESIDENT_WEREAD_ANR_REPEATED count=$#";return 129; }
  echo "RESIDENT_WEREAD_ANR_CONTINUING count=$#"
 fi
 if grep -Fq "ANR in com.tencent.weread.eink:" "$rdir/log-chunk";then
  echo "RESIDENT_WEREAD_SUBPROCESS_ANR_CONTINUING name=$(grep -o 'ANR in com[.]tencent[.]weread[.]eink:[A-Za-z0-9_.]*' "$rdir/log-chunk" | head -n 1 | cut -d: -f2)"
 fi
 if grep -Fq "FATAL EXCEPTION IN SYSTEM PROCESS" "$rdir/log-chunk";then echo RESIDENT_SYSTEM_FATAL;return 117;fi
 if grep -q 'FATAL EXCEPTION' "$rdir/log-chunk";then echo RESIDENT_APP_FATAL_CONTINUING;fi
 if [ "$eco_on" = 1 ] && grep -q 'START u0 .*cmp=com[.]tencent[.]weread[.]eink/' "$rdir/log-chunk";then eco_full 60;fi
 if grep -q 'START u0 .*cmp=com[.]tencent[.]weread[.]eink/com[.]tencent[.]weread[.]LauncherActivity' "$rdir/log-chunk";then uptime_s;net_grace_until=$((up+30));fi
 if [ "$net_trace" = 1 ];then read -r nu nrest < /proc/uptime;grep -o 'START u0 .*cmp=com[.]tencent[.]weread[.]eink/[A-Za-z0-9_.$]*' "$rdir/log-chunk" | sed "s/.*cmp=com.tencent.weread.eink\//NET_TRACE up=$nu activity=/" || :;fi
 if grep -q 'Displayed com.tencent.weread.eink/' "$rdir/log-chunk";then rm -f "$root/lab/weread-startup-service-grace" "$root/dev/socket/dnsproxyd.hold" "$marker_dir/weread-starting";trim_launcher;fi
 return 0
}
# 阅读优化 page in the launcher (2026-11-11, docs/1.9.7版本.md "启动器：阅读优化"):
# the launcher cannot see the SD card, so the current settings are written to
# $marker_dir/tuning (and, once per session, tuning-start: what this session
# runs with). Its one request, set-<13 x y|n>-<c|r|t>[-seconds], carries the whole wanted
# state in tune_all order plus the display profile (both versions' launchers
# share the first ten positions; switches this version does not have, i.e. not in
# tune_names, are neither listed nor touched); the files are switched
# at once and take effect at the next start. restart / compile end this
# session and start relaunch.sh, which compiles the odex first if asked and
# starts the session again (WeRead opens by itself, as at every start).
tune_all='syncthrottle markusers chapterprefetch bookprefetch fontcache skia segdict seglow poollow zram idle-suspend page-wipe aosp-pinyin'
tune_names=$tune_all
idle_timeout(){
 local seconds=300 file=$base/fast-v197/idle-suspend-seconds
 [ ! -f "$file" ] || read -r seconds < "$file" || :
 case "$seconds" in 60|180|300|600|900|1800) echo "$seconds";; *) echo 300;;esac
}
tune_state(){ # file
 tf=$base/fast-v197;tp=reagl-text
 [ ! -f "$base/resident-v197/display-profile" ] || read -r tp < "$base/resident-v197/display-profile" || :
 case "$tp" in classic|reagl|reagl-text) :;; *) tp=reagl-text;;esac
 {
  for n in $tune_names;do
   if [ "$n" = page-wipe ] || [ "$n" = aosp-pinyin ];then
    if [ -e "$tf/$n-enabled" ];then echo "$n 1";else echo "$n 0";fi
   elif [ -e "$tf/$n-disabled" ];then echo "$n 0"
   else echo "$n 1"
   fi
  done
  echo "display $tp"
  echo "acceleration ${KOBO_ODEX_STATE:-unknown}"
  echo "idle-suspend-seconds $(idle_timeout)"
  cl=$base/resident-v197/compile-menu.log;cc=$(sed -n 's/^COMPILE_MENU_DONE code=\([0-9]*\).*/\1/p' "$cl" 2>/dev/null | tail -n 1)
  if [ -n "$cc" ];then
   echo "compile $cc $(sed -n 's/^FAST_COMPILE_OUTPUT_BYTES=\([0-9]*\).*/\1/p' "$cl" | tail -n 1 | awk '{print int($1/1048576)}') $(sed -n 's/^FAST_COMPILE_RESULT code=0 seconds=\([0-9]*\).*/\1/p' "$cl" | tail -n 1) $(date -r "$cl" '+%m-%d_%H:%M')"
  else echo "compile none";fi
 } > "$1.new";chmod 0644 "$1.new";mv "$1.new" "$1"
}
tune_set(){ # yynyy...-t[-seconds]
 local word=$1 seconds=
 case "$word" in
  *-*-*) seconds=${word##*-};word=${word%-*}
   case "$seconds" in 60|180|300|600|900|1800) :;; *) echo "RESIDENT_TUNE_REJECTED $1";return 0;;esac;;
 esac
 w=${word%-*};d=${word##*-};tf=$base/fast-v197;i=0
 ok=1;case ${#w} in 10|11|12|13) :;; *) ok=0;; esac
 case "$w" in *[!yn]*) ok=0;;esac
 case "$d" in c|r|t) :;; *) ok=0;;esac
 [ $ok = 1 ] || { echo "RESIDENT_TUNE_REJECTED $1";return 0; }
 for n in $tune_all;do
  v=$(echo "$w" | cut -c$((i+1)));i=$((i+1))
  [ -n "$v" ] || break
  case " $tune_names " in *" $n "*) :;; *) continue;;esac
  if [ "$n" = page-wipe ] || [ "$n" = aosp-pinyin ];then
   if [ "$v" = y ];then : > "$tf/$n-enabled";else rm -f "$tf/$n-enabled";fi
   continue
  fi
  if [ "$v" = y ];then [ ! -e "$tf/$n-disabled" ] || { rm -f "$tf/$n-disabled";echo "RESIDENT_TUNE $n=1"; }
  else [ -e "$tf/$n-disabled" ] || { : > "$tf/$n-disabled";echo "RESIDENT_TUNE $n=0"; };fi
 done
 case "$d" in c) dp=classic;; r) dp=reagl;; *) dp=reagl-text;;esac
 tp=;[ ! -f "$base/resident-v197/display-profile" ] || read -r tp < "$base/resident-v197/display-profile" || :
 [ "$tp" = "$dp" ] || { printf '%s\n' "$dp" > "$base/resident-v197/display-profile.new" && mv "$base/resident-v197/display-profile.new" "$base/resident-v197/display-profile";echo "RESIDENT_TUNE display=$dp"; }
 if [ -n "$seconds" ] && [ "$seconds" != "$(idle_timeout)" ];then
  printf '%s\n' "$seconds" > "$tf/idle-suspend-seconds.new" &&
   mv "$tf/idle-suspend-seconds.new" "$tf/idle-suspend-seconds"
 fi
 sync;tune_state "$marker_dir/tuning"
}
# Frontlight from the launcher (Kobo Sage, 2026-12-05, M5 5): brightness and
# warmth bars on its home page send light-<white 0-100>-<warmth 0-10>; the host
# writes KOReader's own sysfs files (KoboCadmus: msp430 brightness, AW99703
# color, higher = warmer) and keeps $marker_dir/frontlight current for the
# launcher, rewritten only when the hardware changed (edge swipes, KOReader).
# The plugin takes the hardware values over when KOReader is back.
light_white=/sys/class/backlight/mxc_msp430.0/brightness
light_warm=/sys/class/leds/aw99703-bl_FL1/color
light_on=0;light_seen=
case "$(cat "$base/device-profile" 2>/dev/null || :)" in sage-*) [ -w "$light_white" ] && [ -w "$light_warm" ] && light_on=1;;esac
# Wi-Fi from the launcher (Kobo Sage, 2026-12-07): wifi-off / wifi-on run
# KOReader's own disable-wifi.sh / restore-wifi-async.sh with KOReader's
# environment; $marker_dir/wifi (on / busy / off) is for the launcher, and each
# change goes to the event log. Off also lets the touch forwarder put the system
# in standby between pages (the 8821cs does not survive standby while up).
wifi_seen=
# Network trace (2026-12-14, development only, fast-v197/net-trace): Wi-Fi
# bytes every check (2 s in front) while they move, and every WeRead activity
# start, with /proc/uptime seconds like the DNS proxy's lines. No fork.
net_trace=0;[ ! -e "$base/fast-v197/net-trace" ] || net_trace=1
# Automatic Wi-Fi (2026-12-14, step B; fast-v197/wifi-auto-off holds the
# quiet seconds, 30-600, empty = 60; no file = off). Page-turn standby needs
# Wi-Fi off, so in front Wi-Fi goes off after that long without a download:
# no 2 s check receiving 48 KiB or more (WeRead's background requests and the
# home network's broadcasts stay far below; a book downloads at 0.1-5 MB per
# check). Not within 120 s of a wifi-on. While Wi-Fi is off, three failed
# WeRead server lookups within 8 s (a tap that needs the network) bring up
# the network prompt over WeRead (the launcher's panel window, net-prompt
# marker); at most once a minute, and not for 10 minutes after 保持离线
# (netprompt-offline). Wi-Fi up in front also keeps the CPU at full speed.
wifi_auto=0;wifi_quiet_limit=60
if [ -f "$base/fast-v197/wifi-auto-off" ];then
 wifi_auto=1;read -r wifi_quiet_limit 2>/dev/null < "$base/fast-v197/wifi-auto-off" || :
 case "$wifi_quiet_limit" in [3-9][0-9]|[1-5][0-9][0-9]|600) :;; *) wifi_quiet_limit=60;;esac
fi
net_rx=;net_tx=;net_quiet=0;wifi_quiet_since=;wifi_on_at=0
# Wi-Fi by screen (2026-12-22, local-54; fast-v197/wifi-by-screen, with
# wifi-auto-off): the automatic off counts only in the reader (screen kind 3
# from the input helper's $marker_dir/screen); in WeRead's main activity
# (shelf, store, book details: kind 2) Wi-Fi stays on. Back from the reader
# to kind 2, a Wi-Fi this loop turned off itself comes on again; one turned
# off by hand (the panel, 保持离线) stays off. Since local-53 WeRead retries on
# its own once the network is back.
wifi_screen=0;[ "$wifi_auto" = 1 ] && [ -e "$base/fast-v197/wifi-by-screen" ] && wifi_screen=1
screen_seen=;wifi_auto_offed=0
screen_state(){
 [ "$wifi_screen" = 1 ] || return 0
 sk=;read -r sk 2>/dev/null < "$marker_dir/screen" || :
 case "$sk" in 2|3) :;; *) return 0;;esac   # 0/1/4 (dialogs, our panel): keep the last
 [ "$sk" != "$screen_seen" ] || return 0
 sp=$screen_seen;screen_seen=$sk;echo "RESIDENT_SCREEN kind=$sk"
 if [ "$sp" = 3 ] && [ "$sk" = 2 ] && [ "$wifi_auto_offed" = 1 ] && [ "$wifi_seen" = off ] && [ "$mode" = foreground ];then
  read -r so srest < /proc/uptime;so=${so%.*}
  plog_event "WIFI_SCREEN_ON bat=${battery_seen:-?}" || :
  wifi_run on
  [ "$wifi_on_at" -lt "$so" ] || wifi_auto_offed=0
 fi
}
prompt_at=-1000;prompt_quiet_until=0;fail_1=-100;fail_2=-100;net_grace_until=${net_grace_until:-0}
# A development SSH session (port 2222, established) keeps Wi-Fi on: the
# automatic off cut the connection during installs (2026-12-14).
ssh_connected(){
 while read -r sl sa sr ss srest;do case "$sa:$ss" in *:08AE:01) return 0;;esac;done < /proc/net/tcp
 return 1
}
net_tick(){
 [ "$net_trace" = 1 ] || [ "$wifi_auto" = 1 ] || return 0
 nr=;nt=
 if [ -e /sys/class/net/wlan0 ];then
  # "wlan0: rx_bytes 7 more rx fields tx_bytes ..." (the colon may touch the number)
  while read -r nl;do case "$nl" in wlan0:*) set -- ${nl#wlan0:};nr=$1;nt=$9;break;;esac;done < /proc/net/dev
 fi
 read -r nu nrest < /proc/uptime;nu=${nu%.*}
 if [ -z "$nr" ];then net_rx=;net_tx=;wifi_quiet_since=;net_prompt_check;return 0;fi
 net_log_off=
 if [ -n "$net_rx" ];then
  dr=$((nr-net_rx));dt=$((nt-net_tx))
  if [ "$net_trace" = 1 ];then
   if [ "$dr" -gt 0 ] || [ "$dt" -gt 0 ];then echo "NET_TRACE up=$nu rx=$dr tx=$dt";net_quiet=0
   else net_quiet=$((net_quiet+1));[ $((net_quiet%15)) != 0 ] || echo "NET_TRACE up=$nu quiet=$net_quiet";fi
  fi
  if [ "$wifi_auto" = 1 ];then
   if [ "$dr" -ge 49152 ] || [ "$mode" != foreground ] || [ "$wifi_seen" != on ] || [ -e "$marker_dir/weread-starting" ] || { [ "$wifi_screen" = 1 ] && [ "$screen_seen" != 3 ]; };then wifi_quiet_since=
   elif [ -z "$wifi_quiet_since" ];then wifi_quiet_since=$nu
   elif [ $((nu-wifi_quiet_since)) -ge "$wifi_quiet_limit" ] && [ $((nu-wifi_on_at)) -ge 120 ] && ! ssh_connected;then
    wifi_quiet_since=;echo "RESIDENT_WIFI_AUTO_OFF quiet=$wifi_quiet_limit"
    plog_event "WIFI_AUTO_OFF bat=${battery_seen:-?}" || :
    wifi_run off;wifi_auto_offed=1
   fi
  fi
 fi
 net_rx=$nr;net_tx=$nt
}
# Failed WeRead server lookups (NET_FAILED up=<second> lines in the DNS
# proxy's log; the proxy cannot write in lab) while Wi-Fi is off: the bytes
# added since the last check, read every check.
net_log_off=
net_prompt_check(){
 [ "$wifi_auto" = 1 ] && [ -f "$root/lab/dns-proxy.log" ] || return 0
 sz=$(wc -c < "$root/lab/dns-proxy.log") || return 0
 if [ -z "$net_log_off" ] || [ "$sz" -lt "$net_log_off" ];then net_log_off=$sz;return 0;fi
 [ "$sz" -gt "$net_log_off" ] || return 0
 tail -c +$((net_log_off+1)) "$root/lab/dns-proxy.log" | head -c $((sz-net_log_off)) | sed -n 's/^NET_FAILED up=//p' > "$rdir/net-failed.work"
 net_log_off=$sz
 nf=0
 while read -r fu frest;do fu=${fu%.*};case "$fu" in ''|*[!0-9]*) continue;;esac
  # The third failure within 8 s: WeRead retrying for something tapped (a
  # store download gave 4 within 1 s, another 2 then one every 3-4 s, a book
  # not downloaded yet 3 within 1 s; reading offline, background sync fails
  # about once a minute). Not within 30 s of WeRead coming up, whose own
  # sync gave 3 within 1.3 s at a cold start offline (2026-12-14).
  [ "$fu" -lt "$net_grace_until" ] || [ $((fu-fail_2)) -gt 8 ] || nf=2
  fail_2=$fail_1;fail_1=$fu
 done < "$rdir/net-failed.work"
 rm -f "$rdir/net-failed.work"
 [ "$nf" = 2 ] && [ "$mode" = foreground ] && [ "$wifi_seen" = off ] && [ ! -e "$marker_dir/weread-starting" ] || return 0
 [ $((nu-prompt_at)) -ge 60 ] && [ "$nu" -ge "$prompt_quiet_until" ] || return 0
 prompt_at=$nu
 printf '%s\n' "$nu" > "$marker_dir/net-prompt.new" && chmod 0644 "$marker_dir/net-prompt.new" && mv "$marker_dir/net-prompt.new" "$marker_dir/net-prompt"
 echo "RESIDENT_NET_PROMPT up=$nu";plog_event "NET_PROMPT bat=${battery_seen:-?}" || :
 helper_request helper-panel || echo RESIDENT_NET_PROMPT_FAILED
}
wifi_state(){
 w=off
 if [ -e /sys/class/net/wlan0 ];then
  w=busy;while read -r wi wd wrest;do [ "$wd" = 00000000 ] && { w=on;break; };done < /proc/net/route
 fi
 # Wi-Fi up in front: all cores at full speed (syncing, downloading and
 # opening books were slow at 2 cores); Wi-Fi off lets eco go back to reading.
 if [ "$w" != off ] && [ "$mode" = foreground ];then eco_full 10;fi
 [ "$w" != "$wifi_seen" ] || return 0
 wifi_seen=$w
 printf '%s\n' "$w" > "$marker_dir/wifi.new" && chmod 0644 "$marker_dir/wifi.new" && mv "$marker_dir/wifi.new" "$marker_dir/wifi"
 plog_event "WIFI state=$w bat=${battery_seen:-?}" || :
}
wifi_req_at=-100
wifi_run(){ # off | on
 # One Wi-Fi script at a time: two wifi-on 2 s apart ran two KOReader
 # restore scripts at once, which both failed to connect and left a
 # supplicant that made the third fail too (2026-12-14). The restore script
 # detaches (connecting or failing takes 10-20 s), so the guard is time.
 read -r wq wrest < /proc/uptime;wq=${wq%.*}
 if [ $((wq-wifi_req_at)) -lt 25 ];then echo "RESIDENT_WIFI_BUSY_IGNORED $1";return 0;fi
 wifi_req_at=$wq
 kp=${reader_cache# };kp=${kp%%:*};we=
 [ -z "$kp" ] || we=$(tr '\0' '\n' < "/proc/$kp/environ" 2>/dev/null | grep -E '^(INTERFACE|WIFI_MODULE|PLATFORM|PRODUCT)=[A-Za-z0-9_.-]+$' || :)
 echo "RESIDENT_WIFI_REQUEST $1"
 if [ "$1" = on ];then wifi_on_at=$wq;wifi_quiet_since=;fi
 (
  # Not the nap FIFO's descriptor: wpa_supplicant (a daemon started here)
  # kept it, which kept the lab image busy at shutdown (2026-12-10, exit 4).
  exec 9<&-
  cd /mnt/onboard/.adds/koreader || exit 1
  export INTERFACE=wlan0 WIFI_MODULE=8821cs PLATFORM=b300-ntx PRODUCT=cadmus
  for kv in $we;do export "$kv";done
  if [ "$1" = off ];then ./disable-wifi.sh;else ./restore-wifi-async.sh;fi
 ) >> "$root/lab/wifi-toggle.log" 2>&1 &
}
light_state(){
 [ "$light_on" = 1 ] || return 0
 lw=;lk=;read -r lw < "$light_white" || :;read -r lk < "$light_warm" || :
 [ "$lw $lk" != "$light_seen" ] || return 0
 light_seen="$lw $lk"
 printf 'white %s\nwarmth %s\n' "$lw" "$lk" > "$marker_dir/frontlight.new" && chmod 0644 "$marker_dir/frontlight.new" && mv "$marker_dir/frontlight.new" "$marker_dir/frontlight"
}
light_set(){ # <white>-<warmth>
 lw=${1%%-*};lk=${1#*-}
 case "$1" in *-*-*|-*|*-) lw=x;; *-*) :;; *) lw=x;;esac
 case "$lw$lk" in ''|*[!0-9]*) echo "RESIDENT_LIGHT_REJECTED $1";return 0;;esac
 if [ "$light_on" != 1 ] || [ "${#lw}" -gt 3 ] || [ "${#lk}" -gt 2 ] || [ "$lw" -gt 100 ] || [ "$lk" -gt 10 ];then echo "RESIDENT_LIGHT_REJECTED $1";return 0;fi
 echo "$lw" > "$light_white" 2>/dev/null || echo "RESIDENT_LIGHT_WRITE_FAILED white=$lw"
 echo "$lk" > "$light_warm" 2>/dev/null || echo "RESIDENT_LIGHT_WRITE_FAILED warmth=$lk"
 echo "RESIDENT_LIGHT white=$lw warmth=$lk";light_seen=;light_state
}
# Battery for the launcher (Kobo Sage, 2026-12-05): Android here has no
# battery service of its own, so its home page shows what the host reads from
# KOReader's battery_sysfs (KoboCadmus). $marker_dir/battery is rewritten only
# when level or status changed.
battery_dir=/sys/class/power_supply/battery
battery_on=0;battery_seen=
case "$(cat "$base/device-profile" 2>/dev/null || :)" in sage-*) [ -r "$battery_dir/capacity" ] && battery_on=1;;esac
battery_state(){
 [ "$battery_on" = 1 ] || return 0
 bc=;bs=;read -r bc < "$battery_dir/capacity" || :;read -r bs < "$battery_dir/status" || :
 case "$bc" in ''|*[!0-9]*) return 0;;esac
 case "$bs" in *[!A-Za-z\ ]*) bs=Unknown;;esac
 [ "$bc $bs" != "$battery_seen" ] || return 0
 battery_seen="$bc $bs"
 printf 'capacity %s\nstatus %s\n' "$bc" "$bs" > "$marker_dir/battery.new" && chmod 0644 "$marker_dir/battery.new" && mv "$marker_dir/battery.new" "$marker_dir/battery"
}
# Low battery (Koboweread-Sage, 2026-12-06: the battery ran flat overnight
# with Android in front, the image was left unclean and needed e2fsck).
# On battery, below fast-v197/lowbattery-percent (default 10): once, with
# Android in front, hand over to KOReader, whose plugin asks "close Android or
# go on reading" and closes it after 30 s without an answer. "Go on" leaves
# resident-v197-lowbattery-ack; it is removed on a charger or above the limit,
# so the next low battery asks again. At 3 % or less Android is stopped
# without asking, in front or behind KOReader. Off: fast-v197/lowbattery-disabled.
lb_asked=
low_battery(){ # 0: below the limit on battery; lb_level is the capacity
 [ "$battery_on" = 1 ] && [ ! -e "$base/fast-v197/lowbattery-disabled" ] || return 1
 lb_limit=10;read -r lb_limit 2>/dev/null < "$base/fast-v197/lowbattery-percent" || :
 case "$lb_limit" in [4-9]|[1-4][0-9]) :;; *) lb_limit=10;;esac
 set -- $battery_seen;lb_level=${1:-}
 if [ -n "$lb_level" ] && [ "${2:-}" = Discharging ] && [ "$lb_level" -lt "$lb_limit" ];then return 0;fi
 [ ! -e "$base/resident-v197-lowbattery-ack" ] || rm -f "$base/resident-v197-lowbattery-ack";lb_asked=;return 1
}
# Persistent event log (2026-12-06): the session log, touch-forward's log and
# the kernel's suspend counters live in RAM and were lost with the power. Every
# 3 minutes, and at each state change, a few lines go to the onboard storage:
# state, battery, memory, suspend counters, the forwarder's key lines and new
# lowmemorykiller lines; synced at once. Two files of at most 256 KiB
# (resident-v197-events.log, .1). Off with resident-v197/eventlog-disabled.
plog=$base/resident-v197-events.log
plog_next=0;plog_tf=0;plog_lmk=0
plog_write(){ # lines on stdin
 [ ! -e "$base/resident-v197/eventlog-disabled" ] || { cat > /dev/null;return 0; }
 if [ "$(stat -c %s "$plog" 2>/dev/null || echo 0)" -gt 262144 ];then mv -f "$plog" "$plog.1";fi
 sed "s/^/$(date '+%m-%d %H:%M:%S') /" >> "$plog";sync
}
plog_event(){ printf '%s\n' "$*" | plog_write; }
plog_tick(){ # [force]
 uptime_s
 [ -n "${1:-}" ] || [ "$up" -ge "$plog_next" ] || return 0
 plog_next=$((up+180))
 {
  ma=;while read -r k v rest;do [ "$k" = MemAvailable: ] && { ma=$v;break; };done < /proc/meminfo
  ss=;[ -r /sys/kernel/debug/suspend_stats ] && ss=$(head -n 2 /sys/kernel/debug/suspend_stats | tr -d ' ' | tr ':\n' '= ')
  wd=$(grep NATIVE_MEMORY_SAMPLE "$root/lab/native-resolution/memory.log" 2>/dev/null | tail -n 1 | sed 's/.*minimum_kib=/session_min_kib=/')
  cur=;read -r cur 2>/dev/null < "$battery_dir/current_now" || :
  echo "TICK up=$up state=$mode bat=${battery_seen:-?} current_ma=${cur:-?} avail_kib=${ma:-?} $wd ${ss:-suspend_stats=?}"
  tf="$root/lab/native-resolution/touch-forward.log"
  if [ -f "$tf" ];then
   sz=$(stat -c %s "$tf");[ "$sz" -ge "$plog_tf" ] || plog_tf=0
   tail -c +$((plog_tf+1)) "$tf" | grep -E '^HOST_(IDLE|COVER|POWER|TOUCH_STUCK|PEN_CLOSED|TOUCH_FORWARD_CLOSED|RESIDENT_.*HOME|FORMA_KEY_EXIT)' | tail -n 20
   plog_tf=$sz
  fi
  n=$(dmesg | grep -c 'lowmemorykiller' || :);case "$n" in ''|*[!0-9]*) n=0;;esac
  if [ "$n" -lt "$plog_lmk" ];then plog_lmk=0;fi
  [ "$n" = "$plog_lmk" ] || dmesg | grep 'lowmemorykiller' | tail -n $((n-plog_lmk)) | tail -n 10 | sed 's/^/LMK /'
  plog_lmk=$n
 } > "$rdir/plog.tmp"
 # Not a pipe: the offsets above must stay set in this shell.
 plog_write < "$rdir/plog.tmp";rm -f "$rdir/plog.tmp"
}
# Eco mode (2026-12-06, P1 battery: 97% -> 47% in about 2 h of reading). The
# session runs all four cores (the firmware keeps cpu1-3 off) at the
# performance governor (1.8 GHz) from start to end. With fast-v197/eco-enabled
# (Sage only, off by default while it is measured) the full speed is kept only
# where it shows: for 30 s after Android comes to the front, 60 s after WeRead
# or a book is opened (ActivityManager "START ... ReaderFragmentActivity") and
# until WeRead's first screen; then the governor goes back to the one before
# the session (interactive) and only fast-v197/eco-cpus cores (1 or 2,
# default 2) stay on. Behind KOReader only cpu0 stays on. The session's end
# puts every core and the governor back as they were (run-resident-session.sh).
eco_on=0;eco_state=full;eco_until=0;eco_keep=2
case "$(cat "$base/device-profile" 2>/dev/null || :)" in sage-*) [ ! -e "$base/fast-v197/eco-enabled" ] || eco_on=1;;esac
# fast-v197/eco-cpus: cores kept while reading (1, 2 or 4; 4 = none taken
# off line, only the governor: a test of the stripes after standby, when
# cores put back after a standby may have run their clock ahead, 2026-12-14).
read -r eco_keep 2>/dev/null < "$base/fast-v197/eco-cpus" || :;case "$eco_keep" in 1|2|4) :;; *) eco_keep=2;;esac
eco_cpus(){ # first-cpu-to-switch value
 c=$1;while [ "$c" -le 3 ];do [ ! -w "/sys/devices/system/cpu/cpu$c/online" ] || echo "$2" > "/sys/devices/system/cpu/cpu$c/online" 2>/dev/null || :;c=$((c+1));done
}
eco_full(){ # seconds
 [ "$eco_on" = 1 ] || return 0
 uptime_s;[ "$((up+$1))" -le "$eco_until" ] || eco_until=$((up+$1))
 [ "$eco_state" != full ] || return 0
 eco_cpus 1 1;[ ! -w "$gov" ] || echo performance > "$gov"
 eco_state=full;echo "RESIDENT_ECO state=full seconds=$1 online=$(cat /sys/devices/system/cpu/online)"
}
eco_tick(){
 [ "$eco_on" = 1 ] && [ "$mode" = foreground ] && [ "$eco_state" = full ] && [ ! -e "$marker_dir/weread-starting" ] || return 0
 uptime_s;[ "$up" -ge "$eco_until" ] || return 0
 [ ! -w "$gov" ] || echo "${KOBO_RESIDENT_GOVERNOR:-interactive}" > "$gov"
 eco_cpus "$eco_keep" 0
 eco_state=reading;echo "RESIDENT_ECO state=reading online=$(cat /sys/devices/system/cpu/online) governor=$(cat "$gov" 2>/dev/null)"
}
eco_background(){
 [ "$eco_on" = 1 ] || return 0
 [ "$eco_keep" = 4 ] || eco_cpus 1 0;eco_state=background;echo "RESIDENT_ECO state=background online=$(cat /sys/devices/system/cpu/online)"
}
# The launcher opens its settings page once for each new open-tuning marker
# (contents differ each time): KOReader's 阅读优化 menu item.
# Control panel (2026-12-10): a top swipe in front leaves
# lab/interactive-panel-request (touch-forward); the launcher comes up and
# shows its panel for each new open-panel marker, as for open-tuning.
open_panel(){ read -r op_up op_rest < /proc/uptime;printf '%s\n' "$op_up" > "$marker_dir/open-panel.new";chmod 0644 "$marker_dir/open-panel.new";mv "$marker_dir/open-panel.new" "$marker_dir/open-panel";echo RESIDENT_OPEN_PANEL; }
open_tuning(){ awk '{print $1}' /proc/uptime > "$marker_dir/open-tuning.new";chmod 0644 "$marker_dir/open-tuning.new";mv "$marker_dir/open-tuning.new" "$marker_dir/open-tuning";echo RESIDENT_OPEN_TUNING; }
relaunch_start(){ # restart|compile
 [ -f "$base/resident-v197/relaunch.sh" ] || { echo RESIDENT_RELAUNCH_MISSING;return 1; }
 printf '%s\n' "$1" > "$base/resident-v197/relaunch.state.new" && mv "$base/resident-v197/relaunch.state.new" "$base/resident-v197/relaunch.state"
 /usr/bin/setsid "$base/fd-clean-exec" /bin/sh "$base/resident-v197/relaunch.sh" </dev/null >/dev/null 2>&1 &
 echo "RESIDENT_RELAUNCH kind=$1"
}
# Launcher trim (2026-11-08): the launcher is no longer persistent, so once
# WeRead is on screen its process (~9 MB) is ended; ActivityManager starts it
# again when HOME is shown (cold start ~2-3 s). It only sends requests from
# its own buttons, i.e. while it is on screen. Off: resident-v197/launchertrim-disabled.
trim_launcher(){
 [ ! -e "$base/resident-v197/launchertrim-disabled" ] || return 0
 for p in /proc/[0-9]*;do
  [ "$(readlink "$p/root" 2>/dev/null)" = "$root" ] || continue
  c=$(tr '\0' '\n' < "$p/cmdline" 2>/dev/null | head -n 1)
  [ "$c" = com.kobo.lab.smoke ] || continue
  kill -KILL "${p#/proc/}" 2>/dev/null && echo "RESIDENT_LAUNCHER_TRIMMED pid=${p#/proc/}"
 done
}
start_input_helper(){
 if [ -n "$touch_java_pid" ] && kill -0 "$touch_java_pid" 2>/dev/null;then return 0;fi
 rm -f "$root/dev/socket/kobo_touch_probe" "$marker_dir/screen";screen_seen=
 CLASSPATH=/lab/native-resolution/weread-process-entry.dex:/lab/install-framework-probe.dex KOBO_VM_SHIM=1 "$root/lab/legacy-exec" "$root" /system/bin/app_process32 -Xnorelocate -Xnoimage-dex2oat -Xnodex2oat /system/bin WeReadInteractiveInput resident > "$root/lab/touch-probe.log" 2>&1 &
 touch_java_pid=$!
 poll_until 300 'grep -q ANDROID_TOUCH_PROBE_WINDOW_READY "$root/lab/touch-probe.log" || ! kill -0 "$touch_java_pid" 2>/dev/null' || :
 grep -q ANDROID_TOUCH_PROBE_WINDOW_READY "$root/lab/touch-probe.log" || { echo RESIDENT_INPUT_HELPER_NOT_READY;cat "$root/lab/touch-probe.log";return 114; }
}
# DNS health check through the session's proxy, in the background so a switch
# never waits for it. Repeated failures also trip the proxy's public fallback.
# The API host: weread.qq.com itself is blocked below and never resolves.
dns_check(){
 if [ -n "$dns_check_pid" ] && kill -0 "$dns_check_pid" 2>/dev/null;then return 0;fi
 ( for attempt in 1 2 3;do "$base/resident-v197/resident-dns-check" i.weread.qq.com && exit 0;sleep 1;done;echo RESIDENT_DNS_CHECK_FAILED attempts=3 ) &
 dns_check_pid=$!
}
foreground_enter(){
 rm -f "$suspend_request" "$root/lab/resident-page-wipe"
 android_thaw
 if [ -n "${KOBO_RESIDENT_GOVERNOR:-}" ] && [ -w "$gov" ];then echo performance > "$gov";fi
 if [ "$eco_on" = 1 ];then eco_state=background;eco_full 30;fi
 "$base/resident-v197/resident-sched" normal
 rm -f "$root/lab/interactive-session-finish" "$root/lab/interactive-refresh-request" "$root/lab/interactive-screenshot-request"
 KOBO_SNAPSHOT_DIR="$base/snapshot" KOBO_PAGE_WIPE=$page_wipe "$root/lab/native-resolution/live-display" 43260 "$display_profile" > "$root/lab/native-resolution/live-display.log" 2>&1 &
 bridge_pid=$!
 poll_until 80 'grep -q LIVE_DISPLAY_STARTED "$root/lab/native-resolution/live-display.log" || ! kill -0 "$bridge_pid" 2>/dev/null' || :
 kill -0 "$bridge_pid" 2>/dev/null || { cat "$root/lab/native-resolution/live-display.log";bridge_pid=;echo RESIDENT_DISPLAY_NOT_STARTED;return 115; }
 start_input_helper || return $?
 # SIGSTOP takes effect only once KOReader leaves an uninterruptible call (an
 # e-ink refresh it just requested); the forwarder requires both stopped.
 poll_until 50 'readers_stopped' || echo RESIDENT_KOREADER_STOP_SLOW
 # Sleep cover (2026-12-06): KOReader's own setting, written by the plugin
 # before each return to Android: "ignore" for "ignore all sleepcover events".
 sleep_cover=suspend;[ "$(head -n 1 "$base/resident-v197-sleepcover" 2>/dev/null)" != ignore ] || sleep_cover=ignore
 plog_tf=0
 for touch_attempt in 1 2;do
  KOBO_SLEEP_COVER=$sleep_cover KOBO_STANDBY_SECONDS=$standby_seconds KOBO_IDLE_SUSPEND_SECONDS=$idle_seconds KOBO_PAGE_WIPE=$page_wipe "$root/lab/native-resolution/touch-forward" 43200 --resident > "$root/lab/native-resolution/touch-forward.log" 2>&1 &
  touch_pid=$!
  poll_until 30 'grep -q HOST_TOUCH_FORWARD_READY "$root/lab/native-resolution/touch-forward.log" || ! kill -0 "$touch_pid" 2>/dev/null' || :
  kill -0 "$touch_pid" 2>/dev/null && break
  cat "$root/lab/native-resolution/touch-forward.log";wait "$touch_pid" 2>/dev/null || :;touch_pid=
  [ "$touch_attempt" = 1 ] || { echo RESIDENT_TOUCH_NOT_STARTED;return 116; }
  sleep 0.5
 done
 resident_state foreground
 dns_check
}
foreground_leave(){
 if [ -n "$touch_pid" ];then kill -TERM "$touch_pid" 2>/dev/null || :;wait "$touch_pid" 2>/dev/null || :;touch_pid=;cat "$root/lab/native-resolution/touch-forward.log";fi
 if [ -n "$bridge_pid" ];then
  kill -TERM "$bridge_pid" 2>/dev/null || :;bridge_result=0;wait "$bridge_pid" || bridge_result=$?;bridge_pid=
  cat "$root/lab/native-resolution/live-display.log"
  grep -qE 'LIVE_DISPLAY_FRAMEBUFFER_RESTORE_(BYTES_MATCH|SKIPPED_SUNXI)' "$root/lab/native-resolution/live-display.log" || { echo RESIDENT_DISPLAY_RESTORE_UNVERIFIED result=$bridge_result;resume_reader;return 73; }
 fi
 rm -f "$root/lab/interactive-session-finish" "$root/lab/interactive-refresh-request" "$root/lab/interactive-screenshot-request"
}
# Background freeze: while KOReader is on screen, every process of the
# Android chroot is stopped (apps first) and continued on the way back
# (system first). Measured: whole-system CPU in the background 7.2% -> 3.1%;
# system_server survived a 5 min freeze (its watchdog's 30 s checks finish
# within milliseconds, so they are done before a stop lands), switching back
# took 0.8 s, the next book open was normal. Every way out of the loop
# continues them first (run-native-weread.sh). Off with
# resident-v197/bgfreeze-disabled.
frozen_apps=;frozen_rest=
android_freeze(){
 [ -z "$frozen_apps$frozen_rest" ] && [ ! -e "$base/resident-v197/bgfreeze-disabled" ] || return 0
 for p in /proc/[0-9]*;do
  [ "$(readlink "$p/root" 2>/dev/null)" = "$root" ] && [ -r "$p/status" ] || continue
  uid=;while read -r key a rest;do [ "$key" = Uid: ] && { uid=$a;break; };done < "$p/status"
  case "$uid" in ''|*[!0-9]*) continue;;esac
  if [ "$uid" -ge 10000 ];then frozen_apps="$frozen_apps ${p#/proc/}";else frozen_rest="$frozen_rest ${p#/proc/}";fi
 done
 for p in $frozen_apps $frozen_rest;do kill -STOP "$p" 2>/dev/null || :;done
 set -- $frozen_apps;na=$#;set -- $frozen_rest
 echo "RESIDENT_ANDROID_FROZEN apps=$na system=$#"
}
android_thaw(){
 [ -n "$frozen_apps$frozen_rest" ] || return 0
 for p in $frozen_rest $frozen_apps;do kill -CONT "$p" 2>/dev/null || :;done
 frozen_apps=;frozen_rest=;echo RESIDENT_ANDROID_THAWED
}
background_enter(){
 foreground_leave || return $?
 "$base/resident-v197/resident-sched" idle
 if [ -n "${KOBO_RESIDENT_GOVERNOR:-}" ] && [ -w "$gov" ];then echo "$KOBO_RESIDENT_GOVERNOR" > "$gov";fi
 sync
 android_freeze
 eco_background
 # Idle, a short power press or the closed sleep cover (2026-12-06): KOReader
 # suspends at once and brings Android back on wake. The reason goes along:
 # an idle timeout does not suspend on a charger, the other two do.
 case "${1:-}" in reason=idle-suspend|reason=power-suspend|reason=cover-suspend|reason=lowbattery)
  why=${1#reason=};why=${why%-suspend}
  printf '%s %s\n' "$$" "$why" > "$suspend_request.new" && mv "$suspend_request.new" "$suspend_request"
  echo "RESIDENT_IDLE_SUSPEND_HANDOFF reason=$why";;
 esac
 resident_state background
}
# Ask the input helper (WeReadInteractiveInput, already running with a system
# context) to do something a separate JVM would otherwise start for, ~1.5 s
# of CPU each: helper_request NAME [TEXT] -> 0 when it answered "ok" within
# 10 s. Off with resident-v197/helperlaunch-disabled.
helper_request(){
 [ ! -e "$base/resident-v197/helperlaunch-disabled" ] && grep -q WEREAD_HELPER_REQUESTS_READY "$root/lab/touch-probe.log" 2>/dev/null || return 1
 rm -f "$rdir/$1.result"
 printf '%s\n' "${2:-}" > "$rdir/$1.tmp";mv "$rdir/$1.tmp" "$rdir/$1"
 n=0;while [ ! -f "$rdir/$1.result" ] && [ $n -lt 50 ];do sleep 0.2;n=$((n+1));done
 answer=$(cat "$rdir/$1.result" 2>/dev/null);rm -f "$rdir/$1" "$rdir/$1.result"
 echo "RESIDENT_HELPER_REQUEST name=$1 answer=${answer:-none}"
 [ "$answer" = ok ]
}
open_weread(){
 if [ -n "$launch_pid" ] && kill -0 "$launch_pid" 2>/dev/null;then echo RESIDENT_OPEN_ALREADY_RUNNING;return 0;fi
 eco_full 60
 # First opening of a residency: the verified launch path (identity cache, PMS
 # signer/UID, process registry). Later openings start directly from the launcher.
 printf 'Finite initial DB service grace\n' > "$root/lab/weread-startup-service-grace";chmod 0400 "$root/lab/weread-startup-service-grace"
 # The launcher shows "starting" while this marker exists: from the launch
 # until WeRead is displayed (scan_log), or until the launch fails. A press in
 # that time opens WeRead once it is gone and weread-verified exists.
 printf 'starting\n' > "$marker_dir/weread-starting";chmod 0644 "$marker_dir/weread-starting"
 # One-shot install of WeRead 1.9.7 over the package in the image (copied
 # from 1.9.8's): a root-owned lab/v197-install-once inside the image, removed
 # as it is taken. The probe checks /lab/weread.apk against the 1.9.7 digest,
 # installs it with downgrade allowed (app data kept), then launches it.
 launch_args="launch-weread $previous_weread_uid";launch_limit=120
 if [ -f "$root/lab/v197-install-once" ] && [ ! -L "$root/lab/v197-install-once" ];then
  rm -f "$root/lab/v197-install-once";launch_args="install-apk /lab/weread.apk";launch_limit=250;echo V197_INSTALL_ONCE
 fi
 ( { [ "$launch_args" = "launch-weread $previous_weread_uid" ] && helper_request helper-launch "$previous_weread_uid"; } \
   || KOBO_VM_SHIM=1 timeout "$launch_limit" "$root/lab/legacy-exec" "$root" /system/bin/app_process32 -Xnorelocate -Xnoimage-dex2oat -Xnodex2oat /system/bin FrameworkProbe $launch_args \
   && { printf 'verified\n' > "$marker_dir/weread-verified";chmod 0644 "$marker_dir/weread-verified";echo RESIDENT_WEREAD_LAUNCH_VERIFIED; } ) > "$rdir/launch.log" 2>&1 &
 launch_pid=$!
 echo RESIDENT_WEREAD_LAUNCH_REQUESTED
}
# WeRead 1.9.7 starts its word-segmentation service (process :seg, used by
# typesetting, selection and link detection) only when a book is opened: a
# cold ART process (~2 s CPU on this single core, plus its pages) inside the
# first open. Start it once per session instead, after the prewarmed launch
# is verified and the odex readahead is over (SegPrestart in the entry dex:
# this runtime has no am.jar). Root may start the unexported service; it then
# stays up, as it would after the first open anyway.
# Off with resident-v197/segprestart-disabled.
seg_prestart(){
 seg_state=started
 [ ! -e "$base/resident-v197/segprestart-disabled" ] || { seg_state=off;echo RESIDENT_SEG_PRESTART_DISABLED;return 0; }
 ( helper_request helper-seg || CLASSPATH=/lab/native-resolution/weread-process-entry.dex KOBO_VM_SHIM=1 timeout 60 "$root/lab/legacy-exec" "$root" /system/bin/app_process32 -Xnorelocate -Xnoimage-dex2oat -Xnodex2oat /system/bin SegPrestart ) > "$rdir/seg-prestart.log" 2>&1 &
 seg_pid=$!;echo RESIDENT_SEG_PRESTART
}
resident_main(){
 [ -n "$previous_weread_uid" ] || { echo NO_PERSISTED_WEREAD_IDENTITY;return 56; }
 # KOReader's 阅读优化 menu item on a fresh start: no prewarm this once (it
 # takes input focus from the launcher at once), the launcher shows its
 # settings page and WeRead opens from its button. The launcher is already on
 # screen before this loop runs, so it is brought to the front once more
 # (helper-home, as for a running session) to read the marker.
 tune_once=0;if [ -e "$base/resident-v197/tuning-once" ];then rm -f "$base/resident-v197/tuning-once";tune_once=1;open_tuning;fi
 poll_until 600 'grep -q APK_RESIDENT_HOME_READY "$root/lab/android.log" || [ -e "$base/resident-v197-shutdown-request" ]' || { echo RESIDENT_HOME_NOT_READY;return 25; }
 if [ -e "$base/resident-v197-shutdown-request" ];then rm -f "$base/resident-v197-shutdown-request";echo RESIDENT_SHUTDOWN_REQUESTED_DURING_START;return 0;fi
 startup_stage resident_home_ready
 idle_seconds=$(idle_timeout);[ ! -e "$base/fast-v197/idle-suspend-disabled" ] || idle_seconds=0
 page_wipe=0;[ ! -e "$base/fast-v197/page-wipe-enabled" ] || page_wipe=1
 tune_state "$marker_dir/tuning";cp "$marker_dir/tuning" "$marker_dir/tuning-start"
 rm -f "$marker_dir/frontlight";light_seen=;light_state
 rm -f "$marker_dir/battery";battery_seen=;battery_state
 rm -f "$marker_dir/wifi";wifi_seen=;wifi_state
 wifi_auto_offed=0
 # Standby between page turns (2026-12-07, experiment): fast-v197/standby-seconds
 # holds the idle seconds (3-60) before standby; no file = off.
 standby_seconds=;[ ! -f "$base/fast-v197/standby-seconds" ] || read -r standby_seconds 2>/dev/null < "$base/fast-v197/standby-seconds" || :
 case "$standby_seconds" in [0-9]|[0-9][0-9]) :;; *) standby_seconds=;;esac
 # Background quiet mode: while KOReader is on screen the loop wakes every
 # 10 s instead of every 1 s (each tick forks a sleep; together with the
 # memory watchdog and launch-resident.sh the polling cost ~5% of the CPU).
 # resident-ctl.sh signals USR1 after writing a request, which ends the
 # wait at once, so switching back is as quick as before.
 # Off with resident-v197/bgquiet-disabled.
 trap ':' USR1
 # Read WeRead's odex (84 MB) sequentially while the bridge and input helper
 # start (CPU-bound), so the prewarmed launch below finds it in the page cache
 # instead of faulting it in from the SD card page by page. The inner cleanup
 # stops it before the image is unmounted. Off with resident/readahead-disabled.
 if [ ! -e "$base/resident-v197/prewarm-disabled" ] && [ ! -e "$base/resident-v197/readahead-disabled" ];then
  cat "$root"/data/app/com.tencent.weread.eink-*/oat/arm/base.odex > /dev/null 2>&1 &
  readahead_pid=$!;echo RESIDENT_READAHEAD_ODEX
 fi
 foreground_enter || return $?
 # Prewarm: start WeRead's verified launch as soon as the launcher is on
 # screen instead of waiting for its button. Started before the bridge it
 # delayed the launcher by ~5 s for the same time to WeRead.
 # Off with resident/prewarm-disabled (back to the launcher-first flow).
 # WeRead 1.9.7, as 1.9.8: weread.qq.com answers its
 # test-flight query with a forced update to 2.1.2 (a dialog with no way
 # past it, plus a 121 MB download), so the DNS proxy reports that one name
 # as unknown. The API host i.weread.qq.com is a different name.
 # Kobo Sage (2026-12-05): WeRead's own HttpDns (plain HTTP to fixed IPs) got
 # weread.qq.com past this once, and the 2.1.2 notice and APK came in.
 # launch-resident.sh makes those IPs unreachable for the session; here
 # res.mail.qq.com, where WeRead fetches a new list of them (app_bgp.js),
 # is blocked too, so the list stays the two built-in IPs.
 # Off with fast-v197/httpdnsblock-disabled.
 dns_block=weread.qq.com
 case "$(cat "$base/device-profile" 2>/dev/null || :)" in sage-*) [ -e "$base/fast-v197/httpdnsblock-disabled" ] || dns_block="$dns_block res.mail.qq.com";;esac
 printf '%s\n' $dns_block > "$root/dev/socket/dnsproxyd.block";echo "RESIDENT_DNS_BLOCK host=$(echo $dns_block | tr ' ' ,)"
 if [ $tune_once = 1 ];then
  n=0;while ! grep -q WEREAD_HELPER_REQUESTS_READY "$root/lab/touch-probe.log" 2>/dev/null && [ $n -lt 40 ];do sleep 0.5;n=$((n+1));done
  helper_request helper-home || echo RESIDENT_OPEN_TUNING_HOME_FAILED
 fi
 if [ ! -e "$base/resident-v197/prewarm-disabled" ] && [ $tune_once = 0 ];then
  # DNS hold: WeRead's first draw is 10-17 s slower when network responses
  # (follow/account sync) come back before it and run on its main path. The
  # proxy answers nothing while this file exists; scan_log removes it once
  # WeRead is displayed, the proxy ignores it after 30 s. Off with
  # resident/dnshold-disabled.
  if [ ! -e "$base/resident-v197/dnshold-disabled" ];then : > "$root/dev/socket/dnsproxyd.hold";echo RESIDENT_DNS_HOLD;fi
  echo RESIDENT_PREWARM_WEREAD;open_weread
 fi
 startup_stage interactive_ready
 df_tick=29;reader_tick=0
 [ -e "$base/resident-v197/nap-disabled" ] || nap_init "$rdir/nap.fifo"
 while :;do
  kill -0 "$dms_pid" 2>/dev/null || { echo RESIDENT_SYSTEM_SERVER_EXITED;return 120; }
  kill -0 "$dns_pid" 2>/dev/null || { echo RESIDENT_DNS_PROCESS_EXITED;return 118; }
  kill -0 "$host_network_pid" 2>/dev/null || { echo RESIDENT_HOST_NETWORK_OBSERVER_EXITED;return 118; }
  if [ -n "$readahead_pid" ] && ! kill -0 "$readahead_pid" 2>/dev/null;then wait "$readahead_pid" 2>/dev/null || :;readahead_pid=;echo RESIDENT_READAHEAD_DONE;fi
  if [ -n "$launch_pid" ] && ! kill -0 "$launch_pid" 2>/dev/null;then cat "$rdir/launch.log";wait "$launch_pid" 2>/dev/null || { echo RESIDENT_WEREAD_LAUNCH_FAILED;rm -f "$marker_dir/weread-starting"; };launch_pid=;fi
  # Not before WeRead's home is on screen (scan_log removes weread-starting
  # at its Displayed line): started with the launch, the service's JVM and
  # :seg's start competed with the home page for the single core.
  # Off (start as soon as the launch is verified): resident-v197/segafterhome-disabled.
  seg_wait_home=0;[ -e "$base/resident-v197/segafterhome-disabled" ] || [ ! -e "$marker_dir/weread-starting" ] || seg_wait_home=1
  [ -n "$seg_state" ] || [ -n "$launch_pid" ] || [ -n "$readahead_pid" ] || [ ! -e "$marker_dir/weread-verified" ] || [ "$seg_wait_home" = 1 ] || seg_prestart
  if [ -n "$seg_pid" ] && ! kill -0 "$seg_pid" 2>/dev/null;then wait "$seg_pid" 2>/dev/null && echo RESIDENT_SEG_PRESTART_DONE || echo RESIDENT_SEG_PRESTART_FAILED;tr '\n' ' ' < "$rdir/seg-prestart.log";echo;seg_pid=;fi
  log_tick=$((log_tick+1))
  # Health checks every 2 s in front (0.5 s ticks), every 10 s in the
  # background (1 s ticks): the log scan and df still fork.
  check_every=4;[ "$mode" != background ] || check_every=10
  [ "$mode" != background ] || [ -e "$base/resident-v197/bgquiet-disabled" ] || check_every=1
  if [ $((log_tick%check_every)) = 0 ];then
   scan_log || return $?
   light_state;battery_state;wifi_state;screen_state;net_tick
   if low_battery;then
    if [ "$lb_level" -le 3 ];then
     echo "RESIDENT_LOW_BATTERY_SHUTDOWN battery=$battery_seen"
     plog_event "LOW_BATTERY_SHUTDOWN battery=$battery_seen state=$mode"
     printf '%s\n' "$battery_seen" > "$base/resident-v197-lowbattery"
     [ "$mode" != foreground ] || foreground_leave || :
     return 0
    fi
    if [ "$mode" = foreground ] && [ -z "$lb_asked" ] && [ ! -e "$base/resident-v197-lowbattery-ack" ];then
     lb_asked=1;echo "RESIDENT_LOW_BATTERY_ASK battery=$battery_seen limit=$lb_limit"
     plog_event "LOW_BATTERY_ASK battery=$battery_seen limit=$lb_limit"
     # Taken below like the forwarder's own requests: back to KOReader.
     printf 'reason=lowbattery\n' > "$root/lab/interactive-session-finish"
    fi
   fi
   plog_tick
   eco_tick
   df_tick=$((df_tick+1))
   if [ "$df_tick" -ge 30 ];then df_tick=0;[ "$(df -Pk "$root" | awk 'NR==2 {print $4}')" -ge 65536 ] || { echo RESIDENT_IMAGE_FREE_SPACE_BELOW_64_MIB;return 120; };fi
   # Every 10 s in front (5th check): /proc/PID/stat is read a byte per
   # read(2), each one generating the file again (2026-12-10).
   reader_tick=$((reader_tick+1))
   if [ "$mode" = background ] || [ "$reader_tick" -ge 5 ];then reader_tick=0
    if reader_alive;then reader_missing=0;else reader_missing=$((reader_missing+1));fi
   fi
   [ "$reader_missing" -lt 3 ] || { echo RESIDENT_KOREADER_GONE_SHUTDOWN;[ "$mode" != foreground ] || foreground_leave || :;return 0; }
  fi
  request_word=
  if take_request "$host_request" 0;then echo "RESIDENT_HOST_REQUEST $request_word";host_word=$request_word;else host_word=;fi
  if take_request "$app_request" 10000;then echo "RESIDENT_LAUNCHER_REQUEST $request_word";app_word=$request_word;else app_word=;fi
  if [ -e "$base/resident-v197-shutdown-request" ];then rm -f "$base/resident-v197-shutdown-request";host_word=shutdown;fi
  case "$app_word" in
   set-*) tune_set "${app_word#set-}";app_word=;;
   light-*) light_set "${app_word#light-}";app_word=;;
   wifi-off|wifi-on) wifi_run "${app_word#wifi-}";wifi_auto_offed=0;app_word=;;
   netprompt-offline) read -r nu nrest < /proc/uptime;nu=${nu%.*};prompt_quiet_until=$((nu+600));wifi_auto_offed=0;echo RESIDENT_NET_PROMPT_OFFLINE;plog_event "NET_PROMPT_OFFLINE" || :;app_word=;;
   # From the panel: back to the book, then a full refresh of it, or a suspend
   # as by a short power press (the book in front again on wake).
   panel-refresh) if helper_request helper-resume;then nap 1.5;rm -f "$root/lab/interactive-refresh-request.tmp";printf 'refresh\n' > "$root/lab/interactive-refresh-request.tmp" && chmod 0400 "$root/lab/interactive-refresh-request.tmp" && mv "$root/lab/interactive-refresh-request.tmp" "$root/lab/interactive-refresh-request";fi;app_word=;;
   panel-suspend) helper_request helper-resume || :;nap 1;printf 'reason=power-suspend\n' > "$root/lab/interactive-session-finish";app_word=;;
   # From the panel over the book (PanelActivity), which closes itself first.
   refresh-after) nap 1;rm -f "$root/lab/interactive-refresh-request.tmp";printf 'refresh\n' > "$root/lab/interactive-refresh-request.tmp" && chmod 0400 "$root/lab/interactive-refresh-request.tmp" && mv "$root/lab/interactive-refresh-request.tmp" "$root/lab/interactive-refresh-request";app_word=;;
   suspend-after) nap 0.5;printf 'reason=power-suspend\n' > "$root/lab/interactive-session-finish";app_word=;;
   restart|compile) relaunch_start "$app_word" && app_word=shutdown || app_word=;;
  esac
  if [ "$host_word" = shutdown ] || [ "$app_word" = shutdown ];then
   [ "$mode" != foreground ] || foreground_leave || :
   echo RESIDENT_SHUTDOWN_REQUESTED;return 0
  fi
  if [ "$mode" = foreground ] && [ -e "$root/lab/interactive-panel-request" ];then
   rm -f "$root/lab/interactive-panel-request"
   if [ ! -e "$marker_dir/weread-starting" ];then open_panel;helper_request helper-home || echo RESIDENT_OPEN_PANEL_HOME_FAILED;fi
  fi
  if [ "$mode" = foreground ];then
   [ "$app_word" != open-weread ] || open_weread
   if [ "$app_word" = resume-weread ] && [ -f "$marker_dir/weread-verified" ];then
    helper_request helper-resume || open_weread
   fi
   if [ "$app_word" = background ] || [ -e "$root/lab/interactive-session-finish" ];then
    finish_reason=
    if [ -f "$root/lab/interactive-session-finish" ] && [ ! -L "$root/lab/interactive-session-finish" ];then
     read -r finish_reason < "$root/lab/interactive-session-finish" || :
    fi
    background_enter "$finish_reason" || return $?
   else
    kill -0 "$bridge_pid" 2>/dev/null || { echo RESIDENT_DISPLAY_PROCESS_EXITED;wait "$bridge_pid" 2>/dev/null || :;bridge_pid=;resume_reader;return 118; }
    kill -0 "$touch_java_pid" 2>/dev/null || { echo RESIDENT_INPUT_PROCESS_EXITED;return 118; }
    if ! kill -0 "$touch_pid" 2>/dev/null;then
     # The forwarder ends by itself only at its 12 h limit or on an input error.
     wait "$touch_pid" 2>/dev/null || :;touch_pid=;cat "$root/lab/native-resolution/touch-forward.log";background_enter || return $?
    fi
   fi
  elif [ "$host_word" = foreground ];then
   foreground_enter || return $?
  elif [ "$host_word" = tuning ];then
   foreground_enter || return $?
   open_tuning;helper_request helper-home || echo RESIDENT_OPEN_TUNING_HOME_FAILED
  fi
  if [ "$mode" != background ];then nap 0.5
  elif [ -e "$base/resident-v197/bgquiet-disabled" ];then nap 1
  else
   sleep 10 & bg_sleep=$!
   [ -e "$host_request" ] || [ -e "$base/resident-v197-shutdown-request" ] || wait "$bg_sleep" 2>/dev/null || :
   kill "$bg_sleep" 2>/dev/null || :;wait "$bg_sleep" 2>/dev/null || :
  fi
 done
}
