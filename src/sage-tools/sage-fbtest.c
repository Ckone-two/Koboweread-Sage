// SPDX-License-Identifier: GPL-3.0-or-later
/* sage-fbtest: first on-screen test for the Kobo Sage display path (M3).
 * Uses exactly the bridge's path: an 8-bit gray image at the Android size
 * (KOBO_FB_WIDTH x KOBO_FB_HEIGHT), scaled by KOBO_FB_SCALE, sent with
 * fbink_print_raw_data. Checks orientation, gray levels, fine detail and the
 * time of GC16 / REAGL / DU updates. Does not pause KOReader and does not
 * dump/restore (impossible on sunxi); KOReader's screen is covered until it
 * repaints (e.g. sleep and wake).
 * Usage: sage-fbtest [all|state]
 */
#include "fbink.h"
#include "../libra2-prototype/device-profile.h"
#if defined(KOBO_TARGET_SAGE) && !defined(KOBO_PROFILE_HAS_SAGE)
#error "KOBO_TARGET_SAGE build picked up a device-profile.h without the Sage branch"
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define W KOBO_FB_WIDTH
#define H KOBO_FB_HEIGHT
#define S KOBO_FB_SCALE

static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
static void rect(unsigned char *g,int x,int y,int w,int h,unsigned char v){
 for(int j=y;j<y+h&&j<H;j++)for(int i=x;i<x+w&&i<W;i++)if(i>=0&&j>=0)g[j*W+i]=v;}
static void scale(const unsigned char *g,unsigned char *o){
 for(int y=0;y<H;y++)for(int x=0;x<W;x++){unsigned char v=g[y*W+x];
  for(int dy=0;dy<S;dy++)for(int dx=0;dx<S;dx++)o[(y*S+dy)*(W*S)+x*S+dx]=v;}}
static const char *wname(int m){
 switch(m){case WFM_GC16:return "GC16";case WFM_REAGL:return "REAGL";case WFM_DU:return "DU";case WFM_GL16:return "GL16";default:return "?";}}
/* One update: send a w x h region (already at physical scale) and wait. */
static int push(int fb,FBInkConfig *c,const unsigned char *data,int w,int h,int x,int y,int wfm,int flash,const char *what){
 c->wfm_mode=wfm;c->is_flashing=flash;
 double t0=now();
 int rc=fbink_print_raw_data(fb,(unsigned char *)data,w,h,(size_t)w*h,(short)x,(short)y,c);
 double t1=now();
 int wr=rc<0?rc:fbink_wait_for_complete(fb,LAST_MARKER);
 double t2=now();
 printf("SAGE_FBTEST_UPDATE what=%s wfm=%s flash=%d region=%d,%d,%dx%d rc=%d wait_rc=%d submit_ms=%.1f total_ms=%.1f\n",
  what,wname(wfm),flash,x,y,w,h,rc,wr,(t1-t0)*1000,(t2-t0)*1000);
 return rc<0?rc:wr;
}

int main(int argc,char **argv){
 const char *mode=argc>1?argv[1]:"all";
#ifdef KOBO_TARGET_SAGE
 setenv("FBINK_FORCE_ROTA","0",0);   /* same as the bridge; env overrides */
#endif
 FBInkConfig cfg={0};cfg.is_quiet=true;cfg.ignore_alpha=true;
 int fb=fbink_open();if(fb<0){puts("SAGE_FBTEST_OPEN_FAILED");return 2;}
 if(fbink_init(fb,&cfg)<0){puts("SAGE_FBTEST_INIT_FAILED");return 3;}
 FBInkState st={0};fbink_get_state(&cfg,&st);
 printf("SAGE_FBTEST_STATE device=%s id=%u screen=%ux%u view=%ux%u bpp=%u sunxi=%d force_rota=%d current_rota=%u profile=%dx%dx%d env_rota=%s\n",
  st.device_name,(unsigned)st.device_id,st.screen_width,st.screen_height,st.view_width,st.view_height,st.bpp,
  st.is_sunxi,(int)st.sunxi_force_rota,(unsigned)st.current_rota,W,H,S,getenv("FBINK_FORCE_ROTA")?getenv("FBINK_FORCE_ROTA"):"-");
 if(st.screen_width!=W*S||st.screen_height!=H*S){printf("SAGE_FBTEST_GEOMETRY_MISMATCH\n");fbink_close(fb);return 4;}
 if(!strcmp(mode,"state")){fbink_close(fb);return 0;}

 unsigned char *g=malloc(W*H),*o=malloc(W*S*H*S);
 if(!g||!o)return 5;
 /* Test image (Android-size coordinates). */
 memset(g,255,W*H);
 for(int i=0;i<16;i++)rect(g,i*W/16,120,W/16+1,120,(unsigned char)(i*17));      /* 16 gray steps */
 for(int x=40;x<W-40;x+=4)rect(g,x,280,1,80,0);                                 /* 1px lines, 3px gap */
 for(int x=40;x<W-40;x+=8)rect(g,x,380,2,80,0);                                 /* 2px lines */
 for(int y=480;y<640;y+=8)for(int x=40;x<W-40;x+=8)if(((x/8)+(y/8))&1)rect(g,x,y,8,8,0); /* checker */
 for(int y=660;y<800;y++){int x=40+(y-660)*(W-80)/140;rect(g,x,y,2,1,0);}       /* diagonal */
 rect(g,0,0,80,80,0);           /* top-left: big block */
 rect(g,W-40,0,40,40,0);        /* top-right: medium */
 rect(g,0,H-20,20,20,0);        /* bottom-left: small */
 rect(g,W-10,H-10,10,10,0);     /* bottom-right: tiny */
 scale(g,o);
 int rc=push(fb,&cfg,o,W*S,H*S,0,0,WFM_GC16,1,"full-pattern");
 /* Label the top so the orientation is obvious (FBInk's own font, physical scale). */
 FBInkConfig t=cfg;t.row=1;t.halign=CENTER;t.fontmult=4;t.wfm_mode=WFM_GC16;t.is_quiet=true;
 fbink_print(fb,"TOP  (Sage M3 test)",&t);fbink_wait_for_complete(fb,LAST_MARKER);
 t.row=-2;t.fontmult=3;fbink_print(fb,"bottom",&t);fbink_wait_for_complete(fb,LAST_MARKER);
 /* Partial updates: a box moving along the lower area, three waveforms. */
 const int bw=120*S,bh=80*S;unsigned char *box=malloc(bw*bh),*white=malloc(bw*bh);
 memset(box,0,bw*bh);memset(white,255,bw*bh);
 int waves[]={WFM_REAGL,WFM_DU,WFM_GL16};
 for(int k=0;k<3;k++)for(int step=0;step<4;step++){
  int x=(40+step*150)*S,y=840*S;               /* physical coordinates, below the diagonal */
  rc|=push(fb,&cfg,box,bw,bh,x,y,waves[k],0,"box-on");
  rc|=push(fb,&cfg,white,bw,bh,x,y,waves[k],0,"box-off");
 }
 /* Final full refresh, the way the bridge does it periodically. */
 rc|=push(fb,&cfg,o,W*S,H*S,0,0,WFM_GC16,1,"full-final");
 t.row=1;t.fontmult=4;fbink_print(fb,"TOP  (Sage M3 test done)",&t);fbink_wait_for_complete(fb,LAST_MARKER);
 free(box);free(white);free(g);free(o);fbink_close(fb);
 printf("SAGE_FBTEST_DONE rc=%d\n",rc);
 return rc<0?6:0;
}
