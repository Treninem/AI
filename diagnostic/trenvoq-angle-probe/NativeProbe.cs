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
                for(int j=0;j<20;j++){
                    Thread.Sleep(50);
                    if(GetForegroundWindow()!=hwnd)break;
                    info.Size=(uint)Marshal.SizeOf(typeof(CURSORINFO));
                    if(GetCursorInfo(ref info)){
                        POINT actual;
                        valid=GetCursorPos(out actual)&&actual.X==target.X&&actual.Y==target.Y
                            &&info.Position.X==target.X&&info.Position.Y==target.Y
                            &&(info.Flags&1)!=0&&info.Cursor==wanted
                            &&GetForegroundWindow()==hwnd&&OwnPoint(hwnd,actual)&&Hit(hwnd,actual)==hits[e];
                        if(valid||GetForegroundWindow()!=hwnd)break;
                    }
                }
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
