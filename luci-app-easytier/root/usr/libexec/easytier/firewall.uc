#!/usr/bin/env ucode
'use strict';

import { cursor } from 'uci';
import { popen } from 'fs';
import { parse_listeners, shell_quote, starts_with } from './common.uc';

const FW_ZONE_SECTION = 'easytierzone';
const FW_ZONE_NAME = 'EasyTier';
const NET_SECTION = 'EasyTier';
const LISTENER_PREFIX = 'easytier_lst_';

const FORWARD_RULES = [
	{ id: 'easytierfwlan', value: 'etfwlan', src: FW_ZONE_NAME, dest: 'lan', zone: 'lan' },
	{ id: 'easytierfwwan', value: 'etfwwan', src: FW_ZONE_NAME, dest: 'wan', zone: 'wan' },
	{ id: 'lanfweasytier', value: 'lanfwet', src: 'lan', dest: FW_ZONE_NAME, zone: 'lan' },
	{ id: 'wanfweasytier', value: 'wanfwet', src: 'wan', dest: FW_ZONE_NAME, zone: 'wan' }
];

const LEGACY_LISTENER_RULES = [
	'easytier_tcp_udp',
	'easytier_tcp',
	'easytier_udp',
	'easytier_ws',
	'easytier_wss',
	'easytier_wg',
	'easytier_quic',
	'easytier_wireguard',
	'easytier_socks5',
	'easytier_webserver',
	'easytier_webapi',
	'easytier_webhtml'
];

const uci = cursor();
let changed_network = false;
let changed_firewall = false;

function error_text(e) {
	if (e == null)
		return '';
	if (type(e) == 'object' && e.message != null)
		return '' + e.message;
	return '' + e;
}

function syslog(message) {
	system('logger -t easytier ' + shell_quote(message) + ' >/dev/null 2>&1');
}

function sec_str(sec, name) {
	let value = sec[name];

	if (value == null)
		return '';

	if (type(value) == 'array')
		return length(value) > 0 ? trim('' + value[0]) : '';

	return trim('' + value);
}

function sec_list(sec, name) {
	let value = sec[name];

	if (value == null)
		return [];

	if (type(value) != 'array')
		return [ '' + value ];

	let out = [];
	for (let item in value) {
		let text = trim('' + item);
		if (text != '')
			push(out, text);
	}
	return out;
}

function is_true(value) {
	value = trim('' + value);
	return value == '1' || value == 'true' || value == 'yes' || value == 'on';
}

function sec_bool(sec, name, fallback) {
	let value = sec_str(sec, name);
	if (value == '')
		return fallback;
	return is_true(value);
}

function split_values(value) {
	let out = [];
	let text = replace('' + value, /[,\t\r\n ]+/, ' ');

	for (let item in split(text, ' ')) {
		item = trim(item);
		if (item != '')
			push(out, item);
	}
	return out;
}

function same_value(current, desired) {
	if (type(desired) == 'array') {
		if (type(current) != 'array' || length(current) != length(desired))
			return false;

		for (let i = 0; i < length(desired); i++)
			if ('' + current[i] != '' + desired[i])
				return false;

		return true;
	}

	return current != null && '' + current == '' + desired;
}

function mark(config) {
	if (config == 'network')
		changed_network = true;
	else if (config == 'firewall')
		changed_firewall = true;
}

function section_type(config, sid) {
	return uci.get(config, sid);
}

function set_section(config, sid, kind) {
	let current = section_type(config, sid);

	if (current == null) {
		uci.set(config, sid, kind);
		mark(config);
		return true;
	}

	if (current != kind) {
		syslog('refusing to replace non-' + kind + ' section ' + config + '.' + sid);
		return false;
	}

	return true;
}

function set_opt(config, sid, option, desired) {
	if (same_value(uci.get(config, sid, option), desired))
		return;

	uci.set(config, sid, option, desired);
	mark(config);
}

function delete_option(config, sid, option) {
	if (uci.get(config, sid, option) == null)
		return;

	uci.delete(config, sid, option);
	mark(config);
}

function delete_section(config, sid) {
	if (uci.get(config, sid) == null)
		return;

	uci.delete(config, sid);
	mark(config);
}

function array_has(values, needle) {
	for (let value in values)
		if ('' + value == '' + needle)
			return true;
	return false;
}


function find_managed_zone(fw_all) {
	if (fw_all[FW_ZONE_SECTION] != null && fw_all[FW_ZONE_SECTION]['.type'] == 'zone')
		return FW_ZONE_SECTION;

	for (let sid in fw_all) {
		let section = fw_all[sid];

		if (section['.type'] != 'zone')
			continue;

		if (section.name == FW_ZONE_NAME)
			return sid;
	}

	return null;
}

