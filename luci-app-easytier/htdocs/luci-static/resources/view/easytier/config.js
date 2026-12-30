'use strict';

'require form';
'require rpc';
'require ui';
'require view';

const callValidate = rpc.declare({
	object: 'luci.easytier',
	method: 'validate',
	expect: { '': { ok: false, message: '' } }
});

function validDhcp(value) {
	if (!value)
		return true;
	if (/^(0|1|true|false|yes|no|on|off)$/i.test(value))
		return true;
	if (/^(\d{1,3}\.){3}\d{1,3}\/\d{1,2}$/.test(value))
		return true;
	return _('Enter true, false, or an IPv4 CIDR');
}

function validDhcpv6(value) {
	if (!value)
		return true;
	if (/^(0|1|true|false|yes|no|on|off)$/i.test(value))
		return true;
	if (/^[0-9a-fA-F:]+\/\d{1,3}$/.test(value))
		return true;
	return _('Enter true, false, or an IPv6 CIDR');
}

function validListener(value) {
	if (!value)
		return true;
	if (/^\d{1,5}$/.test(value) && Number(value) <= 65535)
		return true;
	if (/^(tcp|udp|wg|quic|ws|wss|faketcp)(:\d{1,5})?$/.test(value))
		return true;
	if (/^[a-z][a-z0-9+.-]*:\/\/\S+$/.test(value))
		return true;
	return _('Enter a port, proto:port, or listener URL');
}

function validPortForward(value) {
	if (!value)
		return true;
	if (/^(tcp|udp):\/\/[^/]+\/[^/]+$/.test(value))
		return true;
	return _('Expected udp://bind_addr/dst_addr or tcp://bind_addr/dst_addr');
}

function validSocks5(value) {
	if (!value)
		return true;
	if (/^\d{1,5}$/.test(value) && Number(value) >= 1 && Number(value) <= 65535)
		return true;
	if (/^socks5:\/\/\S+$/.test(value))
		return true;
	return _('Enter a SOCKS5 port or socks5:// URL');
}

function validRpcPortal(value) {
	if (!value)
		return true;
	if (value == '0')
		return _('Random RPC portal is not supported');
	if (/^[0-9A-Za-z.:_-]+$/.test(value) || /^\[[0-9a-fA-F:]+\]:\d{1,5}$/.test(value))
		return true;
	return _('Enter an explicit host:port address');
}

function validVpnPortal(value) {
	if (!value)
		return true;
	if (/^wg:\/\/\S+:\d{1,5}$/.test(value))
		return true;
	return _('Expected wg://host:port');
}

function validVpnClient(value) {
	if (!value)
		return true;
	if (/^[^=]+=[^=]+\/\d{1,3}$/.test(value))
		return true;
	return _('Expected NAME=CIDR');
}

function validVpnGroup(value) {
	if (!value)
		return true;
	if (/^[^=]+=[^=]+$/.test(value))
		return true;
	return _('Expected NAME=GROUP');
}

function validIPv4(value) {
	if (!/^(\d{1,3}\.){3}\d{1,3}$/.test(value))
		return false;
	for (let part of value.split('.'))
		if (Number(part) > 255)
			return false;
	return true;
}

function validCheckIp(value) {
	if (!value)
		return true;
	if (validIPv4(value))
		return true;
	return _('Enter an IPv4 address');
}

function validPortList(value) {
	if (!value)
		return true;
	const m = value.match(/^(\d{1,5})(?:-(\d{1,5}))?$/);
	if (!m)
		return _('Enter a port or port range');
	const a = Number(m[1]);
	const b = m[2] ? Number(m[2]) : a;
	if (a < 1 || a > 65535 || b < 1 || b > 65535 || a > b)
		return _('Enter a valid port or port range');
	return true;
}

function validProxyNetwork(value) {
	if (!value)
		return true;
	if (/^(\d{1,3}\.){3}\d{1,3}\/\d{1,2}(->(\d{1,3}\.){3}\d{1,3}\/\d{1,2})?$/.test(value))
		return true;
	return _('Enter a CIDR or CIDR->CIDR mapping');
}

