'use strict';

'require view';
'require dom';
'require poll';
'require rpc';
'require ui';

const COMMANDS = [
	{ id: 'node', title: 'Node' },
	{ id: 'peer', title: 'Peers' },
	{ id: 'route', title: 'Routes' },
	{ id: 'peer-center', title: 'Peer Center' },
	{ id: 'vpn-portal', title: 'VPN Portal' },
	{ id: 'proxy', title: 'Proxy' }
];

const callServiceList = rpc.declare({
	object: 'service',
	method: 'list',
	params: [ 'name' ],
	expect: { '': {} },
	filter: function(data, args, extra) {
		let i, res = data[args.name] || {};

		for (i = 0; (i < extra.length) && (Object.keys(res).length > 0); i++)
			res = res[extra[i]] || {};

		return res;
	}
});

const callVersion = rpc.declare({
	object: 'luci.easytier',
	method: 'version',
	expect: { '': { available: false, version: '' } }
});

const callCli = rpc.declare({
	object: 'luci.easytier',
	method: 'cli',
	params: [ 'command' ],
	expect: { '': { ok: false, code: -1, output: '' } }
});

return view.extend({
	load: function() {
		return Promise.all([
			L.resolveDefault(callVersion(), { available: false, version: '' }),
			L.resolveDefault(callServiceList('easytier', [ 'instances', 'core' ]), {})
		]);
	},

	render: function(data) {
		const version = data[0] || {};
		const initialStatus = data[1] || {};
		const panes = {};
		const latestRequest = {};
		const outputNodes = {};
		let activeCommand = null;
		let requestSerial = 0;

		function renderOutput(command, result) {
			const node = outputNodes[command];
			const output = result && typeof(result.output) == 'string' ? result.output : '';

			if (result && result.ok) {
				dom.content(node, E('pre', {
					'style': 'margin:0; white-space:pre; overflow-x:auto; font-size:12px;'
				}, [ output.length ? output : _('No output.') ]));
				return;
			}

			const message = output.trim() ||
				_('Failed to execute easytier-cli (code %s).').format(result ? result.code : -1);

			dom.content(node, E('pre', {
				'class': 'alert-message error',
				'style': 'margin:0; white-space:pre; overflow-x:auto; font-size:12px;'
			}, [ message ]));
		}

		function loadCommand(command) {
			const node = outputNodes[command];
			if (!node)
				return;

			activeCommand = command;
			const serial = ++requestSerial;
			latestRequest[command] = serial;

			dom.content(node, E('em', {}, _('Loading...')));

			callCli(command).then(function(result) {
				if (latestRequest[command] !== serial || activeCommand !== command)
					return;
				renderOutput(command, result);
			}).catch(function(err) {
				if (latestRequest[command] !== serial || activeCommand !== command)
					return;
				renderOutput(command, {
					ok: false,
					code: -1,
					output: err && err.message ? err.message : String(err)
				});
			});
		}

		const statusNode = E('em');
		function setRunning(running) {
			dom.content(statusNode, E('strong', {
				'style': 'color:' + (running ? 'green' : 'red')
			}, running ? _('EasyTier is running.') : _('EasyTier is not running.')));
		}
		setRunning(!!initialStatus.running);

		const versionText = version.available
			? version.version
			: _('Unavailable');

		const upperSection = E('div', { 'class': 'cbi-section' }, [
			E('p', {}, statusNode),
			E('p', {}, [ _('Version') + ': ', E('span', {}, versionText) ])
		]);

		for (let i = 0; i < COMMANDS.length; i++) {
			const command = COMMANDS[i];
			const output = E('div', { 'id': 'easytier-cli-' + command.id }, [
				E('em', {}, _('Select this tab to load data.'))
			]);
			outputNodes[command.id] = output;

			const pane = E('div', {
				'data-tab': command.id,
				'data-tab-title': _(command.title),
				'data-tab-active': command.id == 'node' ? 'true' : 'false'
			}, output);

			pane.addEventListener('cbi-tab-active', function() {
				loadCommand(command.id);
			});

			panes[command.id] = pane;
		}

		const paneList = COMMANDS.map(function(command) {
			return panes[command.id];
		});

		const refreshButton = E('button', {
			'type': 'button',
			'class': 'cbi-button cbi-button-neutral',
			'click': function() {
				loadCommand(activeCommand || 'node');
			}
		}, _('Refresh'));

		const lowerSection = E('div', { 'class': 'cbi-section' }, [
			E('div', { 'style': 'margin-bottom:1em' }, refreshButton),
			E('div', {}, paneList)
		]);

		ui.tabs.initTabGroup(paneList);
		poll.add(function() {
			return callServiceList('easytier', [ 'instances', 'core' ])
				.then(function(res) {
					setRunning(!!res.running);
					return res;
				})
				.catch(function() {
					setRunning(false);
				});
		});

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('EasyTier')),
			upperSection,
			lowerSection
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
