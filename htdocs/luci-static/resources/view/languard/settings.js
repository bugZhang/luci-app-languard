'use strict';
'require form';
'require fs';
'require poll';
'require rpc';
'require uci';
'require ui';
'require view';

const config = 'languard';
const discover = rpc.declare({ object: 'languard', method: 'discover', reject: true });
const setEnabled = rpc.declare({
	object: 'languard',
	method: 'set_enabled',
	params: ['section', 'mac', 'enabled'],
	reject: true
});
const timePattern = /^(?:[01][0-9]|2[0-3]):[0-5][0-9]$/;

function validateTime(sectionId, value) {
	return value.length === 5 && timePattern.test(value) || _('Enter a time in HH:MM format.');
}

function renderTimeWidget(sectionId, optionIndex, value) {
	const widget = form.Value.prototype.renderWidget.call(this, sectionId, optionIndex, value);
	widget.querySelector('input').type = 'time';
	return widget;
}

function warnBeforeLeaving(event) {
	event.preventDefault();
	event.returnValue = '';
}

function markChanged() {
	window.addEventListener('beforeunload', warnBeforeLeaving);
}

function addDevice() {
	const suffix = Array.from(crypto.getRandomValues(new Uint8Array(8)), byte => byte.toString(16).padStart(2, '0')).join('');
	return uci.add(config, 'device', `device_${suffix}`);
}

async function addPeriod(deviceId) {
	const sectionId = uci.add(config, 'period');
	uci.set(config, sectionId, 'device', deviceId);
	const values = await this.loadChildren(sectionId);
	this.children.forEach((option, index) => option.cfgvalue(sectionId, values[index]));
	const fields = await this.renderUCISection(sectionId);
	const row = this.renderContents([sectionId], [fields]);
	const container = this.map.root.querySelector(`#cbi-${config}-${this.sectiontype}`);
	const addButton = container.querySelector('.cbi-section-create');
	if (addButton.previousElementSibling?.matches('em'))
		addButton.previousElementSibling?.remove();
	container.insertBefore(row.querySelector('.cbi-section-remove'), addButton);
	container.insertBefore(row.querySelector('.cbi-section-node'), addButton);
	this.map.checkDepends();
	markChanged();
}

function removePeriod(sectionId) {
	uci.remove(config, sectionId);
	markChanged();
	const container = this.map.root.querySelector(`#cbi-${config}-${this.sectiontype}`);
	const selector = `[data-section-id="${CSS.escape(sectionId)}"]`;
	container.querySelector(`button${selector}`)?.closest('.cbi-section-remove').remove();
	container.querySelector(`.cbi-section-node${selector}`)?.remove();
	if (!this.cfgsections().length)
		container.insertBefore(this.renderSectionPlaceholder(), container.querySelector('.cbi-section-create'));
}

function policyStatus(policy) {
	if (!policy)
		return _('Status unavailable');
	const reasons = {
		schedule: _('Blocked by schedule'),
		quota: _('Quota exhausted'),
		waiting_for_clock: _('Waiting for clock')
	};
	const label = policy.blocked
		? policy.reasons.map(reason => reasons[reason] || reason).join(' · ')
		: _('Allowed');
	if (policy.remaining_seconds == null)
		return label;
	return label + ' · ' + _('%s min left').format(Math.ceil(policy.remaining_seconds / 60));
}

