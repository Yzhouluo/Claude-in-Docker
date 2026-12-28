$ErrorActionPreference="Stop"
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class Rights {
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
 static extern SafeFileHandle CreateFile(string path,int access,int share,IntPtr attrs,int mode,int flags,IntPtr template);
 public static bool Has(string path,int access){
  using(var h=CreateFile(path,access,7,IntPtr.Zero,3,0x02000000,IntPtr.Zero)){
    if(!h.IsInvalid)return true;
    if(Marshal.GetLastWin32Error()!=5)throw new InvalidOperationException();
    return false;
  }
 }
}
"@
