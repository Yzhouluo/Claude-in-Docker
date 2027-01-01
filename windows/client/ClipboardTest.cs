#if CID_LAB
using System;
using System.IO;
using System.Drawing;
using System.Windows.Forms;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Diagnostics;
namespace ClaudeInDocker {
  public partial class DesktopWindow {
    bool clipboardTest=Array.IndexOf(Environment.GetCommandLineArgs(),"--clipboard-test")>=0;
    bool liveClip=Array.IndexOf(Environment.GetCommandLineArgs(),"--use-test-clipboard")>=0;
    bool testPreload;
    uint testRevision;
    string testKind,testPath;
    readonly string testFormat="CidTest."+Guid.NewGuid().ToString("N");
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr GetClipboardOwner();
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window,out uint ownerPid);
    string LastWriter(){
      try{
        uint pid;
        GetWindowThreadProcessId(GetClipboardOwner(),out pid);
        return Process.GetProcessById((int)pid).ProcessName;
      }catch{return "unknown";}
    }
    void WriteFixtureData(DataObject data){
      testKind=data.ContainsFileDropList()?"files":data.ContainsImage()?"png":data.GetText()=="CiD QA"?"start":"text";
      if(testKind=="files")testPath=data.GetFileDropList()[0];
      data.SetData(testFormat,false,new MemoryStream(new byte[]{1}));
      Clipboard.SetDataObject(data,true,5,45);
      testRevision=GetClipboardSequenceNumber();
      ClipTrace("published "+testRevision+" marker="+OwnTestClipboard());
    }
    bool OwnTestClipboard(){
      for(int i=0;i<5;i++){
        try{return ReadMarker();}catch(System.Runtime.InteropServices.ExternalException){System.Threading.Thread.Sleep(25);}
      }
      return false;
    }
    bool ReadMarker(){
      if(testRevision==0)return false;
      if(Clipboard.ContainsData(testFormat))return true;
      // An external clipboard manager may normalize EOLs, re-encode DIBs or drop custom formats.
      // Never accept an unrelated value, a random image, or a foreign file path.
      if(testKind=="text")return Clipboard.ContainsText()&&Clipboard.GetText().Replace("\r\n","\n")=="CǐD 你好 🌍\nline 2";
      if(testKind=="start")return Clipboard.ContainsText()&&Clipboard.GetText()=="CiD QA";
      if(testKind=="files"){
        var paths=Clipboard.GetFileDropList();return paths.Count==1&&paths[0]==testPath;
      }
      if(testKind=="png"&&Clipboard.ContainsImage()){
        using(var pic=Clipboard.GetImage()){
          if(pic==null||!(pic.Width==1024&&pic.Height==450||pic.Width==32&&pic.Height==32))return false;
          using(var bmp=new Bitmap(pic)){
            for(int y=0;y<bmp.Height;y++)for(int x=0;x<bmp.Width;x++)if((bmp.GetPixel(x,y).ToArgb()&0xffffff)!=0x3669df)return false;
            return true;
          }
        }
      }
      return false;
    }
    IDataObject testData;
    int testClipCount;
    readonly List<Bitmap> labImages=new List<Bitmap>();
    static readonly string clipTracePath=Path.Combine(Root,"local","qa","clipboard-test.log");
    void ClipTrace(string text){File.AppendAllText(clipTracePath,text+"\n");}
    string Fixture(string cmd){
      var p=new ProcessStartInfo("docker.exe","exec -u cid -e DISPLAY=:0 -e XAUTHORITY=/tmp/cid-session/Xauthority cid-ux-lab sh -ec \"test -e /tmp/cid-synthetic-only; "+cmd+"\"");
      p.UseShellExecute=false;p.CreateNoWindow=true;p.RedirectStandardOutput=true;
      p.StandardOutputEncoding=System.Text.Encoding.UTF8;
      using(var job=Process.Start(p)){
        string answer=job.StandardOutput.ReadToEnd();job.WaitForExit();
        if(job.ExitCode!=0)throw new Exception("fixture");
        return answer.Trim();
      }
    }
    async Task PairTest(string mode,string keys,string expect){
      if(mode=="files"){
        Fixture("wmctrl -a clipboard-out; sleep .2; xdotool key ctrl+a");
      }else Fixture("wmctrl -a 'Clipboard demo'; echo "+mode+" > /tmp/clip-mode");
      await Task.Delay(200);
      int prior=testClipCount;
      ClipTrace("focus "+await view.CoreWebView2.ExecuteScriptAsync("({id:document.activeElement.id,owns:cid.clipboard.owns({target:document.activeElement})})"));
      await WaitForViewer();await KeyTest(keys);await Task.Delay(180);
      ClipTrace("post "+await view.CoreWebView2.ExecuteScriptAsync("window.ciKey"));
      if(testClipCount!=prior+1)throw new Exception("copy");
      if(liveClip){
        ClipTrace("writer="+LastWriter());
        ClipTrace("later "+GetClipboardSequenceNumber()+" marker="+OwnTestClipboard());
        if(!OwnTestClipboard())throw new Exception("test sequence changed");
      }
      var item=ReadLocal(CurrentClipboard());
      if(item.kind!=mode)throw new Exception("kind");
      if(mode=="files" && (item.files[0].name!="样品.txt" || File.ReadAllText(item.files[0].path)!="CiD fixture 123"))throw new Exception("outbound file");
      if(mode=="text" && item.text!="CǐD 你好 🌍\nline 2")throw new Exception("outbound text");
      Fixture("wmctrl -a 'Clipboard demo'; echo none > /tmp/clip-mode; : > /tmp/clip-feedback");
      await Task.Delay(230);
      await KeyTest(keys=="^c"?"^v":"^+v");
      string info=Fixture("cat /tmp/clip-feedback");
      if(testClipCount!=prior+2||!info.Contains(expect))throw new Exception("paste");
      ClipTrace("PASS "+mode);
    }
    async Task TestMenu(string mode,bool manual=false,bool expectSeed=false){
      int before=testClipCount;
      Fixture("wmctrl -a 'Clipboard demo'; echo "+mode+" > /tmp/clip-mode; : >/tmp/clip-feedback");
      var core=view.CoreWebView2;
      await WaitForViewer();
      if(manual)await core.ExecuteScriptAsync("cid.clipboard.toggle()");
      {
        await Task.Delay(260);
        if(!ClipFocused())await WaitForViewer();
        ClipTrace("menu test "+mode+" foreground="+ClipFocused()+" owns="+await core.ExecuteScriptAsync("cid.clipboard.owns({target:document.activeElement})"));
        foreach(var kind in new[]{"mouseMoved","mousePressed","mouseReleased"}){
          await core.CallDevToolsProtocolMethodAsync("Input.dispatchMouseEvent","{\"type\":\""+kind+"\",\"x\":260,\"y\":210"+
            (kind=="mouseMoved"?"":",\"button\":\"right\",\"clickCount\":1")+"}");
          await Task.Delay(65);
        }
        await Task.Delay(180);
        await MouseTest("\"x\":295,\"y\":232");
        string feedback=Fixture("cat /tmp/clip-feedback");
        if(!feedback.Contains("menu"))throw new Exception("menu click "+mode);
        if(mode=="pastepng"){
          if(before!=testClipCount||!feedback.Contains("rgb-ok"))throw new Exception("menu image");
        }else if(mode=="paste"){
          if(before!=testClipCount||feedback.Contains("CiD QA")!=expectSeed)throw new Exception("menu paste");
        }else if(manual||mode=="none"){
          if(before!=testClipCount)throw new Exception("unexpected export");
        }else{
          if(before+1!=testClipCount)throw new Exception("menu export "+mode);
          var item=ReadLocal(CurrentClipboard());
          if(item.kind!=mode || mode=="files"&&(item.files[0].name!="样品.txt"||File.ReadAllText(item.files[0].path)!="CiD fixture 123") ||
              mode=="text"&&item.text!="CǐD 你好 🌍\nline 2")throw new Exception("menu data");
        }
        ClipTrace("PASS right click "+mode+(manual?" manual":""));
      }
      if(manual)await core.ExecuteScriptAsync("cid.clipboard.toggle()");
    }
    async Task ButtonTest(string mode,bool manual=false){
      var core=view.CoreWebView2;
      Fixture("wmctrl -a 'Clipboard demo'; echo "+mode+" > /tmp/clip-mode; : >/tmp/clip-feedback");
      await WaitForViewer();
      PublishClipboard(PrivateText("CiD QA"));
      if(manual)await core.ExecuteScriptAsync("cid.clipboard.toggle()");
      {
        await MouseTest("\"x\":360,\"y\":250");
        if(!Fixture("cat /tmp/clip-feedback").Contains(mode))throw new Exception("button click "+mode);
        bool send=!manual&&(mode=="click-link"||mode=="click-later");
        var item=ReadLocal(CurrentClipboard());
        if(item.kind!="text"||item.text!=(send?"https://example.invalid/copy":"CiD QA"))throw new Exception("button result "+mode);
        ClipTrace("PASS copy button "+mode+(manual?" manual":""));
      }
      if(manual)await core.ExecuteScriptAsync("cid.clipboard.toggle()");
    }
    async Task LargePair(){
      Fixture("echo big > /tmp/clip-mode; : > /tmp/clip-feedback");
      int start=testClipCount;
      await WaitForViewer();await KeyTest("^c");
      for(int i=0;i<500&&clipPending>0;i++)await Task.Delay(100);
      if(testClipCount!=start+1)throw new Exception("128 MiB export");
      var path=ReadLocal(CurrentClipboard()).files[0].path;
      var digest=Fixture("cut -c 1-64 /tmp/clip-digest");
      using(var hash=System.Security.Cryptography.SHA256.Create())
      using(var input=File.OpenRead(path)){
        if(input.Length!=FileLimit||BitConverter.ToString(hash.ComputeHash(input)).Replace("-","").ToLowerInvariant()!=digest)
          throw new Exception("Windows file digest");
      }
      ClipTrace("PASS 128 MiB export and digest");
      var files=new DataObject();var paths=new System.Collections.Specialized.StringCollection();
      paths.Add(path);files.SetFileDropList(paths);PublishClipboard(files);
      string before=Fixture("find /tmp -maxdepth 1 -name cid-paste-* | wc -l");
      await TestMenu("none");
      if(before!=Fixture("find /tmp -maxdepth 1 -name cid-paste-* | wc -l"))throw new Exception("preloaded file");
      ClipTrace("PASS no file preload");
      await WaitForViewer();await KeyTest("^v");
      for(int i=0;i<650&&clipPending>0;i++)await Task.Delay(100);
      await Task.Delay(600);
      if(testClipCount!=start+2||!Fixture("cat /tmp/clip-feedback").Contains(digest))throw new Exception("128 MiB import");
      ClipTrace("PASS 128 MiB import and digest");
      using(var stream=File.OpenWrite(path))stream.SetLength(FileLimit+1);
      try{ReadLocal(CurrentClipboard());throw new Exception("oversize import");}
      catch(ClipError ex){if(ex.Message!="size")throw;}
      Fixture("echo over > /tmp/clip-mode");
      await WaitForViewer();await KeyTest("^c");
      if(testClipCount!=start+2||!File.ReadAllText(clipTracePath).Contains("error ClipError size"))throw new Exception("oversize export");
      ClipTrace("PASS 128 MiB + 1 rejected both directions");
      string dir=Path.GetDirectoryName(path);
      if(Path.GetDirectoryName(dir)!=ClipRoot)throw new Exception("unexpected test folder");
      Directory.SetLastWriteTimeUtc(dir,DateTime.UtcNow.AddMinutes(-14));ExpireFiles();
      if(!File.Exists(path))throw new Exception("early expiry");
      Directory.SetLastWriteTimeUtc(dir,DateTime.UtcNow.AddMinutes(-16));ExpireFiles();
      if(Directory.Exists(dir))throw new Exception("late expiry");
      ClipTrace("PASS Windows expiry before/after 15 minutes");
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window,uint flags);
    void ActivateLab(){
      // Only focus our own disposable test WebView. Never click another window.
      if(!clipboardTest||!Visible||!view.Visible||WindowState!=FormWindowState.Normal||ClipFocused())return;
      var previous=Cursor.Position;
      var point=view.PointToScreen(new Point(240,180));
      TopMost=true;
      try{
        if(GetAncestor(WindowFromPoint(point),2)!=Handle||Control.MouseButtons!=MouseButtons.None)return;
        Cursor.Position=point;
        if(Cursor.Position==point&&GetAncestor(WindowFromPoint(point),2)==Handle)mouse_event(6,0,0,0,UIntPtr.Zero);
        if(Cursor.Position==point)Cursor.Position=previous;
      }finally{TopMost=true;}
    }
    async Task WaitForViewer(){
      for(int i=0;i<35;i++){
        Native.SetForegroundWindow(Handle);Activate();view.Focus();await Task.Delay(150);
        if(ClipFocused())return;
        if(i%8==3)ActivateLab();
      }
      uint pid;
      GetWindowThreadProcessId(GetForegroundWindow(),out pid);
      ClipTrace("focus state "+WindowState+" view="+view.ContainsFocus+" origin="+(view.CoreWebView2.Source==Origin+"/")+" foreground="+(GetForegroundWindow()==Handle)+" pid="+pid);
      throw new Exception("viewer not foreground");
    }
    async Task ClipboardTest(){
      File.WriteAllText(clipTracePath,"test\n");
      try{
        var core=view.CoreWebView2;
        TopMost=true;
        for(int i=0;i<45;i++){
          await Task.Delay(500);
          if(await core.ExecuteScriptAsync("!!window.cid?.clipboard && !!document.querySelector('#cid-clipboard')")=="true")break;
        }
        await Task.Delay(1000);
        bool ready=false;
        for(int i=0;i<12&&!ready;i++){
          await WaitForViewer();
          await MouseTest("\"x\":640,\"y\":360");
          ready=await core.ExecuteScriptAsync("!!window.cid?.clipboard?.owns({target:document.activeElement}) && !!document.querySelector('[data-window=console]')")=="true";
        }
        if(!ready)throw new Exception("focus");
        await core.ExecuteScriptAsync("window.ciKey=[];document.addEventListener('keydown',e=>ciKey.push([e.code,e.ctrlKey,e.target.id]),true)");
        foreach(bool optIn in new[]{true,false}){
          var sample=new DataObject();HistoryPolicy(sample,optIn);
          if(sample.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing")==optIn||
             BitConverter.ToInt32(((MemoryStream)sample.GetData("CanIncludeInClipboardHistory")).ToArray(),0)!=(optIn?1:0)||
             BitConverter.ToInt32(((MemoryStream)sample.GetData("CanUploadToCloudClipboard")).ToArray(),0)!=0)
            throw new Exception("Win+V flags");
        }
        if(!PrivateText("fixture").GetDataPresent("ExcludeClipboardContentFromMonitorProcessing"))throw new Exception("private flags");
        ClipTrace("PASS local history opt-in, credentials excluded, cloud disabled");
        if(liveClip)WriteFixtureData(PrivateText("CiD QA"));
        testPreload=true;
        await LargePair();
        testPreload=false;
        int initial=testClipCount;
        await PairTest("text","^c","4ddbd05dc72abd888a47293bde032f2369cf4dbcb077cec5c3f45cafb2f85287");
        await PairTest("png","^+c","[54, 105, 223]");
        await PairTest("files","^c","样品.txt");
        await core.ExecuteScriptAsync("dispatchEvent(new KeyboardEvent('keydown',{ctrlKey:true,code:'KeyV'}))");
        await Task.Delay(250);
        if(testClipCount!=initial+6)throw new Exception("untrusted message");
        await TestMenu("none");
        await TestMenu("text");
        await TestMenu("png");
        await TestMenu("files");
        await TestMenu("text",true);
        var seed=new DataObject();seed.SetText("CiD QA",TextDataFormat.UnicodeText);
        PublishClipboard(seed);
        await TestMenu("paste");
        testPreload=true;
        await TestMenu("paste",true);
        PublishClipboard(PrivateText("CiD QA"));
        await TestMenu("paste");
        ClipTrace("PASS opt out, manual mode and private content");
        var normal=new DataObject();normal.SetText("CiD QA",TextDataFormat.UnicodeText);
        PublishClipboard(normal);
        await TestMenu("paste",false,true);
        var pic=new Bitmap(32,32);labImages.Add(pic);
        using(var graphics=Graphics.FromImage(pic))graphics.Clear(Color.FromArgb(54,105,223));
        var image=new DataObject();image.SetImage(pic);PublishClipboard(image);
        await TestMenu("pastepng");
        ClipTrace("PASS right click Windows text and image");
        Fixture("echo text > /tmp/clip-mode; : > /tmp/clip-feedback");
        int start=testClipCount;
        await WaitForViewer();await KeyTest("^c^v^v");
        if(testClipCount!=start+3||!Fixture("cat /tmp/clip-feedback").Contains("4ddbd05dc72abd88"))
          throw new Exception("rapid C VV");
        ClipTrace("PASS immediate copy, paste, paste");
        // App buttons update X11 without a matching host accelerator.
        Fixture("printf changed | xclip -selection clipboard -in -quiet >/tmp/clip-x.log 2>&1 &");
        await Task.Delay(160);
        Fixture(": > /tmp/clip-feedback");
        await WaitForViewer();await KeyTest("^v");
        if(!Fixture("cat /tmp/clip-feedback").Contains("d67e2e944994496c"))throw new Exception("newer Debian selection");
        ClipTrace("PASS newer Debian selection wins over Windows and stale ticket");
        await ButtonTest("click-noop");
        await ButtonTest("click-image");
        await ButtonTest("click-file");
        await ButtonTest("click-private");
        await ButtonTest("click-link",true);
        await ButtonTest("click-link");
        await ButtonTest("click-later");
        await KeyTest("^v");
        if(!Fixture("cat /tmp/clip-feedback").Contains("a802a2b15df015e5"))throw new Exception("button paste");
        PublishClipboard(PrivateText("CiD QA"));
        await KeyTest("^v");
        if(!Fixture("cat /tmp/clip-feedback").Contains("4e0a06d9c7e11bbb"))throw new Exception("Windows selection");
        foreach(string f in new[]{"笔记.html","main.py","code.js","inspect.sh","archive.rar","README","Makefile"})CheckItemName(f);
        foreach(string f in new[]{"a.exe","bad.lnk","bad.cmd","a.bat","NUL.txt","../jump.txt","hidden.url",".secret.txt"}){
          try{CheckItemName(f);throw new Exception("unsafe file");}catch(ClipError){}
        }
        ClipTrace("PASS button paste, newer Windows selection and file types");
        ClipTrace("PASS all native shortcuts and rejection without key; "+(liveClip?"Windows clipboard":"isolated DataObject"));
      }catch(Exception e){ClipTrace("FAIL "+e.GetType().Name+" "+(e.GetType()==typeof(Exception)?e.Message:""));}
      finally{
        try{if(liveClip&&OwnTestClipboard())Clipboard.Clear();}catch(System.Runtime.InteropServices.ExternalException){}
        foreach(var image in labImages)image.Dispose();Close();
      }
    }
  }
}
#endif
