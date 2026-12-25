using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Text;

public static class TqStockAngleNativeProbe {
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; public POINT(int x, int y) { X=x; Y=y; } }
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct CURSORINFO {
        public uint Size, Flags; public IntPtr Cursor; public POINT Position;
    }
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr w);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint pid);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w, out RECT r);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr w, out RECT r);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr w, ref POINT p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w,uint flag);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr w);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CURSORINFO info);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr LoadCursor(IntPtr instance,IntPtr resource);
    [DllImport("user32.dll",SetLastError=true)] static extern IntPtr SendMessageTimeout(IntPtr w,uint msg,IntPtr wp,IntPtr lp,uint flags,uint timeout,out UIntPtr result);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr w);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr w,IntPtr dc);
    [DllImport("gdi32.dll")] static extern uint GetPixel(IntPtr dc,int x,int y);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll",SetLastError=true)] static extern IntPtr OpenInputDesktop(uint flags,bool inherit,uint access);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll")] static extern IntPtr GetThreadDesktop(uint id);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool GetUserObjectInformation(IntPtr handle,int index,StringBuilder buffer,uint length,out uint needed);
    const uint GA_ROOT=2, WM_NCHITTEST=0x84, SMTO_ABORTIFHUNG=2;
    static bool OwnPoint(IntPtr hwnd,POINT p) {
        IntPtr w=WindowFromPoint(p);
        return w!=IntPtr.Zero && (w==hwnd || GetAncestor(w,GA_ROOT)==hwnd);
    }
    static int Hit(IntPtr hwnd,POINT p) {
        UIntPtr result;
        int packed=unchecked(((p.Y & 0xFFFF)<<16)|(p.X & 0xFFFF));
        IntPtr returned=SendMessageTimeout(hwnd,WM_NCHITTEST,IntPtr.Zero,new IntPtr(packed),SMTO_ABORTIFHUNG,100,out result);
        return returned==IntPtr.Zero?int.MinValue:unchecked((int)result.ToUInt64());
    }
    // R5 forensic wrappers: every native call below replaces exactly one R4 call.
    // SKIPPED means an original short-circuit prevented evaluation, not false.
    static Dictionary<string,object> NewHoverTrace(int poll) {
        var t=new Dictionary<string,object>();
        string[] fields={"pre_foreground_matches","cursorinfo_ok","actual_getcursorpos_ok",
            "actual_x_matches","actual_y_matches","info_x_matches","info_y_matches",
            "info_showing","info_handle_matches","inner_foreground_matches","own_point",
            "own_window_nonzero","own_window_is_hwnd","own_root_is_hwnd","hit_matches",
            "sample_valid","post_foreground_matches"};
        foreach(string key in fields)t[key]="SKIPPED";
        t["poll_index"]=poll;
        return t;
    }
    static bool TraceBool(Dictionary<string,object> t,string key,bool value) {
        t[key]=value;return value;
    }
    static bool TraceForeground(Dictionary<string,object> t,string prefix,IntPtr hwnd) {
        IntPtr observed=GetForegroundWindow();
        t[prefix+"_foreground_hwnd"]=observed.ToInt64().ToString("X");
        return TraceBool(t,prefix+"_foreground_matches",observed==hwnd);
    }
    static bool TraceCursorInfo(Dictionary<string,object> t,ref CURSORINFO info) {
        bool ok=GetCursorInfo(ref info);
        t["cursorinfo_flags_raw"]=info.Flags;
        t["cursorinfo_size_raw"]=info.Size;
        t["cursorinfo_point_raw"]=new[]{info.Position.X,info.Position.Y};
        t["cursorinfo_handle_raw"]=info.Cursor.ToInt64().ToString("X");
        return TraceBool(t,"cursorinfo_ok",ok);
    }
    static bool TraceCursorPos(Dictionary<string,object> t,out POINT actual) {
        bool ok=GetCursorPos(out actual);
        t["actual_getcursorpos_point_raw"]=new[]{actual.X,actual.Y};
        return TraceBool(t,"actual_getcursorpos_ok",ok);
    }
    static bool TraceAncestor(Dictionary<string,object> t,IntPtr w,IntPtr hwnd) {
        IntPtr root=GetAncestor(w,GA_ROOT);
        t["own_root_hwnd"]=root.ToInt64().ToString("X");
        return TraceBool(t,"own_root_is_hwnd",root==hwnd);
    }
    static bool TraceOwnPoint(Dictionary<string,object> t,IntPtr hwnd,POINT p) {
        IntPtr w=WindowFromPoint(p);
        t["own_point_window_hwnd"]=w.ToInt64().ToString("X");
        bool owns=TraceBool(t,"own_window_nonzero",w!=IntPtr.Zero)
            && (TraceBool(t,"own_window_is_hwnd",w==hwnd)||TraceAncestor(t,w,hwnd));
        return TraceBool(t,"own_point",owns);
    }
    static int TraceHit(Dictionary<string,object> t,IntPtr hwnd,POINT p) {
        UIntPtr result;
        int packed=unchecked(((p.Y & 0xFFFF)<<16)|(p.X & 0xFFFF));
        IntPtr returned=SendMessageTimeout(hwnd,WM_NCHITTEST,IntPtr.Zero,new IntPtr(packed),SMTO_ABORTIFHUNG,100,out result);
        int decoded=returned==IntPtr.Zero?int.MinValue:unchecked((int)result.ToUInt64());
        t["hit_send_return_raw"]=returned.ToInt64().ToString("X");
        t["hit_message_result_raw"]=result.ToUInt64().ToString("X");
        t["hit_decoded"]=decoded;
        return decoded;
    }
    static string DesktopName(IntPtr d) {
        if(d==IntPtr.Zero) return "";
        StringBuilder b=new StringBuilder(256); uint size;
        return GetUserObjectInformation(d,2,b,512,out size)?b.ToString():"";
    }
    static bool Red(uint x) { return x!=0xFFFFFFFF && (x&255)>165 && ((x>>8)&255)<77 && ((x>>16)&255)<77; }
    static bool Green(uint x) { return x!=0xFFFFFFFF && ((x>>8)&255)>165 && (x&255)<77 && ((x>>16)&255)<77; }
    static POINT Edge(RECT r,int edge,int off) {
        int x=(r.Left+r.Right)/2,y=(r.Top+r.Bottom)/2;
        if(edge==0) x=r.Left+off;
        if(edge==1) x=r.Right-1-off;
        if(edge==2) y=r.Top+off;
        if(edge==3) y=r.Bottom-1-off;
        return new POINT(x,y);
    }
    public static Dictionary<string,object> Observe(long rawHwnd,uint expectedPid) {
        var result=new Dictionary<string,object>();
        result["hwnd_verified"]=false;
        result["desktop_pixels_ok"]=false;
        result["four_hover_edges_ok"]=false;
        result["status"]="NATIVE_WINDOW_NOT_VERIFIED";
        IntPtr hwnd=new IntPtr(rawHwnd);
        IntPtr oldDpi=SetThreadDpiAwarenessContext(new IntPtr(-4));
        IntPtr desk=IntPtr.Zero;
        bool saveCursor=false; POINT original=new POINT();
        try {
            uint pid;
            if(oldDpi==IntPtr.Zero){ result["status"]="DPI_COORDINATES_NOT_VERIFIED"; return result; }
            if(!IsWindow(hwnd)||GetWindowThreadProcessId(hwnd,out pid)==0||pid!=expectedPid||!IsWindowVisible(hwnd)||IsIconic(hwnd)||IsZoomed(hwnd))
                return result;
            RECT outer,client;
            POINT origin=new POINT(0,0);
            if(!GetWindowRect(hwnd,out outer)||!GetClientRect(hwnd,out client)||!ClientToScreen(hwnd,ref origin))
                return result;
            int width=client.Right-client.Left,height=client.Bottom-client.Top;
            if(width<100||height<100) return result;
            result["hwnd_verified"]=true;
            result["client_size"]=new[]{width,height};
            result["outer_rect"]=new[]{outer.Left,outer.Top,outer.Right,outer.Bottom};
            result["client_origin"]=new[]{origin.X,origin.Y};
            // Verify active input desktop before accessing foreground, pixels or cursor.
            desk=OpenInputDesktop(0,false,0x81);
            string input=DesktopName(desk), thread=DesktopName(GetThreadDesktop(GetCurrentThreadId()));
            result["desktop_name_match"]=!String.IsNullOrEmpty(input)&&String.Equals(input,thread,StringComparison.Ordinal);
            if(!(bool)result["desktop_name_match"]) { result["status"]="NATIVE_POINTER_UNAVAILABLE"; return result; }
            if(GetForegroundWindow()!=hwnd) {
                SetForegroundWindow(hwnd);
                Thread.Sleep(250);
            }
            if(GetForegroundWindow()!=hwnd){ result["status"]="OWN_FOREGROUND_UNAVAILABLE";return result;}
            POINT red=new POINT(origin.X+width/4,origin.Y+height/4);
            POINT green=new POINT(origin.X+3*width/4,origin.Y+height/4);
            if(OwnPoint(hwnd,red)&&OwnPoint(hwnd,green)) {
                IntPtr dc=GetDC(IntPtr.Zero);
                if(dc!=IntPtr.Zero) {
                    try {
                        uint r=GetPixel(dc,red.X,red.Y),g=GetPixel(dc,green.X,green.Y);
                        result["screen_red_colorref"]=r.ToString("X8");
                        result["screen_green_colorref"]=g.ToString("X8");
                        result["desktop_pixels_ok"]=Red(r)&&Green(g);
                    } finally { ReleaseDC(IntPtr.Zero,dc); }
                }
            }
            // Real cursor movement only after same active input desktop & owned foreground checks.
            if(GetForegroundWindow()!=hwnd||!GetCursorPos(out original)) {
                result["status"]="NATIVE_POINTER_UNAVAILABLE";return result;
            }
            saveCursor=true;
            var logs=new List<Dictionary<string,object>>();
            string[] names={"left","right","top","bottom"};
            int[] hits={10,11,12,15}, cursorIds={32644,32644,32645,32645};
            POINT center=new POINT(origin.X+width/2,origin.Y+height/2);
            for(int e=0;e<4;e++){
                var observation=new Dictionary<string,object>();
                observation["edge"]=names[e];observation["passed"]=false;
                if(GetForegroundWindow()!=hwnd||!OwnPoint(hwnd,center)||!SetCursorPos(center.X,center.Y)){
                    observation["status"]="CENTER_NOT_OWNED_OR_MOVE_BLOCKED";logs.Add(observation);break;
                }
                Thread.Sleep(100);
                bool hitFound=false;POINT target=new POINT();
                for(int offset=0;offset<=24;offset++){
                    if(GetForegroundWindow()!=hwnd)break;
                    POINT candidate=Edge(outer,e,offset);
                    if(OwnPoint(hwnd,candidate)&&Hit(hwnd,candidate)==hits[e]){target=candidate;hitFound=true;break;}
                }
                observation["expected_hit"]=hits[e];
                if(!hitFound){observation["status"]="NO_OWN_NATIVE_EDGE_POINT";logs.Add(observation);continue;}
                observation["point"]=new[]{target.X,target.Y};
                IntPtr wanted=LoadCursor(IntPtr.Zero,new IntPtr(cursorIds[e]));
                observation["expected_cursor"]=wanted.ToInt64().ToString("X");
                if(GetForegroundWindow()!=hwnd||!OwnPoint(hwnd,target)||wanted==IntPtr.Zero||!SetCursorPos(target.X,target.Y)){
                    observation["status"]="EDGE_MOVE_BLOCKED";logs.Add(observation);continue;
                }
                bool valid=false;
                CURSORINFO info=new CURSORINFO();
                var hoverTrace=new List<Dictionary<string,object>>();
                for(int j=0;j<20;j++){
                    Thread.Sleep(50);
                    var sample=NewHoverTrace(j);
                    hoverTrace.Add(sample);
                    if(!TraceForeground(sample,"pre",hwnd))break;
                    info.Size=(uint)Marshal.SizeOf(typeof(CURSORINFO));
                    if(TraceCursorInfo(sample,ref info)){
                        POINT actual;
                        valid=TraceCursorPos(sample,out actual)&&TraceBool(sample,"actual_x_matches",actual.X==target.X)&&TraceBool(sample,"actual_y_matches",actual.Y==target.Y)
                            &&TraceBool(sample,"info_x_matches",info.Position.X==target.X)&&TraceBool(sample,"info_y_matches",info.Position.Y==target.Y)
                            &&TraceBool(sample,"info_showing",(info.Flags&1)!=0)&&TraceBool(sample,"info_handle_matches",info.Cursor==wanted)
                            &&TraceForeground(sample,"inner",hwnd)&&TraceOwnPoint(sample,hwnd,actual)&&TraceBool(sample,"hit_matches",TraceHit(sample,hwnd,actual)==hits[e]);
                        sample["sample_valid"]=valid;
                        if(valid||!TraceForeground(sample,"post",hwnd))break;
                    }
                }
                observation["hover_trace"]=hoverTrace;
                observation["observed_cursor"]=info.Cursor.ToInt64().ToString("X");
                observation["observed_point"]=new[]{info.Position.X,info.Position.Y};
                observation["passed"]=valid;
                observation["status"]=valid?"ACTUAL_NATIVE_HOVER_MATCH":"CURSOR_OR_HIT_NOT_VERIFIED";
                logs.Add(observation);
            }
            bool all=logs.Count==4;
            foreach(var l in logs) all=all&&(bool)l["passed"];
            result["edges"]=logs;result["four_hover_edges_ok"]=all;
            result["status"]=all&&(bool)result["desktop_pixels_ok"]?"STOCK_ANGLE_NATIVE_WINDOW_FRAME_AND_FOUR_HOVERS":"STOCK_ANGLE_NATIVE_EVIDENCE_INCOMPLETE";
            return result;
        } finally {
            if(saveCursor&&GetForegroundWindow()==hwnd) SetCursorPos(original.X,original.Y);
            if(desk!=IntPtr.Zero) CloseDesktop(desk);
            if(oldDpi!=IntPtr.Zero) SetThreadDpiAwarenessContext(oldDpi);
        }
    }
}
