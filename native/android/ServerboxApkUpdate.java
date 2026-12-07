package com.serverbox.serverbox;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.MethodChannel;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.*;
import java.net.URL;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.net.ssl.HttpsURLConnection;

public final class ServerboxApkUpdate {
  private static final String REPO="https://github.com/rahavard01/SERVERBOX/releases/download/";
  private static final String API="https://api.github.com/repos/rahavard01/SERVERBOX/releases?per_page=50";
  private static final long MAX_APK=256L*1024*1024;
  private final Activity activity;
  private final File dir, apk, metadata;
  private final AtomicBoolean busy=new AtomicBoolean();
  private volatile String state="idle", version="";
  private volatile int progress=0;
  public ServerboxApkUpdate(Activity a){
    activity=a;dir=new File(a.getCacheDir(),"serverbox-apk");apk=new File(dir,"update.apk");metadata=new File(dir,"manifest.json");
  }
  public void attach(MethodChannel channel){
    channel.setMethodCallHandler((call,result)->{
      if("status".equals(call.method)){result.success(info());return;}
      if(!"check".equals(call.method)&&!"install".equals(call.method)){result.notImplemented();return;}
      if(!busy.compareAndSet(false,true)){result.success(info());return;}
      if((activity.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE)!=0){
        state="debug";busy.set(false);result.success(info());return;
      }
      new Thread(()->{
        try{
          if("check".equals(call.method))check();
          else install();
        }catch(Exception e){state="install".equals(call.method)?"installError":"unavailable";}
        finally{busy.set(false);activity.runOnUiThread(()->result.success(info()));}
      },"serverbox-apk-update").start();
    });
  }
  private Map<String,Object> info(){
    Map<String,Object> m=new HashMap<>();m.put("state",state);m.put("version",version);m.put("progress",progress);return m;
  }
  private static final class Manifest {
    final String version, tag, url, sha;
    final long code,size;
    Manifest(String wire)throws Exception{
      JSONObject j=new JSONObject(wire);version=j.getString("version");tag=j.getString("tag");
      url=j.getString("url");sha=j.getString("sha256");code=j.getLong("versionCode");size=j.getLong("size");
      if(!version.matches("[0-9]{1,4}\\.[0-9]{1,3}\\.[0-9]{1,3}")||
          !tag.equals("android-v"+version)||!url.equals(REPO+tag+"/SERVERBOX-Android.apk")||
          !sha.matches("[a-f0-9]{64}")||code<=0||size<=0||size>MAX_APK)throw new IOException("manifest");
    }
  }
  private static boolean allowed(URL u){
    String h=u.getHost().toLowerCase(Locale.ROOT);
    return "https".equals(u.getProtocol())&&u.getUserInfo()==null&&(u.getPort()==-1||u.getPort()==443)&&
      Arrays.asList("api.github.com","github.com","release-assets.githubusercontent.com","objects.githubusercontent.com","github-releases.githubusercontent.com").contains(h);
  }
  private static HttpsURLConnection connect(String address)throws Exception{
    URL u=new URL(address);
    for(int i=0;i<6;i++){
      if(!allowed(u))throw new SecurityException("host");
      HttpsURLConnection c=(HttpsURLConnection)u.openConnection();
      c.setConnectTimeout(12000);c.setReadTimeout(20000);c.setInstanceFollowRedirects(false);
      c.setRequestProperty("User-Agent","SERVERBOX-Android-Updater");
      int status=c.getResponseCode();
      if(status==200)return c;
      String location=c.getHeaderField("Location");c.disconnect();
      if(status<300||status>=400||location==null)throw new IOException("HTTP "+status);
      u=new URL(u,location);
    }
    throw new IOException("redirect limit");
  }
  private static String read(InputStream in,int limit)throws Exception{
    try(InputStream stream=in;ByteArrayOutputStream out=new ByteArrayOutputStream()){
      byte[] b=new byte[8192];int n;while((n=stream.read(b))!=-1){if(out.size()+n>limit)throw new IOException("metadata limit");out.write(b,0,n);}
      return out.toString("UTF-8");
    }
  }
  private static String fetch(String url,int limit)throws Exception{
    HttpsURLConnection c=connect(url);try{return read(c.getInputStream(),limit);}finally{c.disconnect();}
  }
  private static long code(PackageInfo p){return Build.VERSION.SDK_INT>=28?p.getLongVersionCode():p.versionCode;}
  private static int flags(){return Build.VERSION.SDK_INT>=28?PackageManager.GET_SIGNING_CERTIFICATES:PackageManager.GET_SIGNATURES;}
  private static Signature[] signatures(PackageInfo p){return Build.VERSION.SDK_INT>=28?(p.signingInfo==null?null:p.signingInfo.getApkContentsSigners()):p.signatures;}
  private static String hex(byte[] bytes){StringBuilder s=new StringBuilder();for(byte b:bytes)s.append(String.format(Locale.ROOT,"%02x",b&255));return s.toString();}
  private static String hash(File f)throws Exception{
    MessageDigest d=MessageDigest.getInstance("SHA-256");
    try(InputStream in=new FileInputStream(f)){byte[] b=new byte[65536];int n;while((n=in.read(b))!=-1)d.update(b,0,n);}
    return hex(d.digest());
  }
  private PackageInfo installed()throws Exception{return activity.getPackageManager().getPackageInfo(activity.getPackageName(),flags());}
  private void validate(File file,Manifest m)throws Exception{
    if(!file.isFile()||file.length()!=m.size||!hash(file).equals(m.sha))throw new SecurityException("APK checksum");
    PackageInfo current=installed();
    PackageInfo candidate=activity.getPackageManager().getPackageArchiveInfo(file.getAbsolutePath(),flags());
    Signature[] before=signatures(current),after=candidate==null?null:signatures(candidate);
    if(candidate==null||!current.packageName.equals(candidate.packageName)||!m.version.equals(candidate.versionName)||
        code(candidate)!=m.code||code(current)>=m.code||before==null||after==null||
        before.length!=1||after.length!=1||!before[0].equals(after[0]))throw new SecurityException("APK identity");
  }
  private static long semver(String tag){
    if(!tag.matches("android-v[0-9]{1,4}\\.[0-9]{1,3}\\.[0-9]{1,3}"))return -1;
    String[] p=tag.substring(9).split("\\.");
    return Long.parseLong(p[0])*1000000+Long.parseLong(p[1])*1000+Long.parseLong(p[2]);
  }
  private Manifest cached()throws Exception{
    if(!metadata.isFile()||!apk.isFile())return null;
    Manifest m=new Manifest(read(new FileInputStream(metadata),32768));validate(apk,m);return m;
  }
  private void check()throws Exception{
    state="checking";Manifest cached=null;
    try{cached=cached();}catch(Exception e){apk.delete();metadata.delete();}
    if(cached!=null){version=cached.version;state="ready";progress=100;return;}
    JSONArray releases=new JSONArray(fetch(API,2*1024*1024));
    String tag="";long best=-1;
    for(int i=0;i<releases.length();i++){
      JSONObject j=releases.getJSONObject(i);if(j.optBoolean("draft")||j.optBoolean("prerelease"))continue;
      String t=j.optString("tag_name");long score=semver(t);if(score>best){best=score;tag=t;}
    }
    if(best<0){state="unavailable";return;}
    String wire=fetch(REPO+tag+"/android-update.json",32768);Manifest m=new Manifest(wire);
    if(!tag.equals(m.tag))throw new SecurityException("release tag");
    if(m.code<=code(installed())){state="latest";return;}
    if(!dir.exists()&&!dir.mkdirs())throw new IOException("cache");
    version=m.version;progress=0;state="downloading";
    File part=new File(dir,"update.part");part.delete();
    HttpsURLConnection c=connect(m.url);
    long deadline=System.currentTimeMillis()+300000;
    try{
      try(InputStream in=c.getInputStream();FileOutputStream out=new FileOutputStream(part)){
        long total=0;byte[] b=new byte[65536];int n;
        while((n=in.read(b))!=-1){total+=n;if(total>m.size||System.currentTimeMillis()>deadline)throw new IOException("download limit");out.write(b,0,n);progress=(int)(total*100/m.size);}
      }
      // PackageManager needs a .apk suffix for reliable archive parsing.
      File candidate=new File(dir,"candidate.apk");candidate.delete();
      if(!part.renameTo(candidate))throw new IOException("rename");
      try{validate(candidate,m);apk.delete();if(!candidate.renameTo(apk))throw new IOException("stage");}finally{candidate.delete();}
      try(FileOutputStream out=new FileOutputStream(metadata)){out.write(wire.getBytes("UTF-8"));}
      state="ready";progress=100;
    }finally{c.disconnect();part.delete();}
  }
  private void install()throws Exception{
    Manifest m=cached();if(m==null)throw new IOException("no update");
    version=m.version;progress=100;
    if(Build.VERSION.SDK_INT>=26&&!activity.getPackageManager().canRequestPackageInstalls()){
      state="permission";
      activity.runOnUiThread(()->activity.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+activity.getPackageName()))));return;
    }
    Uri uri=FileProvider.getUriForFile(activity,activity.getPackageName()+".apkupdate",apk);
    Intent intent=new Intent(Intent.ACTION_VIEW);
    intent.setDataAndType(uri,"application/vnd.android.package-archive");intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    state="ready";activity.runOnUiThread(()->{try{activity.startActivity(intent);}catch(Exception e){state="installError";}});
  }
}
