'use strict';

export function trim_str(value) {
	return value == null ? '' : trim('' + value);
}

export function is_empty(value) {
	return value == null || length(trim_str(value)) == 0;
}

export function toml_quote(value) {
	let s = value == null ? '' : '' + value;
	let out = '';

	for (let i = 0; i < length(s); i++) {
		let c = ord(s, i);

		if (c == 34)
			out += '\\"';
		else if (c == 92)
			out += '\\\\';
		else if (c == 8)
			out += '\\b';
		else if (c == 9)
			out += '\\t';
		else if (c == 10)
			out += '\\n';
		else if (c == 12)
			out += '\\f';
		else if (c == 13)
			out += '\\r';
		else if (c < 32 || c == 127)
			out += sprintf('\\u%04x', c);
		else
			out += chr(c);
	}

	return '"' + out + '"';
}

export function toml_array(values) {
	let out = [];
	for (let value in values)
		push(out, toml_quote(value));

	return '[' + join(', ', out) + ']';
}

export function shell_quote(value) {
	let s = value == null ? '' : '' + value;
	return "'" + replace(s, "'", "'\\''") + "'";
}

export function last_index(s, needle) {
	for (let i = length(s) - 1; i >= 0; i--)
		if (substr(s, i, 1) == needle)
			return i;
	return -1;
}

export function starts_with(s, prefix) {
	return length(s) >= length(prefix) && substr(s, 0, length(prefix)) == prefix;
}

function is_port_number(value, allow_zero) {
	if (!match(value, /^[0-9]{1,5}$/))
		return false;

	let port = int(value);
	return allow_zero ? (port >= 0 && port <= 65535) : (port >= 1 && port <= 65535);
}

export function is_ipv4(value) {
	if (!match(value, /^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$/))
		return false;

	for (let part in split(value, '.'))
		if (int(part) > 255)
			return false;

	return true;
}

function is_ipv6_literal(value) {
	return index(value, ':') >= 0 && match(value, /^[0-9a-fA-F:.]+$/);
}

function is_ipv6_cidr(value) {
	let idx = index(value, '/');
	if (idx <= 0)
		return false;

	let addr = substr(value, 0, idx);
	let prefix = substr(value, idx + 1);
	return is_ipv6_literal(addr) && match(prefix, /^[0-9]{1,3}$/) && int(prefix) <= 128;
}

export function is_ipv6(value) {
	return is_ipv6_literal(value) && index(value, ':') >= 0;
}

export function valid_ipv4_or_cidr(value) {
	if (is_ipv4(value))
		return true;

	let idx = index(value, '/');
	if (idx <= 0)
		return false;

	let addr = substr(value, 0, idx);
	let prefix = substr(value, idx + 1);
	return is_ipv4(addr) && match(prefix, /^[0-9]{1,2}$/) && int(prefix) <= 32;
}

function format_host(host) {
	return index(host, ':') >= 0 ? '[' + host + ']' : host;
}

function listener_schemes() {
	return [ 'tcp', 'udp', 'wg', 'quic', 'ws', 'wss', 'faketcp' ];
}

function listener_offset(scheme) {
	if (scheme == 'tcp' || scheme == 'udp')
		return 0;
	if (scheme == 'wg' || scheme == 'ws')
		return 1;
	if (scheme == 'quic' || scheme == 'wss')
		return 2;
	if (scheme == 'faketcp')
		return 3;
	return -1;
}

function make_listener(scheme, host, port) {
	return {
		scheme: scheme,
		host: host,
		port: port,
		url: scheme + '://' + format_host(host) + ':' + port
	};
}

function expand_listener_address(host, port) {
	let out = [];

	for (let scheme in listener_schemes()) {
		let p = port == 0 ? 0 : port + listener_offset(scheme);

		if (p > 65535)
			die('listener port overflow for ' + scheme + ' at ' + host + ':' + port);

		push(out, make_listener(scheme, host, p));
	}

	return out;
}

