# luci-app-easytier 重写开发计划

- 基线版本：EasyTier **2.7.2**
- 前端框架：LuCI JavaScript（不使用旧版 Lua/CBI/HTM 控件）
- 参考实现：`luci-app-dae` 的 LuCI JS 页面、`service.list` 状态检测和通用样式
- 目标系统：OpenWrt 22.03.7、23.05、24.10、25.12 及 SNAPSHOT；日志页最低要求 23.05；同时保留 IPK/APK 打包
- 本文只定义实现方案和验收标准，不包含具体代码改动

## 1. 目标与范围

### 1.1 必须达成的结果

1. 用 LuCI JS 重写整个界面，删除 `luasrc/` 下的控制器、CBI 模型和 HTM 模板，移除 `luci-compat` 依赖。
2. 提供三个标准 LuCI 页面：状态、配置、日志。
3. 状态页只显示运行状态和版本；下半部分按六个 `easytier-cli` 命令分 tab，按需请求。
4. 配置页只有“常规”和“高级”两个 tab，不提供启动方式选择；对 `easytier-core` 选项合理分组，并保留旧版“自动防火墙”“访问控制”“连通性检查”。
5. 日志通过 OpenWrt 系统日志统一查看，日志页直接使用 LuCI 通用日志组件（最低 OpenWrt 23.05）。
6. 界面只使用 OpenWrt/LuCI 自带组件和样式，不引入自定义主题、卡片、配色或字体方案。
7. 所有版本相关逻辑以 EasyTier 2.7.2 为唯一基线。
8. 界面文案支持英文和简体中文，CLI 原始输出保持原样。

### 1.2 不在本期范围

- 不管理多个 EasyTier 实例，保持单个实例、单个服务。
- 不提供 `config-server`、`config-dir`、`state-dir`、`machine-id` 等远程配置或配置源切换功能。
- 不提供原始 TOML 编辑器和“命令行参数/配置文件”双启动方式。
- 不保留旧版“自动接口配置”和接口子网掩码的独立字段；自动防火墙所需的内部网络别名由该功能自行维护。
- 不实现 `vpn-portal add-client/remove-client/clear-clients` 等写操作；状态页只展示命令输出，配置页只提供配置项。
- 不在状态页展示 CPU、内存、运行时长、流量曲线等旧版扩展信息。
- 不新增英文和简体中文之外的语言包。

## 2. 已确认的基线

### 2.1 当前仓库状态

- [luci-app-easytier/Makefile](../luci-app-easytier/Makefile) 仍依赖 `luci-compat`，页面由 [controller/easytier.lua](../luci-app-easytier/luasrc/controller/easytier.lua)、CBI 模型和 HTM 模板组成。
- [version.mk](../version.mk) 当前为 `EASYTIER_VERSION=2.6.4`，而 `easytier/Makefile` 的兜底版本已经是 `2.7.2`，`luci-app-easytier/Makefile` 的兜底版本仍是 `2.6.4`，需要统一。
- 本机 `/opt/easytier` 下的 `easytier-core` 和 `easytier-cli` 均为 `2.7.2-2d5d1c9e-20261223`，可直接用于输出基线和配置校验。
- 参考应用 `luci-app-dae` 已采用 `view`/`form`/`rpc`/`poll` 的 LuCI JS 写法，并通过 `service.list` 获取 procd 运行状态。
- 旧版还包含三项需保留的 OpenWrt 集成功能：`auto_config_firewall`（自动防火墙）、`et_forward`（访问控制）和 `check`/`checkip`/`checktime`（连通性检查）。它们不属于 EasyTier 2.7.2 的配置项，但必须在新界面和服务中保留。

### 2.2 状态命令输出基线

以下列名来自本机 2.7.2 运行实例，是状态页的对照基线：

