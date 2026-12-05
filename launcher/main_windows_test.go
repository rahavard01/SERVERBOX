//go:build windows

package main

import (
 "archive/zip"
 "bytes"
 "crypto/sha256"
 "encoding/hex"
 "encoding/json"
 "context"
 "io"
 "net/http"
 "net/url"
 "os"
 "path/filepath"
 "strings"
 "testing"
 "time"
)

func TestMain(m *testing.M) {
 if os.Getenv("SERVERBOX_TEST_CHILD")!="" && os.Getenv("SERVERBOX_LAUNCHER")=="1" {
  if os.Getenv("SERVERBOX_TEST_CHILD")=="fail" {os.Exit(7)}
  marker:=os.Getenv("SERVERBOX_HEALTH_FILE")
  if e:=os.WriteFile(marker,[]byte(readVersion(".")),0600);e!=nil{os.Exit(8)}
  time.Sleep(500*time.Millisecond)
  os.Exit(0)
 }
 os.Exit(m.Run())
}
type offlineTransport struct{}
func (offlineTransport) RoundTrip(req *http.Request)(*http.Response,error){
 return &http.Response{StatusCode:404,Body:io.NopCloser(strings.NewReader("")),Header:make(http.Header),Request:req},nil
}
func fixture(t *testing.T,dir,v string) {
 t.Helper()
 if e:=os.MkdirAll(filepath.Join(dir,"data","flutter_assets"),0700);e!=nil{t.Fatal(e)}
 for path,body:=range map[string]string{"version.txt":v,"flutter_windows.dll":"fixture","data/flutter_assets/AssetManifest.bin":"fixture"}{
  if e:=os.WriteFile(filepath.Join(dir,filepath.FromSlash(path)),[]byte(body),0600);e!=nil{t.Fatal(e)}
 }
 exe,e:=os.Executable();if e!=nil{t.Fatal(e)}
 data,e:=os.ReadFile(exe);if e!=nil{t.Fatal(e)}
 if e=os.WriteFile(filepath.Join(dir,"serverbox.exe"),data,0700);e!=nil{t.Fatal(e)}
}
func makeLauncher(t *testing.T)*launcher{
 t.Helper()
 root:=t.TempDir()
 l:=&launcher{root:root,dir:filepath.Join(root,".serverbox-update"),baseline:"0.2.1"}
 fixture(t,filepath.Join(root,"app"),l.baseline)
 fixture(t,l.path("0.2.2"),"0.2.2")
 l.s.Pending="0.2.2"
 if e:=l.save();e!=nil{t.Fatal(e)}
 return l
}
func TestVersion(t *testing.T){
 if compare("0.2.10","0.2.9")<=0||compare("1.0.0","0.99.99")<=0||validVersion("../2.0")||validVersion("1.0.0-beta"){t.Fatal("version comparison")}
}
func TestInterruptedTrialRollsBack(t *testing.T){
 l:=makeLauncher(t)
 _,v,trial:=l.selectApp();if v!="0.2.2"||!trial{t.Fatal("expected trial")}
 fresh:=launcher{root:l.root,dir:l.dir,baseline:l.baseline};fresh.load()
 if e:=fresh.recoverInterrupted();e!=nil{t.Fatal(e)}
 _,v,trial=fresh.selectApp()
 if v!="0.2.1"||trial||fresh.s.Rejected!="0.2.2"{t.Fatalf("bad recovery: %+v",fresh.s)}
}
func TestHealthPromotesVersion(t *testing.T){
 t.Setenv("SERVERBOX_TEST_CHILD","healthy")
 old:=client;client=&http.Client{Transport:offlineTransport{}};defer func(){client=old}()
 l:=makeLauncher(t);dir,v,trial:=l.selectApp()
 if e:=l.run(dir,v,trial);e!=nil{t.Fatal(e)}
 if l.s.Good!="0.2.2"||l.s.Trial!=""||l.s.Pending!=""{t.Fatalf("not promoted: %+v",l.s)}
}
func TestFailedStartupRejectsVersion(t *testing.T){
 t.Setenv("SERVERBOX_TEST_CHILD","fail")
 l:=makeLauncher(t);dir,v,trial:=l.selectApp()
 if e:=l.run(dir,v,trial);e==nil{t.Fatal("expected failed startup")}
 _,v,trial=l.selectApp()
 if v!="0.2.1"||trial||l.s.Rejected!="0.2.2"{t.Fatalf("not rejected: %+v",l.s)}
}
func TestUnsafeZipNames(t *testing.T){
 for _,name:=range []string{"../evil","/absolute","C:/evil","data\\evil","a/../b","x:stream","CON.txt","a/COM1","a/b.","a//b"}{
  if _,e:=safeName(name);e==nil{t.Errorf("accepted %q",name)}
 }
 if _,e:=safeName("data/flutter_assets/AssetManifest.bin");e!=nil{t.Fatal(e)}
}
func TestZipExtraction(t *testing.T){
 dir:=t.TempDir();path:=filepath.Join(dir,"archive.zip")
 f,e:=os.Create(path);if e!=nil{t.Fatal(e)}
 z:=zip.NewWriter(f);w,e:=z.Create("data/ok.txt");if e!=nil{t.Fatal(e)}
 if _,e=w.Write([]byte("ok"));e!=nil{t.Fatal(e)}
 if e=z.Close();e!=nil{t.Fatal(e)};if e=f.Close();e!=nil{t.Fatal(e)}
 out:=filepath.Join(dir,"out");if e=extract(context.Background(),path,out);e!=nil{t.Fatal(e)}
 data,e:=os.ReadFile(filepath.Join(out,"data","ok.txt"));if e!=nil||string(data)!="ok"{t.Fatal("bad extracted file")}
}
func TestChecksumAndOrigin(t *testing.T){
 hash:=strings.Repeat("a",64)
 if got,e:=checksum([]byte(hash+"  "+updateName+"\r\n"),updateName);e!=nil||got!=hash{t.Fatal(got,e)}
 if _,e:=checksum([]byte(hash+"  other.zip"),updateName);e==nil{t.Fatal("accepted wrong asset")}
}

