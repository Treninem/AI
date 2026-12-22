"""Generate signed-manifest payload data for one latest EXE, multiple proven bases.
Signing/publication happens separately. This does not claim eligibility on disk;
the client scans every selected base inventory before applying.
"""
import json,sys,hashlib
BASE_EXES={
 "1.5.1.0": (107715992,"8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185"),
 "1.5.1.1": (107720480,"8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99"),
 "1.5.1.2": (107724088,"afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254"),
}
FIXED=[
 {"path":"core_runtime/engine/aurorafox-core.gguf","size":1282439264,"sha256":"d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"},
 {"path":"core_runtime/engine/llama-server.exe","size":10240,"sha256":"489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2"},
]
NAME="TRENVOQ-AI-Windows-components.zip"
def inventory(rows):
 h=hashlib.sha256(b"trenvoq.windows.inventory.v1\n")
 for r in sorted(rows,key=lambda a:a["path"].lower()):
  h.update(f"{r['path']}\t{r['size']}\t{r['sha256']}\n".encode("ascii"))
 return h.hexdigest()
def manifest(target,commit,size,digest,overlay_size,overlay_hash):
 assert len(commit)==40 and len(digest)==len(overlay_hash)==64 and target=="1.5.1.3"
 new=[{"path":"AuroraFox.exe","size":size,"sha256":digest},*FIXED]
 url=f"https://github.com/Treninem/AI/releases/download/v{target}/{NAME}"
 asset={"url":url,"size":overlay_size,"sha256":overlay_hash,"parts":[{"name":NAME+".chunk-000","url":url+".chunk-000","size":overlay_size,"sha256":overlay_hash}]}
 variants=[]
 for b,(old_size,old_digest) in BASE_EXES.items():
  assert old_digest!=digest and old_size>0
  base=[{"path":"AuroraFox.exe","size":old_size,"sha256":old_digest},*FIXED]
  variants.append({"descriptor":{"schema":"trenvoq.windows.components.v1","base_version":b,"target_version":target,"target_commit":commit,"base_inventory_sha256":inventory(base),"target_inventory_sha256":inventory(new),"files":new,"overlay":{"size":overlay_size,"sha256":overlay_hash}},"base_files":base,"asset":asset})
 return {"version":target,"channel":"stable","windows_components":variants[0],"windows_component_variants":variants[1:]}
if __name__=="__main__":
 print(json.dumps(manifest("1.5.1.3","1"*40,101000001,"2"*64,47000000,"3"*64),indent=2))
