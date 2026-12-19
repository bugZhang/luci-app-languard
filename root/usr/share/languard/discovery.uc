'use strict';

import { normalize_mac } from './policy.uc';
import { addresses } from './firewall.uc';

function on_lan(ip, subnets) {
	let bytes = iptoarr(ip);
	if (length(bytes) != 4)
		return false;
	for (let subnet in subnets) {
		let local = iptoarr(subnet.address);
		let bits = subnet.mask;
		for (let i = 0; bits > 0; i++, bits -= 8) {
			if ((bytes[i] ^ local[i]) >> max(0, 8 - bits))
				break;
		}
		if (bits <= 0)
			return true;
	}
	return false;
}

export function discover_hosts(lan, lines, leases) {
	let recent = {}, hosts = {};
	let neighbors = addresses(lines, lan.l3_device, recent);
	for (let mac in keys(neighbors))
		hosts[mac] = { mac, ips: neighbors[mac], recent: !!recent[mac] };

	for (let lease in leases) {
		let mac = normalize_mac(lease.macaddr);
		if (!mac || mac == '00:00:00:00:00:00' || (int(substr(mac, 0, 2), 16) & 1) ||
		    lease.expires === 0 || !lease.ipaddr || !on_lan(lease.ipaddr, lan['ipv4-address']))
			continue;
		hosts[mac] ??= { mac, ips: [], recent: false };
		if (index(hosts[mac].ips, lease.ipaddr) < 0)
			push(hosts[mac].ips, lease.ipaddr);
		if (lease.hostname && lease.hostname != '*')
			hosts[mac].name = lease.hostname;
	}
	return values(hosts);
};
