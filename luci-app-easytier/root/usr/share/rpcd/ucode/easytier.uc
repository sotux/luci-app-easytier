#!/usr/bin/env ucode
'use strict';

import { popen, readfile } from 'fs';
import { validate_config } from '/usr/libexec/easytier/config_lib.uc';
import { shell_quote } from '/usr/libexec/easytier/common.uc';

const CORE_BIN = '/usr/bin/easytier-core';
const RUNTIME_RPC_FILE = '/var/run/easytier/rpc-portal';
const DEFAULT_RPC_PORTAL = '127.0.0.1:15888';

function run_command(command) {
	let p = popen(command, 'r');
	if (!p)
		return { code: -1, output: '' };

	let output = p.read('all') ?? '';
	let code = p.close();

	return { code: code, output: output };
}

function current_rpc_portal() {
	let value = trim(readfile(RUNTIME_RPC_FILE) ?? '');
	if (value == '')
		value = DEFAULT_RPC_PORTAL;

	if (!match(value, /^[0-9A-Za-z.:_-]+$/) &&
	    !match(value, /^\[[0-9A-Fa-f:]+\]:[0-9]{1,5}$/))
		return DEFAULT_RPC_PORTAL;

	return value;
}

const methods = {};

methods.version = {
	call: function() {
		let result = run_command(CORE_BIN + ' --version');
		let output = trim(result.output);
		let version = replace(output, /^easytier-core[ \t]+/, '');
		let available = result.code == 0 && version != '';

		return {
			available: available,
			version: available ? version : ''
		};
	}
};

methods.cli = {
	args: { command: '' },
	call: function(request) {
		let args = request != null ? request.args : null;
		let command = args != null && args.command != null ? '' + args.command : '';

		if (command != 'node' && command != 'peer' && command != 'route' &&
		    command != 'peer-center' && command != 'vpn-portal' && command != 'proxy')
			return { ok: false, code: 64, output: 'unsupported command' };

		let portal = current_rpc_portal();
		let result = run_command('/usr/libexec/easytier/run-cli ' +
			shell_quote(portal) + ' ' + command);

		return {
			ok: result.code == 0,
			code: result.code,
			output: result.output
		};
	}
};

methods.validate = {
	call: function() {
		return validate_config();
	}
};

return { 'luci.easytier': methods };
