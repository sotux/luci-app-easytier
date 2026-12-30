![luci-app-easytier](https://socialify.git.ci/EasyTier/luci-app-easytier/image?custom_description=EasyTier+Installation+Packages+%28IPK+and+APK%29+for+OpenWrt&description=1&font=JetBrains+Mono&forks=1&issues=1&logo=https%3A%2F%2Favatars.githubusercontent.com%2Fu%2F169161851%3Fs%3D200%26v%3D4&name=1&pulls=1&stargazers=1&theme=Auto)

English | [简体中文](README.md)

[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![OpenWrt](https://img.shields.io/badge/OpenWrt-22.03%2B-orange.svg)](https://openwrt.org)

OpenWrt LuCI web interface for managing [EasyTier](https://github.com/EasyTier/EasyTier) **2.7.2**, a simple, secure, decentralized VPN solution.

This rewrite uses the modern LuCI JavaScript framework and no longer depends on Lua1/CBI, HTM templates, or `luci-compat`.

## ✨ Features

- **Status**: Shows whether EasyTier is running and its version. Six tabs (`Node`, `Peers`, `Routes`, `Peer Center`, `VPN Portal`, `Proxy`) call `easytier-cli` lazily and display the original output columns without prefetching or header translation.
- **Configuration**: Only `General` and `Advanced` tabs, covering the main EasyTier 2.7.2 `easytier-core` options without a startup-method selector.
- **OpenWrt integration**: Keeps Auto Firewall, Access Control, and Connectivity Check. The service synchronizes firewall zones, WAN listener rules, forwarding rules, and the watchdog automatically.
- **Log**: Service and helper logs go to the OpenWrt system log; the page uses the standard LuCI `LogreadBox` component (OpenWrt 23.05+).
- **Languages**: English by default, with Simplified Chinese translations.
- **Validation**: Before applying, the generated TOML is validated with `easytier-core --check-config`. Invalid configuration is not applied and the running instance is preserved.

## 📋 Compatibility

- OpenWrt 22.03.7, 23.05, 24.10, 25.12, and SNAPSHOT
- The Log page requires the LuCI log component available in OpenWrt 23.05+
- IPK and APK packages are supported
- Architecture support depends on the EasyTier core package: ARM, MIPS, x86, etc.

## 📦 Dependencies

- `kmod-tun`: TUN/TAP kernel module
- `luci-base`: LuCI JavaScript framework and `ucode` runtime
- EasyTier 2.7.2 binaries: `/usr/bin/easytier-core` and `/usr/bin/easytier-cli`

Make sure the TUN module and EasyTier core package are installed:

```bash
opkg update
opkg install kmod-tun
```

## 🚀 Installation

### Pre-built packages

Download the package for your architecture from [Releases](https://github.com/EasyTier/luci-app-easytier/releases), upload it to `/tmp`, then install:

```bash
# IPK (OpenWrt 22.03 / 23.05 / 24.10)
opkg install /tmp/luci-app-easytier_*.ipk

# APK (OpenWrt 25.12 / SNAPSHOT)
apk add --allow-untrusted /tmp/luci-app-easytier_*.apk
```

Refresh your browser or log in to LuCI again after installation.

### Local build

```bash
# 1. Prepare an OpenWrt SDK or source tree
# 2. Place the project under package/ or feeds/
git clone https://github.com/EasyTier/luci-app-easytier.git package/luci-app-easytier

# 3. Update feeds (for a full source tree)
./scripts/feeds update -a
./scripts/feeds install -a
make defconfig

# 4. Build
make package/luci-app-easytier/compile V=s

# 5. Locate the package
find bin/ -name "luci-app-easytier*"
```

## 🔧 Usage

1. Install the plugin and EasyTier 2.7.2 core binaries, then open **VPN → EasyTier**.
2. Configure network name, secret, addressing, listeners, and peers under **Configuration → General**.
3. Adjust encryption, NAT/P2P, relay, TUN, proxy, VPN portal, and OpenWrt integration options under **Configuration → Advanced**.
4. Click **Save & Apply**. The configuration is validated with `easytier-core --check-config`, then committed and reloaded.
5. Use **Status** to check the running state, version, and six lazy CLI tabs; use **Log** to view EasyTier system log records.

### Configuration source

- UCI configuration: `/etc/config/easytier`, the single source of truth, section `easytier.main`
- Runtime TOML: `/var/run/easytier/easytier.toml`, generated when the service starts or reloads; there is no manual editor
- Runtime RPC address: `/var/run/easytier/rpc-portal`
- Legacy anonymous `config easytier` sections are migrated to `main` on upgrade; the old file is backed up as `/etc/config/easytier.old`. Legacy startup-method and extra-argument fields that cannot be mapped are ignored.

### OpenWrt integration

- **Auto Firewall**: Opens WAN inbound ports derived from `listeners` and maintains the `EasyTier` firewall zone and internal network alias. RPC, SOCKS5, and VPN Portal are never opened automatically.
- **Access Control**: Allows forwarding between the EasyTier virtual network and LAN/WAN. WAN-related options carry security risks; enable them only when needed.
- **Connectivity Check**: Runs an internet precheck, then checks the configured IPv4 addresses. If all checks fail, only the `core` instance is restarted while the watchdog keeps running.

## 🛠️ Development

This project uses:

- **Frontend**: LuCI JavaScript (`form`, `ui`, `rpc`, `poll`, `tools.views`)
- **Backend helpers**: ucode (rpcd plugin, UCI → TOML generation, validation, firewall synchronization)
- **Service management**: procd named instances `core` / `watchdog`
- **Logging**: OpenWrt system log + LuCI `LogreadBox`

Lua1 controllers, CBI models, HTM templates, and `luci-compat` are no longer used. See the [Development Guide](DEVELOPMENT_EN.md) for architecture, interfaces, and conventions.

## 🐛 Troubleshooting

### UI not showing after installation

```bash
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache
```

Then log in to LuCI again.

### Service status and system log

```bash
/etc/init.d/easytier status
logread -e easytier
```

### Configuration not applied after saving

Check the validation error shown after saving, or validate manually:

```bash
/usr/bin/ucode /usr/libexec/easytier/config.uc validate
```

### Empty log page

Make sure the service is running, the log level is not `off`, and OpenWrt is 23.05 or newer. The page only shows system log lines containing `easytier` and does not clear the system log.

## 📄 License

Licensed under the [Apache License 2.0](LICENSE).

## 🔗 Related links

- [EasyTier repository](https://github.com/EasyTier/EasyTier)
- [EasyTier documentation](https://easytier.cn)
- [OpenWrt website](https://openwrt.org)
