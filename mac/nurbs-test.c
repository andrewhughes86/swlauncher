/* nurbs-test.exe DLL [pFILE | SECONDS SEED]: draws NURBS curves and surfaces through DLL (glu32.dll or swlnurbs.dll) and looks at the pixels.
   With pFILE it saves pictures to compare; with SECONDS and SEED it also tries random shapes, many of them wrong.
   x86_64-w64-mingw32-clang -O1 -w -o nurbs-test.exe nurbs-test.c -lopengl32 -lgdi32 -luser32 */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#define N 200
typedef void GLUn;
static GLUn *(WINAPI *New)(void);
static void (WINAPI *Del)(GLUn*),(WINAPI *BC)(GLUn*),(WINAPI *EC)(GLUn*),(WINAPI *BS)(GLUn*),(WINAPI *ES)(GLUn*),(WINAPI *BT)(GLUn*),(WINAPI *ET)(GLUn*);
static void (WINAPI *Prop)(GLUn*,GLenum,GLfloat),(WINAPI *Get)(GLUn*,GLenum,GLfloat*);
static void (WINAPI *Load)(GLUn*,const GLfloat*,const GLfloat*,const GLint*);
static void (WINAPI *Curve)(GLUn*,GLint,GLfloat*,GLint,GLfloat*,GLint,GLenum);
static void (WINAPI *Surf)(GLUn*,GLint,GLfloat*,GLint,GLfloat*,GLint,GLint,GLfloat*,GLint,GLint,GLenum);
static void (WINAPI *Pwl)(GLUn*,GLint,GLfloat*,GLint,GLenum);
static void (WINAPI *CB)(GLUn*,GLenum,void(CALLBACK*)(void));
static int bad, errors, lasterr, begins, verts, norms; static double offsphere;
static void check(int ok,const char*what,double v){printf("%s %s (%g)\n",ok?"ok  ":"FAIL",what,v);bad+=!ok;fflush(stdout);}
static void CALLBACK onerr(GLenum e){errors++;lasterr=e;}
static void CALLBACK onbegin(GLenum t){begins++;}
static void CALLBACK onvertex(GLfloat*v){double r=sqrt(v[0]*v[0]+v[1]*v[1]);verts++;if(fabs(r-.5)>offsphere)offsphere=fabs(r-.5);}
static void CALLBACK onnormal(GLfloat*v){norms++;}
static unsigned char px[N*N*4];
static int lit(void){int n=0;glFinish();glReadPixels(0,0,N,N,GL_RGBA,GL_UNSIGNED_BYTE,px);for(int i=0;i<N*N;i++)n+=px[i*4]>100;return n;}
static int at(double x,double y){int i=(x+1)/2*N,j=(y+1)/2*N;return px[(j*N+i)*4]>100;}
static void clear(void){glClearColor(0,0,0,1);glClear(GL_COLOR_BUFFER_BIT|GL_DEPTH_BUFFER_BIT);glColor3f(1,1,1);}
static volatile DWORD began;static HANDLE mainth;static char what[400];
static DWORD WINAPI watch(void*x){for(;;){Sleep(200);if(began&&GetTickCount()-began>4000){printf("STUCK %s\n",what);
 {char*base=(char*)GetModuleHandleA("swlnurbs.dll");for(int k=0;k<6;k++){CONTEXT x={0};x.ContextFlags=CONTEXT_FULL;SuspendThread(mainth);GetThreadContext(mainth,&x);ULONG64*sp=(void*)x.Rsp;printf("AT %llx",(ULONG64)x.Rip-(ULONG64)base);for(int q=0,z=0;q<400&&z<14;q++){ULONG64 r=sp[q]-(ULONG64)base;if(r>0x1000&&r<0x60000){printf(" %llx",r);z++;}}printf("\n");ResumeThread(mainth);Sleep(150);}}fflush(stdout);TerminateProcess(GetCurrentProcess(),9);}}}
