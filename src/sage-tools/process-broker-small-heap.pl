#!/usr/bin/perl
# SPDX-License-Identifier: GPL-3.0-or-later
# Koboweread-Sage (M5 3, 2026-12-05): the process broker for the native 1440x1920 set.
# The launcher (com.kobo.lab.smoke) is started with libkobo_vm.so only, so the
# jit-config shim's smaller heap (kobo-small-heap) never reached it and its 128m ART heap
# reservation was refused (blank launcher). With /data/local/tmp/kobo-small-heap the
# launcher also preloads /lab/libkobo_jit_config.so (only its heap settings apply to uid 10000).
# A command-line -Xmx would not do: AndroidRuntime appends dalvik.vm.heapsize after it.
# Usage: perl -0 process-broker-small-heap.pl < process-broker.c > out.c
use strict;use warnings;
local $/;my $s=<STDIN>;my $n;
my $old='  if(setenv("LD_PRELOAD",preload,1)<0)goto fail;';
$n=($s=~s/^\Q$old\E$/  if(!strcmp(name,"com.kobo.lab.smoke")&&access("\/data\/local\/tmp\/kobo-small-heap",F_OK)==0){preload="\/lab\/libkobo_jit_config.so:\/lab\/libkobo_vm.so";printf("SAGE_LAUNCHER_SMALL_HEAP_PRELOAD\\n");fflush(stdout);}\n$old/m);
die "preload line not found\n" unless $n==1;
print $s;
