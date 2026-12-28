'use strict';

import { compile_period, normalize_mac } from './policy.uc';

function error(section, field) {
	return { section: section['.name'], field };
}

export function compile_config(sections) {
	let devices = {};
	let by_section = {};
	let errors = [];

	for (let section in sections) {
		if (section['.type'] != 'device')
			continue;

		let mac = normalize_mac(section.mac);
		if (mac == null || devices[mac] != null) {
			push(errors, error(section, 'mac'));
			continue;
		}

		let quota = section.quota_minutes;
		if (quota != null && (type(quota) != 'string' || !length(quota) || length(quota) > 4 ||
		    match(quota, /[^0-9]/) || int(quota, 10) < 1 || int(quota, 10) > 1440)) {
			push(errors, error(section, 'quota_minutes'));
			continue;
		}

		devices[mac] = {
			section: section['.name'],
			mac,
			name: section.name ?? mac,
			enabled: section.enabled != '0',
			schedule_enabled: section.schedule_enabled == '1',
			quota_seconds: quota == null ? null : int(quota, 10) * 60,
			periods: [],
		};
		by_section[section['.name']] = devices[mac];
	}

	for (let section in sections) {
		if (section['.type'] != 'period')
			continue;

		let device = by_section[section.device];
		let period = compile_period(section.days, section.start, section.end, section.mode);
		if (device == null || period == null) {
			push(errors, error(section, device == null ? 'device' : 'period'));
			continue;
		}
		push(device.periods, period);
	}

	return { devices, errors };
};
