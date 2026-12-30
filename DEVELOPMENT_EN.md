![luci-app-easytier](https://socialify.git.ci/EasyTier/luci-app-easytier/image?custom_description=EasyTier+Installation+Packages+%28IPK+and+APK%29+for+OpenWrt&description=1&font=JetBrains+Mono&forks=1&issues=1&logo=https%3A%2F%2Favatars.githubusercontent.com%2Fu%2F169161851%3Fs%3D200%26v%3D4&name=1&pulls=1&stargazers=1&theme=Auto)

# Development Guide

English | [简体中文](DEVELOPMENT.md)

This document describes the architecture, conventions, and validation workflow of `luci-app-easytier`. The baseline EasyTier version is **2.7.2**.

## Architecture

```
LuCI JavaScript views (htdocs/luci-static/resources/view/easytier/)
        │
        ├── status.js   → rpc: service.list / luci.easytier.version / luci.easytier.cli
        ├── config.js   → form.Map + rpc: luci.easytier.validate
        └── log.js      → tools.views.LogreadBox('easytier', ...)
        │
        ▼
ucode rpcd plugin (root/usr/share/rpcd/ucode/easytier.uc)
        │
        ├── version  → /usr/bin/easytier-core --version
        ├── cli      → /usr/libexec/easytier/run-cli (whitelist, timeout, output limit)
        └── validate → config_lib.uc generates TOML + easytier-core --check-config
        │
        ▼
procd service (root/etc/init.d/easytier)
        ├── core      → easytier-core --config-file /var/run/easytier/easytier.toml
        └── watchdog  → /usr/libexec/easytier/watchdog (optional connectivity check)
```

### Technology stack

- **Frontend**: LuCI JavaScript (`view`, `form`, `ui`, `rpc`, `poll`, `dom`, `tools.views`)
- **Backend helpers**: ucode (`uci`, `fs`, rpcd plugin)
- **Service**: procd named instances `core` and `watchdog`
- **Configuration source**: UCI `/etc/config/easytier`, section `main`; runtime TOML is derived
- **Logging**: stdout/stderr go to the OpenWrt system log; the Log page uses `LogreadBox` (OpenWrt 23.05+)

Lua1 controllers, CBI models, HTM templates, and `luci-compat` are not used.

## Directory layout

```
luci-app-easytier/
├── htdocs/luci-static/resources/view/easytier/
│   ├── status.js              # Running state/version + six lazy CLI tabs
│   ├── config.js              # General/Advanced configuration tabs
│   └── log.js                 # LogreadBox page
├── root/
│   ├── etc/
│   │   ├── config/easytier    # Default UCI configuration
│   │   ├── init.d/easytier    # procd service, config validation, firewall/watchdog sync
│   │   └── uci-defaults/90_luci-app-easytier
│   ├── usr/libexec/easytier/
│   │   ├── common.uc          # TOML escaping, listener parsing helpers
│   │   ├── config_lib.uc      # UCI → TOML, validation, legacy migration
│   │   ├── config.uc          # render / validate / migrate entry point
│   │   ├── run-cli            # whitelisted easytier-cli wrapper
│   │   ├── firewall.uc        # auto firewall/access control sync and cleanup
│   │   └── watchdog           # connectivity check
│   └── usr/share/
│       ├── luci/menu.d/luci-app-easytier.json
│       └── rpcd/
│           ├── acl.d/luci-app-easytier.json
│           └── ucode/easytier.uc
├── po/
│   ├── templates/easytier.pot
│   └── zh_Hans/easytier.po
├── docs/development-plan.md
└── Makefile
```

## Configuration flow

1. `config.js` uses `form.Map('easytier')` and `form.NamedSection('main', 'easytier')` with only General/Advanced `s.tab()` tabs.
2. Clicking **Save & Apply** saves the form, then calls rpcd `luci.easytier.validate`.
3. `config_lib.uc` renders TOML to `/var/run/easytier/validate.toml` and runs:
   ```sh
   /usr/bin/easytier-core --disable-env-parsing --check-config --config-file /var/run/easytier/validate.toml
   ```
4. On validation failure, the page shows the error and does not call `ui.changes.apply()`; the running instance is preserved.
5. On success, UCI is committed and procd reloads the service: it regenerates `/var/run/easytier/easytier.toml`, validates it, and restarts `core`/`watchdog`.
6. Network secrets, credentials, and VPN portal private keys are only written to `0600` runtime files and never appear on the process command line.

### Form conventions

- `enabled` and OpenWrt integration fields (`auto_config_firewall`, `et_forward`, `check`, `checkip`, `checktime`) stay in UCI and are not part of the EasyTier TOML.
- Startup-method switches, `etcmd`, `et_config`, `extra_args`, custom core path, and other legacy application fields are not provided.
- `dhcp`/`dhcpv6` keep support for boolean or CIDR string input.
- Unset options are omitted from TOML so 2.7.2 uses its own defaults; explicitly disabled booleans are written as `0` and translated to `false`.
- Secret fields use password inputs.

## OpenWrt integration

### Auto Firewall (`firewall.uc`)

- Reads `enabled`, `auto_config_firewall`, `no_tun`, `dev_name`, `no_listener`, `listeners`, and `et_forward` from `easytier.main`.
- Uses the listener parser in `common.uc` matching 2.7.2 bare ports, `proto:port`, and URLs; only wildcard listeners get WAN rules, deduplicated by protocol/port.
- Only opens ports explicitly present in `listeners`; RPC, SOCKS5, and VPN Portal are never opened automatically.
- Manages fixed UCI identifiers: network alias `network.EasyTier`, firewall zone `firewall.easytierzone` (compatible with legacy `EasyTier` zones), forwarding rules `easytierfwlan`/`easytierfwwan`/`lanfweasytier`/`wanfweasytier`, and `easytier_lst_*` accept rules.
- Removes legacy rule names such as `easytier_tcp_udp` and `easytier_socks5`; only touches EasyTier-owned sections and never modifies user rules or `lan`/`wan` zones.
- Missing `lan`/`wan` zones are logged and skipped instead of being created.
- Commits and reloads `network`/`firewall` only when values changed; disabling auto firewall, stopping, or disabling the service cleans EasyTier-owned rules.
- Reload failures are logged with a diagnostic output summary.

### Access Control

`et_forward` supports `etfwlan`, `etfwwan`, `lanfwet`, and `wanfwet` and depends on `auto_config_firewall=1`. Deselecting an entry removes its forwarding rule; disabling auto firewall removes all EasyTier forwarding rules.

### Connectivity Check (`watchdog`)

- Runs as the separate procd instance `watchdog`, only when `enabled=1` and `check=1`.
- Each round performs an internet precheck against `223.5.5.5`; if it fails, the round is skipped.
- Valid IPv4 addresses in `checkip` are pinged one by one; if any succeeds, no action is taken. If all fail, the watchdog verifies `/var/run/easytier/core.pid`, sends `SIGTERM` to `easytier-core`, and lets procd respawn only `core`. It does not call `/etc/init.d/easytier restart` and does not restart itself.
- An empty or invalid `checkip` list only logs a skip; check results and restart reasons go to syslog via `logger -t easytier`.
- The Status page checks only the procd `core` instance, so a running watchdog is never mistaken for the main program.

### Logging

- `core` stdout/stderr is handled by procd/system logging; firewall and watchdog use `logger -t easytier`.
- The Log page always uses `tools.views.LogreadBox('easytier', _('EasyTier Log'))`. OpenWrt 23.05+ is required; there is no legacy fallback.

## Legacy configuration migration

- `90_luci-app-easytier` checks for `easytier.main` at startup; when absent, it runs `config.uc migrate`.
- The old configuration is backed up to `/etc/config/easytier.old` (an existing backup is not overwritten).
- Network name, secret, addressing, peers, listeners, core options, and `auto_config_firewall`, `et_forward`, `check`, `checkip`, `checktime` values are retained.
- Old field names are mapped to the new UCI names (for example `ipaddr` → `ipv4`, `peeradd` → `peers`, `proxy_network` → `proxy_networks`, `desvice_name` → `hostname`, `tunname` → `dev_name`, `log` → `console_log_level`, `comp` → `compression`).
- `listenermode=OFF` maps to `no_listener=1`; old port fields become `listeners`; the client CIDR path is stripped from legacy `vpn_portal` URLs for 2.7.2 `wireguard_listen`.
- Legacy startup/UI fields such as `etcmd`, `et_config`, `extra_args`, `auto_config_interface`, and `interface_netmask` are not migrated.

## Internationalization

- All frontend UI text uses `_('...')`; raw CLI output and headers are never translated.
- Template: `po/templates/easytier.pot`
- Simplified Chinese: `po/zh_Hans/easytier.po`
- Menu titles are maintained in the same translation files.
- Validate translations locally with:
  ```bash
  msgfmt --check -o /dev/null po/zh_Hans/easytier.po
  ```

## Validation and build

Build inside an OpenWrt source tree:

```bash
make package/luci-app-easytier/clean V=s
make package/luci-app-easytier/compile V=s -j$(nproc)
```

Recommended minimal checks:

```bash
sh -n luci-app-easytier/root/etc/init.d/easytier
sh -n luci-app-easytier/root/usr/libexec/easytier/watchdog
sh -n luci-app-easytier/root/etc/uci-defaults/90_luci-app-easytier
node --check luci-app-easytier/htdocs/luci-static/resources/view/easytier/config.js
node --check luci-app-easytier/htdocs/luci-static/resources/view/easytier/status.js
node --check luci-app-easytier/htdocs/luci-static/resources/view/easytier/log.js
```

Use the target `ucode` with temporary UCI directories for helper tests:

```sh
/usr/bin/ucode /usr/libexec/easytier/config.uc render
/usr/bin/ucode /usr/libexec/easytier/config.uc validate
/usr/bin/ucode /usr/libexec/easytier/firewall.uc sync
/usr/bin/ucode /usr/libexec/easytier/firewall.uc clean
```

## Development conventions

- Use standard LuCI widgets and class names; do not introduce custom themes, cards, icon libraries, or frontend build tools.
- Avoid custom styles except the necessary horizontal scrolling for status `<pre>` output.
- Every UCI write must only touch EasyTier-owned sections; the firewall helper must be idempotent and clean up after itself.
- Status CLI commands must load lazily: only the active tab is requested on entry, re-requested when revisited, with no caching or prefetching.
- When changing a backend field, update `config.js`, `config_lib.uc`, `init.d/easytier`, legacy migration, and translation files together.
