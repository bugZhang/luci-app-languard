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
	{ '.type': 'device', '.name': 'tablet', mac: '02:00:00:00:00:AA', quota_minutes: '120', schedule_enabled: '1' },
	{ '.type': 'device', '.name': 'duplicate', mac: '02:00:00:00:00:aa' },
	{ '.type': 'device', '.name': 'bad_quota', mac: '02:00:00:00:00:bb', quota_minutes: '1441' },
	{ '.type': 'period', '.name': 'bad_device', device: 'missing', days: ['5'], start: '22:00', end: '07:00' },
]);
assert(length(config.errors) == 3, 'invalid device and period configuration');
assert(config.devices['02:00:00:00:00:aa'].quota_seconds == 7200, 'quota conversion');
assert(length(config.devices['02:00:00:00:00:aa'].periods) == 1, 'period associated with device');
print('PASS UCI configuration validation\n');
