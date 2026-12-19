'use strict';

import { rules, addresses } from '../root/usr/share/languard/firewall.uc';

let mac = '02:00:00:00:00:02';
let peers = addresses(
	'198.18.0.2 dev ntl lladdr ' + mac + ' REACHABLE\n' +
	'2001:db8:1::2 dev ntl lladdr ' + mac + ' STALE\n' +
	'198.18.0.3 dev ntl lladdr ' + mac + ' FAILED\n' +
	'198.18.0.4 dev ntw lladdr ' + mac + ' REACHABLE\n', 'ntl');
assert(length(peers[mac]) == 2, 'only usable LAN addresses');
let policies = {};
policies[mac] = { blocked: false, metered: false };
let empty = rules('ntl', policies, peers);
assert(!length(keys(empty.state.devices)), 'disabled releases device');
let metered = { blocked: false, metered: true };
policies[mac] = metered;
let measure = rules('ntl', policies, peers);
assert(!rules('ntl', policies, peers, measure.state).batch, 'no churn');
assert(index(measure.batch, 'downstream6 { 2001:db8:1::2') >= 0, 'IPv6 download');
assert(index(measure.batch, 'downstream4 { 198.18.0.2') >= 0, 'IPv4 download');
let moved = rules('ntl', policies, {}, measure.state);
assert(index(moved.batch, 'delete element') >= 0 && index(moved.batch, 'counter') < 0, 'address churn preserves counters');
policies[mac] = { blocked: true, metered: false };
let block = rules('ntl', policies, peers, measure.state);
assert(index(block.batch, ' drop') >= 0 && index(block.batch, 'delete table') < 0, 'incremental block');
let remove = rules('ntl', {}, {}, block.state);
print(ARGV[0] == 'block' ? block.batch : ARGV[0] == 'remove' ? remove.batch : measure.batch);