async function renderList(map, pending) {
	const counts = new Map();
	for (const period of uci.sections(config, 'period'))
		counts.set(period.device, (counts.get(period.device) || 0) + 1);

	const devices = map.section(form.TableSection, 'device', _('Devices'),
		pending ? _('Changes saved. Use Save & Apply to apply all pending changes.') : null);
	devices.anonymous = true;
	devices.addremove = true;
	devices.addbtntitle = _('Add device');
	devices.extedit = L.location() + '?edit=%s';
	devices.handleAdd = () => { window.location.href = L.location() + '?add=1'; };
	devices.renderSectionPlaceholder = () => E('em', [_('No devices yet. Add a device to set its time limits.')]);
	devices.handleRemove = async function(id) {
		const device = uci.get(config, id);
		const label = device.name ? '%s (%s)'.format(device.name, device.mac) : device.mac;
		if (!window.confirm(_('Delete %s and all its blocked periods? Apply changes to complete the deletion.').format(label)))
			return;

		for (const period of uci.sections(config, 'period')) {
			if (period.device === id)
				uci.remove(config, period['.name']);
		}
		uci.remove(config, id);
		await map.save();
		window.location.reload();
	};

	const device = devices.option(form.DummyValue, 'name', _('Device'));
	device.renderWidget = function(id) {
		const { name, mac } = uci.get(config, id);
		if (!name)
			return E('span', {}, [mac]);
		return E('div', { 'style': 'overflow-wrap:anywhere' }, [E('strong', {}, [name]), E('br'), mac]);
	};

	const toggles = new Map();
	const enabled = devices.option(form.DummyValue, 'enabled', _('Device policy'));
	enabled.renderWidget = function(id, index, value) {
		const mac = uci.get(config, id, 'mac')?.toLowerCase();
		const label = E('span');
		const button = E('button', { 'type': 'button' });
		let on = value !== '0', busy = false;

		function update(policy) {
			if (busy)
				return;
			if (!pending && typeof policy?.enabled === 'boolean')
				on = policy.enabled;
			label.textContent = on ? _('Enabled') : _('Disabled');
			button.textContent = on ? _('Disable') : _('Enable');
			button.title = on ? _('Disable policy') : _('Enable policy');
			button.className = 'btn cbi-button ' + (on ? 'cbi-button-neutral' : 'cbi-button-positive');
			button.disabled = pending || !L.hasViewPermission();
			if (pending)
				button.title = _('Apply pending LanGuard changes before switching policies.');
		}

		button.addEventListener('click', async () => {
			if (busy || button.disabled)
				return;
			busy = button.disabled = true;
			button.classList.add('spinning');
			try {
				const result = await setEnabled(id, mac, !on);
				if (!result?.ok)
					throw new Error();
				on = result.policy.enabled;
				cells.get(mac).textContent = policyStatus(result.policy);
			} catch {
				ui.addNotification(null, E('p', {}, [_('Could not confirm the policy change. Check the device status and try again.')]), 'error');
			} finally {
				busy = false;
				update();
				await refresh();
			}
		});
		toggles.set(mac, { button, update });
		update();
		return label;
	};

	const renderActions = devices.renderRowActions;
	devices.renderRowActions = function(id, more) {
		const actions = renderActions.call(this, id, more);
		const mac = uci.get(config, id, 'mac')?.toLowerCase();
		const toggle = toggles.get(mac);
		if (toggle)
			actions.querySelector('.cbi-button-edit')?.before(toggle.button);
		return actions;
	};

	const status = devices.option(form.DummyValue, '_status', _('Active policy'));
	const cells = new Map();
	status.renderWidget = function(id) {
		const cell = E('span', {}, ['…']);
		cells.set(uci.get(config, id, 'mac')?.toLowerCase(), cell);
		return cell;
	};

	const quota = devices.option(form.DummyValue, 'quota_minutes', _('Daily quota'));
	quota.renderWidget = (id, index, value) => E('span', {}, [value ? _('%s min').format(value) : _('Unlimited')]);

	const schedule = devices.option(form.DummyValue, 'schedule_enabled', _('Weekly schedule'));
	schedule.renderWidget = function(id, index, value) {
		const status = value === '1' ? _('Enabled') : _('Disabled');
		const count = counts.get(id) || 0;
		const label = count === 1 ? _('1 period') : _('%d periods').format(count);
		return E('span', {}, [status, ' · ', label]);
	};

	const content = await map.render();
	const warning = E('div', { 'class': 'alert-message warning', 'role': 'alert' },
		[_('Invalid configuration. LanGuard is using the last valid policies. Check the system log.')]);
	content.prepend(warning);
	let lastUpdate, lastChange, request = 0;
	async function refresh() {
		const seq = ++request;
		const data = await L.resolveDefault(fs.read('/tmp/run/languard/status.json').then(JSON.parse), null);
		if (seq !== request)
			return;
		warning.style.display = data?.config_error ? '' : 'none';
		if (data?.updated !== lastUpdate) {
			lastUpdate = data?.updated;
			lastChange = Date.now();
		}
		for (const [mac, cell] of cells) {
			const policy = Date.now() - lastChange > 15000 ? null : data?.devices?.[mac];
			cell.textContent = policyStatus(policy);
			toggles.get(mac)?.update(policy);
		}
	}
	await refresh();
	poll.add(refresh, 5);
	return content;
}