| 命令 | 输出形式与列 |
| --- | --- |
| `easytier-cli node` | 两列键值表：`Virtual IP`、`Hostname`、`Proxy CIDRs`、`Peer ID`、重复的 `Public IPv4`、`UDP Stun Type`、`Interface IPv4`、`Listener N` |
| `easytier-cli peer` | 表格：`ipv4`、`hostname`、`cost`、`lat(ms)`、`loss`、`rx`、`tx`、`tunnel`、`NAT`、`version` |
| `easytier-cli route` | 表格：`ipv4`、`hostname`、`proxy_cidrs`、`next_hop_ipv4`、`next_hop_hostname`、`next_hop_lat`、`path_len`、`path_latency`、`next_hop_ipv4_lat_first`、`next_hop_hostname_lat_first`、`path_len_lat_first`、`path_latency_lat_first`、`version` |
| `easytier-cli peer-center` | 表格：`node_id`、`hostname`、`ipv4`、`direct_peers`，最后一列可能占多行 |
| `easytier-cli vpn-portal` | 非表格文本块：`portal_name`，存在时还有 `listener`，以及每个 client 的字段块 |
| `easytier-cli proxy` | 表格：`src`、`dst`、`start_time`、`state`、`transport_type` |

这些命令在 2.7.2 中允许直接使用裸子命令；它们也提供了 JSON 输出，但 JSON 字段与表格列并不一一对应，例如 `node` 的重复键、`vpn-portal` 的文本结构、`peer-center` 的多行 `direct_peers` 都无法无损地从 JSON 还原。因此状态页不按 JSON 重新拼表。

### 2.3 日志基线

- `easytier-core` 支持 `--console-log-level`。
- 当前旧 init 脚本把输出重定向到 `/tmp/easytier.log` 并自行轮转，这不是 OpenWrt 通用做法。
- procd 支持把服务标准输出/错误接入系统日志，因此新实现不再维护独立日志文件；实施时需在目标 OpenWrt 上验证 `logread` 中的实际 tag。
- LuCI 通用日志组件 `tools.views.LogreadBox` 自 OpenWrt 23.05 起提供；日志页直接使用该组件，不为更低版本实现回退视图。

## 3. 总体架构

### 3.1 文件布局

```text
luci-app-easytier/
├── Makefile
├── htdocs/luci-static/resources/view/easytier/
│   ├── status.js
│   ├── config.js
│   ├── log.js
│   └── common.js
├── root/etc/config/easytier
├── root/etc/init.d/easytier
├── root/etc/uci-defaults/90_luci-app-easytier
├── root/usr/libexec/easytier/config.uc
├── root/usr/libexec/easytier/firewall.uc
├── root/usr/libexec/easytier/watchdog
├── root/usr/share/luci/menu.d/luci-app-easytier.json
├── root/usr/share/rpcd/acl.d/luci-app-easytier.json
├── root/usr/share/rpcd/ucode/easytier.uc
└── po/
    ├── templates/easytier.pot
    └── zh_Hans/easytier.po
```

旧的 `luasrc/`、重复的 `po/zh-cn/`、`root/etc/easytier/config.toml` 以及动态生成 `/tmp/easytier_check` 的旧脚本不再安装；自动防火墙和连通性检查改用固定的 `firewall.uc` 和 `watchdog` 实现。`/etc/init.d/easytier` 保留服务名，避免破坏现有启动入口。

### 3.2 前后端职责

- **前端**：只负责 LuCI 视图、表单、tab 懒加载、错误展示和国际化。
- **ubus/rpcd 后端**：只开放固定操作，执行 `easytier-core`/`easytier-cli` 或调用配置生成器；不接受任意命令和任意路径。
- **配置生成器**：由 ucode 实现，负责把 UCI 转换为 2.7.2 可识别的 TOML，并调用 `easytier-core --check-config`。
- **服务脚本**：通过 procd 直接运行 `easytier-core --config-file <generated.toml>`，不经过 `sh -c`，不把密钥放到命令行参数中。
- **OpenWrt 集成助手**：`firewall.uc` 管理 EasyTier 专用防火墙区域、放行/转发规则和必要的内部网络别名；`watchdog` 执行连通性检查。两者只操作带 EasyTier 标识的 UCI 配置并支持幂等清理。
- **数据源**：UCI 是唯一配置源；运行中的 TOML 是派生产物，不提供手工编辑入口。自动防火墙、访问控制、连通性检查保存在 `easytier` UCI 段，不写入 core TOML。

### 3.3 rpcd/ubus 接口

| 对象/方法 | 参数 | 行为 |
| --- | --- | --- |
| `service.list` | `name=easytier` | 复用 dae 的做法获取 procd 实例状态；状态页只读取 `core` 实例，避免被 watchdog 实例干扰 |
| `luci.easytier.version` | 无 | 执行 `easytier-core --version`，返回是否可用和版本号 |
| `luci.easytier.cli` | `command`，仅允许六个枚举值 | 执行对应 `easytier-cli`，返回原始标准输出、退出码和错误 |
| `luci.easytier.validate` | 无 | 从当前 UCI 生成临时 TOML 并执行 `--check-config`，同时校验自动防火墙、访问控制和连通性检查字段 |

