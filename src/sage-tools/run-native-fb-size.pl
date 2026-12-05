#!/usr/bin/perl
# SPDX-License-Identifier: GPL-3.0-or-later
# Koboweread-Sage: the virtual framebuffer file in run-native-weread-resident.sh, sized at
# session start instead of Libra's fixed 1264x1680 (5056 bytes x 3360 rows): two halves of
# 960 rows at 720*4 bytes, or of 1920 rows at 1440*4 when the session chose the native set
# (M5 3: data/local/tmp/kobo-display-size holds 1440x1920).
# Usage: perl -0 run-native-fb-size.pl < run-native-weread-resident.sh > out
use strict;use warnings;
local $/;my $s=<STDIN>;my $n;
my $ram='if [ ! -e /mnt/onboard/.adds/kobo-android-lab/fast-v197/ramfb-disabled ];then';
$n=($s=~s/^\Q$ram\E$/# Kobo Sage: 720x960, or 1440x1920 for the native set (M5 3).\nkobo_fb_line=2880;kobo_fb_rows=1920\n[ "\$(cat "\$root\/data\/local\/tmp\/kobo-display-size" 2>\/dev\/null)" != 1440x1920 ] || { kobo_fb_line=5760;kobo_fb_rows=3840; }\n$ram/m);
die "ramfb block not found\n" unless $n==1;
$n=($s=~s/bs=5056 count=3360/bs=\$kobo_fb_line count=\$kobo_fb_rows/g);die "fill not found\n" unless $n==1;
$n=($s=~s/bs=5056 seek=3360/bs=\$kobo_fb_line seek=\$kobo_fb_rows/g);die "sparse not found\n" unless $n==1;
$n=($s=~s/pixel_buffer_bytes=16988160/pixel_buffer_bytes=\$((kobo_fb_line*kobo_fb_rows))/g);die "message not found\n" unless $n==1;
die "Libra size left\n" if $s=~/5056|16988160/;
print $s;
