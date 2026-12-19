'use strict';

import { discover_hosts } from '../root/usr/share/languard/discovery.uc';

let lan = { l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.6.1', mask: 24 }] };
let mac = '02:00:00:00:00:ab';
let found = discover_hosts(lan,
	'192.168.6.2 dev br-lan lladdr ' + mac + ' REACHABLE\n' +
	'fe80::2 dev br-lan lladdr ' + mac + ' STALE\n' +
	'192.168.1.2 dev wan lladdr 02:00:00:00:00:03 REACHABLE\n' +
	'192.168.6.3 dev br-lan lladdr 02:00:00:00:00:04 FAILED\n', [
		{ macaddr: uc(mac), ipaddr: '192.168.6.2', hostname: 'tv', expires: 180 },
		{ macaddr: '02:00:00:00:00:05', ipaddr: '192.168.7.5', expires: 300 },
		{ macaddr: '02:00:00:00:00:06', ipaddr: '192.168.6.6', expires: 0 },
		{ macaddr: '02:00:00:00:00:07', ipaddr: '192.168.6.7', expires: 120 },
	]);
assert(length(found) == 2, 'filter expired leases and other networks');
let tv = filter(found, h => h.mac == mac)[0];
assert(tv.recent && tv.name == 'tv' && length(tv.ips) == 2, 'merge leases and IPv6 neighbors');
assert(!filter(found, h => h.mac != mac)[0].recent, 'leases alone cannot confirm activity');
print('PASS LAN discovery\n');