`luci.easytier.cli` 的命令映射固定为：

- `node` → `easytier-cli --no-trunc --output table node`
- `peer` → `easytier-cli --no-trunc --output table peer`
- `route` → `easytier-cli --no-trunc --output table route`
- `peer-center` → `easytier-cli --no-trunc --output table peer-center`
- `vpn-portal` → `easytier-cli --no-trunc --output table vpn-portal`
- `proxy` → `easytier-cli --no-trunc --output table proxy`

实现要求：

- 后端只拼接固定参数；CLI 的 RPC 地址来自受信任的运行配置/运行时文件，不直接接受前端传入。
- 单次执行设置超时（建议 8 秒）和输出上限（建议 2 MiB）；超时或超限返回明确错误，不返回半截表格。
- 输出通过 `E()` 的文本节点或 `textContent` 写入页面，不使用 `innerHTML`，避免主机名等输出造成 XSS。
- `easytier-cli` 不可用、服务未运行、RPC 连接失败、超时要返回可区分的错误信息。
- ACL 只授予 `service.list`、`luci.easytier.*`、UCI `easytier` 和日志读取权限，不授予整机命令执行权限。

### 3.4 服务与配置生成

- UCI 使用一个 `easytier` 配置段作为唯一数据模型；重复项使用 UCI list（如 peer、listener、proxy network、routes、port forward、vpn portal client）。
- 设置 `enabled` 后由服务脚本决定是否启动；其余选项按 2.7.2 的 TOML schema 映射。仅运行时使用的参数（如控制台日志级别、RPC 地址、线程运行时参数）通过固定命令行参数传入，具体以 2.7.2 的 `easytier-core` 配置模型核对结果为准。
- 生成的 TOML 放在运行时目录，权限设为 `0600`，采用临时文件校验后原子替换，避免密钥出现在 `ps` 输出中。
- 每次应用配置先执行 `--check-config`；校验失败时保留当前运行实例并报告错误，不先停掉可用服务。
- `auto_config_firewall`、`et_forward`、`check`、`checkip`、`checktime` 属于 OpenWrt 集成选项，不写入 core TOML；服务启动、重载、停止时由助手同步防火墙规则和 watchdog。
- procd 使用具名实例：`core` 和可选的 `watchdog`。连通性检查触发时只重启 `core` 实例，不重启整个服务或 watchdog。
- `rpc-portal` 默认固定为本地回环地址 `127.0.0.1:15888`，确保状态页 CLI 能稳定连接。高级页允许显式修改，但需校验为明确地址/端口，不允许 `0` 导致随机端口；后端从运行时记录读取实际地址，避免“已保存但未应用”的地址错配。
- procd 使用 `stdout 1`、`stderr 1`、自动重启和资源限制；不再使用 `command /bin/sh -c "..."`。

## 4. 状态页

### 4.1 上半部分

只显示两项：

1. 运行状态：复用 `luci-app-dae` 的 `service.list` 检测方式，但只检查 EasyTier 的 `core` procd 实例（存在连通性检查 watchdog 时不能把 watchdog 的运行误判为主程序运行），显示绿色“正在运行”或红色“未运行”。
2. 版本：执行 `easytier-core --version`，显示完整版本号；未安装时显示不可用。

不显示 Peer ID、实例配置、运行时长、CPU、内存等额外信息。运行状态可按 `L.env.pollinterval` 使用标准 `poll` 刷新；版本在进入状态页时请求一次，用户刷新页面时重新请求。

### 4.2 下半部分

下半部分使用 LuCI 标准 tab 组件提供六个子 tab：

- Node
- Peers
- Routes
- Peer Center
- VPN Portal
- Proxy

显示规则：

- 后端统一返回 CLI 的原始文本输出，前端放在等宽 `<pre>` 区域中，保留原始空白和换行。
- 使用 `--no-trunc`，禁止列截断；宽表格使用横向滚动，不改变列内容。
- 不解析、不重新排序、不增删列、不翻译表头、不新增“操作”列。
- `node` 和 `vpn-portal` 本身不是普通表格，按 CLI 返回的文本块原样显示。
- 后端错误或服务未运行时显示明确的错误文本，不生成假数据。