int main(int c,char**v){
 HMODULE m=LoadLibraryA(v[1]);if(!m){printf("FAIL load %lu\n",GetLastError());return 1;}
#define F(p,n) if(!(p=(void*)GetProcAddress(m,n))){printf("FAIL missing %s %lu\n",n,GetLastError());return 1;}
 F(New,"gluNewNurbsRenderer")F(Del,"gluDeleteNurbsRenderer")F(BC,"gluBeginCurve")F(EC,"gluEndCurve")F(BS,"gluBeginSurface")F(ES,"gluEndSurface")F(BT,"gluBeginTrim")F(ET,"gluEndTrim")F(Prop,"gluNurbsProperty")F(Get,"gluGetNurbsProperty")F(Load,"gluLoadSamplingMatrices")F(Curve,"gluNurbsCurve")F(Surf,"gluNurbsSurface")F(Pwl,"gluPwlCurve")F(CB,"gluNurbsCallback")
 HWND w=CreateWindowA("static","t",WS_POPUP|WS_VISIBLE,0,0,N,N,0,0,0,0);HDC dc=GetDC(w);
 PIXELFORMATDESCRIPTOR p={sizeof p,1,PFD_DRAW_TO_WINDOW|PFD_SUPPORT_OPENGL|PFD_DOUBLEBUFFER,PFD_TYPE_RGBA,24};p.cDepthBits=24;
 SetPixelFormat(dc,ChoosePixelFormat(dc,&p),&p);HGLRC rc=wglCreateContext(dc);if(!getenv("NURBS_NO_GL"))wglMakeCurrent(dc,rc);
 const char*gl=(const char*)glGetString(GL_VERSION);printf("OpenGL: %s\n",gl?gl:"none");fflush(stdout);glViewport(0,0,N,N);glDrawBuffer(GL_BACK);glReadBuffer(GL_BACK);
 GLUn*n=New();check(n!=0,"renderer made",0);if(!n)return 1;
 GLfloat f=0;Prop(n,100203,25);Get(n,100203,&f);check(f==25,"sampling tolerance kept",f);
 Prop(n,100204,100012);Get(n,100204,&f);check(f==100012,"display mode kept",f);
 /* the Macs of GitHub have no OpenGL: these three are what ended SOLIDWORKS, and the most that can be tried there */
 if(!gl){Del(n);printf(bad?"%d FAILED\n":"PASSED WITHOUT DRAWING\n",bad);return bad;}
 CB(n,100103,(void(CALLBACK*)(void))onerr);
 Prop(n,100203,5);
 /* the rational quarter circle, radius .5 */
 float q=sqrtf(.5f);GLfloat k3[]={0,0,0,1,1,1},arc[]={.5,0,0,1,.5f*q,.5f*q,0,q,0,.5,0,1};
 clear();BC(n);Curve(n,6,k3,4,arc,3,GL_MAP1_VERTEX_4);EC(n);int l=lit(),on=0;
 for(int i=1;i<20;i++){double a=i*M_PI/40;int hit=0;for(int d=-2;d<=2;d++)hit|=at((.5+d*.005)*cos(a),(.5+d*.005)*sin(a));on+=hit;if(!hit)printf("missed at %d degrees, %d lit\n",(int)(a*57.3),l);}
 check(l>40&&l<200&&on==19,"rational curve is a quarter circle, places hit of 19",on);
 /* flat bicubic square -.5...5 = a quarter of the picture, 10000 pixels */
 GLfloat k4[]={0,0,0,0,1,1,1,1},s[4][4][3];for(int i=0;i<4;i++)for(int j=0;j<4;j++){s[i][j][0]=i/3.f-.5f;s[i][j][1]=j/3.f-.5f;s[i][j][2]=0;}
 clear();BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);ES(n);l=lit();check(abs(l-10000)<250,"surface, pixels of 10000",l);
 /* the same with a round hole: outer edge counterclockwise, hole clockwise, radius .25 of the square */
 GLfloat edge[]={0,0,1,0,1,1,0,1,0,0},hole[33*2];for(int i=0;i<33;i++){double a=-i*2*M_PI/32;hole[i*2]=.5+.25*cos(a);hole[i*2+1]=.5+.25*sin(a);}hole[64]=hole[0];hole[65]=hole[1];
 clear();BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);BT(n);Pwl(n,5,edge,2,100210);ET(n);BT(n);Pwl(n,33,hole,2,100210);ET(n);ES(n);
 l=lit();check(abs(l-8037)<250&&!at(0,0)&&at(.4,.4),"surface with a hole, pixels of 8037",l);
 /* trimmed by a NURBS curve: full circle, clockwise hole */
 GLfloat kc[]={0,0,0,.25,.25,.5,.5,.75,.75,1,1,1},cc[27];double dx[]={1,1,0,-1,-1,-1,0,1,1},dy[]={0,-1,-1,-1,0,1,1,1,0};for(int i=0;i<9;i++){float W=i&1?q:1;cc[i*3]=(.5+.25*dx[i])*W;cc[i*3+1]=(.5+.25*dy[i])*W;cc[i*3+2]=W;}
 clear();BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);BT(n);Pwl(n,5,edge,2,100210);ET(n);BT(n);Curve(n,12,kc,3,cc,3,100211);ET(n);ES(n);
 l=lit();check(abs(l-8037)<250&&!at(0,0),"hole from a rational curve, pixels of 8037",l);
 /* in a display list, as CAD programs do */
 glNewList(1,GL_COMPILE);BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);ES(n);glEndList();clear();glCallList(1);l=lit();check(abs(l-10000)<250,"from a display list",l);
 check(errors==0,"no errors so far",errors);
 /* mistakes must be reported and not crash */
 GLfloat kb[]={0,0,1,0,1,1};BC(n);Curve(n,6,kb,4,arc,3,GL_MAP1_VERTEX_4);EC(n);check(errors>0,"wrong knots are reported, code",lasterr);errors=0;
 BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);BT(n);GLfloat rev[]={0,0,0,1,1,1,1,0,0,0},cross[]={0,0,1,1,1,0,0,1,0,0};Pwl(n,5,cross,2,100210);ET(n);ES(n);check(1,"crossing trim survived, errors",errors);errors=0;
 BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);BT(n);Pwl(n,3,edge,2,100210);ET(n);ES(n);check(1,"open trim survived, errors",errors);errors=0;
 clear();BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);ES(n);l=lit();check(abs(l-10000)<250&&!errors,"draws again after mistakes",l);
 /* tessellator: a cylinder given back to the program instead of drawn */
 Prop(n,100160,100161);CB(n,100164,(void(CALLBACK*)(void))onbegin);CB(n,100165,(void(CALLBACK*)(void))onvertex);CB(n,100166,(void(CALLBACK*)(void))onnormal);
 GLfloat k2[]={0,0,1,1},cy[3][2][4];for(int i=0;i<3;i++)for(int j=0;j<2;j++){float W=arc[i*4+3];cy[i][j][0]=arc[i*4];cy[i][j][1]=arc[i*4+1];cy[i][j][2]=(j-.5f)*W;cy[i][j][3]=W;}
 BS(n);Surf(n,6,k3,4,k2,8,4,&cy[0][0][0],3,2,GL_MAP2_VERTEX_4);ES(n);check(begins&&verts>8&&offsphere<1e-4,"tessellator gives points on the cylinder, off by",offsphere);check(norms>0,"and normals",norms);
 /* own matrices */
 Prop(n,100200,0);GLfloat id[16]={1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};GLint vp[]={0,0,N,N};Load(n,id,id,vp);verts=0;BS(n);Surf(n,6,k3,4,k2,8,4,&cy[0][0][0],3,2,GL_MAP2_VERTEX_4);ES(n);check(verts>8,"with matrices from the program",verts);
