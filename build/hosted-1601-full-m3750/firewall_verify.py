"""Read back the effective expected remote ranges, allowing loopback only."""
import ipaddress as ip,json,sys
def verify(values):
    if not isinstance(values,list) or not values: return False
    networks=[]
    try:
        for value in values:
            if '-' in value:
                l,r=map(ip.ip_address,value.split('-'));networks.extend(ip.summarize_address_range(l,r))
            else:networks.append(ip.ip_network(value,strict=False))
        for full,loop in [('0.0.0.0/0','127.0.0.0/8'),('::/0','::1/128')]:
            expected=ip.ip_network(full); wanted=list(expected.address_exclude(ip.ip_network(loop)))
            actual=[x for x in networks if x.version==expected.version]
            if list(ip.collapse_addresses(actual))!=list(ip.collapse_addresses(wanted)): return False
    except (ValueError,TypeError):return False
    return True
if __name__=='__main__':
    if not verify(json.load(open(sys.argv[1],encoding='utf-8-sig'))):raise SystemExit('Firewall ranges do not exactly exclude only loopback.')
    print('M4260_FIREWALL_RANGE_READBACK_OK')
