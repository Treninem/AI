import hashlib, io, pathlib, tempfile, unittest, zipfile, stat
import verify_archive as a
def pin(b):return len(b),hashlib.sha256(b).hexdigest()
class ArchiveTests(unittest.TestCase):
 def setUp(self):
  self.temp=tempfile.TemporaryDirectory();self.root=pathlib.Path(self.temp.name)
  self.setup=b'fake exe';self.model=b'model';self.exe=b'fake app'
 def tearDown(self):self.temp.cleanup()
 def pack(self, extra=None, model=None, manifest=None, extra_outer=None):
  p=io.BytesIO()
  with zipfile.ZipFile(p,'w') as z:
   z.writestr(a.MODEL_PATH,self.model if model is None else model);z.writestr(a.EXE_PATH,self.exe)
   if extra:z.writestr(*extra)
  p=p.getvalue(); self.pins={'x.exe':pin(self.setup),'x.zip':pin(p)}
  path=self.root/'outer.zip'
  with zipfile.ZipFile(path,'w') as z:
   z.writestr('x.exe',self.setup);z.writestr('x.zip',p)
   z.writestr('SHA256SUMS.txt',manifest or f'SETUP  {pin(self.setup)[1]}\nPORTABLE  {pin(p)[1]}\n')
   if extra_outer:z.writestr(*extra_outer)
  return path
 def verify(self,p,outerpin=None):
  return a.verify(p,self.root/'owned',outerpin or pin(p.read_bytes()),self.pins,pin(self.model))
 def test_valid(self):
  r=self.verify(self.pack());self.assertEqual(r['portable_exe']['sha256'],pin(self.exe)[1]);self.assertFalse((self.root/'owned').exists())
 def test_bad_outer(self):
  p=self.pack()
  with self.assertRaisesRegex(ValueError,'outer hash'):self.verify(p,(p.stat().st_size,'0'*64))
 def test_wrong_model(self):
  with self.assertRaisesRegex(ValueError,'model mismatch'):self.verify(self.pack(model=b'wrong'))
 def test_mismatch_manifest(self):
  with self.assertRaisesRegex(ValueError,'manifest vs'):self.verify(self.pack(manifest=f'SETUP  {"0"*64}\nPORTABLE  {"0"*64}\n'))
 def test_case_collision(self):
  with self.assertRaisesRegex(ValueError,'duplicate'):self.verify(self.pack(extra=('aurorafox.EXE',b'evil')))
 def test_traversal(self):
  with self.assertRaisesRegex(ValueError,'unsafe'):self.verify(self.pack(extra=('../escape',b'evil')))
 def test_ads(self):
  with self.assertRaisesRegex(ValueError,'unsafe'):self.verify(self.pack(extra=('x:evil',b'evil')))
 def test_symlink(self):
  zi=zipfile.ZipInfo('link');zi.create_system=3;zi.external_attr=(stat.S_IFLNK|0o777)<<16
  with self.assertRaisesRegex(ValueError,'nonregular'):self.verify(self.pack(extra=(zi,b'outside')))
 def test_unexpected_outer(self):
  with self.assertRaisesRegex(ValueError,'unexpected'):self.verify(self.pack(extra_outer=('extra',b'x')))
 def test_existing_out(self):
  p=self.pack();(self.root/'owned').mkdir();(self.root/'owned'/'keep').write_text('must stay')
  with self.assertRaisesRegex(ValueError,'output already'):self.verify(p)
  self.assertEqual((self.root/'owned'/'keep').read_text(),'must stay')
 def historical(self, wrong=None, drop=None, unsafe=None):
  original=self.pack()
  path=self.root/'historical.zip'
  with zipfile.ZipFile(original) as src,zipfile.ZipFile(path,'w') as dst:
   for item in src.infolist():
    name='dist/'+item.filename
    if drop==item.filename: continue
    dst.writestr(name,src.read(item))
   for n in range(27):
    name=a.DIAGNOSTIC_ROOTS[n%3]+f'fixture-{n:02d}.txt'
    if n==0 and wrong: name=wrong
    if n==1 and unsafe: name=unsafe
    dst.writestr(name,b'diagnostic not read')
  return path
 def verify_historical(self,p):
  return a.verify(p,self.root/'owned',pin(p.read_bytes()),self.pins,pin(self.model),historical=True)
 def test_historical_layout(self):
  p=self.historical()
  from unittest.mock import patch
  original=zipfile.ZipFile.open
  def reject_diagnostic_read(z,name,*args,**kwargs):
   path=name.filename if isinstance(name,zipfile.ZipInfo) else name
   self.assertFalse(any(path.startswith(r) for r in a.DIAGNOSTIC_ROOTS))
   return original(z,name,*args,**kwargs)
  with patch.object(zipfile.ZipFile,'open',reject_diagnostic_read):
   r=self.verify_historical(p)
  self.assertEqual(r['portable_exe']['sha256'],pin(self.exe)[1])
 def test_historical_unknown(self):
  with self.assertRaisesRegex(ValueError,'diagnostic path'):self.verify_historical(self.historical(wrong='dist/extra.txt'))
 def test_historical_missing_package(self):
  with self.assertRaisesRegex(ValueError,'package paths or count'):self.verify_historical(self.historical(drop='x.exe'))
 def test_historical_traversal(self):
  with self.assertRaisesRegex(ValueError,'unsafe'):self.verify_historical(self.historical(unsafe='artifacts/windows-offline-voice/../evil'))
 def test_historical_collision(self):
  with self.assertRaisesRegex(ValueError,'duplicate'):self.verify_historical(self.historical(wrong='DIST/X.EXE'))
if __name__=='__main__':unittest.main()