func TestPublishedBundle(t *testing.T) {
 archive:=os.Getenv("SERVERBOX_TEST_PACKAGE")
 if archive==""{t.Skip("package test is run after Windows packaging")}
 dest:=t.TempDir()
 if e:=extract(context.Background(),archive,dest);e!=nil{t.Fatal(e)}
 if !usable(dest,os.Getenv("SERVERBOX_TEST_VERSION")){t.Fatal("release bundle is incomplete")}
}

type updateTransport struct { files map[string][]byte }
func (t updateTransport) RoundTrip(req *http.Request)(*http.Response,error){
 b,ok:=t.files[req.URL.String()];status:=200;if !ok{status=404}
 return &http.Response{StatusCode:status,Body:io.NopCloser(bytes.NewReader(b)),Header:make(http.Header),Request:req},nil
}
func sampleZip(t *testing.T,version string)[]byte{
 t.Helper();var buf bytes.Buffer;z:=zip.NewWriter(&buf)
 for p,data:=range map[string]string{"version.txt":version,"serverbox.exe":"test executable","flutter_windows.dll":"runtime","data/flutter_assets/AssetManifest.bin":"asset"}{
  w,e:=z.Create(p);if e!=nil{t.Fatal(e)};if _,e=w.Write([]byte(data));e!=nil{t.Fatal(e)}
 }
 if e:=z.Close();e!=nil{t.Fatal(e)};return buf.Bytes()
}
func TestDownloadStageAndRejectTamperedPackage(t *testing.T){
 for _,bad:=range []bool{false,true}{
  l:=makeLauncher(t);l.s.Pending="";_ = l.save()
  const version="0.2.3";payload:=sampleZip(t,version)
  sum:=sha256.Sum256(payload);hash:=hex.EncodeToString(sum[:])
  rel,_:=json.Marshal(release{Tag:"v"+version,Assets:[]asset{{Name:updateName,Size:int64(len(payload)),Digest:"sha256:"+hash},{Name:"SHA256SUMS.txt",Size:100}}})
  if bad{payload=append([]byte(nil),payload...);payload[0]^=1}
  base:=releaseBase+"v"+version+"/"
  old:=client;client=&http.Client{Transport:updateTransport{map[string][]byte{api:rel,base+"SHA256SUMS.txt":[]byte(hash+"  "+updateName+"\n"),base+updateName:payload}}}
  e:=l.check(context.Background(),l.baseline);client=old
  if bad{if e==nil||l.s.Pending!=""{t.Fatal("tampered package was staged")};continue}
  if e!=nil||l.s.Pending!=version{t.Fatalf("update not staged: %v %+v",e,l.s)}
  _,v,trial:=l.selectApp();if v!=version||!trial{t.Fatal("staged version not selected")}
 }
}
func TestRedirectAllowlist(t *testing.T){
 for _,p:=range []string{"http://github.com/x","https://github.com.evil.example/x","https://github.com:444/x","https://user@github.com/x"}{
  u,e:=url.Parse(p);if e!=nil{t.Fatal(e)};if allowedURL(u){t.Fatal("accepted "+p)}
 }
 u,_:=url.Parse("https://release-assets.githubusercontent.com/file")
 if !allowedURL(u){t.Fatal("official download host rejected")}
}
func TestSingleInstance(t *testing.T){
 root:=t.TempDir()
 release,e:=mutex(root);if e!=nil{t.Fatal(e)}
 if second,e:=mutex(root);e==nil{second();release();t.Fatal("second launcher acquired same instance")}
 release()
 again,e:=mutex(root);if e!=nil{t.Fatal(e)};again()
}
