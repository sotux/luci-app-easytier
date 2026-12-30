![luci-app-easytier](https://socialify.git.ci/EasyTier/luci-app-easytier/image?description=1&font=JetBrains+Mono&forks=1&issues=1&logo=https%3A%2F%2Favatars.githubusercontent.com%2Fu%2F169161851%3Fs%3D200%26v%3D4&name=1&pulls=1&stargazers=1&theme=Auto)

# 开发指南

[English](DEVELOPMENT_EN.md) | 简体中文

本文档说明 `luci-app-easytier` 的架构、开发约定和验证方法。基线版本为 EasyTier **2.7.2**。

## 架构

```
LuCI JavaScript 视图 (htdocs/luci-static/resources/view/easytier/)
        │
        ├── status.js   → rpc: service.list / luci.easytier.version / luci.easytier.cli
        ├── config.js   → form.Map + rpc: luci.easytier.validate
        └── log.js      → tools.views.LogreadBox('easytier', ...)
        │
        ▼
ucode rpcd 插件 (root/usr/share/rpcd/ucode/easytier.uc)
        │
        ├── version  → /usr/bin/easytier-core --version
        ├── cli      → /usr/libexec/easytier/run-cli（命令白名单 / 超时 / 输出上限）
        └── validate → config_lib.uc 生成 TOML + easytier-core --check-config
        │
        ▼
procd 服务 (root/etc/init.d/easytier)
        ├── core      → easytier-core --config-file /var/run/easytier/easytier.toml
        └── watchdog  → /usr/libexec/easytier/watchdog（可选连通性检查）
```

### 技术栈

- **前端**：LuCI JavaScript（`view`、`form`、`ui`、`rpc`、`poll`、`dom`、`tools.views`）
- **后端辅助**：ucode（`uci`、`fs`、rpcd 插件）
- **服务**：procd 具名实例 `core` 和 `watchdog`
- **配置源**：UCI `/etc/config/easytier` 的 `main` 段；运行时 TOML 是派生产物
- **日志**：标准输出/错误交给系统日志；日志页使用 `LogreadBox`（OpenWrt 23.05+）

不使用 Lua1 控制器、CBI 模型、HTM 模板或 `luci-compat`。

## 目录结构

```
luci-app-easytier/
├── htdocs/luci-static/resources/view/easytier/
│   ├── status.js              # 状态页：运行状态/版本 + 六个懒加载 CLI tab
│   ├── config.js              # 配置页：常规/高级两个 tab
│   └── log.js                 # 日志页：LogreadBox
├── root/
│   ├── etc/
│   │   ├── config/easytier    # 默认 UCI 配置
│   │   ├── init.d/easytier    # procd 服务、配置生成校验、防火墙/watchdog 同步
│   │   └── uci-defaults/90_luci-app-easytier
│   ├── usr/libexec/easytier/
│   │   ├── common.uc          # TOML 转义、监听器解析等公共函数
│   │   ├── config_lib.uc      # UCI → TOML、校验、旧配置迁移
│   │   ├── config.uc          # render / validate / migrate 入口
│   │   ├── run-cli            # easytier-cli 白名单封装
│   │   ├── firewall.uc        # 自动防火墙/访问控制同步与清理
│   │   └── watchdog           # 连通性检查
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

## 配置流程

1. `config.js` 使用 `form.Map('easytier')` 和 `form.NamedSection('main', 'easytier')`，只包含常规/高级两个 `s.tab()`。
2. 点击 **保存并应用** 时，先执行表单保存，再调用 rpcd `luci.easytier.validate`。
3. `config_lib.uc` 从 UCI 生成 TOML 到 `/var/run/easytier/validate.toml`，执行：
   ```sh
   /usr/bin/easytier-core --disable-env-parsing --check-config --config-file /var/run/easytier/validate.toml
   ```
4. 校验失败时页面弹出错误且不调用 `ui.changes.apply()`，运行中的旧实例不受影响。
5. 校验成功后提交并应用 UCI，procd 触发服务重载：重新生成 `/var/run/easytier/easytier.toml`，校验并重启 `core`/`watchdog`。
6. 网络密钥、凭据、VPN Portal 私钥只写入权限为 `0600` 的运行时配置文件，不出现在进程命令行。

### 表单选项约定

- `enabled` 与 OpenWrt 集成项（`auto_config_firewall`、`et_forward`、`check`、`checkip`、`checktime`）保留在 UCI，不属于 EasyTier TOML。
- 不提供启动方式切换、`etcmd`、`et_config`、`extra_args`、自定义核心路径等旧应用选项。
- `dhcp`/`dhcpv6` 保留布尔或 CIDR 字符串输入。
- 未设置的选项不写入 TOML，由 2.7.2 使用自身默认值；显式关闭的布尔项写入 `0` 并转换为对应 `false`。
- 密钥类字段使用密码输入控件。

## OpenWrt 集成实现

### 自动防火墙（`firewall.uc`）

- 读取 `easytier.main` 的 `enabled`、`auto_config_firewall`、`no_tun`、`dev_name`、`no_listener`、`listeners`、`et_forward`。
- 使用 `common.uc` 的监听器解析规则，与 2.7.2 的端口、`proto:port`、URL 形式保持一致；只对通配监听器生成 WAN 放行规则，按协议/端口去重。
- 只放行 `listeners` 中的端口，不自动放行 RPC、SOCKS5、VPN Portal。
- 维护固定标识的 UCI 段：网络别名 `network.EasyTier`、防火墙区域 `firewall.easytierzone`（兼容旧 `EasyTier` 区域）、转发规则 `easytierfwlan`/`easytierfwwan`/`lanfweasytier`/`wanfweasytier`，以及 `easytier_lst_*` 放行规则。
- 同步前清理旧版 `easytier_tcp_udp`、`easytier_socks5` 等旧规则名；只操作 EasyTier 自有段，不修改用户规则和 `lan`/`wan` 区域。
- 目标 `lan`/`wan` 区域不存在时记录日志并跳过对应转发规则。
- 仅在 UCI 有变化时提交并重载 `network`/`firewall`；关闭自动防火墙、服务停止或禁用时清理自有规则。
- 重载失败会写入系统日志并保留 `firewall`/`network` 重载输出摘要。

### 访问控制

`et_forward` 支持 `etfwlan`、`etfwwan`、`lanfwet`、`wanfwet`，依赖 `auto_config_firewall=1`。取消选项会删除对应转发规则；关闭自动防火墙时清理全部 EasyTier 转发规则。

### 连通性检查（`watchdog`）

- 由 procd 独立实例 `watchdog` 运行，仅在 `enabled=1` 且 `check=1` 时启动。
- 每轮先 ping 预检目标 `223.5.5.5`；预检失败则跳过本轮。
- 逐个 ping `checkip` 中的合法 IPv4 地址，只要有一个可达就不处理；全部失败时通过 `/var/run/easytier/core.pid` 校验目标进程后发送 `SIGTERM`，由 procd 自动重启 `core` 实例，不调用 `/etc/init.d/easytier restart`，也不影响 watchdog。
- `checkip` 为空或无效时只记录日志并跳过，不静默重启；所有检查结果和重启原因通过 `logger -t easytier` 写入系统日志。
- 状态页只读取 procd 的 `core` 实例，因此 watchdog 仍运行时不会误报主程序运行。

### 日志

- `core` 的 stdout/stderr 交给 procd/系统日志；防火墙和 watchdog 使用 `logger -t easytier`。
- 日志页固定使用 `tools.views.LogreadBox('easytier', _('EasyTier Log'))`，只支持 OpenWrt 23.05+，不做低版本回退。

## 旧配置迁移

- `90_luci-app-easytier` 在启动时检查是否存在 `easytier.main`；不存在时调用 `config.uc migrate`。
- 迁移前将旧配置备份为 `/etc/config/easytier.old`（已有的备份不覆盖）。
- 迁移保留网络名、密钥、地址、节点、监听器、核心选项以及 `auto_config_firewall`、`et_forward`、`check`、`checkip`、`checktime` 等有效值。
- 旧字段名映射为新的 UCI 字段（例如 `ipaddr` → `ipv4`、`peeradd` → `peers`、`proxy_network` → `proxy_networks`、`desvice_name` → `hostname`、`tunname` → `dev_name`、`log` → `console_log_level`、`comp` → `compression` 等）。
- 旧 `listenermode=OFF` 转为 `no_listener=1`；旧端口字段转换为 `listeners`；旧 `vpn_portal` 的客户端 CIDR 路径会被剥离以适配 2.7.2 的 `wireguard_listen`。
- `etcmd`、`et_config`、`extra_args`、`auto_config_interface`、`interface_netmask` 等旧启动/界面字段不再迁移。

## 国际化

- 所有前端界面文案使用 `_('...')`，CLI 原始输出和表头不做翻译。
- 翻译模板：`po/templates/easytier.pot`
- 简体中文：`po/zh_Hans/easytier.po`
- 菜单标题也在翻译文件中维护。
- 可在本地校验翻译：
  ```bash
  msgfmt --check -o /dev/null po/zh_Hans/easytier.po
  ```

## 验证与构建

在 OpenWrt 源码树中构建：

```bash
make package/luci-app-easytier/clean V=s
make package/luci-app-easytier/compile V=s -j$(nproc)
```

建议的最小验证：

```bash
sh -n luci-app-easytier/root/etc/init.d/easytier
sh -n luci-app-easytier/root/usr/libexec/easytier/watchdog
sh -n luci-app-easytier/root/etc/uci-defaults/90_luci-app-easytier
node --check luci-app-easytier/htdocs/luci-static/resources/view/easytier/config.js
node --check luci-app-easytier/htdocs/luci-static/resources/view/easytier/status.js
node --check luci-app-easytier/htdocs/luci-static/resources/view/easytier/log.js
```

可使用 OpenWrt 目标 `ucode` 配合临时 UCI 目录测试：

```sh
/usr/bin/ucode /usr/libexec/easytier/config.uc render
/usr/bin/ucode /usr/libexec/easytier/config.uc validate
/usr/bin/ucode /usr/libexec/easytier/firewall.uc sync
/usr/bin/ucode /usr/libexec/easytier/firewall.uc clean
```

## 开发约定

- 使用标准 LuCI 组件和类名，不引入自定义主题、卡片、图标库或前端构建工具。
- 除了状态页 `<pre>` 的必要横向滚动处理外，不添加自定义样式。
- 所有 UCI 写入必须只操作 EasyTier 自有标识的段；防火墙助手必须保持幂等并可清理。
- 前端页面必须懒加载 CLI 命令：进入状态页只请求当前 tab，切回时重新请求，不缓存、不预取。
- 修改后端字段时同步更新 `config.js`、`config_lib.uc`、`init.d/easytier`、旧配置迁移和翻译文件。
