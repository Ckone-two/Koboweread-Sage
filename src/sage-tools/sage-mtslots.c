// SPDX-License-Identifier: GPL-3.0-or-later
/* sage-mtslots: read-only snapshot of the Elan multitouch slots (tracking id,
 * tool type, distance, position) without grabbing the device or reading events.
 * Usage: sage-mtslots /dev/input/eventN */
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <unistd.h>
int main(int argc,char **argv){
 if(argc!=2)return 2;
 int fd=open(argv[1],O_RDONLY|O_NONBLOCK|O_CLOEXEC);if(fd<0){perror("open");return 3;}
 int codes[]={ABS_MT_TRACKING_ID,ABS_MT_TOOL_TYPE,ABS_MT_DISTANCE,ABS_MT_POSITION_X,ABS_MT_POSITION_Y,ABS_MT_PRESSURE};
 const char *names[]={"tracking","tool","distance","x","y","pressure"};
 int v[6][11];
 for(int c=0;c<6;c++){v[c][0]=codes[c];if(ioctl(fd,EVIOCGMTSLOTS(sizeof v[c]),v[c])<0)for(int i=1;i<11;i++)v[c][i]=-9999;}
 struct input_absinfo s;ioctl(fd,EVIOCGABS(ABS_MT_SLOT),&s);printf("current_slot=%d\n",s.value);
 for(int i=0;i<10;i++){printf("slot%d",i);for(int c=0;c<6;c++)printf(" %s=%d",names[c],v[c][i+1]);printf("\n");}
 close(fd);return 0;
}
