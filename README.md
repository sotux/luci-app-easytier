![luci-app-easytier](https://socialify.git.ci/EasyTier/luci-app-easytier/image?description=1&font=JetBrains+Mono&forks=1&issues=1&logo=https%3A%2F%2Favatars.githubusercontent.com%2Fu%2F169161851%3Fs%3D200%26v%3D4&name=1&pulls=1&stargazers=1&theme=Auto)

[English](README_EN.md) | 简体中文

[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![OpenWrt](https://img.shields.io/badge/OpenWrt-22.03%2B-orange.svg)](https://openwrt.org)

OpenWrt LuCI 界面，用于管理 [EasyTier](https://github.com/EasyTier/EasyTier) **2.7.2**，一个简单、安全、去中心化的内网穿透 VPN 组网方案。

本版本使用现代 LuCI JavaScript 框架重写，不再依赖 Lua1/CBI、HTM 模板或 `luci-compat`。

## ✨ 功能

- **状态**：显示 EasyTier 是否运行及版本；下方按 `Node`、`Peers`、`Routes`、`Peer Center`、`VPN Portal`、`Proxy` 六个标签页按需调用 `easytier-cli`，原样显示命令输出列，不预取、不翻译表头。
- **配置**：仅保留“常规”和“高级”两个标签页，覆盖 EasyTier 2.7.2 主要 `easytier-core` 选项，不提供启动方式切换。
- **OpenWrt 集成**：保留“自动防火墙”“访问控制”“连通性检查”，服务端自动同步防火墙区域、监听器放行规则、访问控制转发规则和连通性 watchdog。
- **日志**：服务及辅助脚本日志写入 OpenWrt 系统日志，页面直接使用 LuCI 通用 `LogreadBox` 组件（OpenWrt 23.05+）。
- **多语言**：英文为默认文案，提供简体中文翻译。
- **配置校验**：保存并应用前生成 TOML 并执行 `easytier-core --check-config`，校验失败不会应用配置或停止当前运行实例。

## 📋 兼容性

- OpenWrt 22.03.7、23.05、24.10、25.12 及 SNAPSHOT
- 日志页需要 OpenWrt 23.05 及以上版本提供的 LuCI 通用日志组件
- 支持 IPK 与 APK 安装包
- 架构取决于 EasyTier 核心包：ARM、MIPS、x86 等

## 📦 依赖

- `kmod-tun`：TUN/TAP 内核模块
- `luci-base`：LuCI JavaScript 框架与 `ucode` 运行时
- EasyTier 2.7.2 核心程序：`/usr/bin/easytier-core` 与 `/usr/bin/easytier-cli`

安装前请确保 TUN 模块可用，并已安装 EasyTier 核心程序：

```bash
opkg update
opkg install kmod-tun
```

## 🚀 安装

### 预编译包

从 [Releases](https://github.com/EasyTier/luci-app-easytier/releases) 下载对应架构的安装包，上传到路由器 `/tmp`：

```bash
# IPK（OpenWrt 22.03 / 23.05 / 24.10）
opkg install /tmp/luci-app-easytier_*.ipk

# APK（OpenWrt 25.12 / SNAPSHOT）
apk add --allow-untrusted /tmp/luci-app-easytier_*.apk
```

安装后刷新浏览器或重新登录 LuCI。

### 本地编译

```bash
# 1. 准备 OpenWrt SDK 或完整源码树
# 2. 将项目放入 package/ 或 feeds 目录
git clone https://github.com/EasyTier/luci-app-easytier.git package/luci-app-easytier

# 3. 更新 feeds（完整源码树）
./scripts/feeds update -a
./scripts/feeds install -a
make defconfig

# 4. 编译
make package/luci-app-easytier/compile V=s

# 5. 查找生成的安装包
find bin/ -name "luci-app-easytier*"
```

## 🔧 使用说明

1. 安装插件与 EasyTier 2.7.2 核心程序后，进入 **VPN → EasyTier**。
2. 在 **配置 → 常规** 中配置网络名称、密钥、地址、监听器和对等节点。
3. 在 **配置 → 高级** 中按需调整加密、NAT/P2P、中继、TUN、代理、VPN 门户以及 OpenWrt 集成选项。
4. 点击 **保存并应用**。配置会先通过 `easytier-core --check-config` 校验，再提交并重载服务。
5. 在 **状态** 中查看运行状态、版本和六个 CLI 标签页；在 **日志** 中查看系统日志中的 EasyTier 记录。

### 配置源

- UCI 配置：`/etc/config/easytier`，唯一配置源，配置段为 `easytier.main`
- 运行时 TOML：`/var/run/easytier/easytier.toml`，由服务启动/重载时生成，不提供手工编辑入口
- 运行时 RPC 地址：`/var/run/easytier/rpc-portal`
- 旧版匿名 `config easytier` 配置会在升级后自动迁移到 `main`，原文件备份为 `/etc/config/easytier.old`；无法映射的旧启动方式/额外参数等字段不再生效

### OpenWrt 集成说明

- **自动防火墙**：根据 `listeners` 自动放行 WAN 入站端口，并维护 `EasyTier` 防火墙区域和内部网络别名；不会自动放行 RPC、SOCKS5 或 VPN Portal。
- **访问控制**：允许 EasyTier 虚拟网络与 LAN/WAN 之间的转发；WAN 相关选项存在安全风险，请按需开启。
- **连通性检查**：定期先做外网预检，再检查配置的 IPv4 地址；全部不可达时仅重启 `core` 实例，watchdog 继续运行。

## 🛠️ 开发

本项目使用：

- **前端**：LuCI JavaScript（`form`、`ui`、`rpc`、`poll`、`tools.views`）
- **后端辅助**：ucode（rpcd 插件、UCI → TOML 生成、校验、防火墙同步）
- **服务管理**：procd 具名实例 `core` / `watchdog`
- **日志**：OpenWrt 系统日志 + LuCI `LogreadBox`

不再使用 Lua1 控制器、CBI 模型、HTM 模板和 `luci-compat`。详细架构、接口和开发规范请参阅 [开发指南](DEVELOPMENT.md)。

## 🐛 故障排除

### 安装后界面不显示

```bash
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache
```

然后重新登录 LuCI。

### 查看服务状态与系统日志

```bash
/etc/init.d/easytier status
logread -e easytier
```

### 配置保存后未生效

检查保存时弹出的校验错误，或手动验证：

```bash
/usr/bin/ucode /usr/libexec/easytier/config.uc validate
```

### 日志页为空

确认服务已启动、日志级别不是 `off`，并确认 OpenWrt 版本为 23.05 及以上。日志页只显示系统日志中包含 `easytier` 的记录，不提供清空系统日志功能。

## 📄 许可证

本项目采用 [Apache License 2.0](LICENSE) 许可证。

## 🔗 相关链接

- [EasyTier 官方仓库](https://github.com/EasyTier/EasyTier)
- [EasyTier 官方文档](https://easytier.cn)
- [OpenWrt 官网](https://openwrt.org)
