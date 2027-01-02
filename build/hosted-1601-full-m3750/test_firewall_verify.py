import unittest
from firewall_verify import verify
R=['0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff']
class Firewall(unittest.TestCase):
 def test_ranges(self): self.assertTrue(verify(R))
 def test_order(self): self.assertTrue(verify(R[::-1]))
 def test_missing_ipv6(self): self.assertFalse(verify(R[:2]))
 def test_missing_ipv4(self): self.assertFalse(verify(R[2:]))
 def test_loopback_added(self): self.assertFalse(verify(R+['127.0.0.1']))
 def test_loopback_ipv6_added(self): self.assertFalse(verify(R+['::1']))
 def test_bad_value(self): self.assertFalse(verify(R+['invalid']))
 def test_gap(self): self.assertFalse(verify(R[:1]+['128.0.0.1-255.255.255.255']+R[2:]))
if __name__=='__main__': unittest.main()
