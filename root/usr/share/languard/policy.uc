'use strict';

export const SAMPLE_SECONDS = 5;
export const SAVE_SECONDS = 60;

export function normalize_mac(value) {
	if (type(value) != 'string' || length(value) != 17 || !match(value, /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/))
		return null;

	return lc(value);
};

function minute_of_day(value) {
	if (type(value) != 'string' || length(value) != 5 || !match(value, /^([01][0-9]|2[0-3]):[0-5][0-9]$/))
		return null;

	return int(substr(value, 0, 2)) * 60 + int(substr(value, 3, 2));
}

export function compile_period(days, start, end, mode) {
	// Periods saved before mode was introduced are always blocks.
	mode ??= 'block';
	if (mode !== 'block' && mode !== 'open')
		return null;

	let starts_at = minute_of_day(start);
	let ends_at = minute_of_day(end);

	if (type(days) != 'array' || !length(days) || starts_at == null || ends_at == null || starts_at == ends_at)
		return null;

	let weekdays = {};
	for (let day in days) {
		if (type(day) != 'string' || length(day) != 1 || !match(day, /^[0-6]$/))
			return null;

		weekdays[day] = true;
	}

	return { weekdays, starts_at, ends_at, mode };
};

function schedule_mode(periods, local) {
	if (local == null)
		return null;

	let minute = local.hour * 60 + local.min;
	let today = local.wday;
	let yesterday = (today + 6) % 7;
	let mode = null;

	for (let period in periods) {
		let end = period.ends_at;
		let started = period.weekdays[today] && minute >= period.starts_at;
		let matches = end > period.starts_at
			? started && minute < end
			: started || (period.weekdays[yesterday] && minute < end);
		if (!matches)
			continue;
		// A block wins even when an open period appears first.
		if (period.mode !== 'open')
			return 'block';
		mode = 'open';
	}

	return mode;
}

export function evaluate(device, usage, now) {
	let used_seconds = usage.used_seconds ?? 0;
	let remaining_seconds = device.quota_seconds == null ? null :
		max(0, device.quota_seconds + (usage.bonus_seconds ?? 0) - used_seconds);
	let reasons = [];
	let limited = device.enabled && (device.schedule_enabled || remaining_seconds != null);
	let temporary = device.enabled && !usage.paused && now != null && (usage.allow_until ?? 0) > now;
	let open = false;

	if (device.enabled && usage.paused)
		push(reasons, 'paused');

	if (device.enabled && !temporary) {
		let mode = device.schedule_enabled && now != null ? schedule_mode(device.periods, localtime(now)) : null;
		open = mode == 'open' && !usage.paused;
		if (mode == 'block')
			push(reasons, 'schedule');
		if (!open && remaining_seconds === 0 && now != null)
			push(reasons, 'quota');
		if (limited && now == null)
			push(reasons, 'waiting_for_clock');
	}

	return {
		blocked: length(reasons) > 0,
		reasons,
		temporary,
		open,
		quota_seconds: device.quota_seconds,
		bonus_seconds: usage.bonus_seconds ?? 0,
		used_seconds,
		remaining_seconds,
		metered: device.enabled && !temporary && !open && !length(reasons) && remaining_seconds != null,
	};
};

// Keep the original record intact until the adjusted one has been persisted.
export function adjust_usage(device, usage, action, minutes) {
	if (device?.quota_seconds == null || type(minutes) != 'int')
		return null;

	let next = { ...usage };
	if (action == 'reset' && minutes == 0) {
		next.used_seconds = 0;
		return next;
	}
	if (minutes < 1 || minutes > 1440)
		return null;

	if (action == 'bonus')
		next.bonus_seconds = (usage.bonus_seconds ?? 0) + minutes * 60;
	else if (action == 'charge')
		next.used_seconds = (usage.used_seconds ?? 0) + minutes * 60;
	else
		return null;

	return next;
};

export function date_key(now) {
	let local = localtime(now);
	return sprintf('%04d-%02d-%02d', local.year, local.mon, local.mday);
};

export function roll_usage(state, now) {
	if (now == null)
		return false;

	let date = date_key(now);
	if (state.date == date || (state.date != null && state.date > date))
		return false;

	for (let mac in keys(state.devices)) {
		state.devices[mac].used_seconds = 0;
		state.devices[mac].bonus_seconds = 0;
	}
	state.date = date;
	return true;
};

export function charge_sample(usage, policy, packet_delta) {
	if (!policy.metered || packet_delta <= 0)
		return false;

	usage.used_seconds = policy.used_seconds + min(SAMPLE_SECONDS, policy.remaining_seconds);
	return true;
};
