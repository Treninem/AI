import pathlib,tempfile,zipfile,unittest
import prepare
class Tests(unittest.TestCase):
    def test_roundtrip(self):
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d); e=p/'test.exe'; e.write_bytes(b'MZ'+b'fixture'*1000)
            z=p/'overlay.zip'; size,h=prepare.make_overlay(e,z)
            prepare.verify_zip(z,size,h,prepare.measure(e))
            with self.assertRaises(ValueError): prepare.verify_zip(z,size,'b'*64,prepare.measure(e))
            with self.assertRaises(ValueError): prepare.verify_zip(z,size,h,(2,'a'*64))
            with self.assertRaises(FileExistsError): prepare.make_overlay(e,z)
    def test_bad_prefix(self):
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d); e=p/'bad';e.write_bytes(b'NOPE')
            with self.assertRaises(ValueError): prepare.make_overlay(e,p/'z')
    def test_unexpected_member(self):
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d)/'z'
            with zipfile.ZipFile(p,'w') as z: z.writestr('bad.exe',b'MZ')
            with zipfile.ZipFile(p) as z:
                with self.assertRaises(ValueError): prepare.measure_member(z)
    def test_extra_member(self):
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d)/'z'
            with zipfile.ZipFile(p,'w') as z:
                z.writestr('AuroraFox.exe',b'MZ');z.writestr('other',b'bad')
            with zipfile.ZipFile(p) as z:
                with self.assertRaises(ValueError): prepare.measure_member(z)
if __name__=='__main__': unittest.main()
