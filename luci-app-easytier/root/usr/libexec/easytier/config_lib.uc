'use strict';

import { cursor } from 'uci';
import { open, unlink, mkstemp, mkdir } from 'fs';
import {
	toml_quote,
	toml_array,
	is_ipv4,
	parse_listeners,
	listener_urls,
	parse_proxy_network,
	parse_port_forward,
	parse_vpn_portal
} from './common.uc';

const VALIDATE_FILE = '/var/run/easytier/validate.toml';

function load_config() {
	const uci = cursor();
	uci.load('easytier');

	let section = null;

	if (uci.get('easytier', 'main') != null) {
		section = 'main';
	}
	else {
		uci.foreach('easytier', 'easytier', function(s) {
			if (section == null)
				section = s['.name'];
		});
	}

	return { uci, section };
}

function make_reader(uci, section) {
	return {
		has: function(name) {
			return section != null && uci.get('easytier', section, name) != null;
		},

		str: function(name) {
			if (section == null)
				return '';

			let value = uci.get('easytier', section, name);
			return value == null ? '' : '' + value;
		},

		list: function(name) {
			if (section == null)
				return [];

			let value = uci.get('easytier', section, name);
			if (value == null)
				return [];

			return type(value) == 'array' ? value : [ value ];
		}
	};
}

function bool_value(reader, name, fallback) {
	if (!reader.has(name))
		return fallback;

	let value = trim('' + reader.str(name));
	if (value == '')
		return fallback;

	return value == '1' || value == 'true' || value == 'yes' || value == 'on';
}

function is_true(value) {
	return value == '1' || value == 'true' || value == 'yes' || value == 'on';
}

function add_flag_bool(lines, reader, uci_name, toml_name, invert) {
	if (!reader.has(uci_name))
		return;

	let value = trim(reader.str(uci_name));
	if (value == '')
		return;

	let enabled = is_true(value);
	if (invert)
		enabled = !enabled;

	push(lines, toml_name + ' = ' + (enabled ? 'true' : 'false'));
}

function add_flag_string(lines, reader, uci_name, toml_name) {
	if (!reader.has(uci_name))
		return;

	let value = trim(reader.str(uci_name));
	if (value == '')
		return;

	push(lines, toml_name + ' = ' + toml_quote(value));
}

function add_flag_uint(lines, reader, uci_name, toml_name) {
	if (!reader.has(uci_name))
		return;

	let value = trim(reader.str(uci_name));
	if (value == '')
		return;

	if (!match(value, /^[0-9]+$/))
		die('invalid numeric value for ' + uci_name + ': ' + value);

	push(lines, toml_name + ' = ' + value);
}

function format_dhcp(value) {
	let s = trim(value);

	if (s == '1' || s == 'true' || s == 'yes' || s == 'on')
		return 'true';
	if (s == '0' || s == 'false' || s == 'no' || s == 'off')
		return 'false';

	return toml_quote(s);
}

function compression_value(value) {
	let s = trim(value);

	if (s == 'none' || s == 'None')
		return 'None';
	if (s == 'zstd' || s == 'Zstd')
		return 'Zstd';
	if (s == 'lzo' || s == 'Lzo')
		return 'Lzo';

	die('invalid compression algorithm: ' + value);
}

function parse_vpn_clients(reader) {
	let clients = [];
	let by_name = {};

	for (let raw in reader.list('vpn_portal_client')) {
		let value = trim(raw);
		if (value == '')
			continue;

		let idx = index(value, '=');
		if (idx <= 0)
			die('invalid vpn portal client ' + value + '; expected NAME=CIDR');

		let name = trim(substr(value, 0, idx));
		let virtual_ip = trim(substr(value, idx + 1));
		if (name == '' || virtual_ip == '' || index(virtual_ip, '/') < 0)
			die('invalid vpn portal client ' + value + '; expected NAME=CIDR');

		let client = { name: name, virtual_ip: virtual_ip, groups: [] };
		push(clients, client);
		by_name[name] = client;
	}

	for (let raw in reader.list('vpn_portal_client_group')) {
		let value = trim(raw);
		if (value == '')
			continue;

		let idx = index(value, '=');
		if (idx <= 0)
			die('invalid vpn portal client group ' + value + '; expected NAME=GROUP');

		let name = trim(substr(value, 0, idx));
		let group = trim(substr(value, idx + 1));
		if (name == '' || group == '' || by_name[name] == null)
			die('invalid vpn portal client group ' + value);

		push(by_name[name].groups, group);
	}

	return clients;
}

