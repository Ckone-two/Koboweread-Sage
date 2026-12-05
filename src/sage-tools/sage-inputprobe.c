// SPDX-License-Identifier: GPL-3.0-or-later
/* sage-inputprobe: read-only input sampling for the Kobo Sage (M4a).
 * Prints the Elan touchscreen axes, the gpio-keys key bits, then for SECONDS
 * seconds records finger contacts (raw and mapped through the Sage
 * kobo_touch_map to Android 720x960 pixels), pen slots, keys and the kx122
 * orientation reports (EV_MSC/MSC_RAW on gpio-keys).
 * The touchscreen and keys are grabbed (EVIOCGRAB) while sampling so KOReader
 * does not act on the taps; the grab ends with the program (also on SIGTERM
 * or a crash, since it is tied to the file descriptors). Nothing is written.
 * Usage: sage-inputprobe [SECONDS]   (default 60, at most 180)
 */
#include "../libra2-prototype/device-profile.h"
#if defined(KOBO_TARGET_SAGE) && !defined(KOBO_PROFILE_HAS_SAGE)
#error "KOBO_TARGET_SAGE build picked up a device-profile.h without the Sage branch"
#endif
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t stopped;
static void on_signal(int s){(void)s;stopped=1;}
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
static int ends_with(const char *n,const char *s){size_t a=strlen(n),b=strlen(s);return a>=b&&!strcmp(n+a-b,s);}
static int open_by_name(const char *want,int suffix,char *found,size_t size){
 for(int i=0;i<32;i++){
  char path[32],name[128]={0};snprintf(path,sizeof path,"/dev/input/event%d",i);
  int fd=open(path,O_RDONLY|O_NONBLOCK|O_CLOEXEC);if(fd<0)continue;
  if(ioctl(fd,EVIOCGNAME(sizeof name-1),name)>=0&&(suffix?ends_with(name,want):!strcmp(name,want))){
   snprintf(found,size,"%s (%s)",name,path);return fd;}
  close(fd);
 }
 return -1;
}
#define BIT(bits,c) (((bits)[(c)/(8*sizeof(long))]>>((c)%(8*sizeof(long))))&1)
static void axis(int fd,int code,const char *name){
 struct input_absinfo a;
 if(ioctl(fd,EVIOCGABS(code),&a)==0)printf("SAGE_INPUT_AXIS %s min=%d max=%d res=%d value=%d\n",name,a.minimum,a.maximum,a.resolution,a.value);
 else printf("SAGE_INPUT_AXIS %s absent\n",name);
}

