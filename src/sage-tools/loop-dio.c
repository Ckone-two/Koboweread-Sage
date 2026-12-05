// SPDX-License-Identifier: GPL-3.0-or-later
/* loop-dio: turn direct I/O on or off for one attached loop device (Koboweread-Sage).
 * Usage: loop-dio /dev/loopN 1|0
 * With direct I/O the loop driver reads and writes the backing file with O_DIRECT,
 * so the image's blocks are not cached a second time in the page cache of the
 * file on vfat (they stay cached once, in the filesystem mounted from the loop).
 * Kernel 4.9 supports LOOP_SET_DIRECT_IO on a bound, mounted device; it accepts
 * the request but leaves dio off if the backing file or alignment does not allow
 * it, so the result is read back from /sys/block/loopN/loop/dio.
 * Exit: 0 dio is now as requested, 2 usage, 3 open, 4 ioctl, 5 state differs.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#ifndef LOOP_SET_DIRECT_IO
#define LOOP_SET_DIRECT_IO 0x4C08
#endif

int main(int argc,char **argv){
 if(argc!=3||strncmp(argv[1],"/dev/loop",9)||!argv[1][9]||strspn(argv[1]+9,"0123456789")!=strlen(argv[1]+9)||
    (strcmp(argv[2],"0")&&strcmp(argv[2],"1"))){fprintf(stderr,"usage: loop-dio /dev/loopN 1|0\n");return 2;}
 unsigned long on=argv[2][0]=='1';
 int fd=open(argv[1],O_RDONLY|O_CLOEXEC);
 if(fd<0){printf("LOOP_DIO_OPEN_FAILED dev=%s errno=%d\n",argv[1],errno);return 3;}
 if(ioctl(fd,LOOP_SET_DIRECT_IO,on)<0){printf("LOOP_DIO_IOCTL_FAILED dev=%s errno=%d\n",argv[1],errno);close(fd);return 4;}
 close(fd);
 char path[64],v[8]={0};snprintf(path,sizeof path,"/sys/block/%s/loop/dio",argv[1]+5);
 FILE *f=fopen(path,"r");
 if(!f||!fgets(v,sizeof v,f)){printf("LOOP_DIO_STATE_UNKNOWN dev=%s\n",argv[1]);if(f)fclose(f);return 5;}
 fclose(f);
 int now=v[0]=='1';
 printf("LOOP_DIO dev=%s requested=%lu dio=%d\n",argv[1],on,now);
 return now==(int)on?0:5;
}
