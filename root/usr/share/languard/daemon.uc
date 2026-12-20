'use strict';

import * as fs from 'fs';
import * as uloop from 'uloop';
import { connect } from 'ubus';
import { cursor } from 'uci';
import { compile_config } from './config.uc';
import { SAMPLE_SECONDS, SAVE_SECONDS, evaluate, roll_usage, charge_sample, normalize_mac, adjust_usage, date_key } from './policy.uc';
import { addresses, counter_name, rules } from './firewall.uc';
import { discover_hosts } from './discovery.uc';

const USAGE = '/etc/languard/usage.json';
const STATUS = '/var/run/languard/status.json';
let state = json(fs.readfile(USAGE) ?? '{"devices":{}}');
assert(type(state.devices) == 'object', 'invalid usage file');
let dirty = false, saved = clock(true)[0];
let installed, previous = {}, counts = {}, active = {};
let cached, signature, config_error = false, last_audit = 0;

function write_json(path, value) {
	let data = sprintf('%J\n', value);
	let tmp = path + '.new';
	// writefile's third argument is a byte limit, not a permission mask.
	assert(fs.writefile(tmp, data) == length(data) && fs.chmod(tmp, 0600) && fs.rename(tmp, path),
		'cannot save ' + path);
}

function save() {
	if (dirty) {
		write_json(USAGE, state);
		saved = clock(true)[0];
		dirty = false;
	}
}

function read_config(uci) {
	// Ignore staged changes until Save & Apply commits them.
	uci ??= cursor('/etc/config', '/var/run/languard');
	let sections = [];
	assert(uci.foreach('languard', null, s => push(sections, s)), 'cannot read languard');
	let config = compile_config(sections);
	assert(!length(config.errors), sprintf('invalid config %J', config.errors));
	return config.devices;
}

function read_command(cmd) {
	let pipe = fs.popen(cmd);
	assert(pipe, 'cannot run ' + cmd);
	let output = pipe.read('all');
	return pipe.close() == 0 ? output : null;
}

function discover() {
	let conn = connect();
	let lan = conn.call('network.interface.lan', 'status');
	let leases = conn.call('luci-rpc', 'getDHCPLeases', { family: 4 });
	conn.disconnect();
	let lines = read_command('ip neigh show');
	if (!lan?.l3_device || lines == null)
		return { error: true };
	return { hosts: discover_hosts(lan, lines, leases?.dhcp_leases ?? []) };
}

function configuration(force) {
	let stat = fs.stat('/etc/config/languard');
	assert(stat, 'missing languard configuration');
	let stamp = join('/', [stat.inode, stat.size, stat.mtime, stat.ctime]);
	if (force || stamp != signature) {
		try {
			cached = read_config();
			config_error = false;
		} catch (e) {
			if (!cached)
				die(e.message);
			warn('LanGuard: using last valid configuration: ', e.message, '\n');
			config_error = true;
		}
		signature = stamp;
	}
	return cached;
}

function sample(tick, audit) {
	if (!installed)
		return;
	let raw = read_command(audit ? 'nft -j list table inet languard 2>/dev/null' :
		'nft -j list counters inet languard 2>/dev/null');
	if (raw == null) {
		installed = null;
		return;
	}

	let packets = {}, rules_seen = 0, elements = 0, maps = 0;
	for (let item in json(raw).nftables) {
		if (item.counter)
			packets[item.counter.name] = item.counter.packets;
		if (item.rule)
			rules_seen++;
		if (item.map) {
			maps++;
			elements += length(item.map.elem ?? []);
		}
	}
	// A table flush can leave all chains and named counters in place.
	if (audit && (rules_seen != installed.rule_count || maps != 4 ||
	    elements != length(keys(installed.maps))))
		installed = null;
	for (let mac in keys(previous)) {
		let policy = previous[mac];
		if (!policy.blocked && !policy.metered)
			continue;
		let current = packets[counter_name(mac)];
		if (current == null) {
			installed = null;
			continue;
		}
		if (policy.metered && current > (counts[mac] ?? 0))
			active[mac] = true;
		counts[mac] = current;
		// A reload may reset counters but must not charge a second sample.
		if (tick && active[mac]) {
			if (charge_sample(state.devices[mac], policy, 1))
				dirty = true;
			delete active[mac];
		}
	}
}

