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
    const int FileLimit=128*1024*1024, WireLimit=12*1024*1024, ClipLimit=8*1024*1024;
    const string ClipTypes=" txt md rst csv tsv json xml yaml yml toml log ini cfg tex sql jpg jpeg png gif bmp webp tif tiff pdf docx xlsx pptx odt ods odp c h cpp hpp rs go java css ts tsx jsx rb r swift kt dart scala zip gz tar tgz 7z mp3 wav ogg mp4 mkv mov webm html htm svg avif heic heif ico jfif jxl psd ai eps doc xls ppt rtf epub mobi pages numbers mdx org adoc ipynb jsonl ndjson json5 parquet feather db sqlite sqlite3 bak diff patch properties conf py pyi sh bash zsh fish js mjs cjs vue svelte scss sass less mts cts php lua pl cs csproj sln fs gradle kts m mm cc cxx hxx hh cu zig asm proto graphql gql lock sum mod make cmake sqlitedb bib ris eml ics vcf srt vtt ass ttf otf woff woff2 rar bz2 xz zst lz4 tbz tbz2 txz deb rpm apk wasm whl flac aac m4a opus aiff wma avi m4v mpg mpeg flv wmv ";
    const string PlainNames=" readme license licence changelog makefile dockerfile containerfile gemfile procfile authors notice copying ";
    sealed class ClipFile {public int size {get;set;} [ScriptIgnore] public string path;public string name {get;set;} public string data {get;set;}}
    sealed class ClipItem {
      public bool newer {get;set;}
      public string transfer {get;set;}
      public string ticket {get;set;}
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
        !Regex.IsMatch(name,@"[\u007f\u202a-\u202e\u2066-\u2069]|^(aux|nul|con|prn|com[0-9¹²³]|lpt[0-9¹²³])\s*\.",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant),"file");
      GuardClip((name.IndexOf(' ')<0&&PlainNames.Contains(" "+name.ToLowerInvariant()+" "))||
        (Regex.IsMatch(name,@"\.[a-zA-Z0-9]+$")&&ClipTypes.Contains(" "+Path.GetExtension(name).Substring(1).ToLowerInvariant()+" ")),"format");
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
        var files=new List<ClipFile>();int remaining=FileLimit;
        var seen=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(string source in names){
          NoRedirection(source);
          string name=Path.GetFileName(source);
          CheckItemName(name);GuardClip(seen.Add(name),"duplicate");
          using(var f=new FileStream(source,FileMode.Open,FileAccess.Read,FileShare.Read)){
            GuardClip(f.Length<=remaining,"size");
            remaining-=(int)f.Length;
            files.Add(new ClipFile{name=name,size=(int)f.Length,path=source});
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
            if(Directory.GetLastWriteTimeUtc(dir)>DateTime.UtcNow.AddMinutes(-15))continue;
            foreach(string item in Directory.GetFiles(dir)){
              NoRedirection(item);CheckItemName(Path.GetFileName(item));File.Delete(item);
            }
            Directory.Delete(dir,false);
          }catch(Exception){}
        }
      }catch(Exception){}
    }
    static async void AbortFiles(HttpClient client,string id){
      try{await SendClip(client,new {op="abort",id=id});}catch(Exception){}
    }
    // Each message fits the existing gateway limits. Never serialize a source path.
    async Task UploadFiles(HttpClient client,List<ClipFile> files,bool shift,uint rev,int epoch){
      string id=Guid.NewGuid().ToString("N");
      var buffer=new byte[600*1024];
      int total=0;foreach(var file in files)total+=file.size;
      int sent=0,milestone=0;
      try{
        for(int i=0;i<files.Count;i++){
          var f=files[i];
          NoRedirection(f.path);
          using(var input=new FileStream(f.path,FileMode.Open,FileAccess.Read,FileShare.Read,65536,true)){
            GuardClip(input.Length==f.size,"file");
            int offset=0;
            do{
              int count=await input.ReadAsync(buffer,0,Math.Min(buffer.Length,f.size-offset));
              GuardClip(count>0||f.size==0,"file");
              // Pause without sending data if another app takes the foreground.
              // The desktop also checks the original X window for every chunk.
              if(!ClipFocused()&&sent>0){
#if CID_LAB
                if(clipboardTest){
                  uint pid;GetWindowThreadProcessId(GetForegroundWindow(),out pid);
                  ClipTrace("paused at "+offset+" pid="+pid+" view="+view.ContainsFocus);
                  await WaitForViewer();
                }
#endif
                for(int wait=0;wait<100&&!ClipFocused();wait++){
                  GuardClip(epoch==clipEpoch&&rev==Revision()&&!IsDisposed,"focus");
                  await Task.Delay(100);
                }
                CheckClipFocus();
                GuardClip(await view.CoreWebView2.ExecuteScriptAsync(ClipState)!="null","focus");
              }
              CheckClipFocus();GuardClip(rev==Revision()&&epoch==clipEpoch,"focus");
              if(total>ClipLimit&&sent>=milestone){
                ClipNotice("正在传入文件  "+(sent*100L/total)+"%");milestone+=total/5;
              }
              bool end=offset+count==f.size,last=end&&i==files.Count-1;
              var response=await SendClip(client,new {op="stage",id=id,name=f.name,index=i,
                offset=offset,end=end,last=last,shift=shift},Convert.ToBase64String(buffer,0,count));
              GuardClip(response.kind=="ok","connect");
              if(last&&epoch==clipEpoch){linkedRevision=rev;localTicket=response.ticket;}
              offset+=count;sent+=count;
            }while(offset<f.size);
          }
        }
        if(total>ClipLimit)ClipNotice("文件已传入桌面");
      }catch{AbortFiles(client,id);throw;}
    }
    async Task<DataObject> DownloadFiles(HttpClient client,ClipItem value,uint rev,int epoch){
      var files=value.files;
      bool stream=value.kind=="download";
      GuardClip(files!=null&&files.Count>0&&files.Count<=8,"size");
      GuardClip(!stream||Regex.IsMatch(value.transfer??"","^[a-f0-9]{32}$"),"file");
      NoRedirection(PrivateFolder);
      Directory.CreateDirectory(ClipRoot);NoRedirection(ClipRoot);
      string dir=Path.Combine(ClipRoot,"copy-"+Guid.NewGuid().ToString("N"));
      int remaining=stream?FileLimit:ClipLimit;
      var list=new StringCollection();
      Directory.CreateDirectory(dir);NoRedirection(dir);
      try{
        long total=0;foreach(var file in files)total+=file.size;
        long done=0,milestone=0;
        for(int i=0;i<files.Count;i++){
          var f=files[i];CheckItemName(f.name);
          string target=Path.Combine(dir,f.name);
          GuardClip(!stream||f.size>=0&&f.size<=remaining,"size");
          using(var output=new FileStream(target,FileMode.CreateNew,FileAccess.Write,FileShare.None,65536,true)){
            list.Add(target);
            int offset=0;
            do{
              GuardClip(epoch==clipEpoch&&rev==Revision(),"focus");
              if(total>ClipLimit&&done>=milestone){
                ClipNotice("正在复制文件  "+(done*100L/total)+"%");milestone+=total/5;
              }
              string encoded=f.data;
              if(stream){
                var part=await SendClip(client,new {op="fetch",transfer=value.transfer,index=i,offset=offset});
                GuardClip(part.kind=="chunk","file");encoded=part.data;
              }
              byte[] data=Convert.FromBase64String(encoded);
              GuardClip(data.Length<=remaining&&(!stream||data.Length<=f.size-offset&&(data.Length!=0||f.size==0)),"size");
              await output.WriteAsync(data,0,data.Length);
              remaining-=data.Length;offset+=data.Length;done+=data.Length;
            }while(stream&&offset<f.size);
          }
          MarkDownload(target);
        }

        Directory.SetLastWriteTimeUtc(dir,DateTime.UtcNow);
        var cb=new DataObject();cb.SetFileDropList(list);HistoryPolicy(cb,false);return cb;
      }catch{
        if(stream)AbortFiles(client,value.transfer);
        try{foreach(string path in list){NoRedirection(path);File.Delete(path);}Directory.Delete(dir,false);}catch(Exception){}
        throw;
      }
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
    static string ClickFlag {get{return Path.Combine(PrivateFolder,"click-copy.enabled");}}
    static string MenuFlag {get{return Path.Combine(PrivateFolder,"menu-paste.enabled");}}
    static uint menuBaseline;
    static void SaveClipOption(string path,bool enabled){
      Directory.CreateDirectory(PrivateFolder);
      if(!enabled)File.Delete(path);
      else if(!File.Exists(path))using(File.Open(path,FileMode.CreateNew,FileAccess.Write)){}
      if(File.Exists(path)!=enabled)throw new IOException();
      if(path==MenuFlag)menuBaseline=GetClipboardSequenceNumber();
    }
    bool CanPrepare(MenuGesture g){
#if CID_LAB
      if(clipboardTest)return testPreload&&g.revision!=linkedRevision;
#endif
      return g.revision!=0&&g.revision!=menuBaseline&&g.revision!=linkedRevision&&File.Exists(MenuFlag);
    }
    static bool SkipPreload(IDataObject cb){
      if(cb.GetDataPresent(DataFormats.FileDrop)||cb.GetDataPresent("FileGroupDescriptorW",false)||
         cb.GetDataPresent("FileGroupDescriptor",false)||cb.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing",false))return true;
      if(!cb.GetDataPresent("CanIncludeInClipboardHistory",false))return false;
      var policy=cb.GetData("CanIncludeInClipboardHistory",false) as MemoryStream;
      return policy==null||policy.Length!=4||BitConverter.ToInt32(policy.ToArray(),0)!=1;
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
      }
      else throw new ClipError("empty");
      HistoryPolicy(data,value.kind=="png"&&IncludeHistory);
      return data;
    }
    HttpClient clipClient;
    string boundSession;
    int clipEpoch;
    void ResetClip(){
      clipEpoch++;localTicket=null;menuGesture=null;boundSession=null;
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
    static Task<ClipItem> SendClip(HttpClient client,object payload,string base64=null){
      return Task.Run(async delegate{return await ExchangeClip(client,payload,base64);});
    }
    static async Task<ClipItem> ExchangeClip(HttpClient client,object payload,string base64){
      var json=ClipSerializer();
      string wire=json.Serialize(payload);
      // Only Convert.ToBase64String output (no quote or escape characters).
      if(base64!=null)wire=wire.Substring(0,wire.Length-1)+",\"data\":\""+base64+"\"}";
      using(var body=new ByteArrayContent(Encoding.UTF8.GetBytes(wire))){
        body.Headers.ContentType=new System.Net.Http.Headers.MediaTypeHeaderValue("application/vnd.cid.clip+json");
        using(var reply=await client.PostAsync(Origin+"/api/cid-desktop",body)){
          GuardClip(reply.IsSuccessStatusCode&&reply.Content.Headers.ContentType.MediaType=="application/json","connect");
          string raw=await reply.Content.ReadAsStringAsync();
          // The gateway forwards compact JSON. Decode bulk base64 without walking it
          // character by character in JavaScriptSerializer. Other replies use normal JSON.
          const string header="{\"kind\":\"chunk\",\"data\":\"";
          if(raw.StartsWith(header,StringComparison.Ordinal)&&raw.EndsWith("\"}",StringComparison.Ordinal)&&raw.Length>=header.Length+2)
            return new ClipItem{kind="chunk",data=raw.Substring(header.Length,raw.Length-header.Length-2)};
          var result=json.Deserialize<ClipItem>(raw);
          if(!String.IsNullOrEmpty(result.error))throw new ClipError(result.error);
          return result;
        }
      }
    }
    readonly System.Threading.SemaphoreSlim clipGate=new System.Threading.SemaphoreSlim(1,1);
    int clipPending;
    int clipSequence;
    uint linkedRevision;
    string localTicket;
    // Reconcile only transitions we wrote ourselves while an input was queued.
    // Any third-party clipboard change invalidates the chain.
    readonly Dictionary<uint,uint> published=new Dictionary<uint,uint>();
    uint Revision(){
#if CID_LAB
      if(clipboardTest&&!liveClip)return testRevision;
#endif
      return GetClipboardSequenceNumber();
    }
    // Observe only the sequence counter. Never read Windows content in the background.
    [DllImport("user32.dll")] static extern bool AddClipboardFormatListener(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool RemoveClipboardFormatListener(IntPtr hwnd);
    uint observedRevision;
    readonly System.Diagnostics.Stopwatch winAge=new System.Diagnostics.Stopwatch();
    void ObserveRevision(){
      uint rev=Revision();
      if(!winAge.IsRunning||observedRevision!=rev){observedRevision=rev;winAge.Restart();}
    }
    long SelectionAge(){
      ObserveRevision();
      return winAge.ElapsedMilliseconds;
    }
    uint ResolveRevision(uint rev){
      uint next;
      for(int i=0;i<published.Count&&published.TryGetValue(rev,out next);i++)rev=next;
      GuardClip(rev==Revision(),"focus");
      return rev;
    }
    void Published(uint prior,ClipItem item){
      uint current=Revision();
      if(current!=prior&&published.Count<12)published[prior]=current;
      linkedRevision=current;
      // File copies use the validated snapshot, not a possibly moved source.
      localTicket=item.kind=="files"||item.kind=="download"?null:item.ticket;
    }
    void EndClip(){
      if(--clipPending==0)published.Clear();
      clipGate.Release();
    }
    const string ClipState="window.cid?.clipboard?.owns({target:document.activeElement}) ? sessionStorage.getItem('cid.bind') : null";
    sealed class MenuGesture {
      public bool button;
      public int epoch,started,sequence;
      public uint revision;
      public Task<string> ticket;
    }
    MenuGesture menuGesture;
    bool MenuCurrent(MenuGesture g){
      return g.epoch==clipEpoch&&g.sequence==clipSequence&&ClipFocused()&&
        unchecked((uint)(Environment.TickCount-g.started))<15000&&g.revision==Revision();
    }
    async Task<string> ArmMenu(MenuGesture g){
      await clipGate.WaitAsync();
      try{
        var state=await view.CoreWebView2.ExecuteScriptAsync(ClipState);
        if(state=="null"||!MenuCurrent(g))return null;
        var client=await ClipConnection(ClipSerializer().Deserialize<string>(state),g.epoch);
        if(!MenuCurrent(g))return null;
        var reply=await SendClip(client,new {op="menu-start",age=SelectionAge()});
        if(reply.kind!="armed"||!Regex.IsMatch(reply.ticket??"","^[a-f0-9]{32}$"))return null;
#if CID_LAB
        if(clipboardTest)ClipTrace("armed "+g.sequence);
#endif
        if(!g.button&&!reply.newer&&menuGesture==g&&MenuCurrent(g)&&CanPrepare(g)){
          try{
            var source=await ReadForPaste(g.revision,true);
            if(source!=null)await PutClip(client,source,false,g.revision,g.epoch,g,reply.ticket);
          }catch(Exception){
            if(menuGesture==g&&MenuCurrent(g))ShowClipError("prepare");
          }
        }
        return reply.ticket;
      }catch(Exception){return null;}
      finally{clipGate.Release();}
    }
    bool ButtonSync(){
#if CID_LAB
      if(clipboardTest)return true;
#endif
      return File.Exists(ClickFlag);
    }
    void BeginMenuCopy(bool button=false){
      menuGesture=null;
      if(!ClipFocused()||clipPending!=0||(button&&!ButtonSync()))return;
      var g=new MenuGesture{button=button,epoch=clipEpoch,started=Environment.TickCount,
        sequence=++clipSequence,revision=Revision()};
      menuGesture=g;g.ticket=ArmMenu(g);
    }
    async void FinishButtonCopy(){
      var g=menuGesture;
      if(g==null||!g.button)return;
      menuGesture=null;
      try{
        var ticket=await g.ticket;
        if(ticket==null)return;
        // Short retries for apps that write their selection asynchronously.
        // Never hold up keyboard shortcuts while waiting for an app.
        foreach(int delay in new[]{65,160,280}){
          await Task.Delay(delay);
          if(!MenuCurrent(g)||!ButtonSync()||clipPending!=0||!clipGate.Wait(0))return;
          try{
            if(!MenuCurrent(g)||clipClient==null||await view.CoreWebView2.ExecuteScriptAsync(ClipState)=="null")return;
            if(!MenuCurrent(g))return;
            var item=await SendClip(clipClient,new {op="click-text",ticket=ticket});
            if(item.kind=="none")continue;
            if(item.kind!="text"||!MenuCurrent(g)||!ButtonSync())return;
            Bitmap unused;
            var data=ToLocal(item,out unused);
            HistoryPolicy(data,false);
            if(!MenuCurrent(g)||await view.CoreWebView2.ExecuteScriptAsync(ClipState)=="null"||!MenuCurrent(g))return;
            PublishClipboard(data);Published(g.revision,item);
#if CID_LAB
            if(clipboardTest)ClipTrace("button text");
#endif
            return;
          }finally{clipGate.Release();}
        }
      }catch(Exception){ /* A missed gesture must leave the current clipboard intact. */ }
    }
    async void FinishMenuCopy(){
      var g=menuGesture;menuGesture=null;
      if(g==null||g.button||clipPending!=0||!MenuCurrent(g))return;
      Bitmap owned=null;
      clipPending++;
      await clipGate.WaitAsync();
      try{
        var ticket=await g.ticket;
        if(ticket==null||!MenuCurrent(g)||clipClient==null)return;
        var result=await SendClip(clipClient,new {op="menu-copy",ticket=ticket,stream=true});
#if CID_LAB
        if(clipboardTest)ClipTrace("menu reply "+result.kind+" current="+MenuCurrent(g));
#endif
        if(result.kind=="none"||!MenuCurrent(g))return;
        var data=result.kind=="download"||result.kind=="files"?
          await DownloadFiles(clipClient,result,g.revision,g.epoch):ToLocal(result,out owned);
        if(g.epoch!=clipEpoch||g.revision!=Revision())return;
        await PublishIfCurrent(data,g.revision,g.epoch);Published(g.revision,result);
        if(result.files!=null)ClipNotice("已复制 "+result.files.Count+" 个文件，可在 Windows 粘贴");
#if CID_LAB
        if(clipboardTest){testClipCount++;ClipTrace("menu "+result.kind);}
#endif
      }catch(Exception e){
        if(e is ClipError&&e.Message!="empty"&&MenuCurrent(g))ShowClipError(e.Message);
      }finally{
#if CID_LAB
        if(clipboardTest&&owned!=null)labImages.Add(owned);
        else
#endif
        if(owned!=null)owned.Dispose();
        EndClip();
      }
    }
    void WatchClipKey(KeyEventArgs e){
      bool insert=e.Shift&&e.KeyCode==Keys.Insert&&!e.Control;
      if(e.Alt||(!insert&&(!e.Control||(e.KeyCode!=Keys.C&&e.KeyCode!=Keys.V))))return;
#if CID_LAB
      if(clipboardTest)ClipTrace("native key "+e.KeyCode);
#endif
      ++clipSequence;
      menuGesture=null;
      string command=(e.KeyCode==Keys.C?"copy":"paste")+(e.Shift&&!insert?"shift":"");
      // Reserve a place before awaiting WebView2. A fast V must not cancel C.
      if(!ClipFocused()||clipPending>=6)return;
      ClipAction(command,Revision(),clipEpoch,Environment.TickCount);
    }
    bool ClipFocused(){
      return !IsDisposed&&Enabled&&Visible&&GetForegroundWindow()==Handle&&view.ContainsFocus&&
        view.CoreWebView2!=null&&view.CoreWebView2.Source==Origin+"/";
    }
    void CheckClipFocus(){GuardClip(ClipFocused(),"focus");}
    string ClipHint(string code){
      switch(code){
        case "busy":return "剪贴板正被占用，请稍后重试。";
        case "prepare":return "右键预载未完成，请用 Ctrl+V 粘贴。";
        case "size":return "文字最多 1 MiB，图片 8 MiB，文件合计 128 MiB，最多 8 个。";
        case "duplicate":return "有同名文件，请分开复制。";
        case "format":return "不支持此文件格式。请使用侧栏文件交换。";
        case "file":return "请从主目录或工作区复制普通文件。文件夹、链接和部分格式请用侧栏文件交换。";
        case "empty":return "未找到可粘贴的文字、图片或文件。";
        case "image":return "图片暂时无法传递，请使用 PNG 或侧栏文件交换。";
        case "focus":return "焦点或剪贴板已变化，操作已取消。";
        default:return "传输未确认，请检查连接或切回侧栏手动模式。";
      }
    }
    async Task PutClip(HttpClient client,ClipItem item,bool shift,uint rev,int epoch,MenuGesture menu=null,string mark=null){
      GuardClip(item.kind=="text"||item.kind=="png","file");
      string wire=ClipSerializer().Serialize(item);
      string id=Guid.NewGuid().ToString("N");
      int size=item.kind=="text"?128000:365000;
      try{
      for(int i=0,start=0;start<wire.Length;i++){
        int end=Math.Min(start+size,wire.Length);
        if(Char.IsHighSurrogate(wire[end-1]))end--;
        CheckClipFocus();
        GuardClip(epoch==clipEpoch&&rev==Revision(),"focus");
        if(menu!=null)GuardClip(menuGesture==menu&&MenuCurrent(menu)&&CanPrepare(menu),"focus");
        var result=await SendClip(client,new {op=menu==null?"put":"prepare",ticket=mark,id=id,index=i,part=wire.Substring(start,end-start),last=end==wire.Length,shift=shift});
        GuardClip(result.kind=="ok","connect");start=end;
        if(end==wire.Length&&epoch==clipEpoch){linkedRevision=rev;localTicket=result.ticket;}
      }
      }catch{AbortFiles(client,id);throw;}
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
        if(!liveClip){testData=data;testRevision++;ObserveRevision();return;}
        GuardClip(OwnTestClipboard(),"focus");
        WriteFixtureData(data);return;
      }
#endif
      Clipboard.SetDataObject(data,true,0,0);
    }
    async Task PublishIfCurrent(DataObject data,uint revision,int epoch){
      for(int attempt=0;;attempt++){
        GuardClip(epoch==clipEpoch&&revision==Revision(),"focus");
        try{PublishClipboard(data);return;}
        catch(ExternalException){if(attempt>=6)throw new ClipError("busy");}
        await Task.Delay(10*(attempt+1));
      }
    }
    void ShowClipError(string reason){ClipNotice(ClipHint(reason));}
    async void ClipNotice(string message){
      try{
        if(ClipFocused())await view.CoreWebView2.ExecuteScriptAsync("window.cid?.clipboard?.notice("+ClipSerializer().Serialize(message)+")");
      }catch(Exception){}
    }
    async Task<ClipItem> ReadForPaste(uint rev,bool prepare=false){
      for(int attempt=0;;attempt++){
        CheckClipFocus();
        GuardClip(rev==Revision(),"focus");
        try{
          var cb=CurrentClipboard();
          if(cb!=null){
            if(prepare&&SkipPreload(cb))return null;
            var item=ReadLocal(cb);
            GuardClip(rev==Revision(),"focus");
            return item;
          }
        }catch(ExternalException){if(attempt>=6)throw new ClipError("busy");}
        GuardClip(attempt<6,"empty");
        await Task.Delay(8*(attempt+1));
      }
    }
    // Called exclusively by the WinForms KeyDown handler, never by a DOM message.
    async void ClipAction(string command,uint revision,int epoch,int started){
#if CID_LAB
      var latency=System.Diagnostics.Stopwatch.StartNew();
#endif
      clipPending++;
      await clipGate.WaitAsync();
      Bitmap owned=null;
      try{
        await Task.Yield();
        if(epoch!=clipEpoch||unchecked((uint)(Environment.TickCount-started))>30000)return;
        CheckClipFocus();
        var state=await view.CoreWebView2.ExecuteScriptAsync(ClipState);
        if(epoch!=clipEpoch||state=="null")return;
        string bind=ClipSerializer().Deserialize<string>(state);
        if(String.IsNullOrEmpty(bind))return;
        bool shift=command.EndsWith("shift");
        uint rev=ResolveRevision(revision);
        var client=await ClipConnection(bind,epoch);
        CheckClipFocus();
        GuardClip(epoch==clipEpoch&&rev==Revision(),"focus");
        if(command.StartsWith("paste")){
          bool reused=false;
          {
            try{
              var ack=await SendClip(client,new {op="local",ticket=rev==linkedRevision?localTicket:null,shift=shift,age=SelectionAge()});
              GuardClip(ack.kind=="ok","connect");reused=true;
#if CID_LAB
              if(clipboardTest)ClipTrace("reuse");
#endif
            }catch(ClipError e){
              if(e.Message!="empty")throw;
              localTicket=null;
            }
          }
          if(!reused){
            var source=await ReadForPaste(rev);
            if(source.kind=="files")await UploadFiles(client,source.files,shift,rev,epoch);
            else await PutClip(client,source,shift,rev,epoch);
          }
        }else{
          var result=await SendClip(client,new {op="copy",shift=shift,stream=true});
          GuardClip(epoch==clipEpoch,"focus");
#if CID_LAB
          if(clipboardTest)ClipTrace("copy kind "+result.kind);
#endif
          if(result.kind=="none"){
#if CID_LAB
            if(clipboardTest)ClipTrace("no new X selection");
#endif
            return;
          }
          CheckClipFocus();
          var data=result.kind=="download"||result.kind=="files"?
            await DownloadFiles(client,result,rev,epoch):ToLocal(result,out owned);
          GuardClip(epoch==clipEpoch&&rev==Revision(),"focus");
          if(result.kind!="download")CheckClipFocus();
          await PublishIfCurrent(data,rev,epoch);Published(rev,result);
          if(result.files!=null)ClipNotice("已复制 "+result.files.Count+" 个文件，可在 Windows 粘贴");
        }
#if CID_LAB
        if(clipboardTest){testClipCount++;ClipTrace("ok "+testClipCount+" "+command+" "+latency.ElapsedMilliseconds+"ms");}
#endif
      }catch(Exception e){
        try{
#if CID_LAB
          if(clipboardTest)ClipTrace("error "+e.GetType().Name+" "+(e is ClipError?e.Message:"")+" "+e.StackTrace);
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
        EndClip();
      }
    }
    void ClipCleanup(){
      menuBaseline=Revision();
      ExpireFiles();
      var timer=new System.Windows.Forms.Timer{Interval=30000};
      timer.Tick+=delegate{ExpireFiles();};timer.Start();
      FormClosed+=delegate{ResetClip();timer.Dispose();};
    }
  }
}
