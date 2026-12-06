#!/usr/bin/perl
# SPDX-License-Identifier: GPL-3.0-or-later
# Koboweread-Sage: turn Codex's installation-prototype/property-server.c (built with
# KOBO_LIBRA2_NATIVE, which fixes ro.sf.lcd_density=320) into a build that reads the
# density from /data/local/tmp/kobo-lcd-density (inside the chroot; 100..480), and
# falls back to 320 when the file is missing or not a plain number in range.
# It also loads /data/local/tmp/kobo-session.prop after build.prop (see below).
# Usage: perl -0 property-server-density.pl < property-server.c > property-server-density.c
use strict;use warnings;
local $/;my $s=<STDIN>;
my $old='if(__system_property_add("ro.sf.lcd_density",strlen("ro.sf.lcd_density"),"320",3)!=0){puts("NATIVE_DENSITY_PROPERTY_FAILED");exit(7);}'."\n".' puts("NATIVE_DENSITY_PROPERTY_READY dpi=320");';
my $new='if(__system_property_add("ro.sf.lcd_density",strlen("ro.sf.lcd_density"),kobo_density(),strlen(kobo_density()))!=0){puts("NATIVE_DENSITY_PROPERTY_FAILED");exit(7);}'."\n".' printf("NATIVE_DENSITY_PROPERTY_READY dpi=%s source=%s\n",kobo_density(),kobo_density_source);';
my $n=($s=~s/\Q$old\E/$new/);
die "density call not found\n" unless $n==1;
my $fn=<<'C';
static char kobo_dpi[4]={'3','2','0',0};
static const char *kobo_density_source="default";
static int kobo_density_read;
static const char *kobo_density(void){
 if(kobo_density_read)return kobo_dpi;
 kobo_density_read=1;
 void *f=fopen("/data/local/tmp/kobo-lcd-density","r");if(!f)return kobo_dpi;
 char b[16];
 if(fgets(b,sizeof b,f)){
  int v=0,i=0;while(i<3&&b[i]>='0'&&b[i]<='9'){v=v*10+(b[i]-'0');i++;}
  if(i==3&&(b[3]==0||b[3]=='\n')&&v>=100&&v<=480){kobo_dpi[0]=b[0];kobo_dpi[1]=b[1];kobo_dpi[2]=b[2];kobo_density_source="file";}
  else kobo_density_source="invalid-file";
 }
 fclose(f);return kobo_dpi;
}
C
$n=($s=~s/(static unsigned loaded;)/$fn$1/);
die "anchor not found\n" unless $n==1;
# 2026-12-06: also load /data/local/tmp/kobo-session.prop (written by the session
# script before this server starts, e.g. persist.sys.timezone from the Kobo
# settings: the image has no setprop to set it afterwards). Missing file = nothing.
$n=($s=~s|load\("/default.prop"\);load\("/system/build.prop"\);|load("/default.prop");load("/system/build.prop");load("/data/local/tmp/kobo-session.prop");|);
die "load anchor not found\n" unless $n==1;
print $s;