懒加载规则：

- 进入状态页时只请求上半部分的运行状态和版本；下半部分默认选中的 Node 只请求一次，绝不请求另外五个命令。
- 每次切换到某个子 tab 都只请求该 tab 对应的一个命令；离开再切回时重新请求，不缓存结果。
- 不并行预取六个命令；快速连续切换时丢弃过期响应，只渲染最后一次请求的结果。
- 提供标准刷新动作，用于重新请求当前 tab；不使用自定义样式按钮。

## 5. 配置页

### 5.1 页面结构

- 只保留“常规”和“高级”两个 LuCI 表单 tab，不提供启动方式切换。
- 保留旧版的“自动防火墙”“访问控制”“连通性检查”，统一放在高级 tab 的“OpenWrt 集成”分组；不恢复“自动接口配置”独立字段，自动防火墙需要时维护内部网络别名。
- 除服务启停 `enabled` 和上述 OpenWrt 集成选项外，不加入旧版启动方式、额外参数等业务选项；`easytier-core` 选项的字段说明以 2.7.2 `--help` 为准。
- 使用标准 `form.Map`、`form.NamedSection`/`TypedSection`、`form.Flag`、`form.Value`、`form.ListValue`、`form.DynamicList` 等控件。

### 5.2 常规 tab 分组

- **服务**：启用、实例名（`instance-name`）、主机名（`hostname`）。
- **网络身份**：网络名（`network-name`）、网络密钥（`network-secret`）。
- **地址**：IPv4（`ipv4`）、DHCP（`dhcp`）、IPv6（`ipv6`）、DHCPv6（`dhcpv6`）、禁用 IPv6（`disable-ipv6`）。
- **对等节点与监听**：对等节点（`peers`）、公共共享节点（`external-node`）、监听器（`listeners`）、不监听（`no-listener`）、公网映射监听器（`mapped-listeners`）。
- **路由与子网**：子网代理（`proxy-networks`）、出口节点（`exit-nodes`）、允许成为出口节点（`enable-exit-node`）、手动路由（`manual-routes`）。

### 5.3 高级 tab 分组

- **身份与加密**：私有模式（`private-mode`）、安全模式（`secure-mode`）、本地私钥/公钥、凭据与凭据文件、加密开关、加密算法。
- **NAT 与 P2P**：默认协议、STUN 服务器、DERP map、UPnP、绑定网卡、P2P 开关、延迟优先、懒 P2P、需要 P2P、UDP/TCP/对称 NAT 打洞开关、中继 RPC、优先对等节点中继。
- **中继与限速**：中继网络白名单、禁止转发数据、外来网络/实例限速、KCP/QUIC 中继开关、禁用 KCP/QUIC 中继。
- **TUN 与运行时**：TUN 名称、无 TUN 模式、MTU、smoltcp、系统转发、多线程、线程数、共享运行时、压缩算法、socket mark、UDP FEC 选项。
- **代理与 VPN 门户**：SOCKS5、端口转发、TCP/UDP 白名单、KCP/QUIC 代理及其输入开关、VPN Portal 地址、私钥、`NAME=CIDR` 客户端和 `NAME=GROUP` 客户端组。
- **IPv6 共享与 DNS**：公网 IPv6 地址提供/自动获取/前缀、魔法 DNS。
- **OpenWrt 集成**：自动防火墙（`auto_config_firewall`）、访问控制（`et_forward`）、连通性检查（`check`、`checkip`、`checktime`）。
- **管理与日志**：RPC 地址、RPC 白名单、控制台日志级别、文件日志级别/目录/大小/数量。

### 5.4 不暴露的内部/重复选项

以下 2.7.2 参数不放进表单（“自动防火墙/访问控制/连通性检查”是保留的 OpenWrt 集成项，见 5.6，不属于 2.7.2 core 参数）：

- 启动和配置源相关：`config-file`、`config-dir`、`config-server`、`machine-id`、`state-dir`、`disable-env-parsing`、`daemon`。
- 元操作：`help`、`version`、`check-config`、`gen-autocomplete`。
- 别名或重复表达：`routes`（使用 `manual-routes`）、`enable-encryption` 与 `disable-encryption` 在界面上合并为一个开关。
- 仅 Windows 生效：`enable-udp-broadcast-relay`。
- 旧版应用选项：`etcmd`、`et_config`、`extra_args`、自动接口配置（`auto_config_interface`、`interface_netmask`）、自定义核心程序路径等。自动防火墙、访问控制和连通性检查按 5.6 保留。

