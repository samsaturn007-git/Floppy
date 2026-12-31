# Query the Windows Restart Manager for the reviewed path. This bridge can
# only bring a current-session window forward. It never launches or stops apps.
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$data=ConvertFrom-Json $env:FLOPPY_DATA
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Text;
public static class FloppyLock {
  [StructLayout(LayoutKind.Sequential)]
  struct ProcessKey {
    public uint Id;
    public System.Runtime.InteropServices.ComTypes.FILETIME Start;
  }
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
  struct App {
    public ProcessKey Key;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=256)] public string Name;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=64)] public string Service;
    public uint Type,Status,Session;
    [MarshalAs(UnmanagedType.Bool)] public bool Restartable;
  }
  [DllImport("Rstrtmgr.dll",CharSet=CharSet.Unicode)]
  static extern uint RmStartSession(out uint handle,uint flags,StringBuilder key);
  [DllImport("Rstrtmgr.dll",CharSet=CharSet.Unicode)]
  static extern uint RmRegisterResources(uint handle,uint n,[In] string[] paths,uint appCount,IntPtr apps,uint serviceCount,IntPtr services);
  [DllImport("Rstrtmgr.dll")]
  static extern uint RmGetList(uint handle,out uint needed,ref uint count,[In,Out] App[] apps,out uint reasons);
  [DllImport("Rstrtmgr.dll")]
  static extern uint RmEndSession(uint handle);
  [DllImport("user32.dll")]
  static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")]
  static extern bool IsIconic(IntPtr window);
  [DllImport("user32.dll")]
  static extern bool ShowWindowAsync(IntPtr window,int cmd);
  public class Owner {
    public string name, key;
    public bool opened;
  }
  public static Owner[] Find(string path,string requested) {
    uint handle;
    if(RmStartSession(out handle,0,new StringBuilder(33))!=0) throw new InvalidOperationException();
    try {
      if(RmRegisterResources(handle,1,new string[]{path},0,IntPtr.Zero,0,IntPtr.Zero)!=0)
        throw new InvalidOperationException();
      uint count=64, needed, reasons;
      App[] rows=new App[count];
      if(RmGetList(handle,out needed,ref count,rows,out reasons)!=0) throw new InvalidOperationException();
      var result=new List<Owner>();
      int current=Process.GetCurrentProcess().SessionId;
      for(int i=0;i<count;++i) {
        App row=rows[i];
        if(row.Session!=current || row.Type==3 || row.Type==1000) continue;
        long start=((long)row.Key.Start.dwHighDateTime<<32) | (uint)row.Key.Start.dwLowDateTime;
        try {
          using(var p=Process.GetProcessById((int)row.Key.Id)) {
            if(p.SessionId!=current || p.StartTime.ToFileTimeUtc()!=start) continue;
            var item=new Owner();
            item.name=String.IsNullOrWhiteSpace(row.Name) ? p.ProcessName : row.Name;
            IntPtr window=p.MainWindowHandle;
            if(window!=IntPtr.Zero) {
              item.key=row.Key.Id.ToString()+"-"+start.ToString();
              if(item.key==requested && !p.HasExited) {
                if(IsIconic(window)) ShowWindowAsync(window,9);
                item.opened=SetForegroundWindow(window);
              }
            }
            result.Add(item);
          }
        } catch (InvalidOperationException) {} catch (ArgumentException) {} catch (System.ComponentModel.Win32Exception) {}
      }
      return result.ToArray();
    } finally { RmEndSession(handle); }
  }
}
'@
ConvertTo-Json -InputObject @([FloppyLock]::Find($data.path,$data.key)) -Compress
