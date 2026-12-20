// Compiled by PowerShell 7.4+. Plaintext flows through pipes, never through the host filesystem.
using System;
using System.IO;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Buffers.Binary;
using System.Threading.Tasks;

namespace CidState {
    public static class Vault {
        const int Chunk=1024*1024;
        static readonly byte[] Magic=Encoding.ASCII.GetBytes("CIDBKP01");

        static byte[] Header(FileStream f) {
            using var r=new BinaryReader(f,Encoding.UTF8,true);
            var sig=r.ReadBytes(Magic.Length);
            int n=r.ReadInt32();
            if(!CryptographicOperations.FixedTimeEquals(sig,Magic)||n<32||n>65536)
                throw new InvalidDataException("Invalid backup header");
            var wrapped=r.ReadBytes(n);
            if(wrapped.Length!=n)throw new EndOfStreamException();
            return wrapped;
        }
        public static byte[] KeyEnvelope(string path) {
            using var f=File.OpenRead(path);
            return Header(f);
        }

        // Each file gets its own random AES-256 key, wrapped by Windows DPAPI.
        // Position-bound GCM records end with an authenticated empty record.
        static long Transfer(Stream plain, FileStream file, byte[] key, byte[] envelope, bool write) {
            using var aead=new AesGcm(key,16);
            byte[] nonce=new byte[12],tag=new byte[16],data=new byte[Chunk],cipher=new byte[Chunk],size=new byte[4];
            if(write) {
                file.Write(Magic);
                BinaryPrimitives.WriteInt32LittleEndian(size,envelope.Length);
                file.Write(size);file.Write(envelope);
            } else {
                if(!CryptographicOperations.FixedTimeEquals(envelope,Header(file)))throw new InvalidDataException("Backup envelope changed");
            }
            long count=0,index=0;
            try {
                for(;;) {
                    BinaryPrimitives.WriteInt64BigEndian(nonce.AsSpan(4),index++);
                    int n;
                    if(write) {
                        n=plain.ReadAtLeast(data,Chunk,false);
                        BinaryPrimitives.WriteInt32LittleEndian(size,n);
                        aead.Encrypt(nonce,data.AsSpan(0,n),cipher.AsSpan(0,n),tag,size);
                        file.Write(size);file.Write(cipher,0,n);file.Write(tag);
                    } else {
                        file.ReadExactly(size);
                        n=BinaryPrimitives.ReadInt32LittleEndian(size);
                        if(n<0||n>Chunk)throw new InvalidDataException("Invalid backup block length");
                        file.ReadExactly(cipher,0,n);file.ReadExactly(tag);
                        aead.Decrypt(nonce,cipher.AsSpan(0,n),tag,data.AsSpan(0,n),size);
                        if(n>0)plain.Write(data,0,n);
                    }
                    if(n==0)break;
                    count=checked(count+n);
                }
                if(!write&&file.Position!=file.Length)throw new InvalidDataException("Unexpected backup trailer");
                if(count==0)throw new InvalidDataException("Empty backup");
                return count;
            } finally { CryptographicOperations.ZeroMemory(data); }
        }

        static Process Run(string exe,string[] args,bool input) {
            var p=new ProcessStartInfo(exe){CreateNoWindow=true,UseShellExecute=false,RedirectStandardInput=input,
                RedirectStandardOutput=true,RedirectStandardError=true};
            p.ArgumentList.Add("--context");p.ArgumentList.Add("desktop-linux");
            foreach(string arg in args)p.ArgumentList.Add(arg);
            return Process.Start(p);
        }
        static async Task<string> Drain(StreamReader reader) {
            char[] b=new char[8192];
            var tail=new StringBuilder();
            int n;
            while((n=await reader.ReadAsync(b,0,b.Length).ConfigureAwait(false))!=0) {
                tail.Append(b,0,n);
                if(tail.Length>4096)tail.Remove(0,tail.Length-4096);
            }
            return tail.ToString();
        }
        // Only allow explicit, bounded diagnostics from our Linux helper to reach the GUI.
        static string Diagnostic(string text) {
            foreach(string line in text.Split('\n')){
                if(line.StartsWith("CID:",StringComparison.Ordinal)&&line.Length<=360)
                    return line.Replace("\r","").Replace("\x1b","");
            }
            return "Docker stream failed. Check storage and the selected restore point.";
        }
        public static long Capture(string exe,string[] args,string path,byte[] key,byte[] envelope){
            using var file=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None,Chunk,FileOptions.SequentialScan);
            using var job=Run(exe,args,false);
            var errors=Drain(job.StandardError);
            try{
                long size;
                try{size=Transfer(job.StandardOutput.BaseStream,file,key,envelope,true);}
                catch(InvalidDataException) when(job.WaitForExit(3000)&&job.ExitCode!=0){throw new IOException(Diagnostic(errors.Result));}
                job.WaitForExit();
                if(job.ExitCode!=0)throw new IOException(Diagnostic(errors.Result));
                file.Flush(true);
                return size;
            }finally{if(!job.HasExited)job.Kill(true);}
        }
        public static long Check(string path,byte[] key,byte[] envelope) {
            using var f=File.OpenRead(path);
            return Transfer(Stream.Null,f,key,envelope,false);
        }
        public static string Apply(string exe,string[] args,string path,byte[] key,byte[] envelope) {
            using var f=File.OpenRead(path);
            // Authenticate every byte before writing to a container or the image store.
            Transfer(Stream.Null,f,key,envelope,false);f.Position=0;
            using var job=Run(exe,args,true);
            var errors=Drain(job.StandardError);
            var result=Drain(job.StandardOutput);
            try{
                Exception inputError=null;
                try{Transfer(job.StandardInput.BaseStream,f,key,envelope,false);}
                catch(IOException e){inputError=e;}
                finally{job.StandardInput.Close();}
                job.WaitForExit();
                if(job.ExitCode!=0)throw new IOException(Diagnostic(errors.Result));
                if(inputError!=null)throw inputError;
                return result.Result.Trim();
            }finally{if(!job.HasExited)job.Kill(true);}
        }
    }
}