function is_managed_zone(sid, section) {
	if (sid == FW_ZONE_SECTION)
		return true;

	if (section['.type'] != 'zone')
		return false;

	return section.name == FW_ZONE_NAME;
}

function firewall_zone_names(fw_all) {
	let names = {};

	for (let sid in fw_all) {
		let section = fw_all[sid];
		if (section['.type'] == 'zone' && section.name != null && '' + section.name != '')
			names['' + section.name] = true;
	}

	return names;
}

function listener_proto(scheme) {
	if (scheme == 'tcp' || scheme == 'ws' || scheme == 'wss' || scheme == 'faketcp')
		return 'tcp';
	if (scheme == 'udp' || scheme == 'wg' || scheme == 'quic')
		return 'udp';
	return null;
}

function desired_listener_rules(sec) {
	let desired = {};

	if (sec_bool(sec, 'no_listener', false))
		return desired;

	let listeners;
	try {
		listeners = parse_listeners(sec_list(sec, 'listeners'));
	}
	catch (e) {
		syslog('failed to parse listeners for firewall: ' + error_text(e));
		return null;
	}

	for (let listener in listeners) {
		let host = listener.host == null ? '' : '' + listener.host;
		if (host != '' && host != '0.0.0.0' && host != '::')
			continue;

		let proto = listener_proto(listener.scheme);
		if (proto == null || listener.port == null || listener.port == 0)
			continue;

		let id = LISTENER_PREFIX + proto + '_' + listener.port;
		desired[id] = {
			name: 'EasyTier ' + listener.scheme + ' ' + listener.port,
			proto: proto,
			port: '' + listener.port
		};
	}

	return desired;
}

function remove_legacy_listener_rules(fw_all) {
	for (let id in LEGACY_LISTENER_RULES) {
		if (uci.get('firewall', id) != null)
			delete_section('firewall', id);
	}
}

function remove_obsolete_listener_rules(fw_all, desired) {
	for (let sid in fw_all) {
		if (!starts_with(sid, LISTENER_PREFIX))
			continue;
		if (desired != null && desired[sid] != null)
			continue;
		delete_section('firewall', sid);
	}
}

function apply_listener_rules(fw_all, desired) {
	remove_legacy_listener_rules(fw_all);

	if (desired == null)
		return;

	remove_obsolete_listener_rules(fw_all, desired);

	for (let sid in desired) {
		let rule = desired[sid];
		let current = fw_all[sid];

		if (current != null && current['.type'] != 'rule') {
			syslog('refusing to replace non-rule section firewall.' + sid);
			continue;
		}

		if (!set_section('firewall', sid, 'rule'))
			continue;

		set_opt('firewall', sid, 'name', rule.name);
		set_opt('firewall', sid, 'target', 'ACCEPT');
		set_opt('firewall', sid, 'src', 'wan');
		set_opt('firewall', sid, 'proto', rule.proto);
		set_opt('firewall', sid, 'dest_port', rule.port);
		set_opt('firewall', sid, 'enabled', '1');
	}
}

function apply_forwarding_rules(sec, fw_all, active, tun_active) {
	let zone_names = firewall_zone_names(fw_all);
	let forwards = sec_list(sec, 'et_forward');
	let warned = {};

	if (active && tun_active)
		zone_names[FW_ZONE_NAME] = true;

	for (let rule in FORWARD_RULES) {
		let selected = array_has(forwards, rule.value);
		let want = active && tun_active && selected;

		if (want && zone_names[rule.zone] != true) {
			if (warned[rule.zone] != true) {
				syslog('skipping access control ' + rule.value + ': firewall zone ' + rule.zone + ' does not exist');
				warned[rule.zone] = true;
			}
			want = false;
		}

		if (!want) {
			delete_section('firewall', rule.id);
			continue;
		}

		if (!set_section('firewall', rule.id, 'forwarding'))
			continue;

		set_opt('firewall', rule.id, 'src', rule.src);
		set_opt('firewall', rule.id, 'dest', rule.dest);
	}
}

function sync_internal_network(sec) {
	let tunname = sec_str(sec, 'dev_name');
	if (tunname == '')
		tunname = 'tun0';

	if (!set_section('network', NET_SECTION, 'interface'))
		return false;

	set_opt('network', NET_SECTION, 'proto', 'none');
	set_opt('network', NET_SECTION, 'device', tunname);
	delete_option('network', NET_SECTION, 'ipaddr');
	delete_option('network', NET_SECTION, 'netmask');
	delete_option('network', NET_SECTION, 'ifname');
	return true;
}