int main(int argc,char **argv){
 long seconds=argc>1?strtol(argv[1],NULL,10):60;
 if(seconds<5||seconds>180){fprintf(stderr,"seconds 5..180\n");return 2;}
 setvbuf(stdout,NULL,_IOLBF,0);
 char tname[200]={0},kname[200]={0};
 int tfd=open_by_name(KOBO_TOUCH_NAME,0,tname,sizeof tname);
 int kfd=open_by_name(":gpio-keys",1,kname,sizeof kname);
 if(tfd<0||kfd<0){printf("SAGE_INPUT_MISSING touch=%d keys=%d\n",tfd>=0,kfd>=0);return 3;}
 printf("SAGE_INPUT_TOUCH %s\nSAGE_INPUT_KEYS %s\n",tname,kname);
 axis(tfd,ABS_MT_POSITION_X,"MT_X");axis(tfd,ABS_MT_POSITION_Y,"MT_Y");axis(tfd,ABS_MT_SLOT,"MT_SLOT");
 axis(tfd,ABS_MT_TOOL_TYPE,"MT_TOOL_TYPE");axis(tfd,ABS_MT_DISTANCE,"MT_DISTANCE");axis(tfd,ABS_MT_PRESSURE,"MT_PRESSURE");
 printf("SAGE_INPUT_PROFILE expect MT_X max=%d MT_Y max=%d map=x=(%d-rawY)/%d,y=rawX/%d\n",KOBO_TOUCH_MAX_X,KOBO_TOUCH_MAX_Y,KOBO_TOUCH_MAX_Y,KOBO_FB_SCALE,KOBO_FB_SCALE);
 unsigned long kb[(KEY_MAX+8*sizeof(long))/(8*sizeof(long))]={0};
 if(ioctl(kfd,EVIOCGBIT(EV_KEY,sizeof kb),kb)>=0){
  printf("SAGE_INPUT_KEYCODES");for(int c=0;c<KEY_MAX;c++)if(BIT(kb,c))printf(" %d",c);printf("\n");}
 signal(SIGINT,on_signal);signal(SIGTERM,on_signal);signal(SIGHUP,on_signal);
 if(ioctl(tfd,EVIOCGRAB,1)<0||ioctl(kfd,EVIOCGRAB,1)<0){printf("SAGE_INPUT_GRAB_FAILED errno=%d\n",errno);return 4;}
 printf("SAGE_INPUT_SAMPLING seconds=%ld (touch and keys grabbed; KOReader does not see them)\n",seconds);
 int slot=0,x[10]={0},y[10]={0},tool[10]={0};unsigned active=0,was=0;double t0=now(),end=t0+seconds;
 unsigned contacts=0,keys=0,gyro=0,pens=0;
 while(!stopped&&now()<end){
  struct pollfd p[2]={{.fd=tfd,.events=POLLIN},{.fd=kfd,.events=POLLIN}};
  if(poll(p,2,200)<=0)continue;
  struct input_event ev[64];ssize_t n;
  if(p[1].revents&POLLIN)while((n=read(kfd,ev,sizeof ev))>0)for(size_t i=0;i<(size_t)n/sizeof *ev;i++){
   if(ev[i].type==EV_KEY){keys++;printf("SAGE_INPUT_KEY t=%.2f code=%d value=%d\n",now()-t0,ev[i].code,ev[i].value);}
   else if(ev[i].type==EV_MSC&&ev[i].code==MSC_RAW){gyro++;printf("SAGE_INPUT_GYRO t=%.2f msc_raw=0x%x\n",now()-t0,ev[i].value);}
  }
  if(p[0].revents&POLLIN)while((n=read(tfd,ev,sizeof ev))>0)for(size_t i=0;i<(size_t)n/sizeof *ev;i++){
   struct input_event *e=&ev[i];
   if(e->type==EV_ABS){
    if(e->code==ABS_MT_SLOT&&e->value>=0&&e->value<10)slot=e->value;
    else if(e->code==ABS_MT_TRACKING_ID){if(e->value<0)active&=~(1u<<slot);else active|=1u<<slot;}
    else if(e->code==ABS_MT_POSITION_X)x[slot]=e->value;
    else if(e->code==ABS_MT_POSITION_Y)y[slot]=e->value;
    else if(e->code==ABS_MT_TOOL_TYPE)tool[slot]=e->value;
   }else if(e->type==EV_SYN&&e->code==SYN_DROPPED)printf("SAGE_INPUT_SYN_DROPPED\n");
   else if(e->type==EV_SYN&&e->code==SYN_REPORT){
    for(int s=0;s<10;s++){
     unsigned b=1u<<s;int on=!!(active&b),before=!!(was&b);
     if(on==before)continue;
     int ax=-1,ay=-1;kobo_touch_map(x[s],y[s],&ax,&ay);
     const char *kind=tool[s]==MT_TOOL_PEN?"pen":"finger";
     if(on){if(tool[s]==MT_TOOL_PEN)pens++;else contacts++;}
     printf("SAGE_INPUT_%s t=%.2f slot=%d tool=%s raw=%d,%d android=%d,%d\n",on?"DOWN":"UP",now()-t0,s,kind,x[s],y[s],ax,ay);
    }
    was=active;
   }
  }
 }
 ioctl(tfd,EVIOCGRAB,0);ioctl(kfd,EVIOCGRAB,0);close(tfd);close(kfd);
 printf("SAGE_INPUT_DONE contacts=%u pens=%u keys=%u gyro=%u\n",contacts,pens,keys,gyro);
 return 0;
}
