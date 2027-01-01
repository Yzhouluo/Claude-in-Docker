using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Text;

// WFP x64, FWPM_FILTER0. Match the initiating token, including loopback.
// Inbound SSH belongs to sshd and needs no exception.
public static class WorkerNetwork {
    [StructLayout(LayoutKind.Explicit,Size=200)]
    struct Filter {
        [FieldOffset(0)] public Guid key;
        [FieldOffset(16)] public IntPtr name;
        [FieldOffset(32)] public uint flags;
        [FieldOffset(64)] public Guid layer;
        [FieldOffset(80)] public Guid sublayer;
        [FieldOffset(96)] public uint weightType;
        [FieldOffset(104)] public byte weight;
        [FieldOffset(112)] public uint count;
        [FieldOffset(120)] public IntPtr conditions;
        [FieldOffset(128)] public uint action;
    }
    [StructLayout(LayoutKind.Explicit,Size=40)]
    struct Condition {
        [FieldOffset(0)] public Guid field;
        [FieldOffset(16)] public uint match;
        [FieldOffset(24)] public uint type;
        [FieldOffset(32)] public IntPtr blob;
    }
    [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineOpen0(IntPtr server,uint auth,IntPtr id,IntPtr session,out IntPtr handle);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineClose0(IntPtr handle);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionBegin0(IntPtr handle,uint flags);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionCommit0(IntPtr handle);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionAbort0(IntPtr handle);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterAdd0(IntPtr handle,ref Filter filter,IntPtr security,out ulong id);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterDeleteByKey0(IntPtr handle,ref Guid key);
    [StructLayout(LayoutKind.Explicit,Size=72)]
    struct SubLayer {
        [FieldOffset(0)] public Guid key;
        [FieldOffset(16)] public IntPtr name;
        [FieldOffset(32)] public uint flags;
        [FieldOffset(64)] public ushort weight;
    }
    [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerAdd0(IntPtr h,ref SubLayer s,IntPtr security);
    [DllImport("fwpuclnt.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
    static extern uint FwpmGetAppIdFromFileName0(string file,out IntPtr app);
    [DllImport("fwpuclnt.dll")] static extern void FwpmFreeMemory0(ref IntPtr data);
    static Guid Key(string account,string slot){
        byte[] digest;
        using(var sha=SHA256.Create())digest=sha.ComputeHash(Encoding.ASCII.GetBytes("cid.ssh/1/"+account+"/"+slot));
        Array.Resize(ref digest,16);
        return new Guid(digest);
    }
    static void Remove(IntPtr h,Guid key){
        uint result=FwpmFilterDeleteByKey0(h,ref key);
        if(result!=0x80320003)Check(result);
    }
    static void Rule(IntPtr ptr,int index,string id,uint type,long data,uint match=0){
        var c=new Condition{field=new Guid(id),type=type,blob=new IntPtr(data),match=match};
        Marshal.StructureToPtr(c,ptr+40*index,false);
    }
    static void Check(uint code) {
        if(code!=0) throw new Win32Exception(unchecked((int)code),"WFP "+code.ToString("X8"));
    }
    public static void Apply(string account,bool enabled) {
        ApplyHosts(account,enabled,new string[0]);
    }
    public static void ApplyHosts(string account,bool enabled,string[] endpoints) {
        if(endpoints==null||endpoints.Length>32||(!enabled&&endpoints.Length!=0))throw new ArgumentException();
        if(IntPtr.Size!=8 || !new SecurityIdentifier(account).IsAccountSid()) throw new ArgumentException();
        var sd=new RawSecurityDescriptor("D:(A;;CC;;;"+account+")");
        byte[] bytes=new byte[sd.BinaryLength]; sd.GetBinaryForm(bytes,0);
        var nil=IntPtr.Zero;
        IntPtr h;
        Check(FwpmEngineOpen0(nil,10,nil,nil,out h));
        var name=Marshal.StringToHGlobalUni("CiD - SSH worker outbound isolation");
        var blob=Marshal.AllocHGlobal(16+bytes.Length);
        var rules=Marshal.AllocHGlobal(40*6);
        IntPtr app=IntPtr.Zero;
        try {
            Marshal.WriteInt32(blob,bytes.Length);
            Marshal.WriteIntPtr(blob,8,blob+16);
            Marshal.Copy(bytes,0,blob+16,bytes.Length);
            Marshal.StructureToPtr(new Condition{field=new Guid("af043a0a-b34d-4f86-979c-c90371af6e66"),type=14,blob=blob},rules,false);
            Check(FwpmTransactionBegin0(h,0));
            try {
                // Own sublayer so a soft SSH permit never overrides other providers.
                var sub=new SubLayer{key=new Guid("06ff3137-850f-430a-a1a5-ec9fffc3fcf1"),name=name,flags=1,weight=0x4200};
                if(endpoints.Length!=0){
                    uint added=FwpmSubLayerAdd0(h,ref sub,nil);
                    if(added!=0x80320009)Check(added);
                    Check(FwpmGetAppIdFromFileName0(System.IO.Path.Combine(Environment.SystemDirectory,@"OpenSSH\ssh.exe"),out app));
                }
                for(int i=0;i<32;i++)Remove(h,Key(account,"ssh4/"+i));
                const string ip4="c38d57d1-05a7-4c33-904f-7fbceee60e82";
                ulong id;
                foreach(string layer in new[]{ip4,"4a72393b-319f-44bc-84c3-ba54dcb3b6b4"}){
                    var f=new Filter{key=Key(account,layer),name=name,flags=1,layer=new Guid(layer),
                        sublayer=endpoints.Length==0?new Guid("eebecc03-ced4-4380-819a-2734397b2b74"):sub.key,
                        weightType=1,weight=0,count=1,conditions=rules,action=0x1001};
                    Remove(h,f.key);
                    if(enabled)Check(FwpmFilterAdd0(h,ref f,nil,out id));
                }
                for(int i=0;i<endpoints.Length;i++){
                    string[] parts=endpoints[i].Split(':');
                    var ip=System.Net.IPAddress.Parse(parts[0]);
                    byte[] bytes4=ip.GetAddressBytes();
                    ushort port=ushort.Parse(parts[1]);
                    if(parts.Length!=2||ip.ToString()!=parts[0]||port==0||bytes4.Length!=4||bytes4[0]==127||
                       bytes4[0]==0||bytes4[0]>=224||(bytes4[0]==169&&bytes4[1]==254))throw new ArgumentException();
                    Array.Reverse(bytes4);
                    Rule(rules,1,"d78e1e87-8644-4ea5-9437-d809ecefc971",12,app.ToInt64());
                    Rule(rules,2,"3971ef2b-623e-4f9a-8cb1-6e79b806b9a7",1,6);
                    Rule(rules,3,"b235ae9a-1d64-49b8-a44c-5ff3d9095045",3,BitConverter.ToUInt32(bytes4,0));
                    Rule(rules,4,"c35a604d-d22b-4e1a-91b4-68f674ee674b",2,port);
                    Rule(rules,5,"632ce23b-5167-435c-86d7-e903684aa80c",3,1,8); // never loopback
                    var permit=new Filter{key=Key(account,"ssh4/"+i),name=name,flags=1,layer=new Guid(ip4),
                        sublayer=sub.key,weightType=1,weight=15,count=6,conditions=rules,action=0x1002};
                    Check(FwpmFilterAdd0(h,ref permit,nil,out id));
                }
                Check(FwpmTransactionCommit0(h));
            } catch { FwpmTransactionAbort0(h); throw; }
        } finally {
            FwpmEngineClose0(h);
            if(app!=IntPtr.Zero)FwpmFreeMemory0(ref app);
            Marshal.FreeHGlobal(name);Marshal.FreeHGlobal(blob);Marshal.FreeHGlobal(rules);
        }
    }
}
