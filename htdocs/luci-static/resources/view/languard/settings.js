'use strict';
'require form';
'require uci';
'require ui';
'require view';

const config = 'languard';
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

function renderList(map, pending) {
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

	const enabled = devices.option(form.DummyValue, 'enabled', _('Device policy'));
	enabled.renderWidget = (id, index, value) => E('span', {}, [value === '0' ? _('Disabled') : _('Enabled')]);

	const quota = devices.option(form.DummyValue, 'quota_minutes', _('Daily quota'));
	quota.renderWidget = (id, index, value) => E('span', {}, [value ? _('%s min').format(value) : _('Unlimited')]);

	const schedule = devices.option(form.DummyValue, 'schedule_enabled', _('Weekly schedule'));
	schedule.renderWidget = function(id, index, value) {
		const status = value === '1' ? _('Enabled') : _('Disabled');
		const count = counts.get(id) || 0;
		const label = count === 1 ? _('1 period') : _('%d periods').format(count);
		return E('span', {}, [status, ' · ', label]);
	};

	return map.render();
}

function renderEditor(map, deviceId) {
	const device = map.section(form.NamedSection, deviceId, 'device', _('Device'));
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
		const preview = _(
			'Configuration preview. Applying changes saves policies. Traffic enforcement and usage tracking are pending.'
		);

		if (adding || editing) {
			const map = new form.Map(config, adding ? _('Add device') : _('Edit device'), preview);
			this.editor = map;
			const content = await renderEditor(map, adding ? addDevice() : id);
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
		return renderList(new form.Map(config, _('LanGuard'), preview), pending);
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