实施前必须把每个保留选项逐项对照 2.7.2 的 TOML/CLI 配置模型，形成“界面字段 → UCI 键 → core 字段 → 类型/默认值 → 分组 → 校验规则”映射表，避免遗漏或错配；OpenWrt 集成项单独列出 UCI 键、默认值、防火墙/进程副作用和清理规则。

### 5.5 表单行为与校验

- 枚举项使用下拉列表：压缩算法、加密算法、默认协议等；布尔项使用 `Flag` 或三态默认值。
- 对可携带额外值的选项（如 `dhcp` 支持 `true/false/CIDR`）使用能保留 CIDR 的字符串输入和校验，不能退化成只能保存布尔值。
- 地址、CIDR、端口、MTU、线程数、限速、URL、`NAME=CIDR`、`NAME=GROUP`、监听器格式做前端 `datatype`/自定义校验。
- 密钥、网络密钥、凭证、VPN Portal 私钥使用密码输入方式，不在界面说明和日志中回显。
- 使用 `depends` 控制联动：例如 `no-listener` 隐藏监听器、`no-tun` 影响地址项、`secure-mode` 显示密钥项、`vpn-portal` 显示门户私钥项。
- 未设置的选项不写入生成配置，让 2.7.2 使用自身默认值；显式关闭的布尔项必须能区分于未设置。
- 配置保存后触发生成、`--check-config` 和重启；校验失败时保留旧服务并显示原因。
- 提供旧配置迁移：识别旧版 `easytier` 配置段中的已知字段，保留网络名、密钥、地址、节点、监听器以及 `auto_config_firewall`、`et_forward`、`check`、`checkip`、`checktime` 等有效值，备份旧配置后迁移；无法映射的旧字段不参与新服务启动。

### 5.6 保留的 OpenWrt 集成功能

`auto_config_firewall`、`et_forward`、`check`、`checkip`、`checktime` 不是 EasyTier 2.7.2 的 TOML 字段。它们保存在 `easytier` UCI 段，由 `firewall.uc` 和 `watchdog` 实现，界面放在高级 tab 的“OpenWrt 集成”分组。

#### 自动防火墙

- 配置项：`auto_config_firewall`，默认值与旧版保持一致（开启）。
- 启用时管理 EasyTier 专用的防火墙区域、TUN 接口对应的内部网络别名，以及从 `listeners` 解析出的 WAN 入站放行规则。监听器解析规则必须与 2.7.2 的 `--listeners` 一致（端口、`proto:port` 和 URL 三种形式），按协议/端口去重。
- 只自动放行 `listeners` 中明确监听的端口；不自动放行 RPC、SOCKS5、VPN Portal 等管理或代理入口，避免扩大 WAN 暴露面。
- TUN 接口名优先使用 `dev-name`；未设置时使用 2.7.2 实际默认值或运行期检测结果。内部网络别名仅用于防火墙区域绑定，不重新暴露“自动接口配置”字段。
- 使用 OpenWrt `firewall`、`network` UCI 配置实现（兼容 fw3/fw4），不直接写 nftables/iptables 规则；只增删带 EasyTier 标识的段和规则，不修改 `lan`、`wan` 等用户已有区域。
- 规则同步必须幂等：配置重载只更新差异；提交后仅重载发生变化的 firewall/network；关闭自动防火墙或停止服务时清理 EasyTier 自有规则和内部别名，不清理用户规则。兼容并迁移旧版 `EasyTier`、`easytierzone` 等已生成配置。
- 防火墙重载失败必须写入系统日志并保留可诊断信息，不能静默成功。

#### 访问控制

- 配置项：`et_forward`，复用旧值 `etfwlan`、`etfwwan`、`lanfwet`、`wanfwet`，使用标准 `form.MultiValue` 提供四项：
  - `etfwlan`：允许 EasyTier 虚拟网络 → LAN。
  - `etfwwan`：允许 EasyTier 虚拟网络 → WAN。
  - `lanfwet`：允许 LAN → EasyTier 虚拟网络。
  - `wanfwet`：允许 WAN → EasyTier 虚拟网络。