return view.extend({
	render: function() {
		const m = new form.Map('easytier', _('EasyTier'));
		const s = m.section(form.NamedSection, 'main', 'easytier');
		s.hidetitle = true;
		s.tab('general', _('General'));
		s.tab('advanced', _('Advanced'));

		function heading(tab, id, title) {
			const o = s.taboption(tab, form.DummyValue, '_heading_' + id);
			o.rawhtml = true;
			o.default = '<h3>' + title + '</h3>';
			return o;
		}

		function flag(tab, name, title, description, value) {
			const o = s.taboption(tab, form.Flag, name, title, description);
			if (value != null)
				o.default = value;
			return o;
		}

		function value(tab, name, title, description, placeholder) {
			const o = s.taboption(tab, form.Value, name, title, description);
			if (placeholder != null)
				o.placeholder = placeholder;
			return o;
		}

		function dynamic(tab, name, title, description, placeholder) {
			const o = s.taboption(tab, form.DynamicList, name, title, description);
			if (placeholder != null)
				o.placeholder = placeholder;
			return o;
		}

		function list(tab, name, title, description) {
			return s.taboption(tab, form.ListValue, name, title, description);
		}

		/* General tab */
		heading('general', 'service', _('Service'));
		flag('general', 'enabled', _('Enable'), _('Start EasyTier automatically when this option is enabled.'));
		value('general', 'instance_name', _('Instance Name'), _('Name identifying this EasyTier instance.'), 'default');
		value('general', 'hostname', _('Hostname'), _('Hostname identifying this device in the EasyTier network.'), 'OpenWrt').datatype = 'maxlength(32)';

		heading('general', 'identity', _('Network Identity'));
		value('general', 'network_name', _('Network Name'), _('Name used to identify this VPN network.'), 'easytier-name').datatype = 'maxlength(64)';
		value('general', 'network_secret', _('Network Secret'), _('Secret used to verify that this node belongs to the network.'), 'easytier-password').password = true;

		heading('general', 'addressing', _('Addressing'));
		value('general', 'ipv4', _('IPv4 Address'), _('IPv4 address assigned to this EasyTier node, with prefix length.'), '10.0.0.1/24').datatype = 'ip4addr';
		value('general', 'dhcp', _('DHCP'), _('Enable DHCP with true or false, or enter an initial IPv4 CIDR.'), 'true / false / 10.126.126.0/24').validate = function(section_id, v) { return validDhcp(v); };
		value('general', 'ipv6', _('IPv6 Address'), _('IPv6 address assigned to this EasyTier node, with prefix length.'), 'fd00::1/64').datatype = 'ip6addr';
		value('general', 'dhcpv6', _('DHCPv6'), _('Enable DHCPv6 with true or false, or enter an initial IPv6 CIDR.'), 'true / false / fd6b:8c2d:91e4::/64').validate = function(section_id, v) { return validDhcpv6(v); };
		flag('general', 'disable_ipv6', _('Disable IPv6'), _('Disable IPv6 support in EasyTier.'));

		heading('general', 'peers', _('Peers and Listeners'));
		dynamic('general', 'peers', _('Peer Nodes'), _('Initial peer nodes to connect to.'), 'tcp://public.easytier.top:11010');
		value('general', 'external_node', _('Shared Node Address'), _('Optional public shared node used to discover peers.'), 'tcp://public.easytier.top:11010');
		const listeners = dynamic('general', 'listeners', _('Listeners'), _('Listener ports or URLs. A bare port expands to the standard EasyTier listeners.'), '11010');
		listeners.validate = function(section_id, v) { return validListener(v); };
		flag('general', 'no_listener', _('No Listener'), _('Do not listen on any port, only connect to peers.'));
		const mappedListeners = dynamic('general', 'mapped_listeners', _('Mapped Listeners'), _('Public addresses of listeners that peers can use to reach this node.'), 'tcp://203.0.113.10:11010');
		listeners.depends('no_listener', '0');
		listeners.retain = true;
		mappedListeners.depends('no_listener', '0');
		mappedListeners.retain = true;

		heading('general', 'routing', _('Routes and Subnets'));
		const proxyNetworks = dynamic('general', 'proxy_networks', _('Subnet Proxy'), _('Export local subnets to the EasyTier network. Use CIDR->CIDR to remap a subnet.'), '192.168.1.0/24');
		proxyNetworks.validate = function(section_id, v) { return validProxyNetwork(v); };
		dynamic('general', 'exit_nodes', _('Exit Nodes'), _('Virtual IPv4 addresses of exit nodes, in priority order.'), '10.126.126.1').datatype = 'ipaddr';
		flag('general', 'enable_exit_node', _('Enable Exit Node'), _('Allow this node to act as an exit node for other peers.'));
		dynamic('general', 'manual_routes', _('Manual Routes'), _('Manually assigned IPv4 routes. This disables subnet proxy and WireGuard route propagation.'), '192.168.0.0/16').datatype = 'cidr4';

		/* Advanced tab */
		heading('advanced', 'security', _('Identity and Encryption'));
		flag('advanced', 'private_mode', _('Private Mode'), _('Only allow foreign networks that can be verified as trusted.'));
		flag('advanced', 'secure_mode', _('Secure Mode'), _('Enable authenticated secure mode.'));
		const privateKey = value('advanced', 'local_private_key', _('Local Private Key'), _('Base64 X25519 private key used in secure mode.'), '');
		privateKey.password = true;
		privateKey.depends('secure_mode', '1');
		privateKey.retain = true;
		const publicKey = value('advanced', 'local_public_key', _('Local Public Key'), _('Base64 X25519 public key used in secure mode.'), '');
		publicKey.depends('secure_mode', '1');
		publicKey.retain = true;
		value('advanced', 'credential', _('Credential'), _('Base64 credential private key for joining a network without a network secret.'), '').password = true;
		value('advanced', 'credential_file', _('Credential File'), _('Path used to persist the generated credential.'), '/etc/easytier/credential.toml');
		flag('advanced', 'disable_encryption', _('Disable Encryption'), _('Disable encryption for peer traffic. All peers must use the same setting.'));
		const encryption = list('advanced', 'encryption_algorithm', _('Encryption Algorithm'), _('Encryption algorithm used between peers.'));
		encryption.value('aes-gcm', 'AES-GCM');
		encryption.value('aes-256-gcm', 'AES-256-GCM');
		encryption.value('chacha20', 'ChaCha20');
		encryption.value('xor', 'XOR');
		encryption.value('openssl-aes-gcm', _('OpenSSL AES-GCM'));
		encryption.value('openssl-aes-256-gcm', _('OpenSSL AES-256-GCM'));
		encryption.value('openssl-chacha20', _('OpenSSL ChaCha20'));
		encryption.default = 'aes-gcm';

		heading('advanced', 'nat', _('NAT and P2P'));
		const defaultProtocol = list('advanced', 'default_protocol', _('Default Protocol'), _('Default protocol used when connecting to peers.'));
		for (let proto of [ 'tcp', 'udp', 'ws', 'wss', 'quic', 'wg', 'faketcp' ])
			defaultProtocol.value(proto, proto.toUpperCase());
		defaultProtocol.default = 'tcp';
		dynamic('advanced', 'stun_servers', _('UDP STUN Servers'), _('Override the built-in IPv4 UDP STUN server list.'), 'stun.example.com:3478');
		dynamic('advanced', 'stun_servers_v6', _('IPv6 STUN Servers'), _('Override the built-in IPv6 STUN server list.'), 'stun.example.com:3478');
		dynamic('advanced', 'tcp_stun_servers', _('TCP STUN Servers'), _('Override the built-in TCP STUN server list.'), 'stun.example.com:3478');
		value('advanced', 'derp_map', _('DERP Map'), _('HTTP(S) URL or local JSON file providing DERP map entries.'), 'https://example.com/derp.json');
		flag('advanced', 'disable_upnp', _('Disable UPnP'), _('Disable runtime UPnP/NAT-PMP port mapping.'));
		flag('advanced', 'bind_device', _('Bind to Device'), _('Bind outbound connections to the selected device.'), '1');
		flag('advanced', 'disable_p2p', _('Disable P2P'), _('Disable automatic P2P connections.'));
		flag('advanced', 'p2p_only', _('P2P Only'), _('Only communicate with peers that already have a P2P connection.'));
		flag('advanced', 'lazy_p2p', _('Lazy P2P'), _('Only establish P2P when traffic actually needs the peer.'));
		flag('advanced', 'need_p2p', _('Need P2P'), _('Ask other peers to establish P2P even when they use lazy-p2p.'));
		flag('advanced', 'disable_udp_hole_punching', _('Disable UDP Hole Punching'), _('Disable UDP hole punching.'));
		flag('advanced', 'disable_tcp_hole_punching', _('Disable TCP Hole Punching'), _('Disable TCP hole punching.'));
		flag('advanced', 'disable_sym_hole_punching', _('Disable Symmetric NAT Hole Punching'), _('Disable birthday-attack based symmetric NAT hole punching.'));
		flag('advanced', 'relay_all_peer_rpc', _('Relay All Peer RPC'), _('Relay peer RPC packets even for networks outside the relay whitelist.'));
		flag('advanced', 'prefer_peer_relay', _('Prefer Peer Relay'), _('Prefer relay through an existing credential peer over advertising a direct path.'));
		flag('advanced', 'latency_first', _('Latency First'), _('Prefer the lowest latency path over the shortest path.'));

		heading('advanced', 'relay', _('Relay and Limits'));
		value('advanced', 'relay_network_whitelist', _('Relay Network Whitelist'), _('Networks allowed to relay traffic. Supports wildcards and space separated names.'), '*');
		flag('advanced', 'disable_relay_data', _('Disable Relay Data'), _('Do not relay data packets for other peers.'));
		value('advanced', 'foreign_relay_bps_limit', _('Foreign Relay Rate Limit'), _('Maximum relay rate for foreign networks, in bytes per second.'), '').datatype = 'uinteger';
		value('advanced', 'instance_recv_bps_limit', _('Instance Receive Rate Limit'), _('Maximum total inbound rate for this instance, in bytes per second.'), '').datatype = 'uinteger';
		flag('advanced', 'enable_relay_foreign_network_kcp', _('Relay Foreign KCP'), _('Relay KCP packets for foreign networks when acting as a shared node.'));
		flag('advanced', 'enable_relay_foreign_network_quic', _('Relay Foreign QUIC'), _('Relay QUIC packets for foreign networks when acting as a shared node.'));
		flag('advanced', 'disable_relay_kcp', _('Disable Relay KCP'), _('Do not relay KCP packets for other peers.'));
		flag('advanced', 'disable_relay_quic', _('Disable Relay QUIC'), _('Do not relay QUIC packets for other peers.'));

		heading('advanced', 'tun', _('TUN and Runtime'));
		value('advanced', 'dev_name', _('TUN Device Name'), _('Optional TUN interface name.'), 'tun0');
		flag('advanced', 'no_tun', _('No TUN'), _('Do not create a TUN device.'));
		value('advanced', 'mtu', _('MTU'), _('MTU of the TUN device.'), '1380').datatype = 'range(576,65535)';
		flag('advanced', 'use_smoltcp', _('Use smoltcp'), _('Use the smoltcp userspace TCP/IP stack for subnet and KCP proxy.'));
		flag('advanced', 'proxy_forward_by_system', _('Proxy Forward by System'), _('Use kernel forwarding for subnet proxy traffic and disable built-in NAT.'));
		flag('advanced', 'multi_thread', _('Multi-thread'), _('Use a multi-threaded runtime for each instance.'), '1');
		value('advanced', 'multi_thread_count', _('Thread Count'), _('Number of runtime worker threads.'), '2').datatype = 'uinteger';
		flag('advanced', 'shared_runtime', _('Shared Runtime'), _('Share one multi-threaded runtime between all instances.'));
		const compression = list('advanced', 'compression', _('Compression'), _('Compression algorithm used for peer traffic.'));
		compression.value('None', _('None'));
		compression.value('Zstd', 'Zstd');
		compression.value('Lzo', 'Lzo');
		compression.default = 'None';
		value('advanced', 'socket_mark', _('Socket Mark'), _('Linux SO_MARK/fwmark value applied to outbound sockets.'), '0').datatype = 'uinteger';
		flag('advanced', 'enable_udp_fec', _('Enable UDP FEC'), _('Enable forward error correction on UDP peer connections.'));
		flag('advanced', 'enable_udp_fec_kcp', _('Enable UDP FEC for KCP'), _('Include KCP proxy traffic in UDP FEC.'));
		flag('advanced', 'enable_udp_fec_quic', _('Enable UDP FEC for QUIC'), _('Include QUIC proxy traffic in UDP FEC.'));

		heading('advanced', 'proxy', _('Proxy and VPN Portal'));
		const socks5 = value('advanced', 'socks5', _('SOCKS5'), _('Enable a SOCKS5 server on the specified port.'), '1080');
		socks5.validate = function(section_id, v) { return validSocks5(v); };
		const portForward = dynamic('advanced', 'port_forward', _('Port Forwarding'), _('Forward a local TCP/UDP port to a remote port in the virtual network.'), 'udp://0.0.0.0:12345/10.126.126.1:23456');
		portForward.validate = function(section_id, v) { return validPortForward(v); };
		dynamic('advanced', 'tcp_whitelist', _('TCP Whitelist'), _('Allowed TCP ports or port ranges.'), '80').validate = function(section_id, v) { return validPortList(v); };
		dynamic('advanced', 'udp_whitelist', _('UDP Whitelist'), _('Allowed UDP ports or port ranges.'), '53').validate = function(section_id, v) { return validPortList(v); };
		flag('advanced', 'enable_kcp_proxy', _('Enable KCP Proxy'), _('Convert TCP streams to KCP streams.'));
		flag('advanced', 'disable_kcp_input', _('Disable KCP Input'), _('Do not allow other peers to use KCP proxy to this node.'));
		flag('advanced', 'enable_quic_proxy', _('Enable QUIC Proxy'), _('Convert TCP streams to QUIC streams.'));
		flag('advanced', 'disable_quic_input', _('Disable QUIC Input'), _('Do not allow other peers to use QUIC proxy to this node.'));
		const vpnPortal = value('advanced', 'vpn_portal', _('VPN Portal'), _('WireGuard VPN portal listener URL.'), 'wg://0.0.0.0:51820');
		vpnPortal.validate = function(section_id, v) { return validVpnPortal(v); };
		const vpnPrivateKey = value('advanced', 'vpn_portal_private_key', _('VPN Portal Private Key'), _('Base64 WireGuard server private key.'), '');
		vpnPrivateKey.password = true;
		vpnPrivateKey.depends('vpn_portal', /.+/);
		const vpnClients = dynamic('advanced', 'vpn_portal_client', _('VPN Portal Clients'), _('Named VPN portal clients in NAME=CIDR format.'), 'alice=10.144.0.5/16');
		vpnClients.validate = function(section_id, v) { return validVpnClient(v); };
		vpnClients.depends('vpn_portal', /.+/);
		const vpnGroups = dynamic('advanced', 'vpn_portal_client_group', _('VPN Portal Client Groups'), _('Group membership in NAME=GROUP format.'), 'alice=staff');
		vpnGroups.validate = function(section_id, v) { return validVpnGroup(v); };
		vpnGroups.depends('vpn_portal', /.+/);

		heading('advanced', 'ipv6dns', _('IPv6 Sharing and DNS'));
		flag('advanced', 'ipv6_public_addr_auto', _('IPv6 Public Address Auto'), _('Automatically obtain a public IPv6 address from a peer sharing a prefix.'));
		flag('advanced', 'ipv6_public_addr_provider', _('IPv6 Public Address Provider'), _('Share this node public IPv6 subnet with other peers (Linux only).'));
		value('advanced', 'ipv6_public_addr_prefix', _('IPv6 Public Prefix'), _('Manually specify the public IPv6 subnet to share.'), '2001:db8::/48').datatype = 'cidr6';
		flag('advanced', 'accept_dns', _('Magic DNS'), _('Enable Magic DNS and modify the system DNS configuration.'));

		heading('advanced', 'openwrt', _('OpenWrt Integration'));
		flag('advanced', 'auto_config_firewall', _('Auto Configure Firewall'), _('Automatically manage EasyTier firewall zones, listener rules and access control.'), '1');
		const etForward = s.taboption('advanced', form.MultiValue, 'et_forward', _('Access Control'), _('Set traffic permissions between the EasyTier virtual network and LAN/WAN zones.'));
		etForward.value('etfwlan', _('Allow traffic from EasyTier virtual network to LAN'));
		etForward.value('etfwwan', _('Allow traffic from EasyTier virtual network to WAN (security risk)'));
		etForward.value('lanfwet', _('Allow traffic from LAN to EasyTier virtual network'));
		etForward.value('wanfwet', _('Allow traffic from WAN to EasyTier virtual network (security risk)'));
		etForward.optional = true;
		etForward.retain = true;
		etForward.depends('auto_config_firewall', '1');
		flag('advanced', 'check', _('Connectivity Check'), _('Periodically check remote IPv4 addresses and restart EasyTier core when all checks fail.'));
		const checkIps = dynamic('advanced', 'checkip', _('Check IPs'), _('IPv4 addresses used for connectivity checks. At least one must be reachable to avoid a restart.'), '10.126.126.1');
		checkIps.validate = function(section_id, v) { return validCheckIp(v); };
		checkIps.retain = true;
		checkIps.depends('check', '1');
		const checkTime = list('advanced', 'checktime', _('Interval Time (minutes)'), _('How often the configured IPv4 addresses are checked.'));
		for (let i = 1; i <= 60; i++)
			checkTime.value(String(i), String(i));
		checkTime.default = '2';
		checkTime.retain = true;
		checkTime.depends('check', '1');

		heading('advanced', 'management', _('Management and Logging'));
		const rpcPortal = value('advanced', 'rpc_portal', _('RPC Portal'), _('Local management RPC address used by easytier-cli. Must be an explicit address and port.'), '127.0.0.1:15888');
		rpcPortal.default = '127.0.0.1:15888';
		rpcPortal.validate = function(section_id, v) { return validRpcPortal(v); };
		dynamic('advanced', 'rpc_portal_whitelist', _('RPC Portal Whitelist'), _('Addresses or CIDRs allowed to access the RPC portal.'), '127.0.0.1/32').datatype = 'cidr';
		const consoleLog = list('advanced', 'console_log_level', _('Console Log Level'), _('Log level written to the OpenWrt system log.'));
		for (let level of [ 'off', 'error', 'warn', 'info', 'debug', 'trace' ])
			consoleLog.value(level, level == 'off' ? _('Off') : level);
		consoleLog.default = 'info';
		const fileLog = list('advanced', 'file_log_level', _('File Log Level'), _('Optional file log level. Leave disabled to use system logging only.'));
		fileLog.value('', _('Disabled'));
		for (let level of [ 'error', 'warn', 'info', 'debug', 'trace' ])
			fileLog.value(level, level);
		fileLog.default = '';
		value('advanced', 'file_log_dir', _('File Log Directory'), _('Directory for EasyTier file logs.'), '/tmp/easytier');
		value('advanced', 'file_log_size', _('File Log Size (MB)'), _('Maximum size of a single file log.'), '100').datatype = 'uinteger';
		value('advanced', 'file_log_count', _('File Log Count'), _('Maximum number of rotated file logs.'), '10').datatype = 'uinteger';

		return m.render();
	},

	handleSaveApply: function(ev, mode) {
		return this.handleSave(ev).then(function() {
			return callValidate().catch(function(err) {
				return { ok: false, message: err && err.message ? err.message : String(err) };
			});
		}).then(function(result) {
			if (!result || !result.ok) {
				ui.showModal(_('Configuration Error'), [
					E('p', {}, _('The configuration was not applied:')),
					E('pre', {}, [ result && result.message ? result.message : _('Unknown error') ]),
					E('div', { 'class': 'right' }, [
						E('button', { 'class': 'cbi-button', 'click': ui.hideModal }, _('Dismiss'))
					])
				]);
				return;
			}

			return ui.changes.apply(mode == '0');
		});
	}
});
