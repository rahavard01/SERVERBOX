//go:build windows

package main

import (
 "archive/zip"
 "context"
 "crypto/sha256"
 "encoding/hex"
 "encoding/json"
 "errors"
 "fmt"
 "io"
 "log"
 "net/http"
 "net/url"
 "os"
 "os/exec"
 "path/filepath"
 "regexp"
 "strconv"
 "strings"
 "syscall"
 "time"
 "unsafe"
)

const api = "https://api.github.com/repos/rahavard01/SERVERBOX/releases/latest"
const releaseBase = "https://github.com/rahavard01/SERVERBOX/releases/download/"
const updateName = "SERVERBOX-Update-x64.zip"
const maxZip = int64(256 << 20)
const maxExpanded = uint64(768 << 20)
var versionRE = regexp.MustCompile("^[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}$")
var hashRE = regexp.MustCompile("^[a-fA-F0-9]{64}$")
var kernel = syscall.NewLazyDLL("kernel32.dll")
var createMutex = kernel.NewProc("CreateMutexW")

type state struct {
 Good string
 Pending string
 Trial string
 Rejected string
}
type asset struct {
 Name string
 Size int64
 Digest string
}
type release struct {
 Tag string `json:"tag_name"`
 Draft bool
 Prerelease bool
 Assets []asset
}
type launcher struct {
 root, dir, baseline string
 s state
}

func validVersion(v string) bool { return versionRE.MatchString(v) }
func compare(a,b string) int {
 if !validVersion(a) { if !validVersion(b) { return 0 }; return -1 }
 if !validVersion(b) { return 1 }
 aa,bb:=strings.Split(a,"."),strings.Split(b,".")
 for i:=range aa { x,_:=strconv.Atoi(aa[i]); y,_:=strconv.Atoi(bb[i]); if x<y{return -1};if x>y{return 1} }
 return 0
}
func atomicWrite(path string,data []byte) error {
 f,e:=os.CreateTemp(filepath.Dir(path),".tmp-"); if e!=nil{return e}
 name:=f.Name(); defer os.Remove(name)
 if _,e=f.Write(data);e!=nil{f.Close();return e}
 if e=f.Sync();e!=nil{f.Close();return e}
 if e=f.Close();e!=nil{return e}
 return os.Rename(name,path)
}
func readVersion(dir string) string {
 data,e:=os.ReadFile(filepath.Join(dir,"version.txt"));if e!=nil{return ""}
 v:=strings.TrimSpace(string(data));if !validVersion(v){return ""};return v
}
func usable(dir,v string) bool {
 if !validVersion(v)||readVersion(dir)!=v{return false}
 for _,p:=range []string{"serverbox.exe","flutter_windows.dll","data/flutter_assets/AssetManifest.bin"}{
  i,e:=os.Stat(filepath.Join(dir,filepath.FromSlash(p)));if e!=nil||!i.Mode().IsRegular(){return false}
 }
 return true
}
func (l *launcher) path(v string) string {return filepath.Join(l.dir,"versions",v)}
func (l *launcher) load() {
 data,e:=os.ReadFile(filepath.Join(l.dir,"state.json"));if e==nil&&len(data)<16384{_ = json.Unmarshal(data,&l.s)}
 for _,p:=range []*string{&l.s.Good,&l.s.Pending,&l.s.Trial,&l.s.Rejected}{if !validVersion(*p){*p=""}}
}
func (l *launcher) save() error {
 data,e:=json.Marshal(l.s);if e!=nil{return e};return atomicWrite(filepath.Join(l.dir,"state.json"),data)
}
func (l *launcher) good() (string,string) {
 if compare(l.s.Good,l.baseline)>0 && usable(l.path(l.s.Good),l.s.Good){return l.path(l.s.Good),l.s.Good}
 return filepath.Join(l.root,"app"),l.baseline
}
func (l *launcher) recoverInterrupted() error {
 if l.s.Trial==""{return nil}
 l.s.Rejected=l.s.Trial
 if l.s.Pending==l.s.Trial{l.s.Pending=""}
 l.s.Trial=""
 return l.save()
}
func (l *launcher) selectApp() (dir,v string,trial bool) {
 dir,v=l.good()
 p:=l.s.Pending
 if p!="" && !usable(l.path(p),p){l.s.Pending="";_ = l.save();p=""}
 if compare(p,v)>0 && p!=l.s.Rejected && usable(l.path(p),p) {
  l.s.Trial=p
  if e:=l.save();e==nil{return l.path(p),p,true}
  l.s.Trial=""
 }
 return
}
func (l *launcher) reject(v string) {
 l.s.Rejected=v;l.s.Pending="";l.s.Trial=""
 if e:=l.save();e!=nil{log.Print("cannot record rollback: ",e)}
}
func (l *launcher) promote(v string) error {
 old:=l.s
 l.s.Good=v;l.s.Pending="";l.s.Trial=""
 if e:=l.save();e!=nil{l.s=old;return e}
 return nil
}
func mutex(root string) (func(),error) {
 id:=sha256.Sum256([]byte(strings.ToLower(filepath.Clean(root))))
 name,_:=syscall.UTF16PtrFromString("Local\\SERVERBOX-"+hex.EncodeToString(id[:]))
 // The existence of the named kernel object, not thread ownership, is the lock.
 h,_,e:=createMutex.Call(0,0,uintptr(unsafe.Pointer(name)))
 if h==0{return nil,e}
 if e==syscall.Errno(183){syscall.CloseHandle(syscall.Handle(h));return nil,errors.New("already running")}
 return func(){syscall.CloseHandle(syscall.Handle(h))},nil
}

