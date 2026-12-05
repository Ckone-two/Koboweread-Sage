#!/usr/bin/perl
# SPDX-License-Identifier: GPL-3.0-or-later
# Koboweread-Sage: the session's display check (Codex's libra2-prototype/NativeResolutionCheck.java)
# for a host-chosen density: 720x960 (or 1440x1920 when the session wrote that to
# data/local/tmp/kobo-display-size, the native set of M5 3), and densityDpi equal to
# ro.sf.lcd_density (100..480) instead of the fixed 320. Bound together with property-server-density.so; the check runs
# as a system process, so a failed assertion takes the framework down with it.
# Usage: perl -0 native-check-density.pl < NativeResolutionCheck.java > NativeResolutionCheck.java
use strict;use warnings;
local $/;my $s=<STDIN>;
my $n;
$n=($s=~s/(String density=\(String\)[^\n]*?"ro\.sf\.lcd_density"\);)/$1\n  int kd;try{kd=Integer.parseInt(density);}catch(NumberFormatException e){kd=-1;}\n  int ew=720,eh=960;try(java.io.BufferedReader br=new java.io.BufferedReader(new java.io.FileReader("\/data\/local\/tmp\/kobo-display-size"))){if("1440x1920".equals(br.readLine())){ew=1440;eh=1920;}}catch(java.io.IOException e){}/);
die "density line not found\n" unless $n==1;
my $old='size.x!=1264 || size.y!=1680 || metrics.densityDpi!=320 || Math.abs(metrics.density-2.0f)>.001 || !"320".equals(density)';
my $new='size.x!=ew || size.y!=eh || kd<100 || kd>480 || metrics.densityDpi!=kd || Math.abs(metrics.density-kd/160f)>.001';
$n=($s=~s/\Q$old\E/$new/);die "condition not found\n" unless $n==1;
$n=($s=~s/System\.out\.println\("LIBRA2_NATIVE_DISPLAY_CHECK_PASSED size=1264x1680 dpi=320 equivalent_dp=632x840"\);/System.out.println("SAGE_NATIVE_DISPLAY_CHECK_PASSED size="+ew+"x"+eh+" dpi="+kd+" equivalent_dp="+(ew*160\/kd)+"x"+(eh*160\/kd));/);
die "message not found\n" unless $n==1;
print $s;
