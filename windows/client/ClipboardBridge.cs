using System;
using System.Net;
using System.Net.Http;
using System.IO;
using System.Text;
using System.Drawing;
using System.Drawing.Imaging;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Runtime.InteropServices;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    const int WireLimit=12*1024*1024, ClipLimit=8*1024*1024;
    const string ClipTypes=" txt md rst csv tsv json xml yaml yml toml log ini cfg tex sql jpg jpeg png gif bmp webp tif tiff pdf docx xlsx pptx odt ods odp c h cpp hpp rs go java css ts tsx jsx rb r swift kt dart scala zip gz tar tgz 7z mp3 wav ogg mp4 mkv mov webm ";
    sealed class ClipFile {public string name {get;set;} public string data {get;set;}}
    sealed class ClipItem {
      public string kind {get;set;} public string text {get;set;}
      public string error {get;set;} public string data {get;set;}
      public List<ClipFile> files {get;set;}
    }
    sealed class ClipError:Exception {public ClipError(string reason):base(reason){}}
    static JavaScriptSerializer ClipSerializer(){return new JavaScriptSerializer{MaxJsonLength=WireLimit,RecursionLimit=8};}
    static void GuardClip(bool ok,string reason){if(!ok)throw new ClipError(reason);}
    static void CheckItemName(string name){
      GuardClip(!String.IsNullOrWhiteSpace(name)&&Encoding.UTF8.GetByteCount(name)<=220&&
        name.Trim()==name&&!name.StartsWith(".")&&!name.EndsWith(".")&&
        name.IndexOfAny(Path.GetInvalidFileNameChars())<0&&
        !Regex.IsMatch(name,@"[\u007f\u202a-\u202e\u2066-\u2069]|^(aux|nul|con|prn|com[0-9¹²³]|lpt[0-9¹²³])\s*\.",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant)
        && Regex.IsMatch(name,@"\.[a-zA-Z0-9]+$")&&
        ClipTypes.Contains(" "+Path.GetExtension(name).Substring(1).ToLowerInvariant()+" "),"file");
    }
    static void NoRedirection(string file){
      GuardClip(Regex.IsMatch(file,@"^[A-Za-z]:\\") && file.IndexOf(':',2)<0 &&
        String.Equals(Path.GetFullPath(file),file,StringComparison.OrdinalIgnoreCase),"file");
      var drive=new DriveInfo(Path.GetPathRoot(file));
      GuardClip(drive.DriveType==DriveType.Fixed || drive.DriveType==DriveType.Removable,"file");
      List<string> parts=new List<string>();
      for(string p=file;p!=null;p=Path.GetDirectoryName(p))parts.Add(p);
      for(int i=parts.Count-1;i>=0;i--){
        var attr=File.GetAttributes(parts[i]);
        GuardClip((attr&(FileAttributes.ReparsePoint|FileAttributes.Offline))==0,"file");
      }
    }
    static void CheckPixels(int w,int h){
      GuardClip(w>0&&h>0&&w<=8192&&h<=8192&&(long)w*h<=16*1024*1024,"size");
    }
    static ClipItem ReadLocal(IDataObject cb){
      GuardClip(cb!=null,"empty");
      if(cb.GetDataPresent(DataFormats.FileDrop)){
        var names=cb.GetData(DataFormats.FileDrop) as string[];
        GuardClip(names!=null&&names.Length>0&&names.Length<=8,"size");
        var files=new List<ClipFile>();int remaining=ClipLimit;
        var seen=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(string source in names){
          NoRedirection(source);
          string name=Path.GetFileName(source);
          CheckItemName(name);GuardClip(seen.Add(name),"file");
          using(var f=new FileStream(source,FileMode.Open,FileAccess.Read,FileShare.Read)){
            GuardClip(f.Length<=remaining,"size");
            byte[] data=new byte[f.Length];
            for(int i=0,j=0;i<data.Length;i+=j){j=f.Read(data,i,data.Length-i);GuardClip(j>0,"file");}
            remaining-=data.Length;files.Add(new ClipFile{name=name,data=Convert.ToBase64String(data)});
          }
        }
        return new ClipItem{kind="files",files=files};
      }
      if(cb.GetDataPresent(DataFormats.Bitmap)){
        var image=cb.GetData(DataFormats.Bitmap) as Image;
        GuardClip(image!=null,"image");CheckPixels(image.Width,image.Height);
        using(var buffer=new MemoryStream()){
          image.Save(buffer,ImageFormat.Png);GuardClip(buffer.Length<=ClipLimit,"size");
          return new ClipItem{kind="png",data=Convert.ToBase64String(buffer.ToArray())};
        }
      }
      var text=cb.GetData(DataFormats.UnicodeText) as string;
      GuardClip(!String.IsNullOrEmpty(text)&&!text.Contains("\0"),"empty");
      GuardClip(Encoding.UTF8.GetByteCount(text)<=1048576,"size");
      return new ClipItem{kind="text",text=text.Replace("\r\n","\n")};
    }
    static int ReadBigEndian(byte[] b,int i){
      return (b[i]<<24)|(b[i+1]<<16)|(b[i+2]<<8)|b[i+3];
    }
    static readonly string ClipRoot=Path.Combine(PrivateFolder,"clipboard");
    // Only remove this client's own, expired staging folders. Never recurse,
    // follow links, or touch the selected source files on either computer.
    static void ExpireFiles(){
      try{
        if(!Directory.Exists(ClipRoot))return;
        NoRedirection(ClipRoot);
        foreach(string dir in Directory.GetDirectories(ClipRoot,"copy-*")){
          try{
            if(!Regex.IsMatch(Path.GetFileName(dir),@"^copy-[a-f0-9]{32}$"))continue;
            NoRedirection(dir);
            if(Directory.GetLastWriteTimeUtc(dir)>DateTime.UtcNow.AddMinutes(-30))continue;
            foreach(string item in Directory.GetFiles(dir)){
              NoRedirection(item);CheckItemName(Path.GetFileName(item));File.Delete(item);
            }
            Directory.Delete(dir,false);
          }catch(Exception){}
        }
      }catch(Exception){}
    }
    static string StageFiles(List<ClipFile> files,DataObject cb){
      GuardClip(files!=null&&files.Count>0&&files.Count<=8,"size");
      NoRedirection(PrivateFolder);
      Directory.CreateDirectory(ClipRoot);NoRedirection(ClipRoot);
      string dir=Path.Combine(ClipRoot,"copy-"+Guid.NewGuid().ToString("N"));
      int remaining=ClipLimit;var list=new StringCollection();
      Directory.CreateDirectory(dir);NoRedirection(dir);
      foreach(ClipFile f in files){
        CheckItemName(f.name);
        string target=Path.Combine(dir,f.name);
        byte[] data=Convert.FromBase64String(f.data);
        remaining-=data.Length;GuardClip(remaining>=0,"size");
        using(var stream=new FileStream(target,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
          stream.Write(data,0,data.Length);
        }
        // Preserve Internet-zone handling on Windows. Never launch an item.
        MarkDownload(target);
        list.Add(target);
      }
      cb.SetFileDropList(list);
      return dir;
    }
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string file,uint access,uint share,IntPtr security,uint creation,uint flags,IntPtr template);
    static void MarkDownload(string file){
      using(var h=CreateFileW(file+":Zone.Identifier",0x40000000,0,IntPtr.Zero,2,0x80,IntPtr.Zero)){
        GuardClip(!h.IsInvalid,"file");
        using(var s=new FileStream(h,FileAccess.Write)){
          byte[] b=Encoding.ASCII.GetBytes("[ZoneTransfer]\r\nZoneId=3\r\n");s.Write(b,0,b.Length);
        }
      }
    }
    static string HistoryFlag {get{return Path.Combine(PrivateFolder,"win-v.enabled");}}
    static bool IncludeHistory {get{return File.Exists(HistoryFlag);}}
    static void SaveHistory(bool enabled){
      Directory.CreateDirectory(PrivateFolder);
      if(!enabled)File.Delete(HistoryFlag);
      else if(!IncludeHistory)using(File.Open(HistoryFlag,FileMode.CreateNew,FileAccess.Write)){}
      if(IncludeHistory!=enabled)throw new IOException();
    }
    static void HistoryPolicy(DataObject data,bool allow){
      data.SetData("CanIncludeInClipboardHistory",false,new MemoryStream(BitConverter.GetBytes(allow?1:0)));
      data.SetData("CanUploadToCloudClipboard",false,new MemoryStream(new byte[4]));
      if(!allow)data.SetData("ExcludeClipboardContentFromMonitorProcessing",false,new MemoryStream(new byte[4]));
    }
    static DataObject ToLocal(ClipItem value,out Bitmap owned){
      owned=null;
      if(value.kind=="text"){
        GuardClip(!String.IsNullOrEmpty(value.text)&&!value.text.Contains("\0")&&Encoding.UTF8.GetByteCount(value.text)<=1048576,"size");
        var plain=new DataObject();
        plain.SetText(value.text.Replace("\r\n","\n").Replace("\n","\r\n"),TextDataFormat.UnicodeText);
        HistoryPolicy(plain,IncludeHistory);
        return plain;
      }
      var data=new DataObject();
      if(value.kind=="png"){
        byte[] b=Convert.FromBase64String(value.data);
        GuardClip(b.Length>=33&&b.Length<=ClipLimit&&ReadBigEndian(b,0)==unchecked((int)0x89504e47)&&ReadBigEndian(b,4)==0x0d0a1a0a&&ReadBigEndian(b,8)==13&&ReadBigEndian(b,12)==0x49484452,"image");
        CheckPixels(ReadBigEndian(b,16),ReadBigEndian(b,20));
        using(var src=new MemoryStream(b))
        using(var image=Image.FromStream(src,false,true)){
          CheckPixels(image.Width,image.Height);
          owned=new Bitmap(image);data.SetImage(owned);data.SetData("PNG",false,new MemoryStream(b));
        }
      }else if(value.kind=="files")StageFiles(value.files,data);
      else throw new ClipError("empty");
      HistoryPolicy(data,value.kind=="png"&&IncludeHistory);
      return data;
    }
    HttpClient clipClient;
    string boundSession;
    int clipEpoch;
    void ResetClip(){
      clipEpoch++;clipKey=null;boundSession=null;
      if(clipClient!=null){clipClient.Dispose();clipClient=null;}
    }
    async Task<HttpClient> ClipConnection(string bind,int epoch){
      GuardClip(clipEpoch==epoch,"focus");
      if(clipClient!=null&&boundSession==bind)return clipClient;
      var core=view.CoreWebView2;string cookie=null;
      foreach(var item in await core.CookieManager.GetCookiesAsync(Origin+"/")){
        if(item.Name=="cid_local_v1"&&item.IsHttpOnly&&item.Path=="/")cookie=item.Value;
      }
      GuardClip(clipEpoch==epoch,"focus");
      foreach(var token in new[]{cookie,bind})GuardClip(token!=null&&Regex.IsMatch(token,@"\A[A-Za-z0-9_-]{43}\z"),"connect");
      var h=new HttpClientHandler{UseProxy=false,AllowAutoRedirect=false,UseCookies=true,CookieContainer=new CookieContainer()};
      h.CookieContainer.Add(new Uri(Origin),new Cookie("cid_local_v1",cookie,"/"));
      var loopback=ServicePointManager.FindServicePoint(new Uri(Origin),null);
      loopback.UseNagleAlgorithm=false;
      loopback.Expect100Continue=false;
      var client=new HttpClient(h){Timeout=TimeSpan.FromSeconds(12),MaxResponseContentBufferSize=WireLimit};
      client.DefaultRequestHeaders.Add("Origin",Origin);
      client.DefaultRequestHeaders.Add("X-Cid-Bind",bind);
      if(clipClient!=null)clipClient.Dispose();
      boundSession=bind;clipClient=client;return client;
    }
    static async Task<ClipItem> SendClip(HttpClient client,object payload){
      var json=ClipSerializer();
      using(var body=new ByteArrayContent(Encoding.UTF8.GetBytes(json.Serialize(payload)))){
        body.Headers.ContentType=new System.Net.Http.Headers.MediaTypeHeaderValue("application/vnd.cid.clip+json");
        using(var reply=await client.PostAsync(Origin+"/api/cid-desktop",body)){
          GuardClip(reply.IsSuccessStatusCode&&reply.Content.Headers.ContentType.MediaType=="application/json","connect");
          var result=json.Deserialize<ClipItem>(await reply.Content.ReadAsStringAsync());
          if(!String.IsNullOrEmpty(result.error))throw new ClipError(result.error);
          return result;
        }
      }
    }
    readonly System.Threading.SemaphoreSlim clipGate=new System.Threading.SemaphoreSlim(1,1);
    int clipPending;
    int keyAt,clipSequence;
    string clipKey;
    void WatchClipKey(KeyEventArgs e){
      bool insert=e.Shift&&e.KeyCode==Keys.Insert&&!e.Control;
      if(e.Alt||(!insert&&(!e.Control||(e.KeyCode!=Keys.C&&e.KeyCode!=Keys.V))))return;
#if CID_LAB
      if(clipboardTest)ClipTrace("native key "+e.KeyCode);
#endif
      clipKey=(e.KeyCode==Keys.C?"copy":"paste")+(e.Shift&&!insert?"shift":"");
      keyAt=Environment.TickCount;
      string command=clipKey;
      int epoch=clipEpoch,sequence=++clipSequence;
      uint revision=GetClipboardSequenceNumber();
      BeginInvoke((Action)(async delegate{
        if(!ClipFocused()||clipKey!=command)return;
        try{
          var state=await view.CoreWebView2.ExecuteScriptAsync("window.cid?.clipboard?.owns({target:document.activeElement}) ? sessionStorage.getItem('cid.bind') : null");
          if(sequence!=clipSequence||epoch!=clipEpoch||state=="null")return;
          string token=ClipSerializer().Deserialize<string>(state);
          if(!String.IsNullOrEmpty(token))ClipAction(command,token,revision,epoch);
        }catch(Exception){}
      }));
    }
    bool ClipFocused(){
      return !IsDisposed&&Enabled&&Visible&&GetForegroundWindow()==Handle&&view.ContainsFocus&&
        view.CoreWebView2!=null&&view.CoreWebView2.Source==Origin+"/";
    }
    void CheckClipFocus(){GuardClip(ClipFocused(),"focus");}
    string ClipHint(string code){
      switch(code){
        case "size":return "文字最多 1 MiB，图片或文件共 8 MiB，最多 8 个文件。";
        case "file":return "仅支持本地普通文件。请检查格式、路径和文件名，或使用侧栏文件交换。";
        case "empty":return "未找到可粘贴的文字、图片或小文件。";
        case "image":return "图片暂时无法传递，请使用 PNG 或侧栏文件交换。";
        case "focus":return "焦点或剪贴板已变化，操作已取消。";
        default:return "传输未确认，请检查连接或切回侧栏手动模式。";
      }
    }
    async Task PutClip(HttpClient client,ClipItem item,bool shift){
      string wire=ClipSerializer().Serialize(item);
      string id=Guid.NewGuid().ToString("N");
      int size=item.kind=="text"?128000:365000;
      for(int i=0,start=0;start<wire.Length;i++){
        int end=Math.Min(start+size,wire.Length);
        if(Char.IsHighSurrogate(wire[end-1]))end--;
        CheckClipFocus();
        var result=await SendClip(client,new {op="put",id=id,index=i,part=wire.Substring(start,end-start),last=end==wire.Length,shift=shift});
        GuardClip(result.kind=="ok","connect");start=end;
      }
    }
    IDataObject CurrentClipboard(){
#if CID_LAB
      if(clipboardTest){
        if(!liveClip)return testData;
        GuardClip(OwnTestClipboard(),"focus");
      }
#endif
      return Clipboard.GetDataObject();
    }
    void PublishClipboard(DataObject data){
#if CID_LAB
      if(clipboardTest){
        if(!liveClip){testData=data;return;}
        GuardClip(OwnTestClipboard(),"focus");
        WriteFixtureData(data);return;
      }
#endif
      Clipboard.SetDataObject(data,true,5,35);
    }
    async void ShowClipError(string reason){
      try{
        if(ClipFocused())await view.CoreWebView2.ExecuteScriptAsync("window.cid?.clipboard?.notice("+ClipSerializer().Serialize(ClipHint(reason))+")");
      }catch(Exception){}
    }
    async Task<ClipItem> ReadForPaste(uint rev){
      for(int attempt=0;;attempt++){
        CheckClipFocus();
        GuardClip(rev==GetClipboardSequenceNumber(),"focus");
        try{
          var cb=CurrentClipboard();
          if(cb!=null){
            var item=ReadLocal(cb);
            GuardClip(rev==GetClipboardSequenceNumber(),"focus");
            return item;
          }
        }catch(ExternalException){if(attempt>=4)throw;}
        GuardClip(attempt<4,"empty");
        await Task.Delay(8*(attempt+1));
      }
    }
    async void ClipAction(string command,string bind=null,uint revision=0,int epoch=-1){
#if CID_LAB
      if(clipboardTest)ClipTrace("message "+command+" foreground="+ClipFocused());
#endif
      if(!ClipFocused()||clipPending>=3)return;
      // Requires a native shortcut plus a foreground desktop input target.
      // There is no WebMessage command that reads or writes the clipboard.
      bool authorized=epoch==clipEpoch && bind!=null && clipKey==command && unchecked((uint)(Environment.TickCount-keyAt))<1500;
      clipKey=null;
#if CID_LAB
      if(clipboardTest)ClipTrace("action "+command+" native="+authorized);
#endif
      if(!authorized)return;
#if CID_LAB
      var latency=System.Diagnostics.Stopwatch.StartNew();
#endif
      clipPending++;
      await clipGate.WaitAsync();
      Bitmap owned=null;
      try{
        CheckClipFocus();
        bool shift=command.EndsWith("shift");
        uint rev=revision;
        var client=await ClipConnection(bind,epoch);
        {
          CheckClipFocus();
          if(command.StartsWith("paste")){
            GuardClip(rev==GetClipboardSequenceNumber(),"focus");
            ClipItem source=await ReadForPaste(rev);
            GuardClip(epoch==clipEpoch,"focus");
            await PutClip(client,source,shift);
          }else{
            var result=await SendClip(client,new {op="copy",shift=shift});
            GuardClip(epoch==clipEpoch,"focus");
            if(result.kind=="none")return;
            CheckClipFocus();
            var data=ToLocal(result,out owned);
            GuardClip(rev==GetClipboardSequenceNumber(),"focus");
            CheckClipFocus();PublishClipboard(data);
          }
        }
#if CID_LAB
        if(clipboardTest){testClipCount++;ClipTrace("ok "+testClipCount+" "+command+" "+latency.ElapsedMilliseconds+"ms");}
#endif
      }catch(Exception e){
        try{
#if CID_LAB
          if(clipboardTest)ClipTrace("error "+e.GetType().Name+" "+(e is ClipError?e.Message:""));
#endif
          if(epoch==clipEpoch){
            if(e is HttpRequestException||e is TaskCanceledException||(e is ClipError&&e.Message=="connect"))ResetClip();
            ShowClipError(e is ClipError?e.Message:"");
          }
        }catch(Exception){}
      }finally{
#if CID_LAB
        if(clipboardTest&&owned!=null)labImages.Add(owned);
        else
#endif
        if(owned!=null)owned.Dispose();
        clipPending--;clipGate.Release();
      }
    }
    void ClipCleanup(){
      ExpireFiles();
      var timer=new System.Windows.Forms.Timer{Interval=300000};
      timer.Tick+=delegate{ExpireFiles();};timer.Start();
      FormClosed+=delegate{ResetClip();timer.Dispose();};
    }
  }
}