func main(){
 exe,e:=os.Executable();if e!=nil{return};root:=filepath.Dir(exe)
 unlock,e:=mutex(root);if e!=nil{return};defer unlock()
 l:=launcher{root:root,dir:filepath.Join(root,".serverbox-update"),baseline:readVersion(filepath.Join(root,"app"))}
 if !usable(filepath.Join(root,"app"),l.baseline){notify("SERVERBOX installation is incomplete. Reinstall the program.");return}
 if e=os.MkdirAll(filepath.Join(l.dir,"versions"),0700);e!=nil {
  cmd:=exec.Command(filepath.Join(root,"app","serverbox.exe"));cmd.Dir=filepath.Join(root,"app");_ = cmd.Run();return
 }
 if f,e:=os.OpenFile(filepath.Join(l.dir,"launcher.log"),os.O_CREATE|os.O_WRONLY|os.O_TRUNC,0600);e==nil{defer f.Close();log.SetOutput(f)}
 l.load()
 if e=l.recoverInterrupted();e!=nil{log.Print(e);l.s.Pending="";l.s.Trial=""}
 dir,v,trial:=l.selectApp()
 if e=l.run(dir,v,trial);e!=nil{
  log.Print("application start/exit: ",e)
  if trial{
   l.reject(v)
   dir,v=l.good()
   if e=l.run(dir,v,false);e!=nil{notify("SERVERBOX could not start. Reinstall the program.")}
  }else if dir!=filepath.Join(root,"app"){
   // A previously accepted bundle may become damaged. Fall back only after a failed launch.
   l.s.Rejected=v;l.s.Good="";_ = l.save()
   if e=l.run(filepath.Join(root,"app"),l.baseline,false);e!=nil{notify("SERVERBOX could not start. Reinstall the program.")}
  }else{notify("SERVERBOX could not start. Reinstall the program.")}
 }
}
func notify(message string){
 user:=syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW")
 m,_:=syscall.UTF16PtrFromString(message);title,_:=syscall.UTF16PtrFromString("SERVERBOX")
 user.Call(0,uintptr(unsafe.Pointer(m)),uintptr(unsafe.Pointer(title)),0x10)
}