function chooseDevice(onSelect) {
	const configured = new Set(uci.sections(config, 'device').map(d => d.mac?.toLowerCase()));
	const placeholder = _('Search by name, IP or MAC address');
	const search = E('input', {
		type: 'search', placeholder, 'aria-label': placeholder,
		'style': 'flex:1;min-width:0'
	});
	const reload = E('button', { type: 'button', 'class': 'btn cbi-button' }, [_('Refresh')]);
	const results = E('div', { 'style': 'overflow:auto;max-height:50vh;margin-top:.75rem' });
	const summary = E('small', { 'aria-live': 'polite' });
	let hosts = [];

	function render() {
		const query = search.value.trim().toLowerCase();
		const matches = hosts.filter(h => [h.name, h.mac, ...h.ips].join(' ').toLowerCase().includes(query));
		summary.textContent = matches.length ? _('%d devices').format(matches.length) : _('No matching devices. You can enter the MAC address manually.');
		results.replaceChildren();
		for (const host of matches) {
			const added = configured.has(host.mac);
			const ip = host.ips.find(address => !address.includes(':')) || host.ips[0];
			const button = E('button', {
				type: 'button', 'class': 'btn cbi-button ' + (added ? '' : 'cbi-button-action'),
				'disabled': added || null,
				'click': () => {
					ui.hideModal();
					onSelect(host);
				}
			}, [added ? _('Already added') : _('Select')]);
			const info = E('div', { 'style': 'min-width:0;overflow-wrap:anywhere' }, [
				E('strong', {}, [host.name || _('Unnamed device')]),
				' · ', host.recent ? _('Recently active') : _('Activity unknown'),
				E('br'), E('small', { title: host.ips.join(' · ') }, [ip, ' · ', host.mac.toUpperCase()])
			]);
			results.appendChild(E('div', {
				'style': 'display:flex;align-items:center;justify-content:space-between;gap:.75rem;padding:.6rem 0;border-bottom:1px solid rgba(128,128,128,.2)'
			}, [info, button]));
		}
	}

	async function loadHosts() {
		reload.disabled = search.disabled = true;
		summary.textContent = _('Loading devices…');
		try {
			const data = await discover();
			if (!Array.isArray(data?.hosts))
				throw new Error();
			hosts = data.hosts.sort((a, b) => Number(b.recent) - Number(a.recent) ||
				(a.name || a.mac).localeCompare(b.name || b.mac));
			render();
		} catch {
			results.replaceChildren();
			hosts = [];
			summary.textContent = _('Device discovery failed. Refresh or enter the MAC address manually.');
		} finally {
			reload.disabled = search.disabled = false;
		}
	}

	search.addEventListener('input', render);
	reload.addEventListener('click', loadHosts);
	ui.showModal(_('LAN devices'), [
		E('div', { 'style': 'display:flex;gap:.5rem' }, [search, reload]),
		summary, results,
		E('div', { 'class': 'right' }, [
			E('button', { type: 'button', 'class': 'btn cbi-button', 'click': () => ui.hideModal() }, [_('Cancel')])
		])
	]);
	loadHosts();
}

