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
          if(pic==null||pic.Width!=1024||pic.Height!=450)return false;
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
      await KeyTest(keys);await Task.Delay(180);
      ClipTrace("post "+clipKey+" "+await view.CoreWebView2.ExecuteScriptAsync("window.ciKey"));
      if(testClipCount!=prior+1)throw new Exception("copy");
      if(liveClip){
        ClipTrace("writer="+LastWriter());
        ClipTrace("later "+GetClipboardSequenceNumber()+" marker="+OwnTestClipboard()+" text="+Clipboard.ContainsText()+" pic="+Clipboard.ContainsImage()+" files="+Clipboard.ContainsFileDropList());
        if(!OwnTestClipboard())throw new Exception("test sequence changed");
      }
      var item=ReadLocal(CurrentClipboard());
      if(item.kind!=mode)throw new Exception("kind");
      if(mode=="files" && (item.files[0].name!="样品.txt" || item.files[0].data!="Q2lEIGZpeHR1cmUgMTIz"))throw new Exception("outbound file");
      if(mode=="text" && item.text!="CǐD 你好 🌍\nline 2")throw new Exception("outbound text");
      Fixture("wmctrl -a 'Clipboard demo'; echo none > /tmp/clip-mode; : > /tmp/clip-feedback");
      await Task.Delay(230);
      await KeyTest(keys=="^c"?"^v":"^+v");
      string info=Fixture("cat /tmp/clip-feedback");
      if(testClipCount!=prior+2||!info.Contains(expect))throw new Exception("paste");
      ClipTrace("PASS "+mode);
    }
    async Task ClipboardTest(){
      File.WriteAllText(clipTracePath,"test\n");
      try{
        var core=view.CoreWebView2;
        for(int i=0;i<45;i++){
          await Task.Delay(500);
          if(await core.ExecuteScriptAsync("!!window.cid?.clipboard && !!document.querySelector('#cid-clipboard')")=="true")break;
        }
        Activate();view.Focus();
        for(int i=0;i<90 && !ClipFocused();i++){
          if(i%10==0){
            ClipTrace("ready foreground="+(GetForegroundWindow()==Handle)+" view="+view.ContainsFocus+" source="+(core.Source==Origin+"/")+" visible="+view.Visible+" retry="+retry.Visible);
            if(GetForegroundWindow()==Handle)view.Focus();
          }
          await Task.Delay(300);
        }
        if(!ClipFocused())throw new Exception("focus timeout");
        await Task.Delay(1500);
        bool ready=false;
        for(int i=0;i<90 && !ready;i++){
          if(!ClipFocused()){await Task.Delay(350);continue;}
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
        await PairTest("text","^c","4ddbd05dc72abd888a47293bde032f2369cf4dbcb077cec5c3f45cafb2f85287");
        await PairTest("png","^+c","[54, 105, 223]");
        await PairTest("files","^c","样品.txt");
        ClipAction("paste");
        await Task.Delay(250);
        if(testClipCount!=6)throw new Exception("untrusted message");
        ClipTrace("PASS all native shortcuts and rejection without key; "+(liveClip?"Windows clipboard":"isolated DataObject"));
      }catch(Exception e){ClipTrace("FAIL "+e.GetType().Name+" "+(e.GetType()==typeof(Exception)?e.Message:""));}
      finally{
        if(liveClip&&OwnTestClipboard())Clipboard.Clear();
        foreach(var image in labImages)image.Dispose();Close();
      }
    }
  }
}
#endif