Del(n);
 if(c==3&&v[2][0]=='p'){FILE*o=fopen(v[3-1]+1,"wb");GLfloat cs[4][4][4],ns[4][4][3],ts[4][4][2];
  for(int i=0;i<4;i++)for(int j=0;j<4;j++){float W=(i+j)%2?.7f:1;s[i][j][0]=i*.5f-.75f;s[i][j][1]=j*.5f-.75f;s[i][j][2]=(i%3?1:0)*(j%3?1:0)*.9f;cs[i][j][0]=i/3.f;cs[i][j][1]=j/3.f;cs[i][j][2]=.5;cs[i][j][3]=1;ns[i][j][0]=.3f*(i-1.5f);ns[i][j][1]=.3f*(j-1.5f);ns[i][j][2]=1;ts[i][j][0]=i;ts[i][j][1]=j;}
  GLfloat hom[4][4][4];for(int i=0;i<4;i++)for(int j=0;j<4;j++){float W=(i+j)%2?.5f:1.3f;for(int k=0;k<3;k++)hom[i][j][k]=s[i][j][k]*W;hom[i][j][3]=W;}
  unsigned char tex[4*4*4];for(int i=0;i<64;i++)tex[i]=i*37;glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA,4,4,0,GL_RGBA,GL_UNSIGNED_BYTE,tex);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
  GLfloat lp[]={.5,.6,1,0};glLightfv(GL_LIGHT0,GL_POSITION,lp);glEnable(GL_LIGHT0);glEnable(GL_DEPTH_TEST);glColorMaterial(GL_FRONT_AND_BACK,GL_AMBIENT_AND_DIFFUSE);glLightModeli(GL_LIGHT_MODEL_TWO_SIDE,1);
  int modes[]={100012,100240,100241},how[]={100215,100216,100217};
  for(int shot=0;shot<48;shot++){int m2=shot%3,what2=shot/3%4,trim=shot/12%2,rat=shot/24;
   glPushMatrix();glRotatef(35,1,.4f,0);n=New();Prop(n,100204,modes[m2]);Prop(n,100202,how[(shot/3)%3]);Prop(n,100203,12);Prop(n,100206,9);Prop(n,100207,7);
   {GLfloat am[]={.2,.2,.2,1},di[]={.8,.8,.8,1};glMaterialfv(GL_FRONT_AND_BACK,GL_AMBIENT,am);glMaterialfv(GL_FRONT_AND_BACK,GL_DIFFUSE,di);}
   clear();glNormal3f(0,0,1);
   if(what2==0)glEnable(GL_AUTO_NORMAL),glEnable(GL_LIGHTING);if(what2==1)glEnable(GL_LIGHTING);if(what2==2)glEnable(GL_COLOR_MATERIAL);if(what2==3)glEnable(GL_TEXTURE_2D);
   BS(n);if(what2==1)Surf(n,8,k4,8,k4,12,3,&ns[0][0][0],4,4,GL_MAP2_NORMAL);if(what2==2)Surf(n,8,k4,8,k4,16,4,&cs[0][0][0],4,4,GL_MAP2_COLOR_4);if(what2==3)Surf(n,8,k4,8,k4,8,2,&ts[0][0][0],4,4,GL_MAP2_TEXTURE_COORD_2);
   if(rat)Surf(n,8,k4,8,k4,16,4,&hom[0][0][0],4,4,GL_MAP2_VERTEX_4);else Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);
   if(trim){BT(n);Pwl(n,5,edge,2,100210);ET(n);BT(n);Pwl(n,33,hole,2,100210);ET(n);}ES(n);
   glDisable(GL_AUTO_NORMAL);glDisable(GL_LIGHTING);glDisable(GL_COLOR_MATERIAL);glDisable(GL_TEXTURE_2D);
   BC(n);Curve(n,6,k3,4,arc,3,GL_MAP1_VERTEX_4);EC(n);Del(n);glPopMatrix();lit();fwrite(px,1,sizeof px,o);}
  fclose(o);return 0;}
 if(c>3){ /* random shapes, many of them wrong, for so many seconds */
  DWORD e=GetTickCount()+atoi(v[2])*1000;int count=0,tess=0,left=0,clean=0;errors=0;srand(atoi(v[3]));
#define R (rand()/(float)RAND_MAX)
  DuplicateHandle(GetCurrentProcess(),GetCurrentThread(),GetCurrentProcess(),&mainth,0,0,DUPLICATE_SAME_ACCESS);CreateThread(0,0,watch,0,0,0);
  while((int)(e-GetTickCount())>0){began=GetTickCount();
   n=New();CB(n,100103,(void(CALLBACK*)(void))onerr);int method[]={100215,100216,100217,100208,100209};
   int me=method[rand()%5];float to=R<.1?0:5+R*50;Prop(n,100202,me);Prop(n,100203,to);Prop(n,100206,R*20);Prop(n,100207,R*20);Prop(n,100204,R<.5?100012:R<.5?100240:100241);Prop(n,100201,R<.5);
   if(R<.3){tess++;Prop(n,100160,100161);CB(n,100164,(void(CALLBACK*)(void))onbegin);CB(n,100165,(void(CALLBACK*)(void))onvertex);CB(n,100166,(void(CALLBACK*)(void))onnormal);}
   int fin=1,os=2+rand()%6,ot=2+rand()%6,ns=os+rand()%5,nt=ot+rand()%5,wrong=R<.2;GLfloat ks[32],kt[32],p[12][12][4];
   GLfloat*K[]={ks,kt};int O[]={os,ot},M[]={ns,nt};
   for(int d=0;d<2;d++){int nk=O[d]+M[d];for(int i=0;i<nk;i++)K[d][i]=i<O[d]?0:i>=M[d]?1:(i-O[d]+1+(R<.3?0:R*.9f))/(M[d]-O[d]+2.f);for(int i=1;i<nk;i++)if(!wrong&&K[d][i]<K[d][i-1])K[d][i]=K[d][i-1];if(wrong)K[d][rand()%nk]=R*2-.5f;}
   for(int i=0;i<12;i++)for(int j=0;j<12;j++){float W=R<.02?0:.3f+R;p[i][j][0]=(R*2-1)*W;p[i][j][1]=(R*2-1)*W;p[i][j][2]=(R*2-1)*W;p[i][j][3]=W;}
   if(R<.1)p[0][0][0]=NAN;if(R<.1)p[1][1][1]=1e30f;
   int dim=R<.5?3:4;{int nan=0,big=0;for(int i=0;i<576;i++){float z=((GLfloat*)p)[i];nan+=z!=z;big+=fabsf(z)>1e9;}sprintf(what,"method %d tol %g orders %d %d wrongknots %d dim %d nan %d big %d",me,to,os,ot,wrong,dim,nan,big);}GLenum type=dim==3?GL_MAP2_VERTEX_3:GL_MAP2_VERTEX_4;
   if(R<.2){BC(n);Curve(n,os+ns,ks,16,&p[0][0][0],os,dim==3?GL_MAP1_VERTEX_3:GL_MAP1_VERTEX_4);if(rand()%10)EC(n);else fin=0;}
   else{BS(n);Surf(n,os+ns,ks,ot+nt,kt,sizeof p[0]/4,4,&p[0][0][0],os,ot,type);
    if(R<.2){GLfloat no[12][12][3];for(int i=0;i<432;i++)((GLfloat*)no)[i]=R;Surf(n,os+ns,ks,ot+nt,kt,36,3,&no[0][0][0],os,ot,GL_MAP2_NORMAL);}
    int loops=rand()%4;if(loops){BT(n);Pwl(n,5,edge,2,100210);ET(n);}
    for(int l2=1;l2<loops;l2++){int m2=4+rand()%20;GLfloat h[60];double x=.2+R*.6,y=.2+R*.6,r=R*.3,dir=R<.8?-1:1;for(int i=0;i<m2;i++){h[i*2]=x+r*cos(dir*i*2*M_PI/(m2-1))+(R<.1?R:0);h[i*2+1]=y+r*sin(dir*i*2*M_PI/(m2-1));}if(R<.9){h[m2*2-2]=h[0];h[m2*2-1]=h[1];}
     BT(n);if(R<.3)Curve(n,12,kc,3,cc,3,100211);else Pwl(n,m2,h,2,100210);if(R<.95)ET(n);}
    if(rand()%20)ES(n);else fin=0;}
   Del(n);count++;began=0;{GLint dep=0;glGetIntegerv(GL_ATTRIB_STACK_DEPTH,&dep);if(dep&&fin)left++;while(dep-->0)glPopAttrib();}{GLenum g=glGetError();static int told;if(g&&!wrong&&to>0&&strstr(what,"nan 0 big 0"))clean++;if(g&&told++<5)printf("glerror %x after %s\n",g,what);while(glGetError());}
  }
  check(1,"random shapes survived",count);check(!left,"  left the OpenGL state changed",left);check(1,"  clean shapes with an OpenGL error",clean);check(1,"  of them given to the program",tess);check(1,"  errors reported",errors);
 }
 DWORD t=GetTickCount();for(int i=0;i<300;i++){n=New();BS(n);Surf(n,8,k4,8,k4,12,3,&s[0][0][0],4,4,GL_MAP2_VERTEX_3);ES(n);Del(n);}glFinish();check(1,"300 renderers made, used and deleted, ms",GetTickCount()-t);
 check(glGetError()==0,"OpenGL has no error",0);printf(bad?"%d FAILED\n":"ALL PASSED\n",bad);return bad;}
