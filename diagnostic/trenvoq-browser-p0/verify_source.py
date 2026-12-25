"""Static source/fixture consistency check only. No compiler/browser/Windows/IO outside these files."""
import pathlib,json,hashlib,re
p=pathlib.Path(__file__).resolve().parent
sha=lambda x:hashlib.sha256(x).hexdigest()
contract=json.loads((p/'contract.json').read_text()); assert not contract['default_enabled'] and contract['no_real_network'] and contract['require_egress_denied_vm_before_any_runtime_spawn']
header=(p/'fixture_data.hpp').read_text(); source=(p/'browser_p0.cpp').read_text(); script=(p/'Build-CompileOnly.ps1').read_text(); sdk=json.loads((p/'vendor/sdk-pin.json').read_text())
for m,route in zip(('kPageA','kPageB','kPageC','kDownload'),contract['fixture_routes']):
 data=(p/route['file']).read_bytes(); assert sha(data)==route['sha256'] and len(data)==route['bytes']
 match=re.search(r'unsigned char '+m+r'\[\] = \{([^}]+)\};',header); assert match
 assert data==bytes(int(x,16) for x in re.findall(r'0x([0-9a-f]{2})',match[1]))
 assert route['uri'] in source
assert source.index('if(!enabled)return 0;') < source.index('const HRESULT init=CoInitializeEx')
for token in ('CreateCoreWebView2EnvironmentWithOptions','CreateCoreWebView2ControllerWithOptions','ICoreWebView2Controller','std::array<Tab,2>','GoBack()','GoForward()','AddWebResourceRequestedFilterWithRequestSourceKinds','put_Response','put_Cancel(TRUE)','put_Handled(TRUE)','put_IsWebMessageEnabled(FALSE)','put_AreHostObjectsAllowed(FALSE)','put_IsScriptEnabled(FALSE)','put_IsPasswordAutosaveEnabled(FALSE)','put_IsGeneralAutofillEnabled(FALSE)','put_AreBrowserExtensionsEnabled(FALSE)','COREWEBVIEW2_RELEASE_CHANNELS_STABLE','no_up_nonloopback_adapter','get_UserDataFolder','put_IsInPrivateModeEnabled(TRUE)','ClientCertificateRequested','BasicAuthenticationRequested','get_IsInPrivateModeEnabled','ServerCertificateErrorDetected','LaunchingExternalUriScheme','DownloadStarting'):
 assert token in source,token
for token in ('ShellExecute','WinHttpOpen','InternetOpen','WSAStartup','connect(','socket(','AddHostObjectToScript','AddScriptToExecuteOnDocumentCreated','ExecuteScript(','PostWebMessage','GetCookies','CreateProcessW','system('):
 assert token not in source,token
assert sdk['version']=='1.0.4402.50' and sdk['package_hash_algorithm']=='SHA512' and len(sdk['package_sha512_hex'])==128 and sdk['package_not_downloaded']
assert '/W4' in script and '/WX' in script and '/c' in script and 'Get-FileHash' in script and 'SHA512' in script
for token in ('Invoke-WebRequest','Invoke-RestMethod','nuget restore','dotnet restore','Start-Process','Invoke-Expression'):
 assert token.lower() not in script.lower(),token
print(json.dumps({'status':'PASS static only; native compile and runtime NOT performed','fixture_routes':4,'exact_embedded_bytes':True,'native_host_source':True,'default_off_source_check':True,'no_package_fetch_in_script':True,'no_runtime_execution':True,'no_compiler_execution':True,'source_sha256':sha(source.encode()),'host_source_file_bytes_sha256':sha((p/'browser_p0.cpp').read_bytes())},indent=2))
