extends RefCounted

# Public interoperability control. This key is unrelated to the product release
# key and is never part of native code. Ephemeral fixture signing key discarded.
const CONTROL_KEY := """-----BEGIN PUBLIC KEY-----
MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAtrr7G1mX82TU2C4ZBNeD
s0D4/+gXHyT0zvSObwAxha8Eml3mIgwotF6/1eDxfwr6NB59kictUck/93vTJkNd
MCQe+S+A1mM5fY0RmMPWBp16gNuv9b82DQlX7mthus4QGiXRG2Jsdh0x4u7YkJWi
sBzLvf14j8Uhjad/yrgLwSUBuRFprKInVtELv97pT/gV3y3OL+wQo55jDzN8lKxq
3ozqbcSNBXhaMDEue7qXF1Ck8w3w+IjVBG5qzjLz0I3wERD0t/JyBDeXitTTkIS9
ATQYLKu7s6JqphpS9R0HTsP1OTc8KBMXbQMLNPBUNRR9HdyOvCPCk4VmtQ0BUh3F
1hJ50sA5MC9y/aohrttLAEbq4M1z/FbSoYOxKAtX6/BWSTzQsuRmhLuWB0YLDBlA
ZefHUTqbbfXAd34MD1+ccZJ90YpxK9/RA0hRaK0Kp278KifxMRGgC7GE1p/7o6Cb
8icWTzFfovfdG3BKtNJLC8cQHyUp0OPYNFEQHS9/NBUwhfZ1jVCePyRSK4/lmXvZ
HRycXsylhY/omNlwj5ExxXVuCO6r5audnvk0E+52NOLIs9zCk3XwekU+iXgH34xS
0c9LtC2oHIMzwwnTzCI6ycD+zcoH68NfdUqj2zAzJl2g53Lq6Cag1RllF5zQxNAC
j0V4hkjzMuBlwVkSCrlgqZkCAwEAAQ==
-----END PUBLIC KEY-----
"""
const CONTROL_RAW_B64 := "eyJmaXh0dXJlIjoibm90IGEgcmVsZWFzZSBtYW5pZmVzdCJ9Cg=="
const CONTROL_SIG_B64 := "HVQE2hPbTgVm2rn/wROlNgTGH675f8QerHAdF21lqm3P2hd/5T1O1i88PRsKBOfNyIbBo68st5WWiAn/pL5OWTubZW24bQ1h9V8lep7liAzGlrOxEUi3Zkz7AsgbGdr2RIaYoVbBL2zxc52yQqOEP5dfPG9owsCZhHXDqMzzOLspWWFnKmeF035Qe0gC6cIGIUjApbyywTiDsDGDVDuzx0NsafVNhIvaPTX+nUxTS508xYBXoWK0xm2f9KomDfHy2cLYTctTWagy1AKuKNtLFDoEpqVfHs5hL6u4aci1Mokemiv9EHwrNZ2SAZjKQbrJJAHPbT6itcWNoq9LfYFSzyrstVaWFipX+hkU9rCI/nQjQs31SnTDUkUveEtiNIsJt3AgVDTxdry3tHPNAlY0oYZqrDARN6CdNGZmCaxu8ffdEDL3aQsD9GnyCQ/E3RtpdPdRRZ7enZpnIbeCRa58trXLjyUI9IiQWAL/lvGGjl3d29O+id4nhFo4q43cGq2Fm+KYcqbpb4YOwGV3nkxh+dgDi5umE3NdVvkXy3vTc25OGEKegtpAMRLrcYD7WWoHHtbvXDXDiDwFtBhAbWbqKzwFCdkyP2jx4+QAsdpN/851U/agTSk5IIk0uG2dHWP99ROpfmKxNR67f02VmSeTwlSpW2SVIcZYGgzcntHpHIc="

static func raw() -> PackedByteArray:
	return Marshalls.base64_to_raw(CONTROL_RAW_B64)

static func signature() -> PackedByteArray:
	return Marshalls.base64_to_raw(CONTROL_SIG_B64)

static func control_verified() -> bool:
	var key := CryptoKey.new()
	if key.load_from_string(CONTROL_KEY, true) != OK:
		return false
	var body := raw()
	var sig := signature()
	var crypto := Crypto.new()
	var digest := body.get_string_from_ascii().sha256_buffer()
	if not crypto.verify(HashingContext.HASH_SHA256, digest, sig, key):
		return false
	body[0] = body[0] ^ 1
	return not crypto.verify(HashingContext.HASH_SHA256, body.get_string_from_ascii().sha256_buffer(), sig, key)
