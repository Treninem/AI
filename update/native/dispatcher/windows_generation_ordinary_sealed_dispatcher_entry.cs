using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using System.Threading;
using System.Threading.Tasks;
using Peer=Trenvoq.Update.Native.WindowsGenerationStagedAdmission.VerifiedRetainedCachePeer;

namespace Trenvoq.Update.Dispatcher {
    // Separate ordinary-owned entry, deliberately not the diagnostic public
    // Main dispatcher. A future native host must have minted the expected
    // receipt independently before passing its one private inherited stream.
    // No argv/env routing, proof mode, native handles, or install authority.
    internal static class OrdinarySealedDispatcherEntry {
        // The separate ordinary NativeAOT project chooses this Main.
        // No CLI, fixture flags, ambient signature, or diagnostics fallback.
        public static int Main() {
            if(!OperatingSystem.IsWindows()||IntPtr.Size!=8)return 1;
            try {
                using var life=new CancellationTokenSource(TimeSpan.FromSeconds(15));
                using var input=new SafePipeHandle(GetStdHandle(-10),ownsHandle:false);
                using var response=Console.OpenStandardOutput();
                using var owned=Peer.CompleteOrdinaryInheritedInput(input,response,life.Token).GetAwaiter().GetResult();
                // This helper serves only the verified original owner. It
                // cannot activate or change the startup selector.
                return owned.ServeOrdinaryCacheOnce(response,CancellationToken.None).GetAwaiter().GetResult()?0:1;
            } catch(IOException) {return 1;}
              catch(UnauthorizedAccessException) {return 1;}
              catch(OperationCanceledException) {return 1;}
              catch(InvalidOperationException) {return 1;}
              catch(ArgumentException) {return 1;}
        }

        [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)]
        private static extern IntPtr GetStdHandle(int standardHandle);

        internal static async Task<Peer> BeginRetainedCustody(
                Stream privateControl,Peer.ExpectedOrdinaryBootstrap expected,CancellationToken cancel) {
            cancel.ThrowIfCancellationRequested();
            if(expected==null||privateControl==null||!privateControl.CanRead)
                throw new IOException("Ordinary helper requires a sealed release receipt and private control");
            var owned=await Peer.CompleteOrdinarySealedBootstrap(privateControl,expected,cancel).ConfigureAwait(false);
            try {
                cancel.ThrowIfCancellationRequested();
                owned.RequireIssuedAndStillLive();
                // Caller owns this private lifetime. TQHA does not authorize
                // cache access, startup selector changes, or a ready flag.
                return owned;
            } catch {
                owned.Dispose();
                throw;
            }
        }
    }
}