- 依赖 `auto_config_firewall=1`，与旧版一致；自动防火墙关闭时不应用、并清理本应用创建的转发规则。
- 转发规则引用 EasyTier 防火墙区域和 `lan`/`wan` 区域；目标区域不存在时记录错误并跳过，不擅自创建系统区域。
- 界面对 `etfwwan`、`wanfwet` 提示安全风险，保存值仍按用户选择保留。
- 取消勾选必须删除对应转发规则，不能留下残留规则。

#### 连通性检查

- 配置项：`check`（开关）、`checkip`（IPv4 列表）、`checktime`（1–60 分钟，默认 2 分钟）；`checkip`/`checktime` 依赖 `check=1`。
- 开启时要求至少一个合法的 IPv4 检查地址；地址使用 IPv4 校验，禁止空列表时静默运行。
- 由固定脚本 `/usr/libexec/easytier/watchdog` 作为 procd 的独立具名实例运行，不生成 `/tmp/easytier_check`，不通过 shell 拼接未校验的 IP。
- 保留旧版语义：按间隔先做外网可达性预检，外网不可达时跳过本轮；外网可达时逐个 ping 检查地址，只要有一个可达就不处理，全部不可达则重启 EasyTier core。预检目标和超时在阶段 0 实机确认。
- 重启只作用于 `core` 实例（通过 pidfile/procd 信号触发 procd 自动重启），不调用会杀死自身的 `/etc/init.d/easytier restart`，也不重启 watchdog。
- 关闭检查、服务停止或配置变化时同步停止/重载 watchdog；检查失败和重启原因写入系统日志，日志页可检索。
- 运行状态始终以 `core` 实例为准，不能把仍在运行的 watchdog 误报为 EasyTier 主程序正在运行。

## 6. 日志页

- 服务由 procd 直接启动，`stdout`/`stderr` 交给 OpenWrt 系统日志；删除 `>> /tmp/easytier.log` 和自建轮转逻辑。
- 自动防火墙同步日志和连通性检查 watchdog 日志同样通过系统日志输出，可由 EasyTier 日志页查看；不得回退到 `/tmp/easytier.log`。
- 日志级别使用 `console-log-level`。默认不启用文件日志；高级页中的 `file-log-*` 仅作为 core 自带可选能力，不影响日志页数据源。
- 日志页直接使用 LuCI 通用组件 `tools.views.LogreadBox('easytier', _('EasyTier Log'))`，按实际日志 tag 预过滤，不自行实现日志界面或回退视图。
- ACL 增加 `log.read` 权限。
- 阶段 0 实机确认 `logread` 输出格式和实际 tag，并据此配置 `LogreadBox` 的过滤参数；不引入自定义日志组件或文件日志作为日志页数据源。
- 不提供“清空系统日志”功能，避免影响其他服务日志。

## 7. 多语言与界面风格

- 所有前端和菜单文案使用 `_()`；英文为默认文案，简体中文放在 `po/zh_Hans/easytier.po`，模板放在 `po/templates/easytier.pot`。
- 由 LuCI 标准 i18n 打包流程生成 `luci-i18n-easytier-zh-cn`，不依赖旧版控制器注入翻译。
- 菜单标题、三个页面名称、两个配置 tab、六个状态子 tab、全部字段名称/描述（含自动防火墙、访问控制、连通性检查）、校验错误和空状态文案均需翻译。
- `easytier-cli` 的原始输出和表头不做翻译，以满足“按命令原样显示”。
- 只使用 LuCI 标准类名和组件（`cbi-map`、`cbi-section`、标准按钮、标准 tab、标准表单控件）；除 `<pre>` 的必要横向滚动外，不写自定义主题样式。
- 不引入卡片、渐变、阴影、自定义图标、图表库、CDN 资源或前端构建工具。

## 8. 实施阶段

### 阶段 0：基线与接口冻结

- 统一 `version.mk`、两个 Makefile 和文档中的版本为 2.7.2。
- 记录本机 2.7.2 六个命令的原始输出作为回归基线。
- 完成 `easytier-core` 全部选项到 TOML/命令行参数的映射表，确认默认值和互斥关系。
- 确认自动防火墙、访问控制、连通性检查的旧 UCI 值、默认值、旧规则名、监听器端口解析规则和迁移规则。
- 验证 procd 标准输出进入系统日志后的实际 tag。
- 冻结 rpcd 接口、ACL 和 UCI 字段命名。

**退出条件**：版本统一；接口和映射表评审通过；日志接入方式在目标固件上可验证。

