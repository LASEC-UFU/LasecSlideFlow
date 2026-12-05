using System;
using System.Runtime.InteropServices;

namespace LasecSlideFlow.PowerPointAddin
{
    [ComVisible(true)]
    [Guid("B65AD801-ABAF-11D0-BB8B-00A0C90F2744")]
    [TypeLibType(TypeLibTypeFlags.FDual | TypeLibTypeFlags.FDispatchable)]
    [InterfaceType(ComInterfaceType.InterfaceIsDual)]
    public interface IDTExtensibility2
    {
        [DispId(1)] void OnConnection([MarshalAs(UnmanagedType.IDispatch)] object application, int connectMode,
            [MarshalAs(UnmanagedType.IDispatch)] object addInInstance,
            [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_VARIANT)] ref Array custom);
        [DispId(2)] void OnDisconnection(int removeMode,
            [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_VARIANT)] ref Array custom);
        [DispId(3)] void OnAddInsUpdate(
            [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_VARIANT)] ref Array custom);
        [DispId(4)] void OnStartupComplete(
            [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_VARIANT)] ref Array custom);
        [DispId(5)] void OnBeginShutdown(
            [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_VARIANT)] ref Array custom);
    }

    [ComVisible(true)]
    [Guid("000C0396-0000-0000-C000-000000000046")]
    [InterfaceType(ComInterfaceType.InterfaceIsIDispatch)]
    public interface IRibbonExtensibility
    {
        [DispId(1)]
        string GetCustomUI([MarshalAs(UnmanagedType.BStr)] string ribbonId);
    }

    [ComVisible(true)]
    [Guid("9FB6E710-0A31-4A2F-9CC7-5626C81FBF61")]
    [InterfaceType(ComInterfaceType.InterfaceIsIDispatch)]
    public interface IRibbonCallbacks
    {
        [DispId(1)] void OnRibbonLoad([MarshalAs(UnmanagedType.IDispatch)] object ribbonUi);
        [DispId(2)] void OnConfigure([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(3)] void OnImport([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(4)] void OnMoodle([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(5)] void OnInsert([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(6)] void OnInsertPython([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(7)] void OnInsertWeb([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(8)] void OnImportPaste([MarshalAs(UnmanagedType.IDispatch)] object control);
        [DispId(9)] [return: MarshalAs(UnmanagedType.IDispatch)] object LoadImage([MarshalAs(UnmanagedType.BStr)] string imageId);
    }
}
