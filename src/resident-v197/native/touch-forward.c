// SPDX-License-Identifier: GPL-3.0-or-later
#define _GNU_SOURCE
#include "../runtime-prototype/close-inherited-fds.h"
#include <linux/input.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <dirent.h>
#include <stdlib.h>
#include <unistd.h>
#define READER_EXE "/mnt/onboard/.adds/koreader/luajit"
#include "reader-identity.h"
#include "../launcher-prototype/handoff-prototype/reading-lease.h"
#include "../libra2-prototype/device-profile.h"
#if defined(KOBO_TARGET_SAGE) && !defined(KOBO_PROFILE_HAS_SAGE)
#error "KOBO_TARGET_SAGE build picked up a device-profile.h without the Sage branch"
#endif
#include "exit-hold.h"
#include "edge-light.h"
#include "rotate-follow.h"
#include "forma-buttons.h"
#include "../libra2-prototype/device-profile.h"
static volatile sig_atomic_t stopped;
/* Libra Colour (N428): the Elan panel's X axis runs the other way. KOReader's
 * Kobo_monza has touch_mirrored_y (screen y = 1679 - raw X) where the Libra 2
 * (Kobo_io) has none. Raw X is mirrored before kobo_touch_map. */
static int touch_mirror_y;
static int raw_x_mirror(int raw){return raw>=KOBO_TOUCH_MAX_X?0:KOBO_TOUCH_MAX_X-1-raw;}
static int model_is(const char *prefix){
 char b[16]={0};FILE *f=fopen("/mnt/onboard/.kobo/version","r");if(!f)return 0;
 int ok=fgets(b,sizeof(b),f)&&!strncmp(b,prefix,strlen(prefix));fclose(f);return ok;
}
#ifdef KOBO_TARGET_SAGE
static int keys_swapped;
#endif
static unsigned skipped_events;
static unsigned rejected_events;
#ifdef KOBO_TARGET_SAGE
/* Control panel (2026-12-10): opened as soon as the top swipe is recognised,
 * straight to the in-Android helper (a helper-panel request moved into
 * lab/resident, which the helper watches with inotify; it starts the
 * launcher's translucent PanelActivity over the book). */
static int panel_open(void){
 if(access("/tmp/kobo-android-runtime/data/local/tmp/kobo-resident/weread-starting",F_OK)==0)return -1;
 unlink("/tmp/kobo-android-runtime/lab/resident/helper-panel.result");
 FILE *f=fopen("/tmp/kobo-android-runtime/lab/resident/helper-panel.tf","w");if(!f)return -1;
 fputs("\n",f);if(fclose(f)!=0)return -1;
 return rename("/tmp/kobo-android-runtime/lab/resident/helper-panel.tf","/tmp/kobo-android-runtime/lab/resident/helper-panel");
}
#endif
static int request_control(const char *path,const char *reason){
 char temporary[256];if(snprintf(temporary,sizeof(temporary),"%s.%ld",path,(long)getpid())>=(int)sizeof(temporary))return -1;
 int fd=open(temporary,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0400);if(fd<0)return -1;
 size_t size=strlen(reason);int ok=write(fd,reason,size)==(ssize_t)size;if(close(fd)<0)ok=0;
 if(ok && link(temporary,path)<0){struct stat st;ok=errno==EEXIST && lstat(path,&st)==0 && S_ISREG(st.st_mode) && st.st_uid==0 && (st.st_mode&0777)==0400;}
 unlink(temporary);return ok?0:-1;
}
static void stop(int sig){(void)sig;stopped=1;}
/* Latency test hook (resident): a root-owned regular file test-page-key
 * (next) or test-page-key-previous acts as one page-key press through the
 * same packet and ack path. Returns the packet action, or 0. */
static int test_page_key(void){
 static const char *const paths[2]={"/tmp/kobo-android-runtime/lab/test-page-key","/tmp/kobo-android-runtime/lab/test-page-key-previous"};
 for(int i=0;i<2;i++){struct stat st;if(lstat(paths[i],&st)||!S_ISREG(st.st_mode)||st.st_uid!=0)continue;unlink(paths[i]);return i?4:5;}
 return 0;
}
/* Tap test hook (resident): a root-owned regular file test-tap holding "X Y"
 * (Android screen pixels) becomes one down/up tap through the gesture path. */
static int test_tap(int *x,int *y){
 static const char path[]="/tmp/kobo-android-runtime/lab/test-tap";
 struct stat st;if(lstat(path,&st)||!S_ISREG(st.st_mode)||st.st_uid!=0||st.st_size>32)return 0;
 FILE *f=fopen(path,"r");int ok=f&&fscanf(f,"%d %d",x,y)==2;if(f)fclose(f);unlink(path);
#ifdef KOBO_TARGET_SAGE
 return ok&&*x>=0&&*y>=0&&*x<KOBO_FB_WIDTH&&*y<KOBO_FB_HEIGHT;
#else
 return ok&&*x>=0&&*y>=0&&*x<1264&&*y<1680;
#endif
}
/* Swipe test hook (resident): a root-owned regular file test-swipe holding
 * "X0 Y0 X1 Y1 MS" (Android screen pixels) becomes one contact moving in a
 * straight line over MS milliseconds, fed through the same event path as the
 * touchscreen (a frame every 20 ms, then a release). */
struct test_swipe { int active,x0,y0,x1,y1,steps,step;double next; };
static int test_swipe_start(struct test_swipe *s){
 static const char path[]="/tmp/kobo-android-runtime/lab/test-swipe";
 struct stat st;if(lstat(path,&st)||!S_ISREG(st.st_mode)||st.st_uid!=0||st.st_size>64)return 0;
 FILE *f=fopen(path,"r");int ms=0,ok=f&&fscanf(f,"%d %d %d %d %d",&s->x0,&s->y0,&s->x1,&s->y1,&ms)==5;if(f)fclose(f);unlink(path);
 ok=ok&&s->x0>=0&&s->y0>=0&&s->x1>=0&&s->y1>=0&&s->x0<KOBO_FB_WIDTH&&s->x1<KOBO_FB_WIDTH&&s->y0<KOBO_FB_HEIGHT&&s->y1<KOBO_FB_HEIGHT&&ms>=0&&ms<=10000;
 if(!ok)return 0;
 s->active=1;s->step=0;s->steps=ms/20+1;s->next=0;return 1;
}
/* Raw Elan events for one step (inverse of kobo_touch_map); returns the count. */
static int test_swipe_frame(struct test_swipe *s,struct input_event *ev){
 int n=0;
#define TS_EV(t,c,v) do{memset(&ev[n],0,sizeof(ev[n]));ev[n].type=(t);ev[n].code=(c);ev[n].value=(v);n++;}while(0)
 if(s->step>s->steps){TS_EV(EV_ABS,ABS_MT_SLOT,0);TS_EV(EV_ABS,ABS_MT_TRACKING_ID,-1);TS_EV(EV_SYN,SYN_REPORT,0);s->active=0;return n;}
 int x=s->x0+(s->x1-s->x0)*s->step/s->steps,y=s->y0+(s->y1-s->y0)*s->step/s->steps;
 TS_EV(EV_ABS,ABS_MT_SLOT,0);
 if(!s->step)TS_EV(EV_ABS,ABS_MT_TRACKING_ID,4242);
#ifdef KOBO_TARGET_SAGE
 /* Inverse of the Sage kobo_touch_map: x=(MAX_Y-ry)/S, y=rx/S. */
 TS_EV(EV_ABS,ABS_MT_POSITION_X,y*KOBO_FB_SCALE);TS_EV(EV_ABS,ABS_MT_POSITION_Y,KOBO_TOUCH_MAX_Y-x*KOBO_FB_SCALE);TS_EV(EV_SYN,SYN_REPORT,0);
#else
 TS_EV(EV_ABS,ABS_MT_POSITION_X,touch_mirror_y?raw_x_mirror(y*KOBO_FB_SCALE):y*KOBO_FB_SCALE);TS_EV(EV_ABS,ABS_MT_POSITION_Y,x*KOBO_FB_SCALE);TS_EV(EV_SYN,SYN_REPORT,0);
#endif
#undef TS_EV
 s->step++;return n;
}
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
static int send_event(int fd,int action,int x,int y,unsigned *sequence){
 uint32_t words[]={htonl(0x4b545031),htonl(action),htonl(x),htonl(y),htonl(++*sequence)},reply;
 if(action==1 && access("/mnt/onboard/.adds/kobo-android-lab/fast-v197/ime-trace-enabled",F_OK)==0)
  printf("IME_LATENCY host_up_ms=%.0f seq=%u\n",now()*1000,*sequence);
 size_t offset=0;
 while(offset<sizeof(words)){
  ssize_t n=send(fd,(char*)words+offset,sizeof(words)-offset,MSG_NOSIGNAL);
  if(n<0 && errno==EINTR)continue;if(n<=0){fprintf(stderr,"HOST_TOUCH_SEND_FAILED action=%d serial=%u errno=%d closed=%d\n",action,*sequence,n<0?errno:0,n==0);return -1;}offset+=(size_t)n;
 }
 offset=0;while(offset<sizeof(reply)){
  ssize_t n=recv(fd,(char*)&reply+offset,sizeof(reply)-offset,0);
  if(n<0 && errno==EINTR)continue;if(n<=0){fprintf(stderr,"HOST_TOUCH_ACK_FAILED action=%d serial=%u errno=%d closed=%d\n",action,*sequence,n<0?errno:0,n==0);return -1;}offset+=(size_t)n;
 }
 if(ntohl(reply)==2){skipped_events++;return 2;}
 if(ntohl(reply)==3){rejected_events++;return 3;}
 if(ntohl(reply)!=1){fprintf(stderr,"HOST_TOUCH_ACK_REJECTED action=%d serial=%u\n",action,*sequence);return -1;}return 0;
}
/* Input devices by name, not by number: a firmware may add devices (4.38
 * adds uhid/hidraw, e.g. for Bluetooth page turners) and shift the numbers.
 * The callers still check the name, axes and keys of what this returns. */
