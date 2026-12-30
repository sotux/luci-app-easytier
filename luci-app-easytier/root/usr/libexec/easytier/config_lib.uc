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

export function validate_config() {
	let toml;

	try {
		toml = render_config();
	}
	catch (e) {
		return { ok: false, message: '' + (e?.message ?? e) };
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