func (l *launcher) run(dir,v string,trial bool) error {
 // A unique, per-launch acknowledgement avoids treating a stale health file as success.
 f,e:=os.CreateTemp(l.dir,"health-");if e!=nil{return e}
 marker:=f.Name();f.Close();os.Remove(marker);defer os.Remove(marker)
 cmd:=exec.Command(filepath.Join(dir,"serverbox.exe"))
 cmd.Dir=dir
 cmd.Env=append(os.Environ(),"SERVERBOX_HEALTH_FILE="+marker,"SERVERBOX_LAUNCHER=1")
 if e=cmd.Start();e!=nil{return e}
 done:=make(chan error,1);go func(){done<-cmd.Wait()}()
 if trial{
  tick:=time.NewTicker(250*time.Millisecond);defer tick.Stop()
  timer:=time.NewTimer(45*time.Second);defer timer.Stop()
  for trial{
   select{
   case err:=<-done:
    if data,e:=os.ReadFile(marker);e==nil&&strings.TrimSpace(string(data))==v{
     if e=l.promote(v);e!=nil{log.Print(e)}
     return nil
    }
    l.reject(v)
    // An intentional early exit does not reopen a window.
    return err
   case <-timer.C:
    log.Print("trial did not acknowledge health; will rollback next launch")
    err:=<-done;l.reject(v);return err
   case <-tick.C:
    if data,e:=os.ReadFile(marker);e==nil&&strings.TrimSpace(string(data))==v{
     if e=l.promote(v);e!=nil{log.Print(e);return <-done}
     trial=false
    }
   }
  }
 }
 ctx,cancel:=context.WithCancel(context.Background())
 updated:=make(chan struct{})
 go func(){
  defer close(updated)
  tick:=time.NewTicker(30*time.Minute);defer tick.Stop()
  for{
   if e:=l.check(ctx,v);e!=nil&&!errors.Is(e,context.Canceled){log.Print("update: ",e)}
   select{case <-ctx.Done():return;case <-tick.C:}
  }
 }()
 e=<-done;cancel();<-updated
 // A normal app session's non-zero exit is not automatically a failed update trial.
 return nil
}

