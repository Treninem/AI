using System;
using System.IO;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Trenvoq.Update.Native;

namespace Trenvoq.Tests {
    public static class DispatcherFixture {
        public static string Parse(byte[] bridge,byte[] bridgeSignature,byte[] bundle,byte[] bundleSignature) {
            var known = WindowsGenerationSignedInventory.ReadSignedBridge05(bridge,bridgeSignature);
            return WindowsGenerationSignedInventory.ReadSignedDispatcherBundle(bundle,bundleSignature,known).Sha256;
        }

        public static uint Probe(string root,string outsideScratch,byte[] bridge,byte[] bridgeSignature,
                byte[] bundle,byte[] bundleSignature,byte[] request,bool leaseExclusive,int deadline) {
            using (var heldRoot = Open(root,true,1))
            using (var heldScratch = Open(outsideScratch,true,1))
            using (var heldLease = Open(Path.Combine(root,"owner.lease"),false,leaseExclusive ? 0u : 1u))
                return WindowsGenerationTrialContainment.RunAuthenticatedDispatcher(heldRoot,heldLease,heldScratch,
                    bridge,bridgeSignature,bundle,bundleSignature,request,deadline);
        }

        private static SafeFileHandle Open(string path,bool directory,uint share) {
            var h = CreateFileW(path,directory ? 0x80u : 0x80000000u,share,IntPtr.Zero,3,
                directory ? 0x02200000u : 0x00200000u,IntPtr.Zero);
            if (h.IsInvalid) {
                int status = Marshal.GetLastWin32Error();
                h.Dispose();
                throw new Win32Exception(status);
            }
            return h;
        }

        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr security,uint disposition,
            uint flags,IntPtr template);
    }
}