### 阶段 1：新包骨架与服务运行

- 删除旧 `luasrc` 和旧模板，更新 Makefile 依赖与安装清单。
- 注册 `menu.d`、`acl.d`、ucode rpcd 插件和三个 LuCI JS 页面入口。
- 实现配置生成器、`--check-config` 校验、procd 的 `core`/可选 `watchdog` 具名实例和日志输出。
- 建立自动防火墙与连通性检查助手骨架、最小可用 UCI 配置和安装迁移脚本。

**退出条件**：服务能由 procd 启动/停止/重启；配置能从 UCI 生成并通过 `--check-config`；日志出现在系统日志中；状态检测只针对 `core` 实例。

### 阶段 2：状态页

- 实现运行状态和版本显示。
- 实现六个命令子 tab、原始输出渲染、超时/错误处理和懒加载。
- 加入请求序号，处理快速切换导致的过期响应。

**退出条件**：状态页加载时不会预取六个命令；每次切换只请求一个命令；六个输出列与 2.7.2 基线一致。

### 阶段 3：配置页

- 实现常规/高级 tab 和全部保留选项的分组。
- 完成动态列表、枚举、密码字段、联动和校验。
- 实现自动防火墙、访问控制和连通性检查的完整服务端逻辑、规则清理及迁移。
- 实现保存前校验、失败回退、旧配置迁移。
- 逐项验证 UCI → TOML → `easytier-core --check-config`。

**退出条件**：所有保留选项可保存并生成合法配置；密钥不出现在进程命令行；旧配置升级不丢关键字段；自动防火墙/转发规则幂等增删且只处理 EasyTier 自有规则；连通性检查只重启 `core` 并可在日志页查看。

### 阶段 4：日志、国际化和样式收尾

- 接入 `tools.views.LogreadBox`，不实现低于 23.05 的回退视图。
- 完成英文/简体中文 po 文件和菜单翻译。
- 检查所有页面只使用标准 LuCI 样式，清理旧版无用文件。

**退出条件**：英文和简体中文切换后无硬编码文案遗漏；日志页与系统日志内容一致；无自定义视觉主题。

### 阶段 5：兼容性、测试与发布

- 按现有 CI 矩阵构建 22.03.7 和 SNAPSHOT，检查 IPK/APK 内容。
- 执行状态请求次数、输出一致性、配置映射、日志和升级测试。
- 更新 README/DEVELOPMENT 文档中已经过时的 Lua1 架构说明。
- 清理临时文件和旧版备份逻辑。

**退出条件**：全部验收项通过，安装包可安装、可升级、可卸载。

## 9. 测试与验收

### 9.1 功能测试

- **状态页**
  - 未安装核心、未运行、运行中三种状态。
  - 版本号来自实际二进制。
  - 页面首次加载只请求当前选中的 CLI 命令；切换每个 tab 只产生一个对应请求；切回时重新请求。
  - 核对六个命令输出与 `easytier-cli` 直接执行结果一致，列数、列名、空白和多行单元格均不变。
  - 测试服务未运行、RPC 连接失败、命令超时、输出超大和空结果。
  - 用包含特殊字符的主机名验证输出不会被当作 HTML 执行。
- **配置页**
  - 每个字段单独修改后保存，确认生成 TOML 符合预期并通过 `--check-config`。
  - 测试动态列表的多值、清空和顺序保持。
  - 测试 CIDR、端口、`NAME=CIDR`、监听器、`dhcp` 带 CIDR 等格式校验。
  - 测试无效配置不会停掉当前运行实例。
  - 检查 `ps`、日志和页面错误信息中不泄露密钥。
  - 从旧版配置升级，确认核心字段以及 `auto_config_firewall`、`et_forward`、`check`、`checkip`、`checktime` 迁移和备份。
- **OpenWrt 集成功能**
  - 自动防火墙开启/关闭：规则、区域和内部别名增删正确；只处理 EasyTier 段，用户规则不被修改；重复应用不产生重复规则；放行端口/协议与 `listeners` 一致；不自动放行 RPC、SOCKS5、VPN Portal。
  - 访问控制四种组合分别生成/删除正确的转发规则；`auto_config_firewall=0` 时不生效；`lan`/`wan` 不存在时安全跳过。
  - 连通性检查：开启且有效 IP 时 watchdog 启动；间隔/列表变更生效；外网预检失败不重启；全部目标失败只重启 `core` 且 watchdog 继续运行；关闭后 watchdog 停止；不生成 `/tmp/easytier_check`。
  - 状态页在 `core` 已停止但 watchdog 仍运行时显示“未运行”。
  - 在 22.03 和 25.12 上验证防火墙 UCI 规则写入、提交和重载结果。
