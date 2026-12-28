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
        [FieldOffset(112)] public uint count;
        [FieldOffset(120)] public IntPtr conditions;
        [FieldOffset(128)] public uint action;
    }
    [StructLayout(LayoutKind.Explicit,Size=40)]
    struct Condition {
        [FieldOffset(0)] public Guid field;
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
    static void Check(uint code) {
        if(code!=0) throw new Win32Exception(unchecked((int)code),"WFP "+code.ToString("X8"));
    }
    public static void Apply(string account,bool enabled) {
        if(IntPtr.Size!=8 || !new SecurityIdentifier(account).IsAccountSid()) throw new ArgumentException();
        var sd=new RawSecurityDescriptor("D:(A;;CC;;;"+account+")");
        byte[] bytes=new byte[sd.BinaryLength]; sd.GetBinaryForm(bytes,0);
        var nil=IntPtr.Zero;
        IntPtr h;
        Check(FwpmEngineOpen0(nil,10,nil,nil,out h));
        var name=Marshal.StringToHGlobalUni("CiD - SSH worker outbound isolation");
        var blob=Marshal.AllocHGlobal(16+bytes.Length);
        var rules=Marshal.AllocHGlobal(40);
        try {
            Marshal.WriteInt32(blob,bytes.Length);
            Marshal.WriteIntPtr(blob,8,blob+16);
            Marshal.Copy(bytes,0,blob+16,bytes.Length);
            Marshal.StructureToPtr(new Condition{field=new Guid("af043a0a-b34d-4f86-979c-c90371af6e66"),type=14,blob=blob},rules,false);
            Check(FwpmTransactionBegin0(h,0));
            try {
                foreach(string layer in new[]{"c38d57d1-05a7-4c33-904f-7fbceee60e82","4a72393b-319f-44bc-84c3-ba54dcb3b6b4"}){
                    byte[] digest;
                    using(var sha=SHA256.Create()) digest=sha.ComputeHash(Encoding.ASCII.GetBytes("cid.ssh/1/"+account+"/"+layer));
                    Array.Resize(ref digest,16);
                    var f=new Filter{key=new Guid(digest),name=name,flags=1,layer=new Guid(layer),
                        sublayer=new Guid("eebecc03-ced4-4380-819a-2734397b2b74"),count=1,conditions=rules,action=0x1001};
                    uint result=FwpmFilterDeleteByKey0(h,ref f.key);
                    if(result!=0x80320003) Check(result); // FWP_E_FILTER_NOT_FOUND
                    ulong id;
                    if(enabled) Check(FwpmFilterAdd0(h,ref f,nil,out id));
                }
                Check(FwpmTransactionCommit0(h));
            } catch { FwpmTransactionAbort0(h); throw; }
        } finally {
            FwpmEngineClose0(h);
            Marshal.FreeHGlobal(name);Marshal.FreeHGlobal(blob);Marshal.FreeHGlobal(rules);
        }
    }
}
