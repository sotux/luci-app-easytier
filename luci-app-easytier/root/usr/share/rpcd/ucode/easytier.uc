#!/usr/bin/env ucode
'use strict';

import { access, popen, readfile } from 'fs';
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
		if (access(CORE_BIN) != true)
			return { available: false, version: '' };

		let result = run_command(CORE_BIN + ' --version');
		let output = trim(result.output);
		let version = replace(output, /^easytier-core[ \t]+/, '');

		return {
			available: result.code == 0 && version != '',
			version: result.code == 0 ? version : ''
		};
	}
};

methods.cli = {
	args: { command: '' },
	call: function(request) {
		let command = request?.args?.command ?? '';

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
