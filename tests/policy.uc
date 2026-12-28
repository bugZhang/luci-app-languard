'use strict';

import {
	adjust_usage, charge_sample, compile_period, date_key, evaluate, normalize_mac, roll_usage
} from '../root/usr/share/languard/policy.uc';

function at(day, hour, minute) {
	return timelocal({ year: 2026, mon: 12, mday: day, hour, min: minute, sec: 0 });
}

assert(normalize_mac('02:DD:00:00:00:01') == '02:dd:00:00:00:01', 'canonical MAC');
assert(normalize_mac('02:dd:00:00:00:01\n') == null, 'reject invalid MAC');
assert(compile_period(['5'], '24:00', '07:00') == null, 'reject invalid time');
assert(compile_period(['7'], '22:00', '07:00') == null, 'reject invalid weekday');
assert(compile_period(['5'], '22:00', '22:00') == null, 'reject ambiguous period');

let device = {
	enabled: true,
	schedule_enabled: true,
	quota_seconds: 7200,
	periods: [compile_period(['5'], '22:00', '07:00'), compile_period(['6'], '06:30', '08:00')],
};
let usage = {};
assert(!evaluate(device, usage, at(18, 21, 59)).blocked, 'Friday before curfew');
assert(evaluate(device, usage, at(18, 22, 0)).blocked, 'Friday curfew starts at 22:00');
assert(evaluate(device, usage, at(19, 0, 0)).blocked, 'Friday curfew continues past midnight');
assert(evaluate(device, usage, at(19, 7, 0)).blocked, 'Saturday overlap continues after 07:00');
assert(!evaluate(device, usage, at(19, 8, 0)).blocked, 'end of Saturday overlap');
assert(!evaluate(device, usage, at(20, 6, 0)).blocked, 'no Saturday overnight period');
print('PASS weekly schedule and overlapping periods\n');

let lunch = compile_period(['5'], '12:00', '14:00', 'open');
let classTime = compile_period(['5'], '13:00', '13:30', 'block');
let friday = { ...device, periods: [lunch, classTime, compile_period(['5'], '13:45', '14:30', 'open')] };
let limited = { used_seconds: 300 };
assert(evaluate(friday, limited, at(18, 11, 59)).metered, 'metered before opening');
let free = evaluate(friday, limited, at(18, 12, 0));
assert(free.open && !free.blocked && !free.metered && !free.temporary, 'open at start');
assert(!charge_sample(limited, free, 42) && limited.used_seconds == 300, 'open traffic preserves usage');
for (let periods in [[lunch, classTime], [classTime, lunch]]) {
	let overlap = evaluate({ ...device, periods }, limited, at(18, 13, 0));
	assert(overlap.blocked && !overlap.open && overlap.reasons[0] == 'schedule', 'block wins in either order');
}
assert(evaluate(friday, limited, at(18, 13, 30)).open, 'open again at block end');
assert(evaluate(friday, limited, at(18, 14, 0)).open, 'second overlapping open period continues');
let resumed = evaluate(friday, limited, at(18, 14, 30));
assert(resumed.metered && !resumed.open && resumed.remaining_seconds == 6900, 'quota resumes at end');
assert(charge_sample(limited, resumed, 1) && limited.used_seconds == 305, 'metering resumes');
let empty = { used_seconds: 7200 };
let allowed = evaluate(friday, empty, at(18, 12, 0));
assert(allowed.open && !allowed.blocked && allowed.remaining_seconds == 0, 'open with no quota left');
assert(evaluate(friday, empty, at(18, 14, 30)).reasons[0] == 'quota', 'block again when opening ends');
assert(evaluate({ ...friday, schedule_enabled: false }, empty, at(18, 12, 0)).blocked, 'schedule off respects quota');
assert(!evaluate({ ...friday, enabled: false }, limited, at(18, 12, 0)).open, 'disabled policy ignores openings');
assert(evaluate(friday, { paused: true }, at(18, 12, 0)).blocked, 'pause overrides open period');
let weekend = { ...device, periods: [compile_period(['6'], '23:00', '01:00', 'open')] };
assert(evaluate(weekend, empty, at(19, 23, 0)).open, 'Saturday opening');
assert(evaluate(weekend, {}, at(20, 0, 0)).open, 'open across week boundary');
assert(evaluate(weekend, {}, at(20, 1, 0)).metered, 'overnight opening ends on Sunday');
print('PASS unmetered periods, priority, quota exhaustion and resumption\n');