function parse_listener_endpoint(url) {
	let idx = index(url, '://');
	if (idx <= 0)
		return null;

	let scheme = substr(url, 0, idx);
	let rest = substr(url, idx + 3);
	let slash = index(rest, '/');
	let authority = slash >= 0 ? substr(rest, 0, slash) : rest;
	let host = null;
	let port = 0;

	if (starts_with(authority, '[')) {
		let end = index(authority, ']');
		if (end > 0) {
			host = substr(authority, 1, end - 1);
			let tail = substr(authority, end + 1);
			if (starts_with(tail, ':') && is_port_number(substr(tail, 1), false))
				port = int(substr(tail, 1));
		}
	}
	else {
		let colon = last_index(authority, ':');
		if (colon > 0 && is_port_number(substr(authority, colon + 1), false)) {
			host = substr(authority, 0, colon);
			port = int(substr(authority, colon + 1));
		}
		else {
			host = authority;
		}
	}

	return {
		scheme: scheme,
		host: host,
		port: port,
		url: url
	};
}

function parse_socket_address(value) {
	let m = match(value, /^([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}):([0-9]{1,5})$/);
	if (m && is_ipv4(m[1]) && is_port_number(m[2], true))
		return { host: m[1], port: int(m[2]) };

	m = match(value, /^\[([0-9a-fA-F:.]+)\]:([0-9]{1,5})$/);
	if (m && is_ipv6_literal(m[1]) && is_port_number(m[2], true))
		return { host: m[1], port: int(m[2]) };

	return null;
}

export function parse_listeners(values) {
	let out = [];

	for (let raw in values) {
		let l = trim_str(raw);
		if (l == '')
			continue;

		let endpoint = null;
		let sockaddr;

		if (is_port_number(l, true)) {
			for (let item in expand_listener_address('0.0.0.0', int(l)))
				push(out, item);
			continue;
		}

		if (index(l, '://') >= 0) {
			let parsed = parse_listener_endpoint(l);
			if (parsed == null)
				die('invalid listener: ' + l);
			push(out, parsed);
			continue;
		}

		if (starts_with(l, '[') && substr(l, -1) == ']' && is_ipv6_literal(substr(l, 1, length(l) - 2))) {
			for (let item in expand_listener_address(substr(l, 1, length(l) - 2), 11010))
				push(out, item);
			continue;
		}

		sockaddr = parse_socket_address(l);
		if (sockaddr != null) {
			for (let item in expand_listener_address(sockaddr.host, sockaddr.port))
				push(out, item);
			continue;
		}

		if (is_ipv4(l) || is_ipv6_literal(l)) {
			for (let item in expand_listener_address(l, 11010))
				push(out, item);
			continue;
		}

		let colon = index(l, ':');
		let scheme = colon >= 0 ? substr(l, 0, colon) : l;
		let rest = colon >= 0 ? substr(l, colon + 1) : '';
		let offset = listener_offset(scheme);

		if (offset < 0)
			die('invalid listener: ' + l);

		if (rest == '') {
			push(out, make_listener(scheme, '0.0.0.0', 11010 + offset));
			continue;
		}

		if (is_port_number(rest, false)) {
			push(out, make_listener(scheme, '0.0.0.0', int(rest)));
			continue;
		}

		die('invalid listener: ' + l);
	}

	return out;
}

export function listener_urls(values) {
	let out = [];
	for (let item in parse_listeners(values))
		push(out, item.url);
	return out;
}

export function parse_proxy_network(value) {
	let s = trim_str(value);
	let marker = index(s, '->');

	if (marker < 0)
		return { cidr: s, mapped_cidr: '' };

	return {
		cidr: trim_str(substr(s, 0, marker)),
		mapped_cidr: trim_str(substr(s, marker + 2))
	};
}

export function parse_port_forward(value) {
	let s = trim_str(value);
	let idx = index(s, '://');
	if (idx <= 0)
		die('invalid port forward: ' + s);

	let proto = substr(s, 0, idx);
	let rest = substr(s, idx + 3);
	let slash = index(rest, '/');
	if (slash <= 0)
		die('invalid port forward: ' + s);

	let bind_addr = substr(rest, 0, slash);
	let dst_addr = substr(rest, slash + 1);

	if (bind_addr == '' || dst_addr == '')
		die('invalid port forward: ' + s);

	return {
		proto: proto,
		bind_addr: bind_addr,
		dst_addr: dst_addr
	};
}

export function parse_vpn_portal(value) {
	let s = trim_str(value);
	if (!starts_with(s, 'wg://'))
		die('vpn portal URL must use the wg scheme: ' + s);

	let addr = substr(s, 5);
	if (addr == '' || index(addr, '/') >= 0 || index(addr, '?') >= 0 || index(addr, '#') >= 0)
		die('vpn portal URL must have the form wg://host:port: ' + s);

	return addr;
}
