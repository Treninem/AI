[CmdletBinding()]
param([Parameter(Mandatory)][string]$Offer,[Parameter(Mandatory)][string]$PublicKey)
# Only one bounded step in one disposable github-hosted Windows job.
# No key file is created, no secret is printed or placed on a command line.
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-completion-observation-qualification') 'Unexpected sign environment.'
Need ((Get-FileHash -LiteralPath $PublicKey -Algorithm SHA256).Hash.ToLowerInvariant() -ceq '32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36') 'Unexpected public key.'
Need (!(Test-Path -LiteralPath (Join-Path $Offer 'update.sig'))) 'Signature already exists.'
$manifest=Join-Path $Offer 'update.json'
Need ((Get-Item -LiteralPath $manifest).Length -lt 100000) 'Manifest bounds.'
Need ((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $env:TQ_UNSIGNED_MANIFEST_SHA) 'Manifest changed after independent verification.'
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Security.Cryptography;
public static class TqClosedSign {
    public static void Sign(string manifest, string publicKey, string signature) {
        byte[] raw = null;
        byte[] sig = null;
        string b64 = Environment.GetEnvironmentVariable("UPDATE_KEY_B64");
        Environment.SetEnvironmentVariable("UPDATE_KEY_B64", null);
        const string expected = "c56aeaf050bec45fe6d6133c9d3384207a3eb07b221c4957c640e9fa7fca27b3";
        try {
            if (String.IsNullOrEmpty(b64)) throw new Exception("Sign key unavailable.");
            raw=Convert.FromBase64String(b64); b64=null;
            using (var signer=RSA.Create())
            using (var verifier=RSA.Create()) {
                signer.ImportFromPem(Encoding.ASCII.GetString(raw));
                verifier.ImportFromPem(File.ReadAllText(publicKey));
                var signerId=Convert.ToHexString(SHA256.HashData(signer.ExportSubjectPublicKeyInfo())).ToLowerInvariant();
                var verifierId=Convert.ToHexString(SHA256.HashData(verifier.ExportSubjectPublicKeyInfo())).ToLowerInvariant();
                if (signerId!=expected || verifierId!=expected) throw new Exception("Key identity mismatch.");
                var data=File.ReadAllBytes(manifest);
                sig=signer.SignData(data,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1);
                if (sig.Length!=512 || !verifier.VerifyData(data,sig,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1)) throw new Exception("Signature verification failed.");
                using(var f=new FileStream(signature,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                    f.Write(sig); f.Flush(true);
                }
            }
        } catch { throw new Exception("Scoped signing failed; no key details reported."); }
        finally { if(raw!=null) CryptographicOperations.ZeroMemory(raw); if(sig!=null) CryptographicOperations.ZeroMemory(sig); b64=null; }
    }
}
'@
try { [TqClosedSign]::Sign($manifest,$PublicKey,(Join-Path $Offer 'update.sig')) }
finally { Remove-Item Env:UPDATE_KEY_B64 -ErrorAction SilentlyContinue }
Need ((Get-Item -LiteralPath (Join-Path $Offer 'update.sig')).Length -eq 512) 'Unexpected signature size.'
Write-Host 'TRENVOQ_M3550_CLOSED_SIGNATURE_CREATED_NO_KEY_FILE'