function apply(tick, change) {
	let audit = !tick || clock(true)[0] - last_audit >= 60;
	let devices = configuration(!tick);
	let now = time();
	if (now < 1704067200 || (!fs.access('/var/state/dnsmasqsec') && clock(true)[0] < 120))
		now = null;

	sample(tick, audit);
	if (roll_usage(state, now)) {
		active = {};
		dirty = true;
	}
	if (change) {
		let mac = change.mac;
		let device = devices[mac];
		if (config_error || !device || device.section !== change.section ||
		    now == null || change.date !== date_key(now) || state.date !== change.date)
			return false;
		let next = adjust_usage(device, state.devices[mac] ?? {}, change.action, change.minutes);
		if (!next)
			return false;
		let updated = { ...state, devices: { ...state.devices } };
		updated.devices[mac] = next;
		write_json(USAGE, updated);
		state = updated;
		change.saved = true;
		dirty = false;
		saved = clock(true)[0];
		// Do not charge a pre-reset packet again at the next sampling tick.
		if (change.action == 'reset')
			delete active[mac];
	}
	let policies = {};
	for (let mac in keys(devices)) {
		state.devices[mac] ??= { used_seconds: 0 };
		policies[mac] = evaluate(devices[mac], state.devices[mac], now);
		policies[mac].enabled = devices[mac].enabled;
		if (!policies[mac].metered)
			delete active[mac];
	}

	let lan = installed?.lan;
	if (!lan || audit) {
		let conn = connect();
		lan = conn.call('network.interface.lan', 'status')?.l3_device;
		conn.disconnect();
	}
	assert(lan, 'LAN unavailable');
	let lines = read_command('ip neigh show');
	assert(lines != null, 'cannot read neighbors');
	let plan = rules(lan, policies, addresses(lines, lan), installed);
	let batch = plan.batch;
	if (batch) {
		let pipe = fs.popen('nft -f -', 'w');
		assert(pipe, 'cannot run nft');
		let written = pipe.write(batch);
		if (pipe.close() != 0 || written != length(batch)) {
			installed = null;
			die('cannot apply rules');
		}
		if (installed?.lan != lan)
			counts = {};
		for (let mac in keys(counts))
			if (plan.state.devices[counter_name(mac)] == null)
				delete counts[mac];
		installed = plan.state;
	}
	if (audit)
		last_audit = clock(true)[0];
	previous = policies;
	write_json(STATUS, { devices: policies, date: now == null ? null : state.date, updated: time(), config_error });
	if (clock(true)[0] - saved >= SAVE_SECONDS)
		save();
	return true;
}

function refresh(tick) {
	try {
		apply(tick);
	} catch (e) {
		warn('LanGuard: ', e.message, '\n');
		fs.unlink(STATUS);
	}
}

// Only update the requested device. Never apply the browser's staged changes.
function set_enabled(req) {
	let mac = normalize_mac(req.args.mac);
	let enabled = req.args.enabled;
	let id = req.args.section;
	if (!mac || type(enabled) != 'bool' || !id || !match(id, /^[a-zA-Z0-9_]+$/))
		return { ok: false };

	try {
		let uci = cursor('/etc/config', '/var/run/languard');
		let devices = read_config(uci);
		if (uci.get('languard', id) != 'device' ||
		    normalize_mac(uci.get('languard', id, 'mac')) != mac)
			return { ok: false };

		if (devices[mac].enabled != enabled) {
			assert(uci.set('languard', id, 'enabled', enabled ? '1' : '0') &&
				uci.commit('languard'), 'cannot save device policy');
		}
		apply(false);
		return { ok: previous[mac]?.enabled === enabled, policy: previous[mac] };
	} catch (e) {
		warn('LanGuard: ', e.message, '\n');
		fs.unlink(STATUS);
		return { ok: false };
	}
}

function adjust_quota(req) {
	let change = req.args;
	change.mac = normalize_mac(change.mac);
	if (!change.mac)
		return { ok: false };
	try {
		if (apply(false, change))
			return { ok: true, policy: previous[change.mac] };
	} catch (e) {
		warn('LanGuard: quota change: ', e.message, '\n');
		if (change.saved)
			fs.unlink(STATUS);
	}
	return { ok: false, saved: !!change.saved };
}

uloop.init();
let bus = connect();
let service = bus.publish('languard', {
	discover: { args: { ubus_rpc_session: '' }, call: discover },
	adjust_quota: {
		args: { section: '', mac: '', date: '', action: '', minutes: 0, ubus_rpc_session: '' },
		call: adjust_quota,
	},
	set_enabled: {
		args: { section: '', mac: '', enabled: true, ubus_rpc_session: '' },
		call: set_enabled,
	},
});
let reload = uloop.signal('SIGHUP', () => refresh(false));
let stop = uloop.signal('SIGTERM', () => uloop.end());
let timer = uloop.interval(SAMPLE_SECONDS * 1000, () => refresh(true));
refresh(false);
uloop.run();
save();
fs.unlink(STATUS);
uloop.done();
