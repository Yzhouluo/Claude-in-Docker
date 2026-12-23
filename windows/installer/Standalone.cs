using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Claude-in-Docker 安装程序")]
[assembly: AssemblyProduct("Claude-in-Docker")]

internal static class Standalone {
    static string Hash(Stream s) {
        using(var h=SHA256.Create())return BitConverter.ToString(h.ComputeHash(s)).Replace("-","");
    }
    static void CheckPath(string path) {
        for(string p=path;p!=null;p=Path.GetDirectoryName(p))
            if((File.GetAttributes(p)&FileAttributes.ReparsePoint)!=0)
                throw new IOException("安装目录包含链接。");
    }
    static void Prepare(string target) {
        var parent=Path.GetDirectoryName(target);
        Directory.CreateDirectory(parent);
        CheckPath(parent);
        bool existing=Directory.Exists(target);
        if(existing)CheckPath(target);
        string stage=existing?target:Path.Combine(parent,"cid-"+Guid.NewGuid().ToString("N").Substring(0,12));
        if(!existing)Directory.CreateDirectory(stage);
        CheckPath(stage);
        using(var payload=Assembly.GetExecutingAssembly().GetManifestResourceStream("Windows.zip")){
            if(payload==null||Hash(payload)!=Bundle.Digest)throw new InvalidDataException("安装包校验失败。");
            payload.Position=0;
            using(var zip=new ZipArchive(payload,ZipArchiveMode.Read)){
                foreach(var item in zip.Entries){
                    string path=Path.GetFullPath(Path.Combine(stage,item.FullName));
                    if(!path.StartsWith(stage+"\\",StringComparison.OrdinalIgnoreCase)||item.FullName.IndexOf(':')>=0)
                        throw new InvalidDataException("安装文件路径无效。");
                    using(var input=item.Open()){
                        if(existing){
                            CheckPath(path);
                            using(var local=File.OpenRead(path))
                                if(Hash(local)!=Hash(input))throw new IOException("已安装的版本或文件不同。请按升级指南更新。");
                        }else{
                            Directory.CreateDirectory(Path.GetDirectoryName(path));
                            using(var output=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None))
                                input.CopyTo(output);
                        }
                    }
                }
            }
        }
        if(!existing)Directory.Move(stage,target);
    }
    static string ExistingShortcut(){
        string path=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),"Claude-in-Docker · CǐD.lnk");
        if(!File.Exists(path))return null;
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        return (string)shell.CreateShortcut(path).TargetPath;
    }
    [STAThread] static int Main(string[] args){
        bool test=args.Length==1&&args[0]=="--preview";
        if(args.Length!=0&&!test)return 2;
        try{
            bool first;
            using(var guard=new Mutex(true,@"Local\CiD.Standalone."+test,out first)){
                if(!first)return 3;
                string root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","Claude-in-Docker");
                if(test)root=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"preview","Claude-in-Docker");
                if(!test){
                    string previous=ExistingShortcut();
                    if(previous!=null&&!String.Equals(previous,Path.Combine(root,@"dist\windows\CǐD.exe"),StringComparison.OrdinalIgnoreCase))
                        throw new IOException("检测到其他位置的 CǐD。请使用桌面快捷方式打开控制台，或按升级指南更新原安装。");
                    if(root.Length>105||root.IndexOfAny(new[]{',',';'})>=0)throw new IOException("用户目录路径不适用，请使用 ZIP 包安装到较短路径。");
                    if(!Directory.Exists(root)&&MessageBox.Show("安装 Claude-in-Docker "+Bundle.Version+" 到以下目录？\n\n"+root+
                        "\n\n需要 Docker Desktop 和网络连接。下一步将配置代理和访问方式。","CǐD 安装",MessageBoxButtons.OKCancel,MessageBoxIcon.Information)!=DialogResult.OK)return 0;
                }
                Prepare(root);
                var psi=new ProcessStartInfo(Path.Combine(root,"CID-Setup.exe"),test?"--preview":""){UseShellExecute=false,WorkingDirectory=root};
                using(var wizard=Process.Start(psi)){
                    if(test){wizard.WaitForExit();return wizard.ExitCode;}
                }
            }
            return 0;
        }catch(Exception ex){
            if(!test)MessageBox.Show(ex.Message+"\n\n现有安装不会被覆盖。","CǐD 安装未完成",MessageBoxButtons.OK,MessageBoxIcon.Warning);
            return 1;
        }
    }
}
