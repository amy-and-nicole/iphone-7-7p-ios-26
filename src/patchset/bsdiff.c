/* bsdiff (BSDIFF40 format, readable by macOS /usr/bin/bspatch). Algorithm of Colin Percival's bsdiff 4.3 (BSD licence),
 * rewritten with 32-bit suffix arrays so 250 MB inputs fit in memory. Mac-side patch maker only; not shipped.
 * usage: bsdiff oldfile newfile patchfile */
#include <bzlib.h>
#include <err.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
typedef int32_t I32;
#define MIN(x,y) (((x)<(y)) ? (x) : (y))
static void split(I32 *I,I32 *V,I32 start,I32 len,I32 h){
	I32 i,j,k,x,tmp,jj,kk;
	if(len<16){
		for(k=start;k<start+len;k+=j){
			j=1;x=V[I[k]+h];
			for(i=1;k+i<start+len;i++){
				if(V[I[k+i]+h]<x){x=V[I[k+i]+h];j=0;}
				if(V[I[k+i]+h]==x){tmp=I[k+j];I[k+j]=I[k+i];I[k+i]=tmp;j++;}
			}
			for(i=0;i<j;i++) V[I[k+i]]=k+j-1;
			if(j==1) I[k]=-1;
		}
		return;
	}
	x=V[I[start+len/2]+h];jj=0;kk=0;
	for(i=start;i<start+len;i++){if(V[I[i]+h]<x) jj++;if(V[I[i]+h]==x) kk++;}
	jj+=start;kk+=jj;i=start;j=0;k=0;
	while(i<jj){
		if(V[I[i]+h]<x) i++;
		else if(V[I[i]+h]==x){tmp=I[i];I[i]=I[jj+j];I[jj+j]=tmp;j++;}
		else{tmp=I[i];I[i]=I[kk+k];I[kk+k]=tmp;k++;}
	}
	while(jj+j<kk){
		if(V[I[jj+j]+h]==x) j++;
		else{tmp=I[jj+j];I[jj+j]=I[kk+k];I[kk+k]=tmp;k++;}
	}
	if(jj>start) split(I,V,start,jj-start,h);
	for(i=0;i<kk-jj;i++) V[I[jj+i]]=kk-1;
	if(jj==kk-1) I[jj]=-1;
	if(start+len>kk) split(I,V,kk,start+len-kk,h);
}
static void qsufsort(I32 *I,I32 *V,const uint8_t *old,I32 oldsize){
	I32 buckets[256],i,h,len;
	memset(buckets,0,sizeof buckets);
	for(i=0;i<oldsize;i++) buckets[old[i]]++;
	for(i=1;i<256;i++) buckets[i]+=buckets[i-1];
	for(i=255;i>0;i--) buckets[i]=buckets[i-1];
	buckets[0]=0;
	for(i=0;i<oldsize;i++) I[++buckets[old[i]]]=i;
	I[0]=oldsize;
	for(i=0;i<oldsize;i++) V[i]=buckets[old[i]];
	V[oldsize]=0;
	for(i=1;i<256;i++) if(buckets[i]==buckets[i-1]+1) I[buckets[i]]=-1;
	I[0]=-1;
	for(h=1;I[0]!=-(oldsize+1);h+=h){
		len=0;
		for(i=0;i<oldsize+1;){
			if(I[i]<0){len-=I[i];i-=I[i];}
			else{if(len) I[i-len]=-len;len=V[I[i]]+1-i;split(I,V,i,len,h);i+=len;len=0;}
		}
		if(len) I[i-len]=-len;
	}
	for(i=0;i<oldsize+1;i++) I[V[i]]=i;
}
static I32 matchlen(const uint8_t *a,I32 an,const uint8_t *b,I32 bn){
	I32 i;for(i=0;(i<an)&&(i<bn);i++) if(a[i]!=b[i]) break;return i;
}
static I32 search(const I32 *I,const uint8_t *old,I32 oldsize,const uint8_t *nw,I32 newsize,I32 st,I32 en,I32 *pos){
	I32 x,y;
	if(en-st<2){
		x=matchlen(old+I[st],oldsize-I[st],nw,newsize);
		y=matchlen(old+I[en],oldsize-I[en],nw,newsize);
		if(x>y){*pos=I[st];return x;}else{*pos=I[en];return y;}
	}
	x=st+(en-st)/2;
	if(memcmp(old+I[x],nw,MIN(oldsize-I[x],newsize))<0) return search(I,old,oldsize,nw,newsize,x,en,pos);
	else return search(I,old,oldsize,nw,newsize,st,x,pos);
}
static void offtout(int64_t x,uint8_t *buf){
	uint64_t y=x<0?(uint64_t)(-x):(uint64_t)x;
	for(int i=0;i<8;i++){buf[i]=y&0xff;y>>=8;}
	if(x<0) buf[7]|=0x80;
}
static uint8_t *readall(const char *p,I32 *n){
	int fd=open(p,O_RDONLY);struct stat s;if(fd<0||fstat(fd,&s)) err(1,"%s",p);
	if(s.st_size>0x7ffffff0) errx(1,"%s too big",p);
	uint8_t *b=malloc(s.st_size+1);if(!b) err(1,"malloc");
	for(off_t o=0;o<s.st_size;){ssize_t r=read(fd,b+o,s.st_size-o);if(r<=0) err(1,"read %s",p);o+=r;}
	close(fd);*n=(I32)s.st_size;return b;
}
int main(int argc,char *argv[]){
	if(argc!=4) errx(1,"usage: %s oldfile newfile patchfile",argv[0]);
	I32 oldsize,newsize;uint8_t *old=readall(argv[1],&oldsize),*nw=readall(argv[2],&newsize);
	I32 *I=malloc(((size_t)oldsize+1)*sizeof(I32)),*V=malloc(((size_t)oldsize+1)*sizeof(I32));
	if(!I||!V) err(1,"malloc");
	qsufsort(I,V,old,oldsize);free(V);
	uint8_t *db=malloc((size_t)newsize+1),*eb=malloc((size_t)newsize+1);if(!db||!eb) err(1,"malloc");
	I32 dblen=0,eblen=0;
	FILE *pf=fopen(argv[3],"wb");if(!pf) err(1,"%s",argv[3]);
	uint8_t header[32],buf[8];memcpy(header,"BSDIFF40",8);offtout(0,header+8);offtout(0,header+16);offtout(newsize,header+24);
	if(fwrite(header,32,1,pf)!=1) err(1,"write");
	int bz2err;BZFILE *pfbz2=BZ2_bzWriteOpen(&bz2err,pf,9,0,0);if(bz2err!=BZ_OK) errx(1,"bz2");
	I32 scan=0,len=0,pos=0,lastscan=0,lastpos=0,lastoffset=0;
	while(scan<newsize){
		I32 oldscore=0,scsc;
		for(scsc=scan+=len;scan<newsize;scan++){
			len=search(I,old,oldsize,nw+scan,newsize-scan,0,oldsize,&pos);
			for(;scsc<scan+len;scsc++) if((scsc+lastoffset<oldsize)&&(old[scsc+lastoffset]==nw[scsc])) oldscore++;
			if(((len==oldscore)&&(len!=0))||(len>oldscore+8)) break;
			if((scan+lastoffset<oldsize)&&(old[scan+lastoffset]==nw[scan])) oldscore--;
		}
		if((len!=oldscore)||(scan==newsize)){
			I32 s=0,Sf=0,lenf=0,i;
			for(i=0;(lastscan+i<scan)&&(lastpos+i<oldsize);){if(old[lastpos+i]==nw[lastscan+i]) s++;i++;if(s*2-i>Sf*2-lenf){Sf=s;lenf=i;}}
			I32 lenb=0;
			if(scan<newsize){I32 Sb=0;s=0;for(i=1;(scan>=lastscan+i)&&(pos>=i);i++){if(old[pos-i]==nw[scan-i]) s++;if(s*2-i>Sb*2-lenb){Sb=s;lenb=i;}}}
			if(lastscan+lenf>scan-lenb){
				I32 overlap=(lastscan+lenf)-(scan-lenb),Ss=0,lens=0;s=0;
				for(i=0;i<overlap;i++){
					if(nw[lastscan+lenf-overlap+i]==old[lastpos+lenf-overlap+i]) s++;
					if(nw[scan-lenb+i]==old[pos-lenb+i]) s--;
					if(s>Ss){Ss=s;lens=i+1;}
				}
				lenf+=lens-overlap;lenb-=lens;
			}
			for(i=0;i<lenf;i++) db[dblen+i]=nw[lastscan+i]-old[lastpos+i];
			for(i=0;i<(scan-lenb)-(lastscan+lenf);i++) eb[eblen+i]=nw[lastscan+lenf+i];
			dblen+=lenf;eblen+=(scan-lenb)-(lastscan+lenf);
			offtout(lenf,buf);BZ2_bzWrite(&bz2err,pfbz2,buf,8);
			offtout((scan-lenb)-(lastscan+lenf),buf);BZ2_bzWrite(&bz2err,pfbz2,buf,8);
			offtout((pos-lenb)-(lastpos+lenf),buf);BZ2_bzWrite(&bz2err,pfbz2,buf,8);
			if(bz2err!=BZ_OK) errx(1,"bz2 write");
			lastscan=scan-lenb;lastpos=pos-lenb;lastoffset=pos-scan;
		}
	}
	BZ2_bzWriteClose(&bz2err,pfbz2,0,NULL,NULL);
	long l1=ftell(pf);
	pfbz2=BZ2_bzWriteOpen(&bz2err,pf,9,0,0);BZ2_bzWrite(&bz2err,pfbz2,db,dblen);BZ2_bzWriteClose(&bz2err,pfbz2,0,NULL,NULL);
	long l2=ftell(pf);
	pfbz2=BZ2_bzWriteOpen(&bz2err,pf,9,0,0);if(eblen) BZ2_bzWrite(&bz2err,pfbz2,eb,eblen);BZ2_bzWriteClose(&bz2err,pfbz2,0,NULL,NULL);
	if(bz2err!=BZ_OK) errx(1,"bz2 close");
	offtout(l1-32,header+8);offtout(l2-l1,header+16);
	if(fseek(pf,0,SEEK_SET)||fwrite(header,32,1,pf)!=1||fclose(pf)) err(1,"header");
	return 0;
}
