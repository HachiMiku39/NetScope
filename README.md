# NetScope · 网镜

一个开源 macOS 原生网络工具：扫描 IPv4 网段，分析附近 2.4 / 5 / 6 GHz Wi-Fi，通过 Telnet 控制台和内建浏览器访问网络设备。使用 SwiftUI、Charts、CoreWLAN、Network.framework 与 WebKit，MIT 许可，无第三方运行时依赖。

## 下载 NetScope 0.4.4

支持 macOS 14 或更新版本，提供 Apple Silicon 和 Intel 通用安装包。[GitHub Releases](https://github.com/HachiMiku39/NetScope/releases/tag/v0.4.4)

- 无线自动刷新可选 10、30、60 秒，默认 30 秒。在后台、窗口不可见或离开无线页面时暂停。
- 减少无线图表的重复计算。网段扫描分批更新进度并复用 TCP 调度队列。
- 厂商库逐行解析 CSV，修正部分 IEEE MA-M 条目的读取。内建浏览器首次使用时才启动 WebKit。

## macOS 27 的 MAC 读取与导入

macOS 27 对网络拓扑数据增加了隐私限制：未获授权的应用及其子进程可能读到空 ARP 表，本机接口也可能返回占位 MAC。自动读取需要 `com.apple.developer.networking.topology-observation` 与有效 Apple 开发者签名、授权描述文件，单独添加 entitlement 或本地 ad-hoc 签名不能获得权限。依据：[Apple DTS](https://developer.apple.com/forums/thread/841958)。这与目标是否响应、厂商库是否已加载是独立问题。

本地签名版会明确提示该限制。先完成网段扫描，再点 **Import MAC mappings**，选择 UTF-8 CSV 或 ARP 文本（小于 8 MB）。支持 `IP,MAC` 列、macOS 的 `arp -an` 输出和 Windows 的 `arp -a` 输出。也可使用从路由器导出的 IP/MAC CSV。文件中重复 IP 对应不同 MAC 时会拒绝导入，避免混淆不同接口或网段。

只补全当前扫描中 IP 匹配的设备，不把导入行当作在线设备；导入文件中的 Vendor 列不作为厂商依据，厂商始终由本机 IEEE OUI 库匹配。来源显示为 **Imported mapping**，CSV / JSON 一并保留来源。数据仅保存在当前结果内，下次扫描会清除；应使用当前网段、最近生成的文件。

CSV 格式示例（示例地址，需要替换成真实映射）：

```csv
IP,MAC
192.0.2.1,00:11:22:33:44:55
```

如果准备签名版本，在 Apple 开发者账户为应用启用 Network Topology Observation，生成匹配应用标识的 macOS 描述文件后，可使用：

```sh
NETSCOPE_SIGN_IDENTITY='Apple Development: ...' NETSCOPE_PROVISIONING_PROFILE='/path/to/profile.provisionprofile' ./scripts/build-app.sh --universal
```

构建脚本会检查描述文件的能力、平台、有效期及应用标识，再嵌入并签名。默认仍是本地 ad-hoc 构建，支持导入映射；当前本机没有可用签名身份，未验证带授权描述文件的实际签名／读取。

## 外观与语言

使用原生 macOS 侧栏、工具栏和检查器。提供 Day（日间）、Night（夜间）、Miku（青绿与粉色）三套主题；macOS 26 / 27 使用 Liquid Glass 控件，macOS 14 / 15 使用自适应材质，并遵循系统“降低透明度”设置。

**默认英语**。可在工具栏或 Settings 中即时切换英语、简体中文、繁体中文、日语、韩语、德语、法语、西班牙语、巴西葡萄牙语。主题和语言偏好保存在本机。SSID、主机名和设备原始输出不会被翻译。

权限对话框的标题及“允许／拒绝”按钮由 macOS 提供，可能采用系统服务的语言；应用内语言选项无法强制改写这些系统控件。NetScope 的用途说明已提供九种语言资源；切换语言后，部分系统本地化文字需重新打开应用才会刷新。

## 运行

要求 **macOS 14 或更高版本**。解压随附的 `NetScope-0.4.4-macOS-universal.zip`，将 `NetScope.app` 放入“应用程序”后打开。建议使用本地目录，避免云盘给应用包添加额外属性。预编译包使用本地 ad-hoc 签名，尚未进行 Apple 公证；通过互联网分发后，如系统拦截，可按 macOS 的“隐私与安全性 → 仍要打开”流程操作。

1. 在“网段扫描”中选择本机接口，或输入 `192.168.1.0/24`、`192.168.1.10-192.168.1.80`、单个 IPv4 地址。
2. 点击开始扫描。结果分批出现，可停止并保留已发现的设备。
3. 在“无线分析”中点击“请求定位授权”，保持应用在前台，在系统弹窗中完成选择；授权后点击扫描 Wi-Fi。直接点击扫描也会请求授权。如果系统请求本地网络访问，也需要允许。
4. 在“设置与说明”中更新 IEEE 厂商库，也可导入 IEEE UTF-8 CSV。
5. 导出菜单保存**当前筛选结果**为 CSV 或 JSON。CSV 包含 UTF-8 BOM，兼容中文，防止设备名称被电子表格当作公式执行。
6. 选中设备后点击“Telnet”或“管理网页”，也可以在左侧“Telnet 控制台”“网页管理”中手动输入地址。

快捷键：`⌘R` 扫描当前页，`⌘.` 停止，`⌘E` 导出 CSV。

## 功能

### IPv4 扫描

- 支持 CIDR、完整起止范围和单个 IP，单次最多 4096 个地址。
- CIDR 自动规范为网段；普通网段排除网络/广播地址，`/31`、`/32` 保留全部地址。
- 可选 16 / 32 / 64 个地址并发；每个地址 ICMP 单次探测，默认检查 TCP 22、23、80、443、445、548、3389、8080。
- ICMP 应答、TCP 成功连接或明确的连接拒绝用于发现响应设备；仅连接成功的端口计为开放。
- 展示 IP、反向 DNS 主机名、MAC、OUI 厂商、ICMP RTT、开放端口、发现依据、最后响应时间。
- 各探测有限时，取消会结束子进程和 TCP 连接。不以历史 ARP 缓存单独判定设备在线。

### 无线分析

- 展示 SSID、BSSID（接入点设备代码）、频段、主信道、带宽、主信道频率、RSSI、噪声、SNR、AP 广播国别、安全方式、PHY 制式、Beacon 间隔。
- **AP TX（dBm）**：读取有效 TPC Report（元素 35）中 AP 报告的管理帧发射功率，无需先连接。与 RSSI、法规上限、本机网卡发射功率分开显示；缺失保持未知，CSV / JSON 保留该字段，CSV 另注明 TPC Report 来源。不能视为 AP 所有数据帧的实时功率或实际 RF 测量。未取得报告时可从路由器管理端查询；详情提供 OpenWrt 的 `iw dev` 只读查询命令，需用户登录路由器后自行执行。
- 有 WPS 广播信息时，解析厂商、型号、设备名称；不根据 OUI 臆测精确型号。
- 三个频段独立查看：Coverage 显示各信道与 AP 广播频宽的重叠数量，按频宽着色；Signal 用柱形显示每个主信道最强 AP 的 RSSI；Spectrum 以信道为 x 轴、dBm 为 y 轴绘制每个 AP 的估算包络；AP load 显示 AP 的 BSS Load 广播值。
- 全部图表保留完整信道，包括没有 SSID 或 AP 的信道；5 / 6 GHz 可横向滚动。标准显示计划取跨地区信道合集，并补入网卡报告和实际观测的信道，不代表它们在当地全部可用。
- 包含隐藏 SSID 的 AP，以 BSSID 标识；空 SSID 与因系统未提供而不可读取的 SSID 分别标注，无法从空广播恢复真实隐藏名称。
- 显示和筛选 20 / 40 / 80 / 160 / 320 MHz，解析 HT / VHT / HE / EHT Operation 中的中心信道。80+80 MHz 分段绘制；EHT 禁用子信道保留空隙。320 MHz 依赖可读取的 EHT 信息，缺少中心信息时不会把主信道冒充宽带中心。
- 标识当前连接 AP，记录每个 BSSID 最近 60 次信号样本。自动刷新需手动开启，可选 10、30、60 秒，默认 30 秒。切换应用、最小化窗口或离开无线页面时暂停，回到前台无线页面后恢复。
- 直接采用 CoreWLAN 返回的频段，必要时解析 HE Operation 的 6 GHz 信息，**不通过信道号猜测频段**。
- 厂商匹配支持 IEEE MA-L /24、MA-M /28、MA-S /36，使用最长前缀；本地管理 / 随机 MAC 单独标注。
- 提供明确标记的演示模式。退出演示会清空示例，真实扫描从空列表开始。

### Telnet 与 OpenWrt

- 内建 TCP Telnet 客户端，支持自定义地址与端口、连接/断开、逐行发送、远端回显、隐藏输入、本地回显、Ctrl+C / Ctrl+D / Esc。
- 支持分包 IAC 协商、Echo、Suppress Go Ahead、Terminal Type（DUMB）、NVT 换行和分包 UTF-8 中文输出。输出以纯文本显示，过滤 ANSI / OSC 控制序列。
- 粘贴先进入输入框，点击发送才执行。输出只在内存中保留，超过上限截断旧内容；不保存密码或命令历史到文件。隐藏输入只隐藏本地输入，不阻止设备在输出中回显。
- Telnet 是明文的行模式连接，适合登录、命令、日志以及设备已开放的救援入口。vi / top 等完整终端交互可通过“SSH 打开系统终端”进入 macOS Terminal。
- 当前 OpenWrt 通常使用 SSH，Telnet 并非默认服务。应用提供访问和手动操作入口；刷机仍由用户依据设备型号和固件要求，在命令行或管理网页中进行。应用不会自动执行 sysupgrade、mtd 或重启命令。

### 内建网页管理

- WebKit 浏览器支持 HTTP / HTTPS、自定义端口、后退/前进、刷新/停止、网页登录表单、HTTP Basic / Digest 认证、JavaScript 对话框和文件选择，可用于访问 LuCI 等管理页。
- 设备入口优先使用已发现的 80、443、8080 端口；没有发现服务时先打开 HTTP 地址，地址栏可自行修改。支持在系统浏览器中打开当前地址。
- 设备类型显示“当前网关”、MAC 与 Wi-Fi BSSID 精确匹配的 AP，以及用户手动确认的 AP / 路由器。网关标识不代表它一定具有无线 AP 功能；不按厂商或端口猜测设备身份。
- 无线详情仅在 BSSID 对应已扫描设备的 MAC 时打开其 IP；当前连接 AP 还可以访问当前网关。仅扫描到附近 SSID / BSSID 无法确定其管理 IP。
- 会话使用非持久 WebKit 数据存储，Cookie 和认证不落盘。HTTP 用于兼容本地设备；HTTPS 使用系统证书校验。证书异常时可由用户转到系统浏览器处理。
- 文件选择由用户完成；后续提交、上传固件、刷写和重启仍由设备管理页面控制。

### 定位授权修复

0.1.1 起增加明确的授权入口、前台请求、定位 entitlement、全局开关检查、超时提示和诊断信息。首次请求会短暂启动定位服务以触发系统流程，在收到决定后停止；无线扫描不等待定位坐标。若权限已拒绝，使用“打开定位设置”调整后返回应用；若仍没有弹窗，可在设置页复制诊断信息。诊断不包含经纬度、SSID 或 BSSID。

## 数据边界

- **6 GHz 是条件支持**：需要无线网卡、macOS 和地区支持，同时附近有可见 AP。没有扫描结果不代表附近不存在该频段。最新 SDK 的 `CWChannelBand` 包含 6 GHz，但旧版本公开文档可能未列出该枚举值；代码按原始频段值识别，并提供 HE Operation 回退。
- **定位权限**：macOS 将 SSID、BSSID、国别信息放在定位权限下。应用包含用途说明，由前台 `.app` 请求授权；不存储经纬度，不绕过权限。
- **国别**：来自接入点广播，不能用于判断设备产地、实际地理位置或当地频谱合规性。
- **图表**：频谱为根据 AP RSSI 与广播频宽绘制的估算包络，不能替代频谱仪。Coverage 表示宽带重叠数量；AP load 是 AP 报告的利用率，不是本机的空口占用测量。未广播负载显示 `—`，不能当作 0。无法测量非 Wi-Fi 干扰或实际吞吐量。
- **缺失字段**：显示 `—`；RSSI/噪声的无效值不用于 SNR。CoreWLAN 公开宽度枚举只有 20 / 40 / 80 / 160 MHz；320 MHz 从有效 EHT Operation 中读取，80+80 MHz 从分段中心信息读取。宽度或中心缺失时保持未知，不自行补造。
- **设备发现**：防火墙、休眠、隔离网络等可能让设备完全不响应；“没有发现”不等于“离线”。MAC 来自 ARP 表，只能用于同一二层网络的 IPv4 邻居，跨路由范围通常拿不到 MAC。
- **端口名称**：按惯例标注 SSH / HTTP / SMB 等，不保证该端口实际运行此协议。没有对服务进行登录、漏洞探测或协议指纹识别。
- **系统 Wi-Fi 调用**：CoreWLAN 的扫描是阻塞调用，无法在中途取消。界面保持响应；点击停止后等待调用结束，丢弃本次新结果，保留上次结果。

## 隐私与缓存

扫描由本机执行，结果和信号历史在内存中；仅由用户导出时写入文件。没有账号、遥测或扫描数据的云端上传。Telnet、浏览器会向用户选择的目标设备发送连接、输入或页面请求；网页文件提交由用户操作。

点击“更新厂商库”时访问 `standards-oui.ieee.org` 下载三个公开数据库，不附带扫描数据。数据库缓存在 `~/Library/Application Support/NetScope/Vendors/`。默认不联网更新；也可离线导入含 `Assignment` 和 `Organization Name` 列的 IEEE CSV。厂商库不随 MIT 源码重新授权，原始数据以 IEEE 的使用条款为准。

应用不启用 App Sandbox，因此可以调用系统 ping / arp；常规扫描子进程以固定路径及独立 argv 启动，不需要 root。签名包含用户选择文件的读写 entitlement，用于原生文件面板；导出和导入采用异步附属面板。

## 构建与测试

构建要求 **Swift 6.2+ 和 macOS 26+ SDK**（Xcode 26+ 或兼容的 Command Line Tools），以 Swift 5 语言模式编译应用。运行 XCTest 需要完整 Xcode，测试脚本会优先使用已安装的 Xcode，但不修改全局工具选择。直接在 Xcode 中打开 `Package.swift` 可编辑源码；无线权限测试建议使用打包后的 `.app`。

```sh
./scripts/test.sh
./scripts/build-app.sh
open dist/NetScope.app
```

构建 Intel + Apple Silicon 通用包：

```sh
./scripts/build-app.sh --universal
```

可指定外部临时目录和产物目录，不把构建缓存放入源码：

```sh
NETSCOPE_BUILD_ROOT=/tmp/netscope-build NETSCOPE_DESTINATION=/tmp/netscope-dist ./scripts/build-app.sh --universal
```

演示模式仅用于界面检查：

```sh
open dist/NetScope.app --args --demo
```

测试覆盖 IPv4 边界及超大范围拒绝、无线 TLV 截断、WPS 分片、HE 6 GHz 可选字段、频率换算、OUI 最长前缀、CSV 转义与公式保护、缺失字段导出、ARP/RTT 解析、子进程超时/取消、回环 TCP 开放/拒绝与单地址扫描、定位请求状态，以及 Telnet 分包协商/中文/控制序列和管理地址校验。

## 项目结构

```text
Sources/NetScopeCore/     数据模型、IPv4、扫描、广播解析、OUI、导出
Sources/NetScope/         SwiftUI 界面、权限与状态管理
Tests/NetScopeCoreTests/  核心测试与回环集成测试
Resources/Info.plist      应用标识及隐私用途说明
scripts/                 测试、打包、生成原生图标
```

## 实现依据

- [Linux：TPC Report 字段](https://github.com/torvalds/linux/blob/master/include/linux/ieee80211.h)、[hostap：TPC Report 元素定义](https://w1.fi/wpa_supplicant/devel/ieee802__11__defs_8h_source.html)

- [Apple：Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- [Linux：EHT Operation 布局](https://github.com/torvalds/linux/blob/master/include/linux/ieee80211-eht.h)、[HE Operation 布局](https://github.com/torvalds/linux/blob/master/include/linux/ieee80211-he.h)、[中心信道处理](https://github.com/torvalds/linux/blob/master/net/mac80211/util.c)
- [Apple：CWNetwork](https://developer.apple.com/documentation/corewlan/cwnetwork)
- [Apple：Wi-Fi 扫描方法](https://developer.apple.com/documentation/corewlan/cwinterface/scanfornetworks(withname:))
- [Apple DTS：SSID / BSSID 定位权限](https://developer.apple.com/forums/thread/732431)
- 当前 macOS SDK：`CoreWLAN.framework/Headers/CoreWLANTypes.h`、`CWNetwork.h`（6 GHz 枚举与权限说明）
- [IEEE Registration Authority](https://standards.ieee.org/products-programs/regauth/)
- [Linux / hostap HE Operation 布局](https://chromium.googlesource.com/chromiumos/third_party/hostap/+/e7172e26d3ebe962150a2e579e40d3a69e8f7304/src/common/ieee802_11_defs.h)
- [FreeBSD WPS 属性定义](https://cgit.freebsd.org/src/tree/sys/net80211/ieee80211_wps.h)
- [Apple：前台定位授权请求](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestwheninuseauthorization())
- [RFC 854：Telnet](https://www.rfc-editor.org/info/rfc854/)、[RFC 857：Echo](https://www.rfc-editor.org/info/rfc857/)、[RFC 858：Suppress Go Ahead](https://www.rfc-editor.org/info/rfc858/)、[RFC 1091：Terminal Type](https://www.rfc-editor.org/info/rfc1091/)
- [OpenWrt：Failsafe / Factory Reset](https://openwrt.org/docs/guide-user/troubleshooting/failsafe_and_factory_reset)、[Sysupgrade](https://openwrt.org/docs/techref/sysupgrade)

验证记录见 `VALIDATION.md`。真实无线发现受用户授权、硬件和接入点环境影响。
