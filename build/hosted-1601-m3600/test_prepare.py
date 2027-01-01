import json,pathlib,re,tempfile,zipfile,unittest
from unittest.mock import patch
import prepare
class Tests(unittest.TestCase):
    def test_current_provenance_matches_native_build_and_handoffs(self):
        # Independent exact reviewed product pins; never derive fixture from the checker.
        commit='5ff099fb3b5ea63c7770356d2a4016ede254f489'
        tree='0ded3052e21c4dcd8e1b186fc62183edd6df05a2'
        here=pathlib.Path(__file__).resolve().parent
        if not re.fullmatch('[a-f0-9]{40}',commit) or not re.fullmatch('[a-f0-9]{40}',tree):
            self.skipTest('WAITING exact product commit/tree; cross-harness pin gate required before hosted run')
        native=(here/'provision-and-build.ps1').read_text(encoding='utf-8-sig')
        self.assertEqual(re.findall(r"^\$sourceCommit='([a-f0-9]{40})'$",native,re.M),[commit])
        self.assertEqual(re.findall(r"^\$sourceTree='([a-f0-9]{40})'$",native,re.M),[tree])
        for name in ('closed-rollback.ps1','closed-startup-handoff.ps1','installed-handoff.ps1','../hosted-1601-full-m3750/pilot.ps1'):
            text=(here/name).read_text(encoding='utf-8-sig')
            self.assertIn("target_commit -ceq '"+commit+"'",text,name)
    def test_candidate_packaging_fixture(self):
        commit='a'*40
        tree='b'*40
        here=pathlib.Path(__file__).resolve().parent
        with patch.object(prepare.meta,'SOURCE',commit), patch.object(prepare,'SOURCE_TREE',tree), tempfile.TemporaryDirectory() as d:
            root=pathlib.Path(d); exe=root/'AuroraFox.exe';exe.write_bytes(b'MZ'+b'fixture'*100)
            size,digest=prepare.measure(exe)
            good=dict(source_commit=commit,source_tree=tree,maintenance_revision='1.6.1.0',
                weights_bundled=False,signed=False,product_started=False,executable_bytes=size,executable_sha256=digest)
            def write(data):
                (root/'provenance.json').write_text(json.dumps(data),encoding='utf-8')
            write(good)
            self.assertEqual(prepare.verify_candidate(root),(exe,size,digest))
            for key,wrong in [('source_commit','294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8'),
                ('source_tree','229c416193ec160dce72908862f362202f6852e6'),('maintenance_revision','1.6.0.0'),
                ('weights_bundled',True),('signed',True),('product_started',True),
                ('executable_bytes',size+1),('executable_sha256','1'*64)]:
                with self.subTest(key=key):
                    write(dict(good,**{key:wrong}))
                    with self.assertRaises(ValueError): prepare.verify_candidate(root)
            write(good)
            overlay=root/'overlay.zip'; zsize,zsha=prepare.make_overlay(exe,overlay)
            manifest=prepare.meta.manifest(prepare.meta.read_prior(here/'prior1603'),digest,size,zsha,zsize)
            records=[manifest['windows_components']]+manifest['windows_component_variants']
            self.assertEqual(len(records),10)
            for record in records:
                self.assertEqual(record['descriptor']['target_commit'],commit)
                self.assertEqual(record['descriptor']['files'][0]['sha256'],digest)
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
