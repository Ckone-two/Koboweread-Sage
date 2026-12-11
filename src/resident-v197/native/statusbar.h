// SPDX-License-Identifier: GPL-3.0-or-later
/* Reading status bar (Kobo Sage, 2026-12-10): the time and the battery in the
 * top right corner of the picture, on the line of WeRead's chapter title.
 * Drawn into the frame by the display bridge, and only where that corner of
 * Android's own frame is blank paper, so it never covers anything (the
 * bookshelf's buttons, the control panel, a long chapter title). Repainted
 * once a minute as a small partial update. Off: fast-v197/statusbar-disabled. */
#ifndef KOBO_STATUSBAR_H
#define KOBO_STATUSBAR_H
#include <stdio.h>
#include <string.h>
#include <time.h>
#include "statusbar-glyphs.h"
#define SB_RIGHT 1360            /* WeRead's right text margin */
#define SB_TOP 78                /* glyph box top; baseline at SB_TOP+32 (title baseline) */
#define SB_LEFT (SB_RIGHT-280)   /* widest text "23:59  [bat] 100%" fits right of this */
#define SB_BOTTOM (SB_TOP+SB_GLYPH_H+8)
#define SB_INK 0x16
#define SB_BATTERY "/tmp/kobo-android-runtime/data/local/tmp/kobo-resident/battery"
struct statusbar{int enabled,drawn,minute;};
static int sb_minute(void){time_t t=time(NULL);struct tm tm;localtime_r(&t,&tm);return tm.tm_yday*1440+tm.tm_hour*60+tm.tm_min;}
static int sb_blank(const unsigned char *gray,int width){
 for(int y=SB_TOP-8;y<SB_BOTTOM;y++){const unsigned char *r=gray+(size_t)y*width;for(int x=SB_LEFT-8;x<SB_RIGHT+8;x++)if(r[x]<0xF0)return 0;}
 return 1;
}
static void sb_put(unsigned char *gray,int width,int x,int y,int a){
 unsigned char *p=gray+(size_t)y*width+x;*p=(unsigned char)((*p*(255-a)+SB_INK*a)/255);
}
static const struct sb_glyph *sb_find(char c){for(size_t i=0;i<sizeof sb_glyphs/sizeof sb_glyphs[0];i++)if(sb_glyphs[i].c==c)return &sb_glyphs[i];return 0;}
static int sb_text_width(const char *s){int w=0;for(;*s;s++){const struct sb_glyph *g=sb_find(*s);w+=g?g->advance:10;}return w;}
static int sb_text(unsigned char *gray,int width,int x,const char *s){
 for(;*s;s++){const struct sb_glyph *g=sb_find(*s);if(!g){x+=10;continue;}
  for(int y=0;y<SB_GLYPH_H;y++)for(int i=0;i<g->width;i++){int a=g->alpha[y*g->width+i];if(a)sb_put(gray,width,x+i,SB_TOP+y,a);}
  x+=g->advance;}
 return x;
}
/* Battery: a 40x20 outline with a nub, filled to the level; centred on the digits. */
#define SB_BAT_W 44
static void sb_battery(unsigned char *gray,int width,int x,int level){
 int top=SB_TOP+11,h=20,w=40;
 for(int y=top;y<top+h;y++)for(int i=0;i<w;i++){
  int edge=y<top+2||y>=top+h-2||i<2||i>=w-2;
  int fill=y>=top+4&&y<top+h-4&&i>=4&&i<4+(w-8)*level/100;
  if(edge||fill)sb_put(gray,width,x+i,y,255);
 }
 for(int y=top+6;y<top+h-6;y++)for(int i=w;i<w+3;i++)sb_put(gray,width,x+i,y,255);
}
static int sb_level(void){
 FILE *f=fopen(SB_BATTERY,"r");if(!f)return -1;
 char key[32];int v=-1,level=-1;
 while(fscanf(f,"%31s",key)==1){if(!strcmp(key,"capacity")&&fscanf(f,"%d",&v)==1)level=v;else{int c;while((c=fgetc(f))!=EOF&&c!='\n');}}
 fclose(f);return level<0?-1:level>100?100:level;
}
/* Draw into this frame if its corner is blank; returns 1 if drawn. */
static int sb_compose(struct statusbar *sb,unsigned char *gray,int width){
 sb->drawn=0;
 if(!sb->enabled || !sb_blank(gray,width))return 0;
 time_t t=time(NULL);struct tm tm;localtime_r(&t,&tm);
 char clock[8],pct[8];snprintf(clock,sizeof clock,"%02d:%02d",tm.tm_hour,tm.tm_min);
 int level=sb_level();
 int w=sb_text_width(clock);
 if(level>=0){snprintf(pct,sizeof pct,"%d%%",level);w+=28+SB_BAT_W+8+sb_text_width(pct);}
 int x=SB_RIGHT-w;
 x=sb_text(gray,width,x,clock);
 if(level>=0){x+=28;sb_battery(gray,width,x,level);x+=SB_BAT_W+8;sb_text(gray,width,x,pct);}
 sb->drawn=1;sb->minute=tm.tm_yday*1440+tm.tm_hour*60+tm.tm_min;return 1;
}
#endif
