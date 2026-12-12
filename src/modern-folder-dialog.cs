using System;
using System.IO;
using System.Runtime.InteropServices;

// Windows Vista+ 资源管理器式目录选择器：地址栏、搜索、前进后退、文件资源列表均可用。
public static class ZzzModernFolderDialog
{
    const uint FOS_PICKFOLDERS = 0x00000020;
    const uint FOS_FORCEFILESYSTEM = 0x00000040;
    const uint FOS_NOCHANGEDIR = 0x00000100;
    const uint FOS_DONTADDTORECENT = 0x02000000;
    const uint SIGDN_DESKTOPABSOLUTEPARSING = 0x80028000;

    [ComImport, Guid("DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7")]
    class FileOpenDialogCom { }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem
    {
        void BindToHandler(IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid bhid, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, out IntPtr ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [ComImport, Guid("42F85136-DB7E-439C-85F1-E4075D135FC8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileDialog
    {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
        void AddPlace(IShellItem psi, uint fdap);
        void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string pszDefaultExtension);
        void Close(int hr);
        void SetClientGuid([MarshalAs(UnmanagedType.LPStruct)] Guid guid);
        void ClearClientData();
        void SetFilter(IntPtr pFilter);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc,
        [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IShellItem ppv);

    public static string Show(IntPtr owner, string title, string initialPath)
    {
        IFileDialog dialog = null;
        IShellItem initial = null;
        IShellItem result = null;
        try
        {
            dialog = (IFileDialog)new FileOpenDialogCom();
            uint options;
            dialog.GetOptions(out options);
            dialog.SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR | FOS_DONTADDTORECENT);
            dialog.SetTitle(string.IsNullOrWhiteSpace(title) ? "选择目录" : title);
            dialog.SetOkButtonLabel("选择此文件夹");

            if (!string.IsNullOrWhiteSpace(initialPath) && Directory.Exists(initialPath))
            {
                try
                {
                    SHCreateItemFromParsingName(initialPath, IntPtr.Zero, typeof(IShellItem).GUID, out initial);
                    dialog.SetFolder(initial);
                }
                catch { }
            }

            int hr = dialog.Show(owner);
            if (hr == unchecked((int)0x800704C7)) return null; // 用户取消
            if (hr != 0) Marshal.ThrowExceptionForHR(hr);

            dialog.GetResult(out result);
            IntPtr namePtr;
            result.GetDisplayName(SIGDN_DESKTOPABSOLUTEPARSING, out namePtr);
            try
            {
                string path = Marshal.PtrToStringUni(namePtr);
                return !string.IsNullOrWhiteSpace(path) && Directory.Exists(path) ? path : null;
            }
            finally { if (namePtr != IntPtr.Zero) Marshal.FreeCoTaskMem(namePtr); }
        }
        finally
        {
            if (result != null) { try { Marshal.ReleaseComObject(result); } catch { } }
            if (initial != null) { try { Marshal.ReleaseComObject(initial); } catch { } }
            if (dialog != null) { try { Marshal.ReleaseComObject(dialog); } catch { } }
        }
    }
}