func allowedURL(u *url.URL) bool {
 if u.Scheme!="https"||u.User!=nil||u.Port()!=""{return false}
 switch strings.ToLower(u.Hostname()){
 case "api.github.com","github.com","release-assets.githubusercontent.com","objects.githubusercontent.com","github-releases.githubusercontent.com":return true
 }
 return false
}
var client=&http.Client{Timeout:4*time.Minute,CheckRedirect:func(req *http.Request,via []*http.Request)error{
 if len(via)>5||!allowedURL(req.URL){return errors.New("untrusted redirect")};return nil
}}
func fetch(ctx context.Context,address string)(io.ReadCloser,error){
 u,e:=url.Parse(address);if e!=nil||!allowedURL(u){return nil,errors.New("untrusted update URL")}
 req,e:=http.NewRequestWithContext(ctx,"GET",address,nil);if e!=nil{return nil,e}
 req.Header.Set("User-Agent","SERVERBOX-Windows-Updater/1")
 res,e:=client.Do(req);if e!=nil{return nil,e}
 if res.StatusCode!=200{res.Body.Close();return nil,fmt.Errorf("HTTP %d",res.StatusCode)}
 return res.Body,nil
}
func readBounded(ctx context.Context,address string,limit int64)([]byte,error){
 r,e:=fetch(ctx,address);if e!=nil{return nil,e};defer r.Close()
 b,e:=io.ReadAll(io.LimitReader(r,limit+1));if int64(len(b))>limit{return nil,errors.New("response too large")};return b,e
}
func checksum(data []byte,name string)(string,error){
 for _,line:=range strings.Split(string(data),"\n"){
  f:=strings.Fields(line);if len(f)==2&&strings.TrimPrefix(f[1],"*")==name&&hashRE.MatchString(f[0]){return strings.ToLower(f[0]),nil}
 }
 return "",errors.New("missing package checksum")
}
func (l *launcher) check(ctx context.Context,current string)error{
 body,e:=readBounded(ctx,api,2<<20);if e!=nil{return e}
 var rel release;if e=json.Unmarshal(body,&rel);e!=nil{return e}
 if rel.Draft||rel.Prerelease||!strings.HasPrefix(rel.Tag,"v"){return nil}
 v:=strings.TrimPrefix(rel.Tag,"v")
 if !validVersion(v)||compare(v,current)<=0||compare(v,l.s.Pending)<=0||compare(v,l.s.Rejected)<=0{return nil}
 var a asset;var manifest bool
 for _,item:=range rel.Assets{if item.Name==updateName{a=item};if item.Name=="SHA256SUMS.txt"{manifest=true}}
 if a.Size<1||a.Size>maxZip||!manifest{return errors.New("release has no supported update bundle")}
 base:=releaseBase+rel.Tag+"/"
 b,e:=readBounded(ctx,base+"SHA256SUMS.txt",64<<10);if e!=nil{return e}
 hash,e:=checksum(b,updateName);if e!=nil{return e}
 if a.Digest!=""&&!strings.EqualFold(a.Digest,"sha256:"+hash){return errors.New("GitHub asset digest mismatch")}
 tmp,e:=os.CreateTemp(l.dir,"download-*.zip");if e!=nil{return e};defer os.Remove(tmp.Name())
 rd,e:=fetch(ctx,base+updateName);if e!=nil{tmp.Close();return e}
 h:=sha256.New();n,e:=io.Copy(io.MultiWriter(tmp,h),io.LimitReader(rd,maxZip+1));rd.Close();closeErr:=tmp.Close()
 if e!=nil{return e};if closeErr!=nil{return closeErr}
 if n!=a.Size||n>maxZip||hex.EncodeToString(h.Sum(nil))!=hash{return errors.New("package size or digest mismatch")}
 stage,e:=os.MkdirTemp(filepath.Join(l.dir,"versions"),".stage-");if e!=nil{return e};defer os.RemoveAll(stage)
 if e=extract(ctx,tmp.Name(),stage);e!=nil{return e}
 if !usable(stage,v){return errors.New("package version or runtime files invalid")}
 if e=ctx.Err();e!=nil{return e}
 dest:=l.path(v)
 // Only a newer, inactive version can reach this point.
 if e=os.RemoveAll(dest);e!=nil{return e}
 if e=os.Rename(stage,dest);e!=nil{return e}
 old:=l.s.Pending;l.s.Pending=v
 if e=l.save();e!=nil{l.s.Pending=old;return e}
 // Keep the installed baseline and last accepted version; discard older unused downloads.
 entries,_:=os.ReadDir(filepath.Join(l.dir,"versions"))
 for _,entry:=range entries{
  name:=entry.Name()
  if validVersion(name)&&name!=v&&name!=current&&name!=l.s.Good{_ = os.RemoveAll(l.path(name))}
 }
 log.Print("update staged: ",v)
 return nil
}
func safeName(name string)(string,error){
 name=strings.TrimSuffix(name,"/")
 if name==""||strings.ContainsAny(name,"\\:")||strings.HasPrefix(name,"/"){return "",errors.New("unsafe zip path")}
 for _,p:=range strings.Split(name,"/"){
  if p==""||p=="."||p==".."||strings.HasSuffix(p,".")||strings.HasSuffix(p," ")||strings.ContainsAny(p,"<>\"|?*"){return "",errors.New("unsafe zip path")}
  for _,c:=range p{if c<32{return "",errors.New("unsafe zip path")}}
  base:=strings.ToUpper(strings.Split(p,".")[0])
  if base=="CON"||base=="PRN"||base=="AUX"||base=="NUL"||base=="CONIN$"||base=="CONOUT$"||((strings.HasPrefix(base,"COM")||strings.HasPrefix(base,"LPT"))&&len([]rune(base))==4){return "",errors.New("reserved zip path")}
 }
 return filepath.FromSlash(name),nil
}
func extract(ctx context.Context,archive,dest string)error{
 z,e:=zip.OpenReader(archive);if e!=nil{return e};defer z.Close()
 if len(z.File)>20000{return errors.New("too many files")}
 var total uint64;seen:=map[string]bool{}
 for _,f:=range z.File{
  if e=ctx.Err();e!=nil{return e}
  name,e:=safeName(f.Name);if e!=nil{return e}
  key:=strings.ToLower(name);if seen[key]{return errors.New("duplicate zip entry")};seen[key]=true
  if f.UncompressedSize64>maxExpanded-total{return errors.New("expanded package too large")};total+=f.UncompressedSize64
  path:=filepath.Join(dest,name)
  if f.FileInfo().IsDir(){if e=os.MkdirAll(path,0700);e!=nil{return e};continue}
  if !f.Mode().IsRegular(){return errors.New("unsupported zip file")}
  if e=os.MkdirAll(filepath.Dir(path),0700);e!=nil{return e}
  in,e:=f.Open();if e!=nil{return e}
  out,e:=os.OpenFile(path,os.O_CREATE|os.O_EXCL|os.O_WRONLY,0600);if e!=nil{in.Close();return e}
  n,e:=io.Copy(out,io.LimitReader(in,int64(f.UncompressedSize64)+1));in.Close();ce:=out.Close()
  if e!=nil{return e};if ce!=nil{return ce};if uint64(n)!=f.UncompressedSize64{return errors.New("zip entry size mismatch")}
 }
 return nil
}
