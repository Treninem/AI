import unittest
from import_gate import classify,KNOWN,LOC

BASE='[ 50% ] first_scan_filesystem | Creating autoload scripts...\n'
END='[ DONE ] first_scan_filesystem\n'
KNOWN_LOG=BASE+''.join(a+'\n   '+b+'\n' for a,b in zip(KNOWN,LOC))+END
class Gate(unittest.TestCase):
    def test_exact(self): self.assertEqual(classify(KNOWN_LOG,'cold'),'known_cold_scan_only')
    def test_clean(self):
        for phase in ('cold','strict'): self.assertEqual(classify(BASE+END,phase),'clean')
    def test_strict(self):
        with self.assertRaises(ValueError): classify(KNOWN_LOG,'strict')
    def test_missing(self):
        with self.assertRaises(ValueError): classify(KNOWN_LOG.replace(KNOWN[0]+'\n   '+LOC[0]+'\n',''),'cold')
    def test_extra(self):
        with self.assertRaises(ValueError): classify(KNOWN_LOG+'SCRIPT ERROR: unknown\n','cold')
    def test_repeated(self):
        with self.assertRaises(ValueError): classify(KNOWN_LOG+KNOWN_LOG,'cold')
    def test_wrong_path(self):
        with self.assertRaises(ValueError): classify(KNOWN_LOG.replace('scripts/trenvoq_window_chrome_preview.gd:4','scripts/another.gd:4',1),'cold')
    def test_wrong_phase(self):
        with self.assertRaises(ValueError): classify(END+KNOWN_LOG.replace(END,''),'cold')
    def test_wrong_message(self):
        with self.assertRaises(ValueError): classify(KNOWN_LOG.replace('minimize.png','other.png'),'cold')
    def test_unrelated_load_error(self):
        with self.assertRaises(ValueError): classify('ERROR: Failed to load script "other.gd"','cold')
    def test_first_to_second(self):
        self.assertEqual(classify(KNOWN_LOG,'cold'),'known_cold_scan_only')
        self.assertEqual(classify(BASE+END,'strict'),'clean')
    def test_ansi(self): self.assertEqual(classify('\x1b[31m'+KNOWN_LOG+'\x1b[0m','cold'),'known_cold_scan_only')
if __name__=='__main__': unittest.main()