function sync_zone(fw_all) {
	let sid = find_managed_zone(fw_all);

	if (sid == null) {
		sid = FW_ZONE_SECTION;
		if (!set_section('firewall', sid, 'zone'))
			return false;
	}
	else if (fw_all[sid] == null || fw_all[sid]['.type'] != 'zone') {
		syslog('refusing to replace non-zone section firewall.' + sid);
		return false;
	}

	set_opt('firewall', sid, 'name', FW_ZONE_NAME);
	set_opt('firewall', sid, 'input', 'ACCEPT');
	set_opt('firewall', sid, 'output', 'ACCEPT');
	set_opt('firewall', sid, 'forward', 'ACCEPT');
	set_opt('firewall', sid, 'masq', '1');
	set_opt('firewall', sid, 'mtu_fix', '1');
	set_opt('firewall', sid, 'network', [ NET_SECTION ]);
	return true;
}

function cleanup_zones(fw_all) {
	for (let sid in fw_all)
		if (is_managed_zone(sid, fw_all[sid]))
			delete_section('firewall', sid);
}

function cleanup_network() {
	if (uci.get('network', NET_SECTION) != null)
		delete_section('network', NET_SECTION);
}

function cleanup_forwarding(fw_all) {
	for (let rule in FORWARD_RULES)
		delete_section('firewall', rule.id);
}

function run_command(command, label) {
	let p = popen(command + ' 2>&1', 'r');

	if (!p) {
		syslog(label + ' failed: unable to execute');
		return false;
	}

	let output = p.read('all') ?? '';
	let code = p.close();

	if (code != 0) {
		let message = trim(output);
		if (length(message) > 512)
			message = substr(message, 0, 512);
		if (message != '')
			message = replace(message, /\r?\n/g, ' ');
		syslog(label + ' failed (exit ' + code + ')' + (message != '' ? ': ' + message : ''));
		return false;
	}

	return true;
}

function commit_and_reload() {
	let ok = true;

	if (changed_network) {
		uci.save('network');
		uci.commit('network');
	}

	if (changed_firewall) {
		uci.save('firewall');
		uci.commit('firewall');
	}

	if (changed_network)
		ok = run_command('/etc/init.d/network reload', 'network reload') && ok;

	if (changed_firewall || changed_network)
		ok = run_command('/etc/init.d/firewall reload', 'firewall reload') && ok;

	return ok;
}

function load_easytier() {
	uci.load('easytier');

	let all = uci.get_all('easytier') ?? {};
	let sid = null;

	if (all.main != null && all.main['.type'] == 'easytier') {
		sid = 'main';
	}
	else {
		for (let key in all) {
			if (all[key]['.type'] == 'easytier') {
				sid = key;
				break;
			}
		}
	}

	return sid == null ? null : all[sid];
}

function main(action) {
	uci.load('firewall');
	uci.load('network');

	let fw_all = uci.get_all('firewall') ?? {};
	let sec = load_easytier();
	let active = false;
	let tun_active = false;

	if (action == 'sync' && sec != null) {
		active = sec_bool(sec, 'enabled', false) &&
			sec_bool(sec, 'auto_config_firewall', true);
		tun_active = active && !sec_bool(sec, 'no_tun', false);
	}

	if (active) {
		let desired = desired_listener_rules(sec);
		apply_listener_rules(fw_all, desired);

		if (tun_active) {
			let net_ok = sync_internal_network(sec);
			let zone_ok = sync_zone(fw_all);
			apply_forwarding_rules(sec, fw_all, active && net_ok && zone_ok, tun_active);
		}
		else {
			cleanup_forwarding(fw_all);
			cleanup_zones(fw_all);
			cleanup_network();
		}
	}
	else {
		apply_listener_rules(fw_all, {});
		cleanup_forwarding(fw_all);
		cleanup_zones(fw_all);
		cleanup_network();
	}

	let changed = changed_network || changed_firewall;
	if (!changed)
		return true;

	let ok = commit_and_reload();
	if (ok) {
		if (action == 'clean' || !active)
			syslog('firewall configuration cleaned');
		else
			syslog('firewall configuration synchronized');
	}
	return ok;
}

let action = shift(ARGV) ?? 'sync';

if (action != 'sync' && action != 'clean')
	die('usage: firewall.uc [sync|clean]\n');

let ok;
try {
	ok = main(action);
}
catch (e) {
	syslog('firewall helper error: ' + error_text(e));
	ok = false;
}

if (!ok)
	die('firewall synchronization failed\n');