/* The input helper acknowledges page keys only in the reader window. */
static void page_wipe_request(int previous){
 char request[64];
 snprintf(request,sizeof(request),"%c %.6f\n",previous?'p':'n',now());
 request_control("/tmp/kobo-android-runtime/lab/resident-page-wipe",request);
}
#ifdef KOBO_TARGET_SAGE
/* Kobo Sage: the keys are "soc@03000000:gpio-keys" (device-tree path prefix). */
#ifdef KOBO_TARGET_SAGE
/* Standby between page turns (Kobo Sage, 2026-12-07, experiment, off unless
 * KOBO_STANDBY_SECONDS is set). Tests 1-B/1-C: with the Wi-Fi module unloaded,
 * "standby" in /sys/power/state freezes Android cleanly and a page key wakes it
 * in ~25 ms of kernel resume. With the Wi-Fi up the 8821cs failed to resume
 * (sdio_enable_func -110, test 1-D), so this runs only while wlan0 is absent. */
static double boot_now(void){struct timespec t;clock_gettime(CLOCK_BOOTTIME,&t);return t.tv_sec+t.tv_nsec/1e9;}
static int write_text(const char *path,const char *text){
 int f=open(path,O_WRONLY|O_CLOEXEC);if(f<0)return -1;
 ssize_t n=write(f,text,strlen(text));close(f);return n==(ssize_t)strlen(text)?0:-1;
}
static int on_battery(void){
 char status[32];FILE *f=fopen("/sys/class/power_supply/battery/status","r");if(!f)return 0;
 int yes=fgets(status,sizeof(status),f) && !strcmp(status,"Discharging\n");fclose(f);return yes;
}
static int find_comm(const char *want){
 DIR *d=opendir("/proc");if(!d)return 0;struct dirent *e;int found=0;
 while(!found && (e=readdir(d))){
  if(e->d_name[0]<'1'||e->d_name[0]>'9')continue;
  char path[64],comm[32]={0};snprintf(path,sizeof(path),"/proc/%s/comm",e->d_name);
  FILE *f=fopen(path,"r");if(!f)continue;
  if(fgets(comm,sizeof(comm),f)){comm[strcspn(comm,"\n")]=0;if(!strcmp(comm,want))found=atoi(e->d_name);}
  fclose(f);
 }
 closedir(d);return found;
}
static long long proc_ticks(int pid){
 char path[64],line[512];snprintf(path,sizeof(path),"/proc/%d/stat",pid);
 FILE *f=fopen(path,"r");if(!f)return -1;
 long long ticks=-1;
 if(fgets(line,sizeof(line),f)){
  char *p=strrchr(line,')');unsigned long ut=0,st=0;
  if(p && sscanf(p+2,"%*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %lu %lu",&ut,&st)==2)ticks=(long long)ut+st;
 }
 fclose(f);return ticks;
}
/* Network prompt (2026-12-14, step B, fast-v197/wifi-auto-off): no standby
 * while WeRead is still looking up servers (the DNS proxy's log written in
 * the last 8 s). A download tapped with Wi-Fi off fails 3 lookups ~5 s after
 * the tap; standby 6 s after it froze resident-loop before it saw them, and
 * the connect prompt came only at the next touch, 90 s later. */
static int dns_hold;
static int dns_recent(void){
 struct stat st;if(!dns_hold||stat("/tmp/kobo-android-runtime/lab/dns-proxy.log",&st)!=0)return 0;
 time_t d=time(NULL)-st.st_mtime;return d>=-2&&d<8;
}
/* Seconds the system was in standby, or -1 when it did not go (a wakeup event
 * came first, or the kernel refused). An RTC alarm bounds it: the idle suspend
 * must still come on time. */
