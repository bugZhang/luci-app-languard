'use strict';

import { normalize_mac } from './policy.uc';

export function addresses(lines, lan, recent) {
	let by_mac = {};
	for (let line in split(lines, '\n')) {
		let entry = match(line, /^([a-fA-F0-9:.]+) dev (\S+) lladdr (\S+) (.*)$/);
		if (!entry || entry[2] != lan || match(entry[4], /FAILED|INCOMPLETE/))
			continue;
		let mac = normalize_mac(entry[3]);
		if (!mac || mac == '00:00:00:00:00:00' || (int(substr(mac, 0, 2), 16) & 1) || !iptoarr(entry[1]))
			continue;
		if (recent && match(entry[4], /REACHABLE|DELAY|PROBE/))
			recent[mac] = true;
		by_mac[mac] ??= [];
		push(by_mac[mac], entry[1]);
	}
	return by_mac;
};

export function counter_name(mac) {
	return 'dev_' + replace(mac, /:/g, '');
};

function chain(name, hook, priority, lines) {
	return 'chain ' + name + ' {\ntype filter hook ' + hook + ' priority ' +
		priority + '; policy accept;\n' + join('\n', lines) + '\n}';
}

const TABLE = 'inet languard ';

function base(lan) {
	assert(match(lan, /^[a-zA-Z0-9_.-]{1,15}$/), 'invalid LAN interface');
	let iface = '"' + lan + '"';
	return [
		'add table inet languard',
		'delete table inet languard',
		'table inet languard {',
		'map denied { type ether_addr : verdict; }',
		'map metered { type ether_addr : verdict; }',
		'map downstream4 { type ipv4_addr : verdict; }',
		'map downstream6 { type ipv6_addr : verdict; }',
		// Classify before transparent proxy redirection.
		chain('block', 'prerouting', -310, [
			'iifname != ' + iface + ' return',
			'fib daddr type { local, broadcast, multicast } return',
			'fib daddr oifname ' + iface + ' return',
			'ip6 daddr { fe80::/10, ff00::/8 } return',
			'ether saddr vmap @denied',
		]),
		chain('upload', 'forward', 1, [
			'iifname ' + iface + ' oifname != ' + iface + ' ether saddr vmap @metered',
		]),
		chain('proxy', 'input', 1, [
			'iifname != ' + iface + ' return',
			'fib daddr type { broadcast, multicast } return',
			'fib daddr type local ct status != dnat return',
			'ether saddr vmap @metered',
		]),
		chain('download', 'postrouting', 110, [
			'oifname != ' + iface + ' return',
			'fib saddr type local return',
			'iifname ' + iface + ' return',
			'ip6 saddr fe80::/10 return',
			'ip daddr vmap @downstream4',
			'ip6 daddr vmap @downstream6',
		]),
		'}',
	];
}

export function rules(lan, policies, neighbors, installed) {
	let reset = installed?.lan != lan;
	let batch = reset ? base(lan) : [];
	let old = reset ? {} : installed.devices;
	let devices = {}, maps = {}, before = reset ? {} : installed.maps;
	for (let mac in keys(policies)) {
		let policy = policies[mac];
		if (!policy.blocked && !policy.metered)
			continue;
		assert(normalize_mac(mac) === mac, 'invalid MAC');
		let name = counter_name(mac);
		devices[name] = policy.blocked;
		maps[(policy.blocked ? 'denied' : 'metered') + ' { ' + mac] = name;
		for (let ip in neighbors[mac] ?? []) {
			assert(iptoarr(ip), 'invalid neighbor address');
			maps[(index(ip, ':') < 0 ? 'downstream4' : 'downstream6') + ' { ' + ip] = name;
		}
	}

	// Detach obsolete verdicts before moving addresses or deleting their targets.
	for (let key in keys(before))
		if (before[key] !== maps[key])
			push(batch, 'delete element ' + TABLE + key + ' }');
	for (let name in keys(old)) {
		if (devices[name] == null) {
			push(batch, 'delete chain ' + TABLE + 'act_' + name);
			push(batch, 'delete counter ' + TABLE + name);
		}
	}
	for (let name in keys(devices)) {
		if (old[name] === devices[name])
			continue;
		let target = TABLE + 'act_' + name;
		if (old[name] == null) {
			push(batch, 'add counter ' + TABLE + name);
			push(batch, 'add chain ' + target);
		} else {
			push(batch, 'flush chain ' + target);
		}
		push(batch, 'add rule ' + target + ' counter name ' + name + (devices[name] ? ' drop' : ''));
	}
	for (let key in keys(maps))
		if (before[key] !== maps[key])
			push(batch, 'add element ' + TABLE + key + ' : goto act_' + maps[key] + ' }');

	return {
		batch: length(batch) ? join('\n', batch) + '\n' : '',
		state: { lan, devices, maps, rule_count: 16 + length(keys(devices)) },
	};
};