function validate_app_options(reader) {
	let rpc_portal = trim(reader.str('rpc_portal'));
	if (rpc_portal != '') {
		if (rpc_portal == '0' ||
		    (!match(rpc_portal, /^[0-9A-Za-z.:_-]+$/) &&
		     !match(rpc_portal, /^\[[0-9A-Fa-f:]+\]:[0-9]{1,5}$/)))
			die('invalid rpc portal address: ' + rpc_portal);
	}

	for (let value in reader.list('et_forward')) {
		if (value != 'etfwlan' && value != 'etfwwan' &&
		    value != 'lanfwet' && value != 'wanfwet')
			die('invalid access control value: ' + value);
	}

	if (bool_value(reader, 'check', false)) {
		let ips = reader.list('checkip');
		if (length(ips) == 0)
			die('connectivity check requires at least one IPv4 address');

		for (let ip in ips)
			if (!is_ipv4(trim(ip)))
				die('invalid connectivity check IPv4 address: ' + ip);

		let minutes = int(trim(reader.str('checktime')) || '2');
		if (minutes < 1 || minutes > 60)
			die('connectivity check interval must be between 1 and 60 minutes');
	}
}

export function render_config() {
	let cfg = load_config();
	let uci = cfg.uci;
	let section = cfg.section;

	if (section == null)
		die('EasyTier configuration section is missing');

	let reader = make_reader(uci, section);
	validate_app_options(reader);

	let lines = [];
	let extra_tables = [];

	function add_kv(name, value) {
		if (value != null && value != '')
			push(lines, name + ' = ' + toml_quote(value));
	}

	add_kv('instance_name', trim(reader.str('instance_name')));
	add_kv('instance_id', trim(reader.str('instance_id')));
	add_kv('hostname', trim(reader.str('hostname')));
	add_kv('ipv4', trim(reader.str('ipv4')));
	add_kv('ipv6', trim(reader.str('ipv6')));

	if (reader.has('ipv6_public_addr_provider') && trim(reader.str('ipv6_public_addr_provider')) != '')
		push(lines, 'ipv6_public_addr_provider = ' + (bool_value(reader, 'ipv6_public_addr_provider', false) ? 'true' : 'false'));
	if (reader.has('ipv6_public_addr_auto') && trim(reader.str('ipv6_public_addr_auto')) != '')
		push(lines, 'ipv6_public_addr_auto = ' + (bool_value(reader, 'ipv6_public_addr_auto', false) ? 'true' : 'false'));

	add_kv('ipv6_public_addr_prefix', trim(reader.str('ipv6_public_addr_prefix')));

	if (reader.has('dhcp') && trim(reader.str('dhcp')) != '')
		push(lines, 'dhcp = ' + format_dhcp(reader.str('dhcp')));
	if (reader.has('dhcpv6') && trim(reader.str('dhcpv6')) != '')
		push(lines, 'dhcpv6 = ' + format_dhcp(reader.str('dhcpv6')));

	let no_listener = bool_value(reader, 'no_listener', false);
	if (no_listener) {
		push(lines, 'listeners = []');
	}
	else {
		let listeners = reader.list('listeners');
		if (length(listeners) > 0)
			push(lines, 'listeners = ' + toml_array(listener_urls(listeners)));
	}

	let mapped_listeners = reader.list('mapped_listeners');
	if (length(mapped_listeners) > 0)
		push(lines, 'mapped_listeners = ' + toml_array(mapped_listeners));

	let exit_nodes = reader.list('exit_nodes');
	if (length(exit_nodes) > 0)
		push(lines, 'exit_nodes = ' + toml_array(exit_nodes));

	let routes = reader.list('manual_routes');
	if (length(routes) > 0)
		push(lines, 'routes = ' + toml_array(routes));

	let socks5 = trim(reader.str('socks5'));
	if (socks5 != '') {
		if (match(socks5, /^[0-9]+$/)) {
			let port = int(socks5);
			if (port < 1 || port > 65535)
				die('invalid SOCKS5 port: ' + socks5);
			push(lines, 'socks5_proxy = ' + toml_quote('socks5://0.0.0.0:' + port));
		}
		else {
			push(lines, 'socks5_proxy = ' + toml_quote(socks5));
		}
	}

	add_kv('credential_file', trim(reader.str('credential_file')));

	for (let name in [ 'tcp_whitelist', 'udp_whitelist', 'stun_servers', 'tcp_stun_servers', 'stun_servers_v6' ]) {
		let values = reader.list(name);
		if (length(values) > 0)
			push(lines, name + ' = ' + toml_array(values));
	}

	let network_name = trim(reader.str('network_name'));
	let network_secret = trim(reader.str('network_secret'));
	if (network_name != '') {
		push(extra_tables, '[network_identity]');
		push(extra_tables, 'network_name = ' + toml_quote(network_name));
		if (network_secret != '')
			push(extra_tables, 'network_secret = ' + toml_quote(network_secret));
	}
	else if (network_secret != '') {
		die('network secret requires a network name');
	}

	let secure_mode = bool_value(reader, 'secure_mode', false);
	let credential = trim(reader.str('credential'));
	let local_private_key = trim(reader.str('local_private_key'));
	let local_public_key = trim(reader.str('local_public_key'));

	if (credential != '')
		secure_mode = true;

	if (secure_mode) {
		push(extra_tables, '[secure_mode]');
		push(extra_tables, 'enabled = true');
		if (credential != '')
			push(extra_tables, 'local_private_key = ' + toml_quote(credential));
		else if (local_private_key != '')
			push(extra_tables, 'local_private_key = ' + toml_quote(local_private_key));
		if (local_public_key != '')
			push(extra_tables, 'local_public_key = ' + toml_quote(local_public_key));
	}

	let flags = [];
	add_flag_string(flags, reader, 'default_protocol', 'default_protocol');
	add_flag_string(flags, reader, 'dev_name', 'dev_name');
	add_flag_bool(flags, reader, 'disable_encryption', 'enable_encryption', true);
	add_flag_bool(flags, reader, 'disable_ipv6', 'enable_ipv6', true);
	add_flag_uint(flags, reader, 'mtu', 'mtu');
	add_flag_bool(flags, reader, 'latency_first', 'latency_first');
	add_flag_bool(flags, reader, 'enable_exit_node', 'enable_exit_node');
	add_flag_bool(flags, reader, 'no_tun', 'no_tun');
	add_flag_bool(flags, reader, 'use_smoltcp', 'use_smoltcp');
	add_flag_string(flags, reader, 'relay_network_whitelist', 'relay_network_whitelist');
	add_flag_bool(flags, reader, 'disable_p2p', 'disable_p2p');
	add_flag_bool(flags, reader, 'relay_all_peer_rpc', 'relay_all_peer_rpc');
	add_flag_bool(flags, reader, 'disable_udp_hole_punching', 'disable_udp_hole_punching');
	add_flag_bool(flags, reader, 'multi_thread', 'multi_thread');
	add_flag_bool(flags, reader, 'bind_device', 'bind_device');
	add_flag_bool(flags, reader, 'enable_kcp_proxy', 'enable_kcp_proxy');
	add_flag_bool(flags, reader, 'disable_kcp_input', 'disable_kcp_input');
	add_flag_bool(flags, reader, 'disable_relay_kcp', 'disable_relay_kcp');
	add_flag_bool(flags, reader, 'proxy_forward_by_system', 'proxy_forward_by_system');
	add_flag_bool(flags, reader, 'accept_dns', 'accept_dns');
	add_flag_bool(flags, reader, 'private_mode', 'private_mode');
	add_flag_bool(flags, reader, 'enable_quic_proxy', 'enable_quic_proxy');
	add_flag_bool(flags, reader, 'disable_quic_input', 'disable_quic_input');
	add_flag_bool(flags, reader, 'disable_relay_quic', 'disable_relay_quic');
	add_flag_uint(flags, reader, 'foreign_relay_bps_limit', 'foreign_relay_bps_limit');
	add_flag_uint(flags, reader, 'multi_thread_count', 'multi_thread_count');
	add_flag_bool(flags, reader, 'enable_relay_foreign_network_kcp', 'enable_relay_foreign_network_kcp');
	add_flag_bool(flags, reader, 'enable_relay_foreign_network_quic', 'enable_relay_foreign_network_quic');
	add_flag_string(flags, reader, 'encryption_algorithm', 'encryption_algorithm');
	add_flag_bool(flags, reader, 'disable_sym_hole_punching', 'disable_sym_hole_punching');
	add_flag_bool(flags, reader, 'p2p_only', 'p2p_only');
	add_flag_bool(flags, reader, 'disable_tcp_hole_punching', 'disable_tcp_hole_punching');
	add_flag_bool(flags, reader, 'lazy_p2p', 'lazy_p2p');
	add_flag_bool(flags, reader, 'need_p2p', 'need_p2p');
	add_flag_uint(flags, reader, 'instance_recv_bps_limit', 'instance_recv_bps_limit');
	add_flag_bool(flags, reader, 'disable_upnp', 'disable_upnp');
	add_flag_bool(flags, reader, 'disable_relay_data', 'disable_relay_data');
	add_flag_uint(flags, reader, 'socket_mark', 'socket_mark');
	add_flag_bool(flags, reader, 'prefer_peer_relay', 'prefer_peer_relay');
	add_flag_bool(flags, reader, 'enable_udp_fec', 'enable_udp_fec');
	add_flag_bool(flags, reader, 'enable_udp_fec_kcp', 'enable_udp_fec_kcp');
	add_flag_bool(flags, reader, 'enable_udp_fec_quic', 'enable_udp_fec_quic');

	let compression = trim(reader.str('compression'));
	if (compression != '')
		push(flags, 'data_compress_algo = ' + toml_quote(compression_value(compression)));

	if (length(flags) > 0) {
		push(extra_tables, '[flags]');
		push(extra_tables, ...flags);
	}

	let vpn_portal = trim(reader.str('vpn_portal'));
	let clients = parse_vpn_clients(reader);
	if (vpn_portal != '') {
		push(extra_tables, '[vpn_portal_config]');
		push(extra_tables, 'enabled = true');
		push(extra_tables, 'wireguard_listen = ' + toml_quote(parse_vpn_portal(vpn_portal)));

		let private_key = trim(reader.str('vpn_portal_private_key'));
		if (private_key != '')
			push(extra_tables, 'wireguard_private_key = ' + toml_quote(private_key));

		for (let client in clients) {
			push(extra_tables, '[[vpn_portal_config.clients]]');
			push(extra_tables, 'name = ' + toml_quote(client.name));
			push(extra_tables, 'virtual_ip = ' + toml_quote(client.virtual_ip));
			if (length(client.groups) > 0)
				push(extra_tables, 'groups = ' + toml_array(client.groups));
		}
	}
	else if (length(clients) > 0) {
		die('vpn portal is required when vpn portal clients are configured');
	}

	let peers = reader.list('peers');
	let external_node = trim(reader.str('external_node'));
	if (external_node != '')
		push(peers, external_node);

	for (let peer in peers) {
		let value = trim(peer);
		if (value == '')
			continue;
		push(extra_tables, '[[peer]]');
		push(extra_tables, 'uri = ' + toml_quote(value));
	}

	for (let raw in reader.list('proxy_networks')) {
		let value = trim(raw);
		if (value == '')
			continue;

		let proxy = parse_proxy_network(value);
		push(extra_tables, '[[proxy_network]]');
		push(extra_tables, 'cidr = ' + toml_quote(proxy.cidr));
		if (proxy.mapped_cidr != '')
			push(extra_tables, 'mapped_cidr = ' + toml_quote(proxy.mapped_cidr));
	}

	for (let raw in reader.list('port_forward')) {
		let value = trim(raw);
		if (value == '')
			continue;

		let forward = parse_port_forward(value);
		push(extra_tables, '[[port_forward]]');
		push(extra_tables, 'bind_addr = ' + toml_quote(forward.bind_addr));
		push(extra_tables, 'dst_addr = ' + toml_quote(forward.dst_addr));
		push(extra_tables, 'proto = ' + toml_quote(forward.proto));
	}

	if (length(extra_tables) > 0) {
		if (length(lines) > 0)
			push(lines, '');
		push(lines, ...extra_tables);
	}

	return join('\n', lines) + '\n';
}