usage.used_seconds = 7198;
let active = evaluate(device, usage, at(18, 20, 0));
assert(!charge_sample(usage, active, 0), 'idle sample');
assert(charge_sample(usage, active, 25) && usage.used_seconds == 7200, 'one sample capped by remaining quota');
assert(evaluate(device, usage, at(18, 20, 0)).reasons[0] == 'quota', 'quota exhausted');
assert(length(evaluate(device, usage, at(18, 22, 0)).reasons) == 2, 'both limits active');
usage.bonus_seconds = 60;
assert(!evaluate(device, usage, at(18, 20, 0)).blocked, 'bonus restores quota');
assert(evaluate(device, usage, at(18, 22, 0)).blocked, 'bonus respects curfew');
usage.allow_until = at(18, 23, 0);
let temporary = evaluate(device, usage, at(18, 22, 30));
assert(temporary.temporary && !temporary.blocked && !charge_sample(usage, temporary, 5), 'temporary allowance');
assert(evaluate(device, usage, at(18, 23, 0)).blocked, 'temporary allowance expires at endpoint');
usage.paused = true;
assert(evaluate(device, usage, at(18, 22, 30)).reasons[0] == 'paused', 'pause wins');
print('PASS quota, priority and metering\n');

usage.paused = false;
let state = { date: date_key(at(18, 12, 0)), devices: { test: usage } };
assert(!roll_usage(state, null) && usage.used_seconds == 7200, 'missing clock preserves usage');
assert(evaluate(device, usage, null).blocked, 'configured limits wait for clock');
assert(!roll_usage(state, at(17, 12, 0)), 'clock moving backwards preserves usage');
assert(roll_usage(state, at(19, 0, 0)), 'new calendar date');
assert(usage.used_seconds == 0 && usage.bonus_seconds == 0, 'daily values reset');
assert(usage.allow_until == at(18, 23, 0), 'override expiry stored independently');
print('PASS local date rollover and clock handling\n');

let exhausted = { used_seconds: 7200 };
let extra = adjust_usage(device, exhausted, 'bonus', 10);
assert(exhausted.bonus_seconds == null, 'original record untouched');
assert(evaluate(device, extra, at(18, 18, 0)).remaining_seconds == 600, 'bonus restores access');
assert(evaluate(device, extra, at(18, 22, 0)).blocked, 'bonus cannot override schedule');
let charged = adjust_usage(device, extra, 'charge', 10);
assert(evaluate(device, charged, at(18, 18, 0)).blocked, 'manual usage exhausts quota');
let reset = adjust_usage(device, charged, 'reset', 0);
assert(reset.used_seconds == 0 && reset.bonus_seconds == 600, 'reset preserves bonus');
assert(evaluate(device, reset, at(18, 22, 0)).blocked, 'reset respects schedule');
assert(adjust_usage({}, exhausted, 'bonus', 10) == null, 'unlimited devices excluded');
for (let bad in [-1, 0, 1441, 0.5, '10', null])
	assert(adjust_usage(device, exhausted, 'bonus', bad) == null, 'invalid amount');
assert(adjust_usage(device, exhausted, 'unknown', 5) == null, 'invalid operation');
print('PASS daily adjustments and validation\n');

import { compile_config } from '../root/usr/share/languard/config.uc';

let config = compile_config([
	{ '.type': 'period', '.name': 'school_night', device: 'tablet', days: ['5'], start: '22:00', end: '07:00' },
	{ '.type': 'period', '.name': 'free_time', device: 'tablet', mode: 'open', days: ['5'], start: '12:00', end: '14:00' },
	{ '.type': 'period', '.name': 'bad_mode', device: 'tablet', mode: 'other', days: ['5'], start: '12:00', end: '14:00' },
	{ '.type': 'device', '.name': 'tablet', mac: '02:00:00:00:00:AA', quota_minutes: '120', schedule_enabled: '1' },
	{ '.type': 'device', '.name': 'duplicate', mac: '02:00:00:00:00:aa' },
	{ '.type': 'device', '.name': 'bad_quota', mac: '02:00:00:00:00:bb', quota_minutes: '1441' },
	{ '.type': 'period', '.name': 'bad_device', device: 'missing', days: ['5'], start: '22:00', end: '07:00' },
]);
assert(length(config.errors) == 4, 'invalid device and period configuration');
let tablet = config.devices['02:00:00:00:00:aa'];
assert(tablet.quota_seconds == 7200, 'quota conversion');
assert(length(tablet.periods) == 2, 'reject unknown period mode');
assert(evaluate(tablet, {}, at(18, 22, 0)).blocked, 'legacy period defaults to block');
assert(evaluate(tablet, empty, at(18, 12, 0)).open, 'open mode from UCI');
print('PASS UCI configuration validation\n');
