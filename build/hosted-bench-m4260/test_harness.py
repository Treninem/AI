from firewall_verify import verify
from acquire import allowed
import unittest
class Guards(unittest.TestCase):
 def test_ranges(self):
    a=['0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff']
    self.assertTrue(verify(a));self.assertFalse(verify(a[:-1]));self.assertFalse(verify(a[:2]+a[3:]));self.assertFalse(verify(a+['::1']));self.assertFalse(verify(a+['127.0.0.1']))
    self.assertFalse(verify(['Any']));self.assertFalse(verify(['0.0.0.0/0','::/0']))
 def test_redirect(self):
    for url in ['https://x.blob.core.windows.net/a?q=1','https://a.actions.githubusercontent.com/a']:self.assertTrue(allowed(url))
    for url in ['http://x.blob.core.windows.net/a','https://evil.blob.core.windows.net.evil/a','https://x.blob.core.windows.net@evil/a','https://evil/a','https://x.blob.core.windows.net:80/a','https://x.blob.core.windows.net/a#fragment']:self.assertFalse(allowed(url))
if __name__=='__main__':unittest.main()
