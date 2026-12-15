'use strict';
'require form';
'require uci';
'require view';

const config = 'languard';
const timePattern = /^(?:[01][0-9]|2[0-3]):[0-5][0-9]$/;

function validateTime(sectionId, value) {
	return value.length === 5 && timePattern.test(value) || _('Enter a time in HH:MM format.');
}

async function addRow() {
	const suffix = Array.from(crypto.getRandomValues(new Uint8Array(8)), byte => byte.toString(16).padStart(2, '0')).join('');
	const sectionName = this.sectiontype === 'device' ? `device_${suffix}` : undefined;
	const sectionId = uci.add(config, this.sectiontype, sectionName);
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
}

function removeRow(section, sectionId) {
	uci.remove(config, sectionId);
	const container = section.map.root.querySelector(`#cbi-${config}-${section.sectiontype}`);
	const selector = `[data-section-id="${CSS.escape(sectionId)}"]`;
	container.querySelector(`button${selector}`)?.closest('.cbi-section-remove').remove();
	container.querySelector(`.cbi-section-node${selector}`)?.remove();
	if (!section.cfgsections().length)
		container.insertBefore(section.renderSectionPlaceholder(), container.querySelector('.cbi-section-create'));
}

return view.extend({
	load() {
		return uci.load(config);
	},

	render() {
		const map = new form.Map(config, _('LanGuard'),
			_('Configuration preview. Applying changes saves policies. Traffic enforcement and usage tracking are pending.'));

		const devices = map.section(form.TypedSection, 'device', _('Devices'));
		devices.anonymous = true;
		devices.addremove = true;
		devices.handleAdd = addRow;

		const name = devices.option(form.Value, 'name', _('Device name'));
		name.rmempty = true;

		const mac = devices.option(form.Value, 'mac', _('MAC address'),
			_('For devices using a private Wi-Fi address, use a fixed address for this network.'));
		mac.datatype = 'macaddr';
		mac.rmempty = false;
		mac.validate = function(sectionId, value) {
			for (const id of devices.cfgsections()) {
				const other = this.formvalue(id);
				if (id !== sectionId && other && other.toLowerCase() === value.toLowerCase())
					return _('This device is already configured.');
			}
			return true;
		};

		let option = devices.option(form.Flag, 'enabled', _('Enable device policy'));
		option.default = option.enabled;
		option.rmempty = false;

		option = devices.option(form.Flag, 'schedule_enabled', _('Enable weekly schedule'));
		option.default = option.disabled;
		option.rmempty = false;

		option = devices.option(form.Value, 'quota_minutes', _('Daily quota (minutes)'),
			_('Leave empty to disable the daily quota. External traffic, including background activity, uses the quota.'));
		option.datatype = 'range(1,1440)';
		option.validate = (sectionId, value) => !value || (value.length <= 4 && !/[^0-9]/.test(value)) || _('Enter a whole number of minutes.');
		option.placeholder = '120';
		option.rmempty = true;

		const periods = map.section(form.TypedSection, 'period', _('Weekly blocked periods'),
			_('If the end time is earlier than the start time, the period ends the next day.'));
		periods.anonymous = true;
		periods.addremove = true;
		periods.handleAdd = async function() {
			await addRow.call(this);
			updatePeriodDevices();
		};
		periods.handleRemove = function(sectionId) {
			removeRow(this, sectionId);
		};

		const periodDevice = periods.option(form.ListValue, 'device', _('Device'));
		periodDevice.rmempty = false;

		function deviceChoices(selected, useFormValues = false) {
			const choices = [['', _('-- Please choose --')]];
			for (const id of devices.cfgsections()) {
				const address = (useFormValues ? mac.formvalue(id) : null) ?? uci.get(config, id, 'mac');
				const label = (useFormValues ? name.formvalue(id) : null) ?? uci.get(config, id, 'name');
				if (address || id === selected)
					choices.push([id, label && address ? '%s (%s)'.format(label, address) : label || address || _('Device')]);
			}
			return choices;
		}

		periodDevice.renderWidget = function(sectionId, optionIndex, selected) {
			const choices = deviceChoices(selected);
			this.keylist = [];
			this.vallist = [];
			for (const [value, label] of choices)
				this.value(value, label);
			const value = choices.some(([id]) => id === selected) ? selected : '';
			return form.ListValue.prototype.renderWidget.call(this, sectionId, optionIndex, value);
		};

		periodDevice.parse = function(sectionId) {
			const selected = this.formvalue(sectionId);
			if (selected && uci.get(config, selected, '.type') !== 'device')
				return Promise.reject(new TypeError(_('Select a device that still exists.')));
			return form.ListValue.prototype.parse.call(this, sectionId);
		};

		function updatePeriodDevices() {
			for (const periodId of periods.cfgsections()) {
				const select = document.getElementById(periodDevice.cbid(periodId))?.querySelector('select');
				if (!select)
					continue;
				const selected = select.value;
				select.replaceChildren(...deviceChoices(selected, true).map(([value, label]) => new Option(label, value)));
				select.value = selected;
			}
		}

		name.onchange = updatePeriodDevices;
		mac.onchange = updatePeriodDevices;

		devices.handleRemove = function(sectionId) {
			for (const periodId of periods.cfgsections()) {
				if (periodDevice.formvalue(periodId) === sectionId)
					removeRow(periods, periodId);
			}
			removeRow(this, sectionId);
			updatePeriodDevices();
		};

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
		start.placeholder = '22:00';
		start.validate = validateTime;

		option = periods.option(form.Value, 'end', _('End time'));
		option.rmempty = false;
		option.placeholder = '07:00';
		option.validate = function(sectionId, value) {
			const validity = validateTime(sectionId, value);
			if (validity !== true)
				return validity;
			return value !== start.formvalue(sectionId) || _('Start and end times must differ.');
		};

		return map.render();
	}
});