function renderEditor(map, deviceId, adding) {
	const device = map.section(form.NamedSection, deviceId, 'device', _('Device'));
	if (adding) {
		const picker = device.option(form.DummyValue, '_picker', _('LAN devices'));
		picker.renderWidget = () => E('button', {
			type: 'button', 'class': 'btn cbi-button cbi-button-action',
			'click': () => chooseDevice(host => {
				name.getUIElement(deviceId).setValue(host.name || '');
				mac.getUIElement(deviceId).setValue(host.mac.toUpperCase());
				mac.triggerValidation(deviceId);
				markChanged();
			})
		}, [_('Select from LAN')]);
	}
	const name = device.option(form.Value, 'name', _('Device name'));
	name.rmempty = true;

	const mac = device.option(form.Value, 'mac', _('MAC address'),
		_('For devices using a private Wi-Fi address, use a fixed address for this network.'));
	mac.datatype = 'macaddr';
	mac.rmempty = false;
	mac.validate = function(sectionId, value) {
		for (const other of uci.sections(config, 'device')) {
			if (other['.name'] !== sectionId && other.mac?.toLowerCase() === value.toLowerCase())
				return _('This device is already configured.');
		}
		return true;
	};

	let option = device.option(form.Flag, 'enabled', _('Enable device policy'));
	option.default = option.enabled;
	option.rmempty = false;

	option = device.option(form.Value, 'quota_minutes', _('Daily quota (minutes)'),
		_('Leave empty to disable the daily quota. External traffic, including background activity, uses the quota.'));
	option.datatype = 'range(1,1440)';
	option.validate = (sectionId, value) => !value || /^\d{1,4}$/.test(value) || _('Enter a whole number of minutes.');
	option.rmempty = true;

	option = device.option(form.Flag, 'schedule_enabled', _('Enable weekly schedule'));
	option.default = option.disabled;
	option.rmempty = false;

	const periods = map.section(form.TypedSection, 'period', _('Weekly blocked periods'),
		_('If the end time is earlier than the start time, the period ends the next day.'));
	periods.anonymous = true;
	periods.addremove = true;
	periods.addbtntitle = _('Add period');
	periods.delbtntitle = _('Remove period');
	periods.filter = id => uci.get(config, id, 'device') === deviceId;
	periods.handleAdd = addPeriod.bind(periods, deviceId);
	periods.handleRemove = removePeriod;
	periods.renderSectionPlaceholder = () => E('em', [_('No blocked periods for this device.')]);

	option = periods.option(form.MultiValue, 'days', _('Start days'));
	option.rmempty = false;
	option.value('1', _('Monday'));
	option.value('2', _('Tuesday'));
	option.value('3', _('Wednesday'));
	option.value('4', _('Thursday'));
	option.value('5', _('Friday'));
	option.value('6', _('Saturday'));
	option.value('0', _('Sunday'));

	const start = periods.option(form.Value, 'start', _('Start time'));
	start.rmempty = false;
	start.renderWidget = renderTimeWidget;
	start.validate = validateTime;

	option = periods.option(form.Value, 'end', _('End time'));
	option.rmempty = false;
	option.renderWidget = renderTimeWidget;
	option.validate = function(sectionId, value) {
		const validity = validateTime(sectionId, value);
		if (validity !== true)
			return validity;
		return value !== start.formvalue(sectionId) || _('Start and end times must differ.');
	};

	return map.render();
}

return view.extend({
	load() {
		return uci.load(config);
	},

	async render() {
		const params = new URLSearchParams(window.location.search);
		const id = params.get('edit');
		const adding = params.get('add') === '1';
		const editing = uci.sections(config, 'device').some(device => device['.name'] === id);
		const description = _(
			'Save & Apply activates policies. Internet activity uses the daily quota in five-second intervals. Quotas reset at local midnight.'
		);

		if (adding || editing) {
			const map = new form.Map(config, adding ? _('Add device') : _('Edit device'), description);
			this.editor = map;
			const content = await renderEditor(map, adding ? addDevice() : id, adding);
			for (const event of ['input', 'change', 'cbi-dropdown-change'])
				content.addEventListener(event, markChanged);

			const back = E('a', { 'class': 'cbi-button', 'href': L.location() }, [_('Back to devices')]);
			return E('div', {}, [back, content]);
		}

		if (id != null)
			ui.addNotification(null, E('p', {}, [_('Device not found.')]), 'warning');

		this.handleSave = null;
		this.handleReset = null;
		const changes = await uci.changes();
		const pending = changes[config]?.length > 0;
		if (!pending)
			this.handleSaveApply = null;
		return renderList(new form.Map(config, _('LanGuard'), description), pending);
	},

	async saveDevice() {
		await this.editor.save();
		window.removeEventListener('beforeunload', warnBeforeLeaving);
	},

	async handleSave() {
		await this.saveDevice();
		window.location.replace(L.location());
	},

	async handleSaveApply(ev, mode) {
		if (this.editor) {
			await this.saveDevice();
			document.addEventListener('uci-applied', () => history.replaceState(null, '', L.location()), { once: true });
		}
		ui.changes.apply(mode === '0');
	},

	handleReset() {
		window.location.reload();
	}
});
