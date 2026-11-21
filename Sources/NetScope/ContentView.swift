import SwiftUI
import Charts
import NetScopeCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 25)).foregroundStyle(Palette.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("NetScope").font(.system(size: 19, weight: .semibold))
                        Text(T("Network tools")).font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                }.padding(20)
                List(selection: Binding(get: { Optional(model.workspace) }, set: { if let value = $0 { model.workspace = value } })) {
                    ForEach(Workspace.allCases) { workspace in
                        Label(T(workspace.rawValue), systemImage: workspace.icon).tag(workspace)
                    }
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
                VStack(alignment: .leading, spacing: 9) {
                    Label(T(model.demo ? T("演示模式") : T("本地工作模式")), systemImage: model.demo ? "sparkles" : "lock.shield")
                        .font(.system(size: 11, weight: .medium))
                    Text(T("数据留在你的 Mac\n无需账号 · MIT 开源")).font(.system(size: 10)).foregroundStyle(Palette.muted)
                    Text("v\(model.appVersion)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }.navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(T(model.workspace.rawValue)).font(.system(size: 26, weight: .semibold))
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                }
                if model.demo {
                    HStack {
                        Label(T("演示数据 · 此页内容为示例"), systemImage: "sparkles").foregroundStyle(.orange)
                        Spacer(); Button(T("使用真实扫描")) { model.useLiveData() }
                    }.font(.system(size: 11)).padding(12).netScopePanel()
                }
                if let message = model.message {
                    HStack(alignment: .top) {
                        Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                        Text(T(message)).font(.system(size: 12)).textSelection(.enabled)
                        Spacer(); Button { model.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }.padding(12).netScopePanel()
                }
                switch model.workspace {
                case .lan: LANView()
                case .wifi: WiFiView()
                case .telnet: TelnetView(session: model.telnet)
                case .browser: ManagementBrowserView(browser: model.browser)
                case .settings: SettingsView()
                }
            }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    Palette.background
                    if Palette.theme == .miku {
                        LinearGradient(colors: [Palette.accent.opacity(0.07), .clear, Palette.secondaryAccent.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .navigationTitle("NetScope")
                .toolbar {
                    ToolbarItemGroup(placement: .automatic) { AppearanceMenus() }
                    ToolbarItem(placement: .primaryAction) {
                        if model.workspace == .lan || model.workspace == .wifi {
                            Menu {
                                Button(T("导出 CSV")) { model.export(json: false) }
                                Button(T("导出 JSON")) { model.export(json: true) }
                            } label: { Label(T("导出"), systemImage: "square.and.arrow.up") }
                                .disabled(model.workspace == .lan ? model.filteredDevices.isEmpty : model.filteredNetworks.isEmpty)
                        }
                    }
                }
        }.navigationSplitViewStyle(.balanced).tint(Palette.accent)
            // An inspector embedded below the page header creates a second native
            // toolbar backdrop over the content on macOS 27. Attach it to the window.
            .inspector(isPresented: Binding(get: { model.workspace == .wifi && model.showWiFiInspector },
                                           set: { model.showWiFiInspector = $0 })) {
                if let network = model.pickedNetwork { WiFiInspector(network: network) }
                else { EmptyState(icon: "wifi", title: T("Select an access point"), note: T("Select a row or spectrum legend to inspect its radio details.")) }
            }
            .inspectorColumnWidth(min: 270, ideal: 300, max: 370)
            .onChange(of: model.workspace) { _, _ in model.search = "" }
    }
    private var subtitle: String {
        switch model.workspace {
        case .lan: return T("发现网络设备，查看地址、响应延迟与常用服务。")
        case .wifi: return T("Channels, signal strength, bandwidth and nearby wireless networks.")
        case .telnet: return T("连接路由器、救援环境与网络设备，输入命令并查看回显。")
        case .browser: return T("在应用内访问路由器、AP 与设备的 Web 管理页面。")
        case .settings: return T("扫描偏好、厂商数据库与系统权限。")
        }
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let note: String
    let icon: String
    var color: Color = Palette.accent
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(T(title)).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(value).font(.system(size: 27, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(T(note)).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(color).padding(9)
                .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
    }
}

struct SearchBox: View {
    @Binding var text: String
    var prompt: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12))
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted) }.buttonStyle(.plain) }
        }.padding(9).frame(width: 235).background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let note: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 31, weight: .light)).foregroundStyle(Palette.accent.opacity(0.7))
            Text(T(title)).font(.system(size: 15, weight: .medium))
            Text(T(note)).font(.system(size: 12)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DetailField: View {
    let title: String
    let value: String
    var mono = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(T(title)).font(.system(size: 10)).foregroundStyle(Palette.muted)
            Text(value).font(.system(size: 12, weight: .medium, design: mono ? .monospaced : .default)).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LANView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                MetricCard(title: T("响应设备"), value: "\(model.devices.count)", note: T("台"), icon: "desktopcomputer")
                MetricCard(title: T("扫描进度"), value: model.total == 0 ? "—" : "\(Int(Double(model.completed) / Double(model.total) * 100))%", note: model.total > 0 ? "\(model.completed)/\(model.total)" : T("未开始"), icon: "scope")
                MetricCard(title: T("提供 TCP 服务"), value: "\(model.devices.filter { !$0.openPorts.isEmpty }.count)", note: T("台"), icon: "server.rack", color: .blue)
                MetricCard(title: T("已识别主机名"), value: "\(model.devices.filter { $0.hostname != nil }.count)", note: T("台"), icon: "tag", color: .purple)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Palette.accent)
                    TextField(T("192.168.1.0/24 或起始 IP-结束 IP"), text: $model.rangeText)
                        .font(.system(size: 14, design: .monospaced)).textFieldStyle(.plain)
                        .padding(10).background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
                        .disabled(model.lanBusy).onSubmit { model.scanLAN() }
                    Menu {
                        ForEach(model.interfaces) { interface in
                            Button("\(interface.name) · \(interface.address.description) · /\(interface.prefix)") { model.rangeText = interface.cidr }
                        }
                        Divider()
                        Button(T("刷新接口")) { model.refreshInterfaces() }
                    } label: { Label(T("本机网段"), systemImage: "arrow.down.circle") }.disabled(model.lanBusy || model.demo)
                    if model.lanBusy {
                        Button { model.stopLAN() } label: { Label(T("停止"), systemImage: "stop.fill").frame(width: 76) }.buttonStyle(.bordered)
                    } else {
                        Button { model.scanLAN() } label: { Label(model.demo ? T("真实扫描") : T("开始扫描"), systemImage: "play.fill").frame(width: 88) }.buttonStyle(.borderedProminent)
                    }
                }
                HStack {
                    Text(T(model.lanStatus)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Spacer()
                    Text(T("CIDR / IP 范围 · 最多 4096 地址")).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                if model.lanBusy { ProgressView(value: Double(model.completed), total: Double(max(1, model.total))).tint(Palette.accent) }
            }.padding(14).background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
            if model.automaticMACRestricted {
                Text(T(NetworkTopologyAccess.restrictionMessage))
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 0) {
                HStack {
                    Text(T("设备列表")).font(.system(size: 13, weight: .semibold))
                    Text("\(model.filteredDevices.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(Palette.accent.opacity(0.08), in: Capsule())
                    Button(T("Import MAC mappings")) { model.importMACMappings() }
                        .disabled(model.lanBusy || model.devices.isEmpty)
                        .help(T("Import IP,MAC CSV columns or macOS/Windows ARP text. Only matching scanned IPs are updated; device presence is not inferred."))
                    Spacer()
                    SearchBox(text: $model.search, prompt: T("搜索 IP、名称、MAC、厂商"))
                }.padding(13)
                Divider().overlay(Palette.line)
                if model.devices.isEmpty {
                    EmptyState(icon: "network", title: model.lanBusy ? T("正在发现设备") : model.total > 0 ? T("没有发现响应设备") : T("从你的网段开始"),
                               note: model.lanBusy ? T("扫描结果会逐条出现在这里。") : T("选择本机网段或输入地址范围，然后开始扫描。\n无响应不代表设备离线；MAC 仅在同一二层网络可获取。"))
                } else {
                    Table(model.filteredDevices, selection: $model.selectedDevice) {
                        TableColumn(T("IP 地址")) { d in Text(d.ip).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.accent) }.width(min: 108, ideal: 126)
                        TableColumn(T("主机名")) { d in Text(d.hostname ?? "—").font(.system(size: 12)).lineLimit(1) }.width(min: 110, ideal: 155)
                        TableColumn(T("类型")) { d in Text(T(model.deviceRole(d))).font(.system(size: 10)).foregroundStyle(model.deviceRole(d) == "设备" ? Palette.muted : Palette.accent).lineLimit(1).help(T(model.deviceRole(d))) }.width(min: 65, ideal: 90)
                        TableColumn(T("MAC 地址")) { d in Text(d.mac ?? "—").font(.system(size: 11, design: .monospaced)) }.width(min: 132, ideal: 140)
                        TableColumn(T("厂商 / OUI")) { d in Text(d.vendor.map(T) ?? "—").font(.system(size: 11)).lineLimit(1).help(d.vendor ?? T("请在设置中更新或导入 IEEE 厂商库")) }.width(min: 110, ideal: 180)
                        TableColumn(T("延迟")) { d in Text(d.latency.map { String(format: "%.1f ms", $0) } ?? "—").font(.system(size: 11, design: .monospaced)) }.width(70)
                        TableColumn(T("开放 TCP 端口")) { d in Text(d.serviceLabels.isEmpty ? "—" : d.serviceLabels).font(.system(size: 11)).lineLimit(1).help(d.serviceLabels) }.width(min: 135, ideal: 210)
                    }.tableStyle(.inset(alternatesRowBackgrounds: true))
                }
            }.background(Palette.panel, in: RoundedRectangle(cornerRadius: 12)).clipShape(RoundedRectangle(cornerRadius: 12))
            if let device = model.pickedDevice {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label(device.hostname ?? device.ip, systemImage: "desktopcomputer").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(T("本次扫描有响应")).font(.system(size: 10)).foregroundStyle(Palette.accent)
                        Button(T("复制 IP")) { model.copy(device.ip) }.buttonStyle(.borderless).font(.system(size: 11))
                        Button("Telnet") { model.openTelnet(device) }.font(.system(size: 11))
                        Button(model.deviceRole(device) == "设备" ? T("打开网页") : T("管理网页")) { model.openDeviceWeb(device) }.font(.system(size: 11))
                        Button(model.deviceRole(device).contains("确认") ? T("取消 AP 标记") : T("确认 AP / 路由器")) { model.confirmAP(device) }.font(.system(size: 10))
                    }
                    HStack(alignment: .top, spacing: 22) {
                        DetailField(title: T("发现依据"), value: device.evidence.joined(separator: " + "))
                        DetailField(title: T("设备代码 / MAC"), value: device.mac ?? "—", mono: true)
                        DetailField(title: T("MAC source"), value: device.macSource.map(T) ?? "—")
                        DetailField(title: T("开放 TCP 服务"), value: device.serviceLabels.isEmpty ? T("未发现") : device.serviceLabels)
                        DetailField(title: T("最后响应"), value: device.lastSeen.formatted(date: .omitted, time: .standard))
                    }
                }.padding(16).background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
            }
            Text(T("服务名称依据端口惯例标注，未进行协议指纹识别。扫描结果仅说明探测期间的响应情况。"))
                .font(.system(size: 10)).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
            if let status = model.macImportStatus {
                Text(T(status)).font(.system(size: 11)).foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AppearanceSettings()
                settingsCard(T("扫描偏好"), icon: "scope") {
                    Toggle(T("TCP 辅助发现与常用端口检测"), isOn: $model.scanPorts)
                    Text(T("探测 22、23、80、443、445、548、3389、8080。连接成功或明确拒绝均可证明设备响应；仅成功连接计入开放端口。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Toggle(T("查询反向 DNS 主机名"), isOn: $model.resolveNames)
                    HStack {
                        Text(T("并发地址数"))
                        Spacer()
                        Picker(T("并发地址数"), selection: $model.concurrency) {
                            Text(T("16 · 温和")).tag(16); Text(T("32 · 默认")).tag(32); Text(T("64 · 快速")).tag(64)
                        }.labelsHidden().frame(width: 150)
                    }
                    Text(T("单次最多 4096 个 IPv4 地址。支持 CIDR、完整起止范围与单个 IP；/31、/32 保留全部地址。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                settingsCard(T("IEEE 厂商数据库"), icon: "building.2") {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(T(model.vendorStatus)).font(.system(size: 13))
                            Text(T("MA-L /24、MA-M /28、MA-S /36 · 按最长前缀匹配")).font(.system(size: 11)).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if model.vendorBusy { ProgressView().controlSize(.small) }
                        Button(T("导入 IEEE CSV")) { model.importVendors() }.disabled(model.vendorBusy)
                        Button(T("更新厂商库")) { model.updateVendors() }.buttonStyle(.borderedProminent).disabled(model.vendorBusy)
                    }
                    Text(T("首次使用可点击更新，或离线导入 IEEE CSV。只有更新时访问 IEEE；扫描数据不会上传。随机 MAC 不推断厂商。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Link("IEEE Registration Authority", destination: URL(string: "https://standards.ieee.org/products-programs/regauth/")!).font(.system(size: 11))
                }
                settingsCard(T("无线权限与数据范围"), icon: "location") {
                    HStack {
                        Text(F("定位权限：%@", T(model.locationLabel)))
                        Spacer()
                        if model.locationRequestInFlight { ProgressView().controlSize(.small) }
                        Button(T("请求定位授权")) { model.requestLocationAuthorization() }
                            .disabled(model.demo || model.locationRequestInFlight || model.locationAuthorized || model.locationStatus == .denied || model.locationStatus == .restricted || model.locationServicesEnabled == false)
                        Button(T("打开定位设置")) { model.openLocationSettings() }
                    }
                    Text(T("macOS 将 SSID、BSSID 与国别信息置于定位权限下。请求会在应用前台发起，收到授权结果后立即停止定位；不记录坐标。关闭系统定位服务、拒绝授权和请求未被接受会分别提示。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    HStack {
                        Text(F("当前应用：NetScope %@", model.appVersion)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                        Spacer()
                        Button(T("复制定位诊断信息")) { model.copyLocationDiagnostics() }.font(.system(size: 11))
                    }
                    Text(T("6 GHz 需要网卡、系统和地区支持。支持的频段不会通过信道号猜测；无法获取的数据显示 —。信道图展示主信道 AP 分布，不测量频谱或空口占用率。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Text(F("接口：%@　系统报告的可用频段：%@", model.interfaceName, model.supportedBands.sorted { $0.rawValue < $1.rawValue }.map(\.rawValue).joined(separator: " / ").isEmpty ? T("扫描后显示") : model.supportedBands.sorted { $0.rawValue < $1.rawValue }.map(\.rawValue).joined(separator: " / ")))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                settingsCard(T("使用说明"), icon: "info.circle") {
                    Text(T("⌘R 扫描当前页面　·　⌘. 停止　·　⌘E 导出 CSV")).font(.system(size: 12, design: .monospaced))
                    Text(T("响应设备列表结合 ICMP 与 TCP。防火墙可能阻止所有探测；无响应不等于离线。MAC 来自 ARP 表，跨路由网段通常无法取得。服务名称仅由端口惯例标注。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Text(T("Wi-Fi 扫描由系统执行，点击停止后会等待系统调用结束并丢弃本次结果。定位或本地网络权限受系统管理，可在隐私与安全性中调整。"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    HStack {
                        Text("NetScope \(model.appVersion) · SwiftUI / CoreWLAN · MIT License").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        Spacer()
                        Button(model.demo ? T("使用真实数据") : T("查看演示数据")) { if model.demo { model.useLiveData() } else { model.loadDemo() } }
                            .disabled(model.lanBusy || model.wifiBusy)
                    }
                }
            }.padding(.bottom, 12)
        }.netScopeScrollEdges()
    }
    private func settingsCard<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.accent)
            content()
        }.font(.system(size: 12)).padding(19).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}