static double enter_standby(unsigned alarm){
 char count[32];int f=open("/sys/power/wakeup_count",O_RDONLY|O_CLOEXEC);if(f<0)return -1;
 ssize_t n=read(f,count,sizeof(count)-1);close(f);if(n<=0)return -1;count[n]=0;
 if(write_text("/sys/power/wakeup_count",count)<0)return -1;
 write_text("/sys/class/rtc/rtc0/wakealarm","0");
 char a[16];snprintf(a,sizeof(a),"+%u",alarm);if(write_text("/sys/class/rtc/rtc0/wakealarm",a)<0)return -1;
 struct timespec settle={0,90000000};nanosleep(&settle,NULL); // as KOReader on sunxi: let the panel settle
 double b0=boot_now();int r=write_text("/sys/power/state","standby");double b1=boot_now();
 write_text("/sys/class/rtc/rtc0/wakealarm","0");
 return r<0?-1:b1-b0;
}
#endif
static int name_ends_with(const char *name,const char *suffix){
 size_t n=strlen(name),s=strlen(suffix);return n>=s&&!strcmp(name+n-s,suffix);
}
static int open_input_suffix(const char *suffix,int flags){
 for(int i=0;i<32;i++){
  char path[32],name[128]={0};snprintf(path,sizeof(path),"/dev/input/event%d",i);
  int fd=open(path,flags|O_CLOEXEC|O_NOFOLLOW);if(fd<0)continue;
  if(ioctl(fd,EVIOCGNAME(sizeof(name)-1),name)>=0 && name_ends_with(name,suffix)){printf("HOST_INPUT_DEVICE name=%s path=%s\n",name,path);return fd;}
  close(fd);
 }
 return -1;
}
#endif
static int open_input_named(const char *want,int flags){
 for(int i=0;i<32;i++){
  char path[32],name[128]={0};snprintf(path,sizeof(path),"/dev/input/event%d",i);
  int fd=open(path,flags|O_CLOEXEC|O_NOFOLLOW);if(fd<0)continue;
  if(ioctl(fd,EVIOCGNAME(sizeof(name)-1),name)>=0 && !strcmp(name,want)){printf("HOST_INPUT_DEVICE name=%s path=%s\n",want,path);return fd;}
  close(fd);
 }
 return -1;
}
int main(int argc,char **argv){
 if((argc!=2 && argc!=3) || geteuid()!=0)return 2;
 // --resident: one foreground period of the resident launcher (up to 12 h).
 int resident=argc==3&&!strcmp(argv[2],"--resident");
 int long_session=resident||(argc==3&&!strcmp(argv[2],"--interactive-long"));
 int interactive=long_session || (argc==3&&!strcmp(argv[2],"--interactive"));
 int one_gesture=argc==3&&!strcmp(argv[2],"--one-gesture");if(argc==3&&!interactive&&!one_gesture)return 2;
 char *end;long seconds=strtol(argv[1],&end,10);if(*end || seconds<5 || seconds>(resident?43200:(long_session?1800:180)))return 2;
 if(close_inherited_fds()<0)return 3;setvbuf(stdout,NULL,_IOLBF,0);
 touch_mirror_y=model_is("N428");
 int independent=access(HANDOFF_LEASE,F_OK)==0;
 struct reader readers[2]={{0}};
 if((independent&&!reading_valid())||(!independent&&find_readers(readers,'T')<0)){
  fprintf(stderr,"HOST_TOUCH_OWNER_REJECTED independent=%d\n",independent);return 4;
 }
 printf("HOST_TOUCH_HANDOFF independent=%d\n",independent);
 int fd=open_input_named(KOBO_TOUCH_NAME,O_RDONLY|O_NONBLOCK);if(fd<0)return 5;
 char name[128]={0};struct input_absinfo ax,ay;
 if(ioctl(fd,EVIOCGNAME(sizeof(name)),name)<0 || strcmp(name,KOBO_TOUCH_NAME) ||
    ioctl(fd,EVIOCGABS(ABS_MT_POSITION_X),&ax)<0 || ioctl(fd,EVIOCGABS(ABS_MT_POSITION_Y),&ay)<0 ||
    ax.minimum!=0 || ax.maximum!=KOBO_TOUCH_MAX_X || ay.minimum!=0 || ay.maximum!=KOBO_TOUCH_MAX_Y)return 6;
 const char *path="/tmp/kobo-android-runtime/dev/socket/kobo_touch_probe";struct stat st;
 if(lstat(path,&st)<0 || !S_ISSOCK(st.st_mode) || st.st_uid!=0 || (st.st_mode&0777)!=0600)return 7;
 int sock=socket(AF_UNIX,SOCK_STREAM|SOCK_CLOEXEC,0);if(sock<0)return 8;
 struct sockaddr_un address={.sun_family=AF_UNIX};strcpy(address.sun_path,path);
 if(connect(sock,(struct sockaddr*)&address,sizeof(address))<0)return 9;
 struct ucred peer;socklen_t peer_size=sizeof(peer);
 if(getsockopt(sock,SOL_SOCKET,SO_PEERCRED,&peer,&peer_size)<0 || peer.uid!=0)return 10;
 struct timeval timeout={interactive?15:2,0};setsockopt(sock,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(sock,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
 signal(SIGINT,stop);signal(SIGTERM,stop);signal(SIGHUP,stop);signal(SIGPIPE,SIG_IGN);
 if(ioctl(fd,EVIOCGRAB,1)<0)return 11;
 unsigned long keys[(KEY_MAX+8*sizeof(long))/(8*sizeof(long))];memset(keys,0,sizeof(keys));
 if(ioctl(fd,EVIOCGKEY(sizeof(keys)),keys)<0){ioctl(fd,EVIOCGRAB,0);return 12;}
 int button=(keys[BTN_TOUCH/(8*sizeof(long))]>>(BTN_TOUCH%(8*sizeof(long))))&1;
 unsigned raw_events=0,blocked_frames=0,multi_frames=0;int initial_contact=button;
 int blocked=button,down=0,current=0,xraw=ax.value,yraw=ay.value,lastx=0,lasty=0,rc=0;unsigned mask=0,sequence=0,gestures=0;
#ifdef KOBO_TARGET_LIBRA2
 int slot=0;unsigned active_slots=0;
#endif
 int coords[16][2];for(int i=0;i<16;i++){coords[i][0]=xraw;coords[i][1]=yraw;}
#ifdef KOBO_TARGET_LIBRA2
 // Kernel may omit an unchanged slot selector or coordinate. Seed all slots,
 // and suppress contacts that were already held before taking ownership.
 struct input_absinfo selected;int tracking[11]={ABS_MT_TRACKING_ID};
 int slot_x[11]={ABS_MT_POSITION_X},slot_y[11]={ABS_MT_POSITION_Y};
 if(ioctl(fd,EVIOCGABS(ABS_MT_SLOT),&selected)<0 || selected.value<0 || selected.value>=10 ||
    ioctl(fd,EVIOCGMTSLOTS(sizeof(tracking)),tracking)<0 || ioctl(fd,EVIOCGMTSLOTS(sizeof(slot_x)),slot_x)<0 || ioctl(fd,EVIOCGMTSLOTS(sizeof(slot_y)),slot_y)<0){ioctl(fd,EVIOCGRAB,0);return 12;}
 slot=selected.value;
 for(int i=0;i<10;i++){coords[i][0]=slot_x[i+1];coords[i][1]=slot_y[i+1];if(tracking[i+1]>=0)active_slots|=1u<<i;}
#ifdef KOBO_TARGET_SAGE
 /* Kobo Sage: the Elan panel also reports the stylus as a slot (slot 0, the
  * first finger's) with ABS_MT_TOOL_TYPE=MT_TOOL_PEN: hovering with pressure
  * 0 and ABS_MT_DISTANCE 15, touching with a pressure. Without CONFIG_ANDROID_NTX
  * a hovering pen keeps the slot active. The panel at times reports a finger
  * as a pen (M5 2, 2026-12-05): those taps were lost while every pen slot was
  * dropped. resident-v197/pen-mode (Koboweread-Sage) chooses:
  *   contact (default, as KOReader on the Sage): a pen with pressure is a finger,
  *           a hovering pen is dropped;
  *   all:    every pen slot is a finger, hovering too (a Sage with no stylus);
  *   ignore: every pen slot is dropped (the M4 behaviour).
  * The first frames of each pen episode are logged (HOST_PEN_FRAME). */
 unsigned pen_slots=0,pen_frames=0,pen_pressed=0,pen_lines=0,pen_episodes=0,pen_episode_frames=0,pen_episode_pressed=0;
 int pen_mode=1;
 int tool[11]={ABS_MT_TOOL_TYPE},pressure[11]={ABS_MT_PRESSURE},distance[11]={ABS_MT_DISTANCE};
 if(ioctl(fd,EVIOCGMTSLOTS(sizeof(tool)),tool)>=0)
  for(int i=0;i<10;i++)if(tool[i+1]==MT_TOOL_PEN)pen_slots|=1u<<i;
 if(ioctl(fd,EVIOCGMTSLOTS(sizeof(pressure)),pressure)<0)for(int i=1;i<11;i++)pressure[i]=0;
 if(ioctl(fd,EVIOCGMTSLOTS(sizeof(distance)),distance)<0)for(int i=1;i<11;i++)distance[i]=-1;
 for(int i=0;i<10;i++)if(pressure[i+1]>0)pen_pressed|=1u<<i;
 {
  FILE *mode_file=fopen("/mnt/onboard/.adds/kobo-android-lab/resident-v197/pen-mode","r");
  char mode[16]={0};
  if(mode_file){if(fgets(mode,sizeof(mode),mode_file)){mode[strcspn(mode," \r\n")]=0;if(!strcmp(mode,"ignore"))pen_mode=0;else if(!strcmp(mode,"all"))pen_mode=2;}fclose(mode_file);}
 }
#endif
 if(active_slots){blocked=1;initial_contact=1;}
#endif
 // Declared before any goto cleanup: the cleanup path reads them.
 struct edge_light edge={0};struct test_swipe swipe={0};struct rotate_follow rot;rotate_init(&rot,resident);
 int key_fd=-1,pwr_fd=-1;struct forma_buttons physical_keys={0};unsigned page_keys=0,key_refreshes=0,key_exits=0,exit_holds=0;int key_refreshed=0,power_home=0;
 /* Koboweread-Sage (2026-12-06, after a night the battery ran flat with
  * Android in front): the forwarder holds gpio-keys, so KOReader never saw the
  * sleep cover (KEY 35, pressed = closed), and a closed cover on the screen
  * kept sending touches that reset the idle timer.
  *   cover:  closing it hands over to KOReader to suspend (reason=cover-suspend),
  *           as KOReader would; KOBO_SLEEP_COVER=ignore (KOReader's "ignore all
  *           sleepcover events", written by the plugin) keeps Android in front.
  *           While it is closed every touch is dropped and is not activity.
  *   power:  a short press suspends (reason=power-suspend); held 1 s or more,
  *           back to KOReader as before (reason=physical-keys).
  *   touch:  one contact held 120 s or more (something lying on the screen)
  *           is dropped and stops counting as activity.
  *   idle:   checked on every pass, not only when no event came for 100 ms.
  *   status: HOST_IDLE_STATUS once a minute, for the persistent log. */
 int cover_closed=0,cover_suspend=1,touch_stuck=0;double contact_since=0,power_began=0,next_status=0;unsigned cover_closes=0,stuck_contacts=0;
 {const char *cover=getenv("KOBO_SLEEP_COVER");if(cover && !strcmp(cover,"ignore"))cover_suspend=0;}
 (void)cover_suspend;(void)power_began;(void)cover_closes;(void)stuck_contacts; // used on the Sage only
#ifdef KOBO_TARGET_SAGE
 int standby_on=0,display_pid=0;double standby_idle=6,standby_next=0,display_busy_until=0,standby_total=0;
 unsigned standby_count=0,standby_fail=0;long long display_ticks=-2;
 {const char *v=getenv("KOBO_STANDBY_SECONDS");if(resident && v){char *e;long x=strtol(v,&e,10);if(!*e && x>=3 && x<=60){standby_on=1;standby_idle=(double)x;}}}
 if(standby_on)printf("HOST_IDLE_STANDBY_READY idle=%.0f\n",standby_idle);
 dns_hold=standby_on&&access("/mnt/onboard/.adds/kobo-android-lab/fast-v197/wifi-auto-off",F_OK)==0;
 /* Idle polling (2026-12-10, P2 battery): with nothing pressed, held or
  * pending the loop wakes every 500 ms instead of every 100 ms, and on any
  * input the bridge is poked (SIGUSR1, at most every 0.3 s) so it polls fast
  * again before the page changes. Off: idlepoll-disabled (both sides). */
 int poke_pid=0,slow_poll=resident && access("/mnt/onboard/.adds/kobo-android-lab/resident-v197/idlepoll-disabled",F_OK)!=0;double poke_last=0;
#endif
 if(interactive){
#ifdef KOBO_TARGET_SAGE
  key_fd=open_input_suffix(":gpio-keys",O_RDONLY|O_NONBLOCK);
#else
  key_fd=open_input_named("gpio-keys",O_RDONLY|O_NONBLOCK);
#endif
  char key_name[128]={0};unsigned long key_bits[(KEY_MAX+8*sizeof(long))/(8*sizeof(long))]={0};
#ifdef KOBO_TARGET_SAGE
  if(key_fd<0 || ioctl(key_fd,EVIOCGNAME(sizeof(key_name)),key_name)<0 || !name_ends_with(key_name,":gpio-keys") || ioctl(key_fd,EVIOCGBIT(EV_KEY,sizeof(key_bits)),key_bits)<0){rc=24;goto cleanup;}
#else
  if(key_fd<0 || ioctl(key_fd,EVIOCGNAME(sizeof(key_name)),key_name)<0 || strcmp(key_name,"gpio-keys") || ioctl(key_fd,EVIOCGBIT(EV_KEY,sizeof(key_bits)),key_bits)<0){rc=24;goto cleanup;}
#endif
  const int required[]={193,194,116};
#define KEY_BIT(bits,c) (((bits)[(c)/(8*sizeof(long))]>>((c)%(8*sizeof(long))))&1)
  unsigned long pwr_bits[(KEY_MAX+8*sizeof(long))/(8*sizeof(long))]={0};
  if(!KEY_BIT(key_bits,116)){
   // Libra Colour (MTK): the power key is its own input device, not part of gpio-keys.
   pwr_fd=open_input_named("bd71828-pwrkey",O_RDONLY|O_NONBLOCK);
   if(pwr_fd<0 || ioctl(pwr_fd,EVIOCGBIT(EV_KEY,sizeof(pwr_bits)),pwr_bits)<0 || !KEY_BIT(pwr_bits,116)){rc=24;goto cleanup;}
  }
  for(unsigned k=0;k<2;k++)if(!KEY_BIT(key_bits,required[k])){rc=24;goto cleanup;}
  if(ioctl(key_fd,EVIOCGRAB,1)<0 || ioctl(key_fd,EVIOCGKEY(sizeof(key_bits)),key_bits)<0){rc=24;goto cleanup;}
  if(pwr_fd>=0 && (ioctl(pwr_fd,EVIOCGRAB,1)<0 || ioctl(pwr_fd,EVIOCGKEY(sizeof(pwr_bits)),pwr_bits)<0)){rc=24;goto cleanup;}
  if(pwr_fd>=0 && KEY_BIT(pwr_bits,116))key_bits[116/(8*sizeof(long))]|=1ul<<(116%(8*sizeof(long)));
  unsigned held=0;for(unsigned k=0;k<3;k++)if(KEY_BIT(key_bits,required[k]))held|=1u<<k;
#ifdef KOBO_TARGET_SAGE
  keys_swapped=resident && access("/mnt/onboard/.adds/kobo-android-lab/resident-v197/page-keys-swapped",F_OK)==0;
  if(keys_swapped){
   // Keys already held at start are counted by physical key, like later events.
   unsigned a=held&1u,b=(held>>1)&1u;held=(held&~3u)|(a<<1)|b;
  }
  forma_buttons_init(&physical_keys,held);
  cover_closed=resident && KEY_BIT(key_bits,35);
  if(resident)printf("HOST_COVER_READY closed=%d mode=%s power_short=suspend power_hold_1s=exit\n",cover_closed,cover_suspend?"suspend":"ignore");
  if(keys_swapped)puts("HOST_FORMA_BUTTONS_READY upper=previous lower=next swapped=1 next_hold_1s=refresh previous_release_3s=screenshot chord_hold_2s=home power_release=exit");
  else puts("HOST_FORMA_BUTTONS_READY upper=next lower=previous next_hold_1s=refresh previous_release_3s=screenshot chord_hold_2s=home power_release=exit");
#else
  forma_buttons_init(&physical_keys,held);puts("HOST_FORMA_BUTTONS_READY upper=next lower=previous next_hold_1s=refresh previous_release_3s=screenshot chord_hold_2s=home power_release=exit");
#endif
 }
 const char *wipe_setting=getenv("KOBO_PAGE_WIPE");
 int page_wipe=resident && wipe_setting && !strcmp(wipe_setting,"1");
 const char *idle_seconds=getenv("KOBO_IDLE_SUSPEND_SECONDS");
 unsigned idle_timeout=0;
 if(resident && idle_seconds){
  char *end;
  long value=strtol(idle_seconds,&end,10);
  if(!*end && (value==60 || value==180 || value==300 || value==600 || value==900 || value==1800))
   idle_timeout=(unsigned)value;
 }
 double last_input=now(),next_power_check=last_input;
 double deadline=last_input+seconds;struct exit_hold hold={0};
 edge_init(&edge,resident);
 if(resident)printf("HOST_ROTATE_READY follow=%s\n",rot.enabled?"upright,upside-down":"off");
 if(resident)printf("HOST_EDGE_LIGHT_READY brightness=%s warmth=%s\n",edge.path[0]?edge.path[0]:"off",edge.path[1]?edge.path[1]:"off");
#ifdef KOBO_TARGET_LIBRA2
#ifdef KOBO_TARGET_SAGE
 printf("HOST_TOUCH_FORWARD_READY protocol=elan-type-b single-finger=1 axis-transform=sage-swap-mirror-x-scale-clamp pen=%s\n",pen_mode==0?"ignore":pen_mode==1?"contact":"all");
#else
 printf("HOST_TOUCH_FORWARD_READY protocol=elan-type-b single-finger=1 axis-transform=swap-profile-scale-clamp%s\n",touch_mirror_y?"-mirror-y":"");
#endif
#else
 puts("HOST_TOUCH_FORWARD_READY protocol=forma-snow single-finger=1 axis-transform=mirror-y-swap-divide-two");
#endif
 while(!stopped && now()<deadline){
  if(independent&&!reading_valid()){fprintf(stderr,"HOST_TOUCH_HANDOFF_LEASE_LOST\n");rc=13;goto cleanup;}
  for(int i=0;!independent&&i<2;i++){struct reader r={0};if(identity(readers[i].pid,&r,0)<0 || r.started!=readers[i].started || r.state!='T'){rc=13;goto cleanup;}}
  if(edge_tick(&edge,now())){
   // Still edge contact held long enough: hand it to Android as it began.
   if(send_event(sock,0,edge.x0,edge.y0,&sequence)<0){rc=20;goto cleanup;}
   puts("HOST_TOUCH_GESTURE_DOWN");down=1;lastx=edge.x0;lasty=edge.y0;
  }
  struct input_event events[64];ssize_t n;
  if(swipe.active){
   if(now()<swipe.next){struct timespec step={0,5000000};nanosleep(&step,NULL);continue;}
   swipe.next=now()+0.02;n=(ssize_t)(test_swipe_frame(&swipe,events)*sizeof(*events));
   if(!swipe.active)printf("HOST_TEST_SWIPE_DONE at=%.3f\n",now());
   goto process;
  }
  unsigned next_bit=rot.applied==2?2u:1u;
  if(resident && physical_keys.pressed==next_bit && !physical_keys.blocked &&
     !physical_keys.chord && !key_refreshed &&
     now()-physical_keys.single_began[next_bit==1?0:1]>=1.0){
   if(request_control("/tmp/kobo-android-runtime/lab/interactive-refresh-request","refresh\n")<0){rc=26;goto cleanup;}
   key_refreshed=1;key_refreshes++;puts("HOST_FORMA_KEY_REFRESH_REQUESTED");
  }
  struct pollfd pollers[3]={{.fd=fd,.events=POLLIN},{.fd=key_fd,.events=POLLIN},{.fd=pwr_fd,.events=POLLIN}};int poll_ms=100;
#ifdef KOBO_TARGET_SAGE
  if(slow_poll && !button && !down && !hold.state && !edge.state && !physical_keys.pressed && rot.wanted==rot.applied)poll_ms=500;
#endif
  int ready=poll(pollers,3,poll_ms);
  if(ready<0){if(errno==EINTR)continue;rc=14;break;}
  double tick=now();
#ifdef KOBO_TARGET_SAGE
  if(slow_poll && ready>0 && tick-poke_last>=0.3){
   poke_last=tick;
   if(poke_pid<=0 || kill(poke_pid,0)<0){
    poke_pid=0;FILE *pf=fopen("/tmp/kobo-android-runtime/lab/display-poke","r");
    if(pf){if(fscanf(pf,"%d",&poke_pid)!=1)poke_pid=0;fclose(pf);}
   }
   if(poke_pid>1)kill(poke_pid,SIGUSR1);
  }
#endif
  if(resident && button && contact_since>0 && !touch_stuck && tick-contact_since>=120){
   // A panel may stop reporting a contact that does not move: decided by time here.
   touch_stuck=1;stuck_contacts++;printf("HOST_TOUCH_STUCK held=%.0f at=%.3f\n",tick-contact_since,tick);
   exit_hold_cancel(&hold);if(edge.state==EDGE_PENDING)edge.state=EDGE_IDLE;else if(edge.state)edge_end(&edge,tick);
   if(down){if(send_event(sock,3,lastx,lasty,&sequence)<0){rc=19;goto cleanup;}down=0;}
   blocked=1;
  }
  if(resident && tick>=next_status){
   next_status=tick+60;
   printf("HOST_IDLE_STATUS idle=%.0f timeout=%u button=%d down=%d hold=%d edge=%d keys=%x cover=%d stuck=%d raw_events=%u gestures=%u page_keys=%u\n",
    tick-last_input,idle_timeout,button,down,hold.state,edge.state,physical_keys.pressed,cover_closed,touch_stuck,raw_events,gestures,page_keys);
#ifdef KOBO_TARGET_SAGE
   if(standby_on)printf("HOST_IDLE_STANDBY count=%u total=%.0f fail=%u\n",standby_count,standby_total,standby_fail);
#endif
  }
  if(idle_timeout && tick-last_input>=idle_timeout && tick>=next_power_check &&
     (!button || cover_closed || touch_stuck) && !down && !hold.state && !edge.state && !physical_keys.pressed){
    next_power_check=tick+5;
    char status[32];
#ifdef KOBO_PROFILE_HAS_SAGE
    /* Kobo Sage (ricoh61x, KOReader's KoboCadmus battery_sysfs): neither path
     * below exists there, so idle suspend never fired (2026-12-05, M5 4). */
    FILE *battery=fopen("/sys/class/power_supply/battery/status","r");
#else
    FILE *battery=fopen("/sys/class/power_supply/bd71827_bat/status","r");
    if(!battery)battery=fopen("/sys/class/power_supply/mc13892_bat/status","r");
#endif
    if(battery){
     int discharging=fgets(status,sizeof(status),battery) && !strcmp(status,"Discharging\n");
     fclose(battery);
     if(discharging){
      if(request_control("/tmp/kobo-android-runtime/lab/interactive-session-finish","reason=idle-suspend\n")<0){rc=23;goto cleanup;}
      printf("HOST_IDLE_SUSPEND_REQUESTED idle=%.0f cover=%d stuck=%d\n",tick-last_input,cover_closed,touch_stuck);goto cleanup;
     }
    }
  }
#ifdef KOBO_TARGET_SAGE
  if(standby_on && !ready){
   double idle=tick-last_input;
   if(idle>=2){
    if(!display_pid || kill(display_pid,0)<0){display_pid=find_comm("live-display");display_ticks=-2;}
    /* The bridge stamps the end of each paint (refresh complete, CLOCK_MONOTONIC):
     * 3 s after it the panel is quiet. The first automatic standby came ~1.5 s
     * after a GC16 full refresh and the panel stayed black (2026-12-07); an
     * older bridge without the stamp: no CPU time for 1.5 s instead. */
    FILE *p=fopen("/tmp/kobo-android-runtime/lab/display-painted","r");double painted=-1;
    if(p){if(fscanf(p,"%lf",&painted)!=1)painted=-1;fclose(p);}
    if(painted>0){if(painted+3.0>display_busy_until)display_busy_until=painted+3.0;}
    else{
     long long t=display_pid?proc_ticks(display_pid):-1;
     if(t!=display_ticks){display_ticks=t;display_busy_until=tick+1.5;}
    }
   }
   if(idle>=standby_idle && tick>=standby_next && tick>=display_busy_until && display_pid &&
      !button && !down && !hold.state && !edge.state && !physical_keys.pressed && !cover_closed && !touch_stuck && !swipe.active &&
      access("/sys/class/net/wlan0",F_OK)!=0 &&
      access("/tmp/kobo-android-runtime/data/local/tmp/kobo-resident/weread-starting",F_OK)!=0 && on_battery() && !dns_recent()){
    unsigned alarm=900;
    if(idle_timeout){double left=idle_timeout-idle;alarm=left<1?1:(unsigned)(left+0.999);}
    double m0=now(),slept=enter_standby(alarm),m1=now();
    if(slept<0){standby_fail++;standby_next=m1+3;}
    else{
     // CLOCK_MONOTONIC stood still: count the standby as idle time, so the
     // idle suspend comes after the same total time as without standby.
     double missed=slept-(m1-m0);if(missed>0)last_input-=missed;
     if(!standby_count)printf("HOST_IDLE_STANDBY_FIRST slept=%.3f alarm=%u\n",slept,alarm);
     standby_count++;standby_total+=slept;standby_next=m1+0.5;
    }
    continue;
   }
  }
#endif
  if(!ready){
   exit_hold_tick(&hold,tick);
   int report;
   if(resident && (report=test_rotate())>=0){printf("HOST_TEST_ROTATE value=0x%x\n",report);rotate_report(&rot,report,now());}
   if(resident && !button && !down && !hold.state && !edge.state && rotate_due(&rot,now())){
    double sent=now();int result=send_event(sock,7,rot.wanted,0,&sequence);if(result<0){rc=30;goto cleanup;}
    rotate_result(&rot,result==0,now());
    printf("HOST_ROTATE to=%d applied=%d ack=%d sent=%.3f ack_at=%.3f\n",rot.wanted,rot.applied,result,sent,now());
   }
   int tap_x,tap_y;
   if(resident && !button && !down && !hold.state && test_tap(&tap_x,&tap_y)){
    double sent=now();int r0=send_event(sock,0,tap_x,tap_y,&sequence);if(r0<0){rc=20;goto cleanup;}
    struct timespec press={0,80000000};nanosleep(&press,NULL);
    int r1=send_event(sock,r0==0?1:3,tap_x,tap_y,&sequence);if(r1<0){rc=18;goto cleanup;}
    printf("HOST_TEST_TAP x=%d y=%d sent=%.3f ack=%.3f down_result=%d up_result=%d\n",tap_x,tap_y,sent,now(),r0,r1);
   }
   if(resident && !button && !down && !hold.state && !edge.state && test_swipe_start(&swipe)){
    printf("HOST_TEST_SWIPE x0=%d y0=%d x1=%d y1=%d steps=%d at=%.3f\n",swipe.x0,swipe.y0,swipe.x1,swipe.y1,swipe.steps,now());continue;
   }
   int test_action;
   if(resident && !button && !down && !hold.state && (test_action=test_page_key())){
    double sent=now();int result=send_event(sock,test_action,0,0,&sequence);if(result<0){rc=27;goto cleanup;}
    if(page_wipe && result==0)page_wipe_request(test_action==4);
    page_keys++;printf("HOST_TEST_PAGE_KEY direction=%s sent=%.3f ack=%.3f ack_result=%d\n",test_action==4?"previous":"next",sent,now(),result);
   }
   continue;
  }
  for(int kp=1;kp<=2;kp++){
  int kfd=kp==1?key_fd:pwr_fd;
  if(kfd>=0 && (pollers[kp].revents&(POLLERR|POLLHUP|POLLNVAL))){rc=25;goto cleanup;}
  if(kfd>=0 && (pollers[kp].revents&POLLIN)){
   struct input_event key_events[32];ssize_t count=read(kfd,key_events,sizeof(key_events));
   if(count<=0 || count%sizeof(*key_events)){rc=25;goto cleanup;}
   for(size_t k=0;k<(size_t)count/sizeof(*key_events);k++){
    struct input_event *key=&key_events[k];
    if(key->type==EV_SYN && key->code==SYN_DROPPED){rc=25;goto cleanup;}
    if(key->type==EV_MSC && key->code==MSC_RAW){printf("HOST_GYRO value=0x%x\n",key->value);rotate_report(&rot,key->value,now());continue;}
    if(key->type!=EV_KEY)continue;
#ifdef KOBO_TARGET_SAGE
    // Optional page-key swap (Koboweread-Sage): with resident-v197/page-keys-swapped the
    // lower key turns forward. Swapping the codes here keeps every later rule
    // (next/previous, hold-to-refresh, screenshot, 180-degree rotation) on the physical key.
    if(keys_swapped && (key->code==193 || key->code==194))key->code=(unsigned short)(193+194-key->code);
    if(resident && key->code==35){
     if(key->value==1 && !cover_closed){
      cover_closed=1;cover_closes++;printf("HOST_COVER_CLOSED mode=%s at=%.3f\n",cover_suspend?"suspend":"ignore",now());
      if(cover_suspend){
       if(request_control("/tmp/kobo-android-runtime/lab/interactive-session-finish","reason=cover-suspend\n")<0){rc=23;goto cleanup;}
       puts("HOST_COVER_SUSPEND_REQUESTED");goto cleanup;
      }
      // Kept in front: drop the contact in progress; later frames are blocked.
      exit_hold_cancel(&hold);if(edge.state==EDGE_PENDING)edge.state=EDGE_IDLE;else if(edge.state)edge_end(&edge,now());
      if(down){if(send_event(sock,3,lastx,lasty,&sequence)<0){rc=19;goto cleanup;}down=0;}
      blocked=1;last_input=now();
     }else if(key->value==0 && cover_closed){cover_closed=0;last_input=now();printf("HOST_COVER_OPENED at=%.3f\n",now());}
     continue;
    }
    if(resident && key->code==116 && key->value==1)power_began=now();
#endif
    last_input=now();
    if(!physical_keys.pressed && key->value==1)key_refreshed=0;
    // Claim only a fresh power press preceded by the current next-page key.
    if(resident && key->code==116 && key->value==1 &&
       physical_keys.pressed==next_bit && !physical_keys.blocked && !physical_keys.chord)
     power_home=1;
    int power_exit=physical_keys.power_armed;
    int action=forma_button_event(&physical_keys,key->code,key->value,now());
    if(power_home && key->code==116 && key->value==0 && power_exit){
     power_home=0;
     // Keep the remaining page key blocked until release, but consume power exit.
     physical_keys.chord_action=FORMA_NONE;
     if(button || down || hold.state){puts("HOST_RESIDENT_HOME_SKIPPED_TOUCH_ACTIVE");continue;}
     int result=send_event(sock,6,0,0,&sequence);if(result<0){rc=29;goto cleanup;}
     printf("HOST_RESIDENT_POWER_HOME_RELEASED ack=%d\n",result);continue;
    }
    if(resident && action==FORMA_REFRESH){
     int previous=(key->code==194)!=(rot.applied==2);
     double held=now()-physical_keys.single_began[key->code==193?0:1];
     if(previous && held>=3.0){
      if(request_control("/tmp/kobo-android-runtime/lab/interactive-screenshot-request","screenshot\n")<0)
       puts("HOST_FORMA_KEY_SCREENSHOT_REQUEST_FAILED");
      else puts("HOST_FORMA_KEY_SCREENSHOT_REQUESTED");
      continue;
     }
     if(previous)action=key->code==194?FORMA_PREVIOUS:FORMA_NEXT;
     else if(held>=5.0){
      if(button || down || hold.state){puts("HOST_RESIDENT_HOME_SKIPPED_TOUCH_ACTIVE");continue;}
      int result=send_event(sock,6,0,0,&sequence);if(result<0){rc=29;goto cleanup;}
      printf("HOST_RESIDENT_KEY_HOME_RELEASED ack=%d\n",result);continue;
     }else if(key_refreshed)continue;
    }
    if(resident && action==FORMA_EXIT && !power_exit){
     if(button || down || hold.state){puts("HOST_RESIDENT_HOME_SKIPPED_TOUCH_ACTIVE");continue;}
     int result=send_event(sock,6,0,0,&sequence);if(result<0){rc=29;goto cleanup;}
     printf("HOST_RESIDENT_CHORD_HOME_RELEASED ack=%d\n",result);continue;
    }
#ifdef KOBO_TARGET_SAGE
    if(resident && action==FORMA_EXIT && power_exit && key->code==116 && power_began>0 && now()-power_began<1.0){
     if(request_control("/tmp/kobo-android-runtime/lab/interactive-session-finish","reason=power-suspend\n")<0){rc=23;goto cleanup;}
     key_exits++;printf("HOST_POWER_SUSPEND_REQUESTED held=%.3f\n",now()-power_began);goto cleanup;
    }
    if(resident && action==FORMA_EXIT && power_exit && power_began>0)printf("HOST_POWER_HOLD_EXIT held=%.3f\n",now()-power_began);
#endif
    if(action==FORMA_EXIT){if(request_control("/tmp/kobo-android-runtime/lab/interactive-session-finish","reason=physical-keys\n")<0){rc=23;goto cleanup;}key_exits++;puts("HOST_FORMA_KEY_EXIT_RELEASED");goto cleanup;}
    if(action==FORMA_REFRESH){if(request_control("/tmp/kobo-android-runtime/lab/interactive-refresh-request","refresh\n")<0){rc=26;goto cleanup;}key_refreshes++;puts("HOST_FORMA_KEY_REFRESH_REQUESTED");}
    if(action==FORMA_PREVIOUS || action==FORMA_NEXT){
     if(button || down || hold.state || (pollers[0].revents&POLLIN)){puts("HOST_FORMA_KEY_SKIPPED_TOUCH_ACTIVE");continue;}
     // Upside down the keys swap places, so they swap meanings (KOReader's rotation_map).
     int previous=(action==FORMA_PREVIOUS)!=(rot.applied==2);
     double sent=now();int result=send_event(sock,previous?4:5,0,0,&sequence);
     if(result<0){rc=27;goto cleanup;}
     if(page_wipe && result==0)page_wipe_request(previous);
     page_keys++;printf("HOST_FORMA_PAGE_KEY direction=%s ack=%d sent=%.3f ack_at=%.3f\n",previous?"previous":"next",result,sent,now());
    }
   }
  }
  }
  if(!(pollers[0].revents&POLLIN))continue;
  n=read(fd,events,sizeof(events));
  if(n<0){if(errno==EINTR || errno==EAGAIN)continue;rc=15;break;}
  if(n<=0 || n%sizeof(struct input_event)){rc=16;break;}
  if(!cover_closed && !touch_stuck)last_input=now();
 process:
  for(size_t i=0;i<(size_t)n/sizeof(*events);i++){
   struct input_event *ev=&events[i];raw_events++;
#ifdef KOBO_TARGET_LIBRA2
   if(!interactive && raw_events<=256 && ((ev->type==EV_ABS && (ev->code==ABS_MT_SLOT || ev->code==ABS_MT_TRACKING_ID || ev->code==ABS_MT_PRESSURE)) || (ev->type==EV_KEY && ev->code==BTN_TOUCH)))
    printf("ELAN_CONTROL_EVENT type=%u code=%u value=%d slot=%d active=%x down=%d blocked=%d\n",ev->type,ev->code,ev->value,slot,active_slots,down,blocked);
#endif
   if(ev->type==EV_KEY && ev->code==BTN_TOUCH)button=!!ev->value;
   else if(ev->type==EV_ABS){
#ifdef KOBO_TARGET_LIBRA2
    // Elan uses protocol B: tracking IDs are identities, never array indexes.
    if(ev->code==ABS_MT_SLOT){if(ev->value<0 || ev->value>=10){rc=28;goto cleanup;}slot=ev->value;}
    else if(ev->code==ABS_MT_TRACKING_ID){
     if(ev->value==-1)active_slots&=~(1u<<slot);
     else if(ev->value>=0 && ev->value<=65535){
      // A reported tracking ID does not itself mean an additional finger.
      // Slot occupancy is authoritative; reject overlapping occupied slots.
      active_slots|=1u<<slot;
     }
     else {rc=28;goto cleanup;}
     if(active_slots&(active_slots-1))blocked=1;
    }else if(ev->code==ABS_MT_POSITION_X){coords[slot][0]=ev->value;}
    else if(ev->code==ABS_MT_POSITION_Y){coords[slot][1]=ev->value;}
#ifdef KOBO_TARGET_SAGE
    else if(ev->code==ABS_MT_TOOL_TYPE){if(ev->value==MT_TOOL_PEN)pen_slots|=1u<<slot;else pen_slots&=~(1u<<slot);}
    else if(ev->code==ABS_MT_PRESSURE){pressure[slot+1]=ev->value;if(ev->value>0)pen_pressed|=1u<<slot;else pen_pressed&=~(1u<<slot);}
    else if(ev->code==ABS_MT_DISTANCE){distance[slot+1]=ev->value;}
#endif
#else
    if(ev->code==ABS_MT_SLOT){blocked=1;}
    else if(ev->code==ABS_MT_TRACKING_ID){
     if(ev->value<0 || ev->value>15){blocked=1;continue;}
     current=ev->value;mask|=1u<<current;
     if(mask&(mask-1))blocked=1;
    }else if(ev->code==ABS_MT_POSITION_X){coords[current][0]=ev->value;}
    else if(ev->code==ABS_MT_POSITION_Y){coords[current][1]=ev->value;}
#endif
   }else if(ev->type==EV_SYN && ev->code==SYN_DROPPED){
    // Stop on lost kernel events: do not invent a gesture state.
    rc=17;goto cleanup;
   }else if(ev->type==EV_SYN && ev->code==SYN_REPORT){
#ifdef KOBO_TARGET_LIBRA2
#ifdef KOBO_TARGET_SAGE
    pen_slots&=active_slots;
    {unsigned dropped=pen_mode==0?pen_slots:pen_mode==1?(pen_slots&~pen_pressed):0;
     if(pen_slots){
      int p;for(p=0;p<10 && !(pen_slots&(1u<<p));p++);
      if(!pen_episode_frames)pen_episodes++;
      pen_frames++;pen_episode_frames++;if(pen_slots&pen_pressed)pen_episode_pressed++;
      if(pen_episode_frames<=6 && pen_lines<200){pen_lines++;
       printf("HOST_PEN_FRAME episode=%u frame=%u slot=%d pressure=%d distance=%d x=%d y=%d forwarded=%d mode=%d\n",pen_episodes,pen_episode_frames,p,pressure[p+1],distance[p+1],coords[p][0],coords[p][1],!(dropped&(1u<<p)),pen_mode);}
     }else if(pen_episode_frames){
      if(pen_lines<200){pen_lines++;printf("HOST_PEN_EPISODE_END episode=%u frames=%u pressed_frames=%u\n",pen_episodes,pen_episode_frames,pen_episode_pressed);}
      pen_episode_frames=pen_episode_pressed=0;
     }
    unsigned fingers=active_slots&~dropped;
     mask=fingers;button=fingers!=0;
     if(fingers){for(current=0;current<10 && !(fingers&(1u<<current));current++);}}
#else
    mask=active_slots;button=active_slots!=0;
    if(active_slots){for(current=0;current<10 && !(active_slots&(1u<<current));current++);}
#endif
#endif
    if(resident){
     if(!button){contact_since=0;touch_stuck=0;}
     else if(contact_since<=0)contact_since=now();
     if(cover_closed || touch_stuck)blocked=1;
    }
    if(blocked)exit_hold_cancel(&hold);
    if(!button){
     int edge_result=edge.state?edge_end(&edge,now()):0;
     if(edge_result==EDGE_PANEL){
      // Top swipe: the host brings the launcher's control panel up.
      if(request_control("/tmp/kobo-android-runtime/lab/interactive-panel-request","panel\n")<0)puts("HOST_PANEL_REQUEST_FAILED");
      down=0;blocked=0;mask=0;current=0;continue;
     }
     if(edge_result==EDGE_FLUSH){
      // Tap or short contact on an edge: replay it now that it is over.
      if(send_event(sock,0,edge.x0,edge.y0,&sequence)<0){rc=20;goto cleanup;}
      if((edge.x!=edge.x0 || edge.y!=edge.y0) && send_event(sock,2,edge.x,edge.y,&sequence)<0){rc=20;goto cleanup;}
      if(send_event(sock,1,edge.x,edge.y,&sequence)<0){rc=18;goto cleanup;}
      gestures++;puts("HOST_TOUCH_GESTURE_DOWN");puts("HOST_TOUCH_GESTURE_UP");
      down=0;blocked=0;mask=0;current=0;continue;
     }
     if(interactive){int held=exit_hold_release(&hold,now());
      if(held==HOLD_EXIT){if(request_control("/tmp/kobo-android-runtime/lab/interactive-session-finish","reason=corner-hold\n")<0){rc=23;goto cleanup;}exit_holds++;puts("HOST_EXIT_CORNER_HOLD_RELEASED");goto cleanup;}
      if(held==HOLD_FLUSH){if(send_event(sock,0,hold.x,hold.y,&sequence)<0){rc=20;goto cleanup;}down=1;lastx=hold.x;lasty=hold.y;}
     }
     if(down){if(send_event(sock,1,lastx,lasty,&sequence)<0){rc=18;goto cleanup;}gestures++;puts("HOST_TOUCH_GESTURE_UP");down=0;if(one_gesture)goto cleanup;}
     down=0;blocked=0;mask=0;current=0;continue;
    }
    if(blocked){exit_hold_cancel(&hold);if(edge.state==EDGE_PENDING)edge.state=EDGE_IDLE;else edge_end(&edge,now());blocked_frames++;if(mask&(mask-1))multi_frames++;if(down){if(send_event(sock,3,lastx,lasty,&sequence)<0){rc=19;goto cleanup;}down=0;}continue;}
    xraw=coords[current][0];yraw=coords[current][1];
    if(touch_mirror_y)xraw=raw_x_mirror(xraw);
    int x,y;if(kobo_touch_map(xraw,yraw,&x,&y)<0){blocked=1;exit_hold_cancel(&hold);continue;}
    rotate_point(&rot,&x,&y);
    if(resident && !down && !hold.state && !edge.state)edge_begin(&edge,x,y,KOBO_FB_WIDTH,60*KOBO_EXIT_HOLD_SCALE,rot.applied==2,now());
    if(edge.state){
     int edge_step=edge_move(&edge,x,y,now());
     if(edge_step==EDGE_PANEL){
#ifdef KOBO_TARGET_SAGE
      int opened=panel_open();
#else
      int opened=-1;
#endif
      printf("HOST_EDGE_PANEL x=%d y=%d->%d ms=%d opened=%d\n",edge.x0,edge.y0,y,(int)((now()-edge.began)*1000),opened==0);
      continue;
     }
     if(edge_step==EDGE_BUFFER)continue;
     // Not a light gesture: replay from where it began, then carry on.
     if(send_event(sock,0,edge.x0,edge.y0,&sequence)<0){rc=20;goto cleanup;}
     puts("HOST_TOUCH_GESTURE_DOWN");down=1;lastx=edge.x0;lasty=edge.y0;
    }
    if(interactive && (!down || hold.state)){
     int held=exit_hold_contact(&hold,x,y,now());
     if(held==HOLD_BUFFER)continue;
     if(held==HOLD_FLUSH){if(send_event(sock,0,hold.x,hold.y,&sequence)<0){rc=20;goto cleanup;}down=1;lastx=hold.x;lasty=hold.y;}
    }
    if(!down || x!=lastx || y!=lasty){
     if(send_event(sock,down?2:0,x,y,&sequence)<0){rc=20;goto cleanup;}
     if(!down)puts("HOST_TOUCH_GESTURE_DOWN");
     down=1;lastx=x;lasty=y;
    }
   }
  }
 }
cleanup:
 if(down && send_event(sock,3,lastx,lasty,&sequence)<0)rc=21;
 if(ioctl(fd,EVIOCGRAB,0)<0)rc=22;
 if(key_fd>=0){ioctl(key_fd,EVIOCGRAB,0);close(key_fd);}
 if(pwr_fd>=0){ioctl(pwr_fd,EVIOCGRAB,0);close(pwr_fd);}
 if(edge.state==EDGE_ACTIVE)edge_end(&edge,now());
 if(resident)printf("HOST_ROTATE_CLOSED applied=%d reports=%u changes=%u failures=%u\n",rot.applied,rot.reports,rot.changes,rot.failures);
 if(resident)printf("HOST_EDGE_LIGHT_CLOSED gestures=%u writes=%u replayed=%u\n",edge.gestures,edge.writes,edge.flushes);
 printf("HOST_FORMA_BUTTONS_CLOSED page_keys=%u refresh_requests=%u exit_requests=%u\n",page_keys,key_refreshes,key_exits);
 close(fd);close(sock);
#ifdef KOBO_TARGET_SAGE
 printf("HOST_PEN_CLOSED mode=%d episodes=%u frames=%u\n",pen_mode,pen_episodes,pen_frames);
#ifdef KOBO_TARGET_SAGE
 if(standby_on)printf("HOST_IDLE_STANDBY_SUMMARY count=%u total=%.0f fail=%u\n",standby_count,standby_total,standby_fail);
#endif
 if(resident)printf("HOST_COVER_CLOSED_SUMMARY closes=%u closed=%d stuck_contacts=%u idle=%.0f\n",cover_closes,cover_closed,stuck_contacts,now()-last_input);
#endif
 printf("HOST_TOUCH_FORWARD_CLOSED gestures=%u events=%u result=%d raw_events=%u blocked_frames=%u multi_frames=%u initial_contact=%d skipped_events=%u rejected_events=%u exit_holds=%u\n",gestures,sequence,rc,raw_events,blocked_frames,multi_frames,initial_contact,skipped_events,rejected_events,exit_holds);return rc;
}
