import hashlib,io,unittest
from acquire import append_verified,valid_url,PARTS,TOTAL,DIGEST,StrictRedirect
class Guard(unittest.TestCase):
 def test_valid(self):
  for s in ('https://github.com/a','https://release-assets.githubusercontent.com/a?x=y','https://objects.githubusercontent.com/a'):
   self.assertTrue(valid_url(s))
 def test_invalid(self):
  for s in ('http://github.com/a','https://github.com.evil.example/a','https://github.com@evil.example/a','https://u@github.com/a','https://github.com:444/a','file:///tmp/x'):
   self.assertFalse(valid_url(s))
 def test_join(self):
  out=io.BytesIO(); h=hashlib.sha256()
  for b in (b'abc',b'def'):
   self.assertEqual(append_verified(io.BytesIO(b),out,len(b),hashlib.sha256(b).hexdigest(),h),len(b))
  self.assertEqual(out.getvalue(),b'abcdef'); self.assertEqual(h.hexdigest(),hashlib.sha256(b'abcdef').hexdigest())
 def test_short(self):
  with self.assertRaises(ValueError): append_verified(io.BytesIO(b'abc'),io.BytesIO(),4,'0'*64,hashlib.sha256())
 def test_long(self):
  with self.assertRaises(ValueError): append_verified(io.BytesIO(b'abc'),io.BytesIO(),2,'0'*64,hashlib.sha256())
 def test_bad_hash(self):
  with self.assertRaises(ValueError): append_verified(io.BytesIO(b'abc'),io.BytesIO(),3,'0'*64,hashlib.sha256())
 def test_pins(self):
  self.assertEqual(sum(r[1] for r in PARTS),TOTAL); self.assertEqual(len(DIGEST),64)
if __name__=='__main__': unittest.main()