function error_text(e) {
	if (e == null)
		return '';
	if (type(e) == 'object' && e.message != null)
		return '' + e.message;
	return '' + e;
}

export function validate_config() {
	let toml;

	try {
		toml = render_config();
	}
	catch (e) {
		return { ok: false, message: error_text(e) };
	}

	mkdir('/var/run/easytier', 0700);
	unlink(VALIDATE_FILE);

	let f = open(VALIDATE_FILE, 'wx', 0600);
	if (!f)
		return { ok: false, message: 'unable to write validation config' };

	if (f.write(toml) != length(toml)) {
		f.close();
		unlink(VALIDATE_FILE);
		return { ok: false, message: 'unable to write validation config' };
	}

	f.close();

	let out = mkstemp();
	if (!out) {
		unlink(VALIDATE_FILE);
		return { ok: false, message: 'unable to create validation output file' };
	}

	let code = system('/usr/bin/easytier-core --disable-env-parsing --check-config --config-file ' +
		VALIDATE_FILE + ' >&' + out.fileno() + ' 2>&1');

	out.seek();
	let message = trim(out.read('all') ?? '');
	out.close();
	unlink(VALIDATE_FILE);

	if (code != 0 && message == '')
		message = 'easytier-core rejected the generated configuration';

	return { ok: code == 0, message: code == 0 ? '' : message };
}