- **日志页**
  - 服务启动后 `logread` 能看到 EasyTier 日志。
  - 日志页只显示 EasyTier 相关日志，过滤、行数和滚动行为使用标准组件行为。
  - 在 OpenWrt 23.05+ 验证 `LogreadBox` 展示内容与系统日志一致，不测试低版本回退。
- **国际化与样式**
  - 在英文和简体中文之间切换，确认菜单、tab、字段、错误提示全部翻译。
  - CLI 输出表头不随语言变化。
  - 桌面和窄屏下表格可横向滚动，不出现自定义视觉元素。

### 9.2 构建与兼容性

- 使用当前 CI 的 22.03.7 和 SNAPSHOT SDK 构建，检查 IPK/APK 中的文件路径和权限。
- 检查 Makefile 不再依赖 `luci-compat`，不再安装 `luasrc` 和 HTM 模板。
- 检查 `ucode` 脚本在目标版本可执行，ACL 在 LuCI 重新登录后生效。
- 在 23.05+ 验证 `LogreadBox` 组件可用，并检查 25.12/SNAPSHOT 的 LuCI 样式兼容性。

### 9.3 与需求的对应验收

| 需求 | 验收方式 |
| --- | --- |
| 使用新 LuCI 框架 | 页面全部位于 `htdocs/luci-static/resources/view/`，无 `luasrc`、CBI、HTM 和 `luci-compat` |
| 状态、配置、日志三个 tab | 菜单注册三个标准 LuCI 页面并可正常进入 |
| 状态页上下两部分 | 上半部分只有运行状态和版本；下半部分六个命令按需请求，原始列不增删 |
| 配置页两个 tab | 只有常规/高级，无启动方式；core 选项和保留的 OpenWrt 集成项经过分组和校验 |
| 保留自动防火墙、访问控制、连通性检查 | 三项在高级页可配置；防火墙/转发规则可幂等增删并清理，连通性检查只重启 core；旧配置迁移保留 |
| 日志页 | 日志进入系统日志，直接使用 LuCI 通用日志组件（最低 23.05） |
| OpenWrt 风格 | 无自定义主题，只使用标准组件和必要溢出处理 |
| 版本 2.7.2 | 全部版本定义和命令基线统一到 2.7.2 |
| 英文/简体中文 | 应用内所有界面文案可切换，CLI 输出不翻译 |

## 10. 主要风险与处理

1. **2.7.2 配置项与 TOML 字段不完全同名**：先完成逐项映射和 `--check-config` 测试，不凭旧版 init 脚本猜测参数。
2. **裸子命令输出可能随版本变化**：固定使用 2.7.2，并用原始输出回归测试；不做 JSON 字段重建，避免列差异。
3. **`vpn-portal` 输出不是普通表格**：按文本块原样显示，不强行套表格组件。
4. **日志页最低版本要求**：`LogreadBox` 自 23.05 起提供，按约定不为低版本做回退，需在支持的版本上验证组件可用性。
5. **procd 日志 tag 不确定**：阶段 0 实机确认系统日志中的实际 tag，并据此配置 `LogreadBox` 过滤参数；不引入自定义日志界面。
6. **RPC 地址与运行实例不一致**：服务启动时写入实际 RPC 地址，状态查询读取运行值；避免随机端口导致全部 CLI 命令失败。
7. **路由器内存和输出大小限制**：六个命令串行按需执行，设置超时和输出上限，不缓存大结果。
8. **保留的 OpenWrt 集成功能副作用**：自动防火墙会修改全局 `firewall`/`network` UCI，必须只管理 EasyTier 自有段、幂等同步并可靠清理；连通性检查使用独立 watchdog，状态必须看 `core` 实例，重启不能递归调用整个服务。
9. **监听器到防火墙端口映射**：`listeners` 支持端口、协议端口对和 URL，解析规则必须与 2.7.2 一致；只放行明确监听端口，不扩展到 RPC、SOCKS5、VPN Portal。
10. **旧配置字段行为变化**：迁移时保留新增的集成字段并备份旧配置，旧版启动模式相关字段不再生效。