function mig_str(section, name) {
	let value = section[name];
	if (value == null)
		return '';
	if (type(value) == 'array')
		return length(value) > 0 ? trim('' + value[0]) : '';
	return trim('' + value);
}

function mig_list(section, name) {
	let value = section[name];
	let out = [];

	if (value == null)
		return out;

	if (type(value) == 'array') {
		for (let item in value) {
			let text = trim('' + item);
			if (text != '')
				push(out, text);
		}
	}
	else {
		let text = trim('' + value);
		if (text != '')
			push(out, text);
	}

	return out;
}

function mig_split(values) {
	let out = [];

	for (let value in values) {
		let text = replace('' + value, /[,\t\r\n ]+/, ' ');
		for (let item in split(text, ' ')) {
			item = trim(item);
			if (item != '')
				push(out, item);
		}
	}

	return out;
}

function mig_bool(section, name, fallback) {
	let value = mig_str(section, name);
	if (value == '')
		return fallback;
	return value == '1' || value == 'true' || value == 'yes' || value == 'on';
}

function mig_port(value) {
	value = trim('' + value);
	if (!match(value, /^[0-9]{1,5}$/))
		return '';
	let port = int(value);
	return port >= 1 && port <= 65535 ? '' + port : '';
}

function mig_set(uci, name, value) {
	value = trim('' + value);
	if (value != '')
		uci.set('easytier', 'main', name, value);
}

function mig_set_list(uci, name, values) {
	if (length(values) > 0)
		uci.set('easytier', 'main', name, values);
}

function mig_copy(uci, section, old_name, new_name) {
	let value = mig_str(section, old_name);
	if (value != '')
		mig_set(uci, new_name, value);
}

function mig_copy_list(uci, section, old_name, new_name) {
	let values = mig_list(section, old_name);
	if (length(values) > 0)
		mig_set_list(uci, new_name, values);
}

function mig_vpn_portal(value) {
	if (substr(value, 0, 5) != 'wg://')
		return value;

	let rest = substr(value, 5);
	let slash = index(rest, '/');
	if (slash < 0)
		return value;

	return substr(value, 0, 5 + slash);
}

function mig_compression(value) {
	let lower = lc(value);
	if (lower == 'none')
		return 'None';
	if (lower == 'zstd')
		return 'Zstd';
	if (lower == 'lzo')
		return 'Lzo';
	return value;
}

export function migrate_legacy_config() {
	let uci = cursor();
	uci.load('easytier');

	let all = uci.get_all('easytier') ?? {};
	if (all.main != null && all.main['.type'] == 'easytier')
		return { migrated: false, reason: 'main section already exists' };

	let old_sid = null;
	for (let sid in all) {
		if (all[sid]['.type'] == 'easytier') {
			old_sid = sid;
			break;
		}
	}

	if (old_sid == null)
		return { migrated: false, reason: 'no legacy easytier section found' };

	let old = all[old_sid];

	if (system('[ -f /etc/config/easytier ] && [ ! -f /etc/config/easytier.old ]') == 0)
		system('cp -f /etc/config/easytier /etc/config/easytier.old >/dev/null 2>&1');

	uci.set('easytier', 'main', 'easytier');

	mig_copy(uci, old, 'enabled', 'enabled');
	mig_copy(uci, old, 'network_name', 'network_name');
	mig_copy(uci, old, 'network_secret', 'network_secret');
	mig_copy(uci, old, 'ipaddr', 'ipv4');
	mig_copy(uci, old, 'ip6addr', 'ipv6');

	if (mig_bool(old, 'ip_dhcp', false))
		mig_set(uci, 'dhcp', 'true');

	mig_copy_list(uci, old, 'peeradd', 'peers');
	mig_copy(uci, old, 'external_node', 'external_node');
	mig_copy_list(uci, old, 'proxy_network', 'proxy_networks');
	mig_copy_list(uci, old, 'mapped_listeners', 'mapped_listeners');

	let rpc_portal = mig_str(old, 'rpc_portal');
	if (rpc_portal != '' && rpc_portal != '0') {
		if (match(rpc_portal, /^[0-9]+$/))
			rpc_portal = '127.0.0.1:' + rpc_portal;
		mig_set(uci, 'rpc_portal', rpc_portal);
	}

	let rpc_whitelist = mig_split(mig_list(old, 'rpc_portal_whitelist'));
	if (length(rpc_whitelist) > 0)
		mig_set_list(uci, 'rpc_portal_whitelist', rpc_whitelist);

	let listenermode = mig_str(old, 'listenermode');
	let no_listener = listenermode == 'OFF';
	if (no_listener)
		mig_set(uci, 'no_listener', '1');

	let listeners = [];
	let tcp_port = mig_port(mig_str(old, 'tcp_port'));
	let ws_port = mig_port(mig_str(old, 'ws_port'));
	let wss_port = mig_port(mig_str(old, 'wss_port'));
	let wg_port = mig_port(mig_str(old, 'wg_port'));
	let quic_port = mig_port(mig_str(old, 'quic_port'));

	if (tcp_port != '') {
		push(listeners, 'tcp://0.0.0.0:' + tcp_port);
		push(listeners, 'udp://0.0.0.0:' + tcp_port);
	}
	if (ws_port != '')
		push(listeners, 'ws://0.0.0.0:' + ws_port);
	if (wss_port != '')
		push(listeners, 'wss://0.0.0.0:' + wss_port);
	if (wg_port != '')
		push(listeners, 'wg://0.0.0.0:' + wg_port);
	if (quic_port != '')
		push(listeners, 'quic://0.0.0.0:' + quic_port);

	if (length(listeners) == 0 && !no_listener) {
		push(listeners, 'tcp://0.0.0.0:11010');
		push(listeners, 'udp://0.0.0.0:11010');
		push(listeners, 'wg://0.0.0.0:11011');
	}

	if (length(listeners) > 0)
		mig_set_list(uci, 'listeners', listeners);

	mig_copy(uci, old, 'desvice_name', 'hostname');
	mig_copy(uci, old, 'instance_name', 'instance_name');

	let vpn_portal = mig_str(old, 'vpn_portal');
	if (vpn_portal != '')
		mig_set(uci, 'vpn_portal', mig_vpn_portal(vpn_portal));

	mig_copy(uci, old, 'mtu', 'mtu');

	let default_protocol = mig_str(old, 'default_protocol');
	if (default_protocol != '' && default_protocol != '-')
		mig_set(uci, 'default_protocol', default_protocol);

	mig_copy(uci, old, 'tunname', 'dev_name');
	mig_copy(uci, old, 'disable_encryption', 'disable_encryption');
	mig_copy(uci, old, 'encryption_algorithm', 'encryption_algorithm');

	if (old.multi_thread == null)
		mig_set(uci, 'multi_thread', '0');
	else
		mig_copy(uci, old, 'multi_thread', 'multi_thread');

	mig_copy(uci, old, 'multi_thread_count', 'multi_thread_count');
	mig_copy(uci, old, 'disable_ipv6', 'disable_ipv6');
	mig_copy(uci, old, 'latency_first', 'latency_first');

	let comp = mig_str(old, 'comp');
	if (comp != '')
		mig_set(uci, 'compression', mig_compression(comp));

	mig_copy(uci, old, 'exit_node', 'enable_exit_node');
	mig_copy_list(uci, old, 'exit_nodes', 'exit_nodes');
	mig_copy(uci, old, 'smoltcp', 'use_smoltcp');
	mig_copy(uci, old, 'no_tun', 'no_tun');
	mig_copy(uci, old, 'proxy_forward', 'proxy_forward_by_system');
	mig_copy_list(uci, old, 'manual_routes', 'manual_routes');

	let relay_network = mig_bool(old, 'relay_network', false);
	let whitelist = mig_list(old, 'whitelist');
	if (relay_network && length(whitelist) > 0)
		mig_set(uci, 'relay_network_whitelist', join(' ', whitelist));

	mig_copy(uci, old, 'socks_port', 'socks5');
	mig_copy(uci, old, 'disable_p2p', 'disable_p2p');
	mig_copy(uci, old, 'p2p_only', 'p2p_only');
	mig_copy(uci, old, 'disable_udp', 'disable_udp_hole_punching');

	let udp_whitelist = mig_split(mig_list(old, 'udp_white_port'));
	if (length(udp_whitelist) > 0)
		mig_set_list(uci, 'udp_whitelist', udp_whitelist);

	mig_copy(uci, old, 'disable_tcp', 'disable_tcp_hole_punching');

	let tcp_whitelist = mig_split(mig_list(old, 'tcp_white_port'));
	if (length(tcp_whitelist) > 0)
		mig_set_list(uci, 'tcp_whitelist', tcp_whitelist);

	mig_copy(uci, old, 'disable_sym', 'disable_sym_hole_punching');
	mig_copy(uci, old, 'relay_all', 'relay_all_peer_rpc');

	if (old.bind_device == null)
		mig_set(uci, 'bind_device', '0');
	else
		mig_copy(uci, old, 'bind_device', 'bind_device');

	mig_copy(uci, old, 'kcp_proxy', 'enable_kcp_proxy');
	mig_copy(uci, old, 'kcp_input', 'disable_kcp_input');
	mig_copy(uci, old, 'disable_relay_kcp', 'disable_relay_kcp');
	mig_copy(uci, old, 'relay_kcp', 'enable_relay_foreign_network_kcp');
	mig_copy(uci, old, 'quic_proxy', 'enable_quic_proxy');
	mig_copy(uci, old, 'quic_input', 'disable_quic_input');
	mig_copy_list(uci, old, 'port_forward', 'port_forward');
	mig_copy(uci, old, 'accept_dns', 'accept_dns');
	mig_copy(uci, old, 'private_mode', 'private_mode');
	mig_copy(uci, old, 'foreign_relay_bps_limit', 'foreign_relay_bps_limit');

	let old_log = mig_str(old, 'log');
	if (old_log != '')
		mig_set(uci, 'console_log_level', old_log);

	mig_copy(uci, old, 'auto_config_firewall', 'auto_config_firewall');

	let forward = [];
	for (let value in mig_list(old, 'et_forward')) {
		if (value == 'etfwlan' || value == 'etfwwan' ||
		    value == 'lanfwet' || value == 'wanfwet')
			push(forward, value);
	}
	if (length(forward) > 0)
		mig_set_list(uci, 'et_forward', forward);

	let check = mig_bool(old, 'check', false);
	let checkips = [];
	for (let ip in mig_list(old, 'checkip')) {
		if (is_ipv4(trim(ip)))
			push(checkips, trim(ip));
	}
	if (length(checkips) > 0)
		mig_set_list(uci, 'checkip', checkips);

	if (check && length(checkips) > 0)
		mig_set(uci, 'check', '1');
	else if (old.check != null)
		mig_set(uci, 'check', '0');

	let checktime = mig_str(old, 'checktime');
	if (match(checktime, /^[0-9]{1,2}$/)) {
		let minutes = int(checktime);
		if (minutes >= 1 && minutes <= 60)
			mig_set(uci, 'checktime', '' + minutes);
	}

	uci.delete('easytier', old_sid);
	uci.save('easytier');
	uci.commit('easytier');

	return { migrated: true, section: old_sid };
}
