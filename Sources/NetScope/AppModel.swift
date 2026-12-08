import SwiftUI
import AppKit
import CoreLocation
import UniformTypeIdentifiers
import Combine
import NetScopeCore

enum Workspace: String, CaseIterable, Identifiable {
    case lan = "网段扫描", wifi = "无线分析", telnet = "Telnet 控制台", browser = "网页管理", settings = "设置与说明"
    var id: String { rawValue }
    var icon: String { switch self { case .lan: return "network"; case .wifi: return "wifi"; case .telnet: return "terminal"; case .browser: return "globe"; case .settings: return "slider.horizontal.3" } }
}

@MainActor final class AppModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var workspace: Workspace = .lan {
        didSet {
            guard oldValue != workspace else { return }
            cancelManagementLookup()
            updateAutoRefresh()
        }
    }
    @Published var rangeText = "192.168.1.0/24"
    @Published var interfaces = LocalInterface.all()
    @Published var devices: [LANDevice] = [] {
        didSet { deviceFilterCache = nil }
    }
    @Published var networks: [WiFiNetwork] = [] {
        didSet {
            wirelessDataRevision &+= 1
            networkFilterCache = nil
            accessPointMACCache = nil
        }
    }
    private(set) var wirelessDataRevision = 0
    @Published var selectedDevice: String?
    @Published var selectedNetwork: String? {
        didSet { if oldValue != selectedNetwork { cancelManagementLookup() } }
    }
    @Published var lanBusy = false
    @Published var wifiBusy = false
    @Published var completed = 0
    @Published var total = 0
    @Published var lanStatus = "准备就绪"
    @Published var wifiStatus = "等待扫描"
    @Published var message: String?
    @Published var search = "" {
        didSet {
            if oldValue != search {
                deviceFilterCache = nil
                networkFilterCache = nil
            }
        }
    }
    @Published var bandFilter = "全部" {
        didSet { if oldValue != bandFilter { networkFilterCache = nil } }
    }
    @Published var chartBand: WiFiBand = .two
    @Published var chartDisplay = "Coverage"
    @Published var supportedBands: Set<WiFiBand> = []
    @Published var supportedChannels: [WiFiBand: [Int]] = [:] {
        didSet { wirelessDataRevision &+= 1 }
    }
    @Published var showWiFiInspector = false
    @Published var widthFilter = "All" {
        didSet { if oldValue != widthFilter { networkFilterCache = nil } }
    }
    @Published var interfaceName = "—"
    @Published var wifiScannedAt: Date?
    @Published var history: [String: [SignalSample]] = [:]
    @Published private(set) var autoRefresh = false
    @Published private(set) var wifiRefreshInterval = WiFiRefreshInterval(rawValue:
        UserDefaults.standard.integer(forKey: "wifiRefreshInterval")) ?? .balanced
    @Published var resolveNames = true
    @Published var scanPorts = true
    @Published var concurrency = 32
    @Published var demo = false
    @Published var vendorBusy = false
    @Published var vendorCount = 0
    @Published var vendorStatus = "未加载厂商库"
    @Published var macImportStatus: String?
    var automaticMACRestricted: Bool { NetworkTopologyAccess.automaticMACRestricted }
    @Published var locationStatus: CLAuthorizationStatus = .notDetermined
    @Published var locationServicesEnabled: Bool?
    @Published private var wifiPermissionRequest: WiFiPermissionGate.Request?
    var locationRequestInFlight: Bool { wifiPermissionRequest != nil }
    var wifiScanPending: Bool { wifiPermissionRequest?.wantsScan == true }
    var canStopWiFi: Bool { wifiBusy || wifiScanPending || autoRefresh }
    @Published private var gatewayIP: String?
    @Published private var confirmedAPs = APConfirmations()
    @Published private(set) var resolvingManagementTarget = false
    let telnet = TelnetSession()
    let browser = ManagementBrowser()
    let appearance = AppAppearance.shared
    private var appearanceObserver: AnyCancellable?
    private let location = CLLocationManager()
    private var locationRequester: CLLocationManager?
    private var locationCheck: Task<Void, Never>?
    private var locationTimeout: Task<Void, Never>?
    private var wifiPermissionInterrupted = false
    private var visibilityObserver: AnyCancellable?
    private var automaticWiFiScan = false
    private var deviceFilterCache: [LANDevice]?
    private var networkFilterCache: (language: AppLanguage, networks: [WiFiNetwork])?
    private var accessPointMACCache: Set<String>?
    private var vendorDB = VendorDatabase()
    private var lanTask: Task<Void, Never>?
    private var wifiTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var lanRun = UUID()
    private var lastLANUpdate: ContinuousClock.Instant?
    private var pendingLANDevices: [LANDevice] = []
    private var managementLookup: Task<Void, Never>?
    private let vendorDirectory: URL

    override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        vendorDirectory = support.appendingPathComponent("NetScope/Vendors", isDirectory: true)
        super.init()
        appearanceObserver = appearance.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        appearance.applyAppearance()
        location.delegate = self
        locationStatus = location.authorizationStatus
        let visibilityChanges = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification, NSApplication.didUnhideNotification,
            NSWindow.didBecomeMainNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification]
        visibilityObserver = Publishers.MergeMany(visibilityChanges.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main).sink { [weak self] notification in
                guard let self else { return }
                if notification.name == NSApplication.didBecomeActiveNotification { self.refreshLocationAccess() }
                self.updateAutoRefresh()
        }
        refreshLocationAccess()
        if let first = interfaces.first { rangeText = first.cidr }
        for registry in VendorDatabase.registries {
            if let csv = try? String(contentsOf: vendorDirectory.appendingPathComponent("\(registry.name).csv"), encoding: .utf8) {
                try? vendorDB.load(csv: csv)
            }
        }
        if let csv = try? String(contentsOf: vendorDirectory.appendingPathComponent("import.csv"), encoding: .utf8) { try? vendorDB.load(csv: csv) }
        vendorCount = vendorDB.count
        if vendorCount > 0 { vendorStatus = M("本地缓存 · %@ 条", vendorCount.formatted()) }
        if CommandLine.arguments.contains("--demo") { loadDemo() }
    }

    var filteredDevices: [LANDevice] {
        if let deviceFilterCache { return deviceFilterCache }
        let items = devices.filter { search.isEmpty || [$0.ip, $0.hostname ?? "", $0.mac ?? "", $0.vendor ?? "", $0.serviceLabels].joined(separator: " ").localizedCaseInsensitiveContains(search) }
        let sorted = items.map { (device: $0, address: (try? IPv4($0.ip))?.value ?? 0) }
            .sorted { $0.address < $1.address }.map(\.device)
        deviceFilterCache = sorted
        return sorted
    }
    var filteredNetworks: [WiFiNetwork] {
        let language = appearance.language
        if let cached = networkFilterCache, cached.language == language { return cached.networks }
        let filtered = networks.filter { (bandFilter == "全部" || $0.band.rawValue == bandFilter) && (widthFilter == "All" || $0.widthLabel == widthFilter) &&
            (search.isEmpty || [$0.displayName, $0.bssid ?? "", $0.vendor ?? "", $0.country ?? "", $0.model ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(search)) }
            .sorted { ($0.rssi ?? -150) > ($1.rssi ?? -150) }
        networkFilterCache = (language, filtered)
        return filtered
    }
    var locationLabel: String {
        if locationServicesEnabled == false { return "系统定位服务已关闭" }
        if locationRequestInFlight { return "等待系统授权确认" }
        switch locationStatus { case .authorizedAlways, .authorizedWhenInUse: return "已授权"; case .denied: return "未授权"; case .restricted: return "受系统限制"; default: return "等待授权" }
    }
    var locationAuthorized: Bool { Self.authorization(from: locationStatus) == .authorized }
    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发构建" }
    var pickedDevice: LANDevice? { filteredDevices.first { $0.id == selectedDevice } }
    var pickedNetwork: WiFiNetwork? { filteredNetworks.first { $0.id == selectedNetwork } }
    func deviceRole(_ device: LANDevice) -> String {
        if confirmedAPs.contains(device) { return "AP / 路由器（确认）" }
        if let mac = device.mac.flatMap(VendorDatabase.normalizedMAC) {
            let bssids = accessPointMACCache ?? Set(networks.compactMap { $0.bssid.flatMap(VendorDatabase.normalizedMAC) })
            accessPointMACCache = bssids
            if bssids.contains(mac) { return "AP（BSSID 匹配）" }
        }
        if device.ip == gatewayIP || (demo && device.ip == "192.168.50.1") { return "当前网关" }
        return "设备"
    }
    func confirmAP(_ device: LANDevice) {
        guard let current = devices.first(where: { $0.id == device.id }) else { return }
        confirmedAPs.toggle(current)
    }
    func openTelnet(_ device: LANDevice) {
        workspace = .telnet
        if telnet.busy {
            message = "当前控制台已有会话，请先断开后再切换目标。"
        } else { telnet.host = device.ip; telnet.port = "23"; message = nil }
    }
    func openDeviceWeb(_ device: LANDevice) {
        workspace = .browser
        if device.openPorts.contains(80) { browser.load("http://\(device.ip)") }
        else if device.openPorts.contains(443) { browser.load("https://\(device.ip)") }
        else if device.openPorts.contains(8080) { browser.load("http://\(device.ip):8080") }
        else { browser.load("http://\(device.ip)") }
    }
    private func matchedDevice(for network: WiFiNetwork) -> LANDevice? {
        guard let bssid = network.bssid.flatMap(VendorDatabase.normalizedMAC) else { return nil }
        return devices.first { $0.mac.flatMap(VendorDatabase.normalizedMAC) == bssid }
    }

    func canManage(_ network: WiFiNetwork) -> Bool {
        matchedDevice(for: network) != nil || (!demo && locationAuthorized && network.connected && network.bssid != nil)
    }

    func openNetworkWeb(_ network: WiFiNetwork) {
        guard !wifiBusy, !resolvingManagementTarget else { return }
        if let device = matchedDevice(for: network) { openDeviceWeb(device); return }
        guard !demo, locationAuthorized, network.connected, let bssid = network.bssid else { return }
        let interface = interfaceName
        resolvingManagementTarget = true
        managementLookup = Task { [weak self] in
            let ip = await ManagementAddress.currentWiFiGateway(for: bssid, on: interface)
            guard !Task.isCancelled, let self else { return }
            self.managementLookup = nil
            self.resolvingManagementTarget = false
            guard self.workspace == .wifi, !self.demo, self.locationAuthorized, self.selectedNetwork == network.id,
                  self.interfaceName == interface else { return }
            guard let ip else {
                self.message = "The Wi-Fi gateway could not be verified. Scan again or enter the router address manually."
                return
            }
            // Use the revalidated address directly. LAN port results may describe an earlier network.
            self.workspace = .browser
            self.browser.load("http://\(ip)")
        }
    }

    private func cancelManagementLookup() {
        managementLookup?.cancel()
        managementLookup = nil
        if resolvingManagementTarget { resolvingManagementTarget = false }
    }

    func refreshInterfaces() {
        interfaces = LocalInterface.all()
        if let first = interfaces.first { rangeText = first.cidr }
    }
    func scanLAN() {
        guard !lanBusy else { return }
        guard !demo else { useLiveData(); return }
        do {
            let range = try IPv4Range(rangeText)
            let run = UUID(); lanRun = run
            lastLANUpdate = nil; pendingLANDevices.removeAll()
            confirmedAPs.beginScan(); gatewayIP = nil
            devices = []; selectedDevice = nil; completed = 0; total = range.count
            macImportStatus = nil
            message = nil; lanBusy = true; lanStatus = M("正在扫描 %@", range.label)
            let ports = scanPorts ? LANScanner.defaultPorts : []
            let names = resolveNames, workers = concurrency
            lanTask = Task { [weak self] in
                async let gateway = ManagementAddress.currentGatewayIP()
                let summary = await LANScanner.scan(range: range, ports: ports, resolveNames: names, concurrency: workers) { done, _, device in
                    await MainActor.run {
                        guard let self, self.lanRun == run else { return }
                        self.recordLANProgress(done, device: device)
                    }
                }
                let routeIP = await gateway
                guard let self, self.lanRun == run else { return }
                self.pendingLANDevices.removeAll()
                self.gatewayIP = routeIP
                self.confirmedAPs.reconcile(summary.devices)
                self.devices = summary.devices.map { d in var d = d; d.vendor = self.vendorDB.vendor(for: d.mac); return d }
                self.completed = summary.completed; self.lanBusy = false
                self.lanStatus = M("%@ · %@ 台响应设备 · %@/%@ 个地址", M(summary.cancelled ? "已停止" : "扫描完成"), self.devices.count, summary.completed, range.count)
                if !summary.warnings.isEmpty { self.message = summary.warnings.joined(separator: "\n") }
                if self.selectedDevice == nil { self.selectedDevice = self.devices.first?.id }
                self.lanTask = nil
            }
        } catch { message = error.localizedDescription }
    }

    private func recordLANProgress(_ done: Int, device: LANDevice?) {
        if let device { pendingLANDevices.append(device) }
        let now = ContinuousClock.now
        if let lastLANUpdate, lastLANUpdate.duration(to: now) < .milliseconds(100) { return }
        lastLANUpdate = now
        completed = done
        if !pendingLANDevices.isEmpty {
            devices.append(contentsOf: pendingLANDevices.map { device in
                var device = device
                device.vendor = vendorDB.vendor(for: device.mac)
                return device
            })
            pendingLANDevices.removeAll(keepingCapacity: true)
        }
    }

    func stopLAN() { lanStatus = "正在停止…"; lanTask?.cancel() }
    func importMACMappings() {
        guard !lanBusy, !devices.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText, .text]
        panel.allowsMultipleSelection = false
        panel.title = T("Import MAC mappings")
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return }
        let run = lanRun
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self, !self.lanBusy, self.lanRun == run else { return }
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 8_000_000 else { throw ScanError.unavailable("Import a UTF-8 IP/MAC CSV or ARP text file smaller than 8 MB.") }
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) else { throw ScanError.unavailable("Import a UTF-8 IP/MAC CSV or ARP text file smaller than 8 MB.") }
                let mappings = try MACMappings(text: text)
                let applied = mappings.applying(to: self.devices)
                // Even demo imports use the real local OUI database, not supplied vendor names.
                self.confirmedAPs.reconcile(applied.devices)
                self.devices = applied.devices.map { d in var d = d; d.vendor = self.vendorDB.vendor(for: d.mac); return d }
                self.macImportStatus = M("MAC mappings matched %@ of %@ scanned devices. Imported values are cleared on the next scan.", applied.matched, self.devices.count)
                self.message = nil
            } catch { self.message = error.localizedDescription }
        }
    }
    func scanWiFi() {
        guard !demo else { useLiveData(); return }
        requestLocation(.manualScan)
    }

    private func performWiFiScan(automatic: Bool) {
        guard !wifiBusy, !demo, locationAuthorized, locationServicesEnabled == true else { return }
        wifiPermissionInterrupted = false
        automaticWiFiScan = automatic
        wifiBusy = true
        message = nil
        wifiStatus = "正在扫描无线环境…"
        wifiTask = Task { [weak self] in
            let outcome: Result<WiFiScanResult, Error>
            do {
                try Task.checkCancellation()
                outcome = .success(try await WiFiScanner.scan())
            } catch {
                outcome = .failure(error)
            }
            guard let self else { return }
            defer {
                self.automaticWiFiScan = false
                self.wifiBusy = false
                self.wifiTask = nil
            }
            if Task.isCancelled {
                self.finishCancelledWiFiScan()
                return
            }

            let servicesEnabled = await Self.serviceAvailability()
            let status = self.location.authorizationStatus
            let servicesAvailable = servicesEnabled && self.locationServicesEnabled != false
            switch WiFiPermissionGate.completion(cancelled: Task.isCancelled, authorization: Self.authorization(from: status),
                                                 servicesEnabled: servicesAvailable) {
            case .permissionLost:
                self.locationStatus = status
                if !servicesEnabled {
                    self.locationCheck?.cancel()
                    self.locationCheck = nil
                    self.locationServicesEnabled = false
                }
                self.locationAccessLost(servicesEnabled: servicesAvailable)
                return
            case .stopped:
                self.finishCancelledWiFiScan()
                return
            case .publish:
                break
            }
            if automatic, self.activeRefreshInterval == nil {
                self.finishCancelledWiFiScan()
                return
            }
            switch outcome {
            case .success(let result): self.publishWiFiScan(result)
            case .failure(let error):
                self.wifiStatus = "扫描失败，保留上次结果"
                self.message = error.localizedDescription
                self.setAutoRefresh(false)
            }
        }
    }

    private func publishWiFiScan(_ result: WiFiScanResult) {
        networks = result.networks.map { network in
            var network = network
            network.vendor = vendorDB.vendor(for: network.bssid)
            return network
        }
        interfaceName = result.interface
        supportedBands = result.supportedBands
        supportedChannels = result.supportedChannels
        let now = Date()
        wifiScannedAt = now
        // Publish one history change per scan, even when many APs are visible.
        var nextHistory = history
        for network in networks {
            if let bssid = network.bssid, let rssi = network.rssi {
                var samples = nextHistory[bssid] ?? []
                if samples.count == 60 { samples.removeFirst() }
                samples.append(SignalSample(time: now, rssi: rssi))
                nextHistory[bssid] = samples
            }
        }
        history = nextHistory.filter { $0.value.last.map { now.timeIntervalSince($0.time) < 3600 } ?? false }
        if !networks.contains(where: { $0.id == selectedNetwork }) { selectedNetwork = networks.first?.id }
        wifiStatus = M("扫描完成 · %@ 个 AP", networks.count)
        if networks.contains(where: { $0.bssid == nil }) {
            message = "系统未提供部分 SSID / BSSID / 国别数据，请检查定位权限。缺失值以 — 显示。"
        }
    }

    private func finishCancelledWiFiScan() {
        if !wifiPermissionInterrupted { wifiStatus = "扫描已停止，保留上次结果" }
    }

    func stopWiFi() {
        guard canStopWiFi else { return }
        let hadPendingScan = wifiScanPending
        wifiPermissionRequest?.cancelScans()
        if wifiPermissionRequest?.isNeeded == false { endLocationRequest() }
        setAutoRefresh(false)
        if wifiBusy {
            if !wifiPermissionInterrupted { wifiStatus = "正在结束系统扫描…" }
            wifiTask?.cancel()
        } else if hadPendingScan {
            wifiStatus = "扫描已停止，保留上次结果"
        }
    }

    func setAutoRefresh(_ enabled: Bool) {
        guard enabled != autoRefresh else { return }
        autoRefresh = enabled
        updateAutoRefresh()
    }

    func setWiFiRefreshInterval(_ interval: WiFiRefreshInterval) {
        guard interval != wifiRefreshInterval else { return }
        wifiRefreshInterval = interval
        UserDefaults.standard.set(interval.rawValue, forKey: "wifiRefreshInterval")
        refreshTask?.cancel()
        refreshTask = nil
        updateAutoRefresh(immediately: false)
    }

    private var activeRefreshInterval: WiFiRefreshInterval? {
        let app = NSApplication.shared
        return wifiRefreshInterval.whileVisible(enabled: autoRefresh, onWirelessPage: workspace == .wifi,
            appActive: app.isActive, windowVisible: app.windows.contains { $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized },
            demo: demo)
    }

    private func updateAutoRefresh(immediately: Bool = true) {
        guard let interval = activeRefreshInterval else {
            refreshTask?.cancel()
            refreshTask = nil
            if wifiPermissionRequest?.wantsAutomaticScan == true {
                wifiPermissionRequest?.cancelAutomaticScan()
                if wifiPermissionRequest?.isNeeded == false {
                    endLocationRequest()
                    wifiStatus = "扫描已停止，保留上次结果"
                }
            }
            if automaticWiFiScan { wifiTask?.cancel() }
            return
        }
        guard refreshTask == nil else { return }
        if immediately { requestLocation(.automaticScan) }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(interval.rawValue), tolerance: .seconds(1)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                guard self.activeRefreshInterval != nil else {
                    self.updateAutoRefresh()
                    return
                }
                self.requestLocation(.automaticScan)
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self, weak manager] in
            guard let self, let manager, manager === self.location || manager === self.locationRequester else { return }
            self.refreshLocationAccess()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Coordinate data is deliberately discarded. No fix is required for Wi-Fi scans.
        Task { @MainActor [weak self, weak manager] in
            guard let self, let manager, manager === self.locationRequester else { return }
            if manager.authorizationStatus != self.locationStatus { self.refreshLocationAccess() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code == .denied else { return }
        Task { @MainActor [weak self, weak manager] in
            guard let self, let manager, manager === self.locationRequester else { return }
            self.refreshLocationAccess()
            if self.locationStatus == .notDetermined {
                self.endLocationRequest()
                self.wifiStatus = "系统未接受定位请求"
                self.message = "系统未接受定位请求，权限仍未确定。请确认打开的是 0.1.1 或更新版本，将应用放入本地“应用程序”目录后重新打开，再点击“请求定位授权”。可在设置页复制诊断信息。"
                self.setAutoRefresh(false)
            }
        }
    }

    private var currentLocationAuthorization: CLAuthorizationStatus { (locationRequester ?? location).authorizationStatus }

    private static func authorization(from status: CLAuthorizationStatus) -> LocationAuthorization {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorizedAlways, .authorizedWhenInUse: return .authorized
        @unknown default: return .unknown
        }
    }

    private static func serviceAvailability() async -> Bool {
        await Task.detached(priority: .userInitiated) { CLLocationManager.locationServicesEnabled() }.value
    }

    private func refreshLocationAccess() {
        // Callbacks are signals to sample live permission. Do not replay a captured status.
        locationStatus = currentLocationAuthorization
        if wifiBusy, !locationAuthorized { locationAccessLost(servicesEnabled: locationServicesEnabled != false) }
        locationCheck?.cancel()
        locationCheck = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let enabled = await Self.serviceAvailability()
            guard !Task.isCancelled, let self else { return }
            self.locationCheck = nil
            self.applyLocationAccess(servicesEnabled: enabled)
        }
    }

    private func applyLocationAccess(servicesEnabled: Bool) {
        locationServicesEnabled = servicesEnabled
        locationStatus = currentLocationAuthorization
        guard !demo else { return }

        let authorization = Self.authorization(from: locationStatus)
        if !servicesEnabled || authorization == .denied || authorization == .restricted || (wifiBusy && !locationAuthorized) {
            locationAccessLost(servicesEnabled: servicesEnabled)
            return
        }
        guard let request = wifiPermissionRequest else { return }
        switch WiFiPermissionGate.decision(authorization: authorization, servicesEnabled: servicesEnabled,
                                           appActive: NSApplication.shared.isActive, requestInProgress: request.phase == .prompting) {
        case .scan:
            endLocationRequest()
            if request.wantsManualScan { performWiFiScan(automatic: false) }
            else if request.wantsAutomaticScan, activeRefreshInterval != nil { performWiFiScan(automatic: true) }
        case .requestAuthorization:
            beginLocationRequest()
        case .activateApp:
            guard request.phase != .waitingForForeground else { return }
            wifiPermissionRequest?.phase = .waitingForForeground
            wifiStatus = "正在将应用切到前台以请求授权…"
            scheduleLocationTimeout()
            NSApplication.shared.activate(ignoringOtherApps: true)
            if NSApplication.shared.isActive { beginLocationRequest() }
        case .unsupported:
            endLocationRequest()
            message = "系统返回了无法识别的定位权限状态，请在设置页复制诊断信息。"
            setAutoRefresh(false)
        case .servicesDisabled, .openSettings, .wait:
            break
        }
    }

    private func locationAccessLost(servicesEnabled: Bool) {
        let requested = locationRequestInFlight
        endLocationRequest()
        if wifiBusy {
            wifiPermissionInterrupted = true
            wifiTask?.cancel()
        }
        setAutoRefresh(false)
        if !servicesEnabled {
            wifiStatus = "系统定位服务已关闭"
            if requested { message = "请先在系统设置 → 隐私与安全性 → 定位服务中开启系统定位服务，然后返回应用请求授权。" }
        } else if requested {
            wifiStatus = "请在系统设置中允许定位"
            message = "定位权限已被拒绝或受系统限制，macOS 不会再次弹窗。请在定位服务中允许 NetScope，再返回应用扫描。"
        } else {
            wifiStatus = "定位权限未允许"
        }
    }

    private func endLocationRequest() {
        locationRequester?.delegate = nil
        locationRequester?.stopUpdatingLocation()
        locationRequester = nil
        locationTimeout?.cancel()
        locationTimeout = nil
        wifiPermissionRequest = nil
    }

    func requestLocationAuthorization(scanAfterAuthorization: Bool = false) {
        requestLocation(scanAfterAuthorization ? .manualScan : .permissionOnly)
    }

    private func requestLocation(_ intent: WiFiPermissionGate.Intent) {
        guard !demo, !wifiBusy else { return }
        if intent == .automaticScan, activeRefreshInterval == nil { return }
        if wifiPermissionRequest != nil {
            wifiPermissionRequest?.add(intent)
            return
        }
        wifiPermissionRequest = .init(intent)
        message = nil
        refreshLocationAccess()
    }

    private func beginLocationRequest() {
        guard let request = wifiPermissionRequest, request.phase != .prompting,
              NSApplication.shared.isActive, locationStatus == .notDetermined else { return }
        wifiPermissionRequest?.phase = .prompting
        wifiStatus = "请在系统弹窗中允许定位"
        let requester = CLLocationManager()
        locationRequester = requester
        requester.delegate = self
        requester.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        requester.requestWhenInUseAuthorization()
        // Starting the foreground service registers the client and triggers macOS's
        // permission flow. Stop immediately on a decision; never wait for coordinates.
        requester.startUpdatingLocation()
        scheduleLocationTimeout()
    }

    private func scheduleLocationTimeout() {
        guard let request = wifiPermissionRequest else { return }
        locationTimeout?.cancel()
        locationTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard !Task.isCancelled, let self, self.wifiPermissionRequest?.id == request.id,
                  self.wifiPermissionRequest?.phase == request.phase else { return }
            self.refreshLocationAccess()
            guard self.locationStatus == .notDetermined else { return }
            self.endLocationRequest()
            self.setAutoRefresh(false)
            if request.phase == .waitingForForeground {
                self.wifiStatus = "请切到应用窗口后请求定位授权"
            } else {
                self.wifiStatus = "尚未收到定位授权结果"
                self.message = "尚未收到定位授权结果。如系统提示已弹出，请完成选择；如没有弹窗，请重新请求授权。可在设置页复制诊断信息。"
            }
        }
    }

    func copyLocationDiagnostics() {
        copy("""
        NetScope \(appVersion)
        Bundle ID: \(Bundle.main.bundleIdentifier ?? "unknown")
        App: \(Bundle.main.bundleURL.path)
        Location authorization: \(locationStatus.rawValue) (\(locationLabel))
        Location Services enabled: \(locationServicesEnabled.map(String.init) ?? "unknown")
        App active: \(NSApplication.shared.isActive)
        Request pending: \(locationRequestInFlight)
        Usage descriptions: \(Bundle.main.object(forInfoDictionaryKey: "NSLocationUsageDescription") != nil) / \(Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil)
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        """)
    }
    func openLocationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
    }
    func export(json: Bool) {
        do {
            let data: Data
            let base: String
            if workspace == .lan {
                data = json ? try Exporter.json(filteredDevices) : Exporter.lanCSV(filteredDevices); base = "netscope-lan"
            } else if workspace == .wifi {
                data = json ? try Exporter.json(filteredNetworks) : Exporter.wifiCSV(filteredNetworks); base = "netscope-wifi"
            } else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [json ? .json : .commaSeparatedText]
            panel.allowsOtherFileTypes = true
            panel.canCreateDirectories = true
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            panel.nameFieldStringValue = "\(base).\(json ? "json" : "csv")"
            panel.title = T("导出当前筛选结果"); panel.prompt = T("Save")
            guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return }
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                do { try data.write(to: url, options: .atomic) }
                catch { self?.message = M("导出失败：%@", error.localizedDescription) }
            }
        } catch { message = M("导出失败：%@", error.localizedDescription) }
    }
    func updateVendors() {
        guard !vendorBusy else { return }
        vendorBusy = true; vendorStatus = "正在下载 IEEE MA-L / MA-M / MA-S…"; message = nil
        Task {
            do {
                var replacement = VendorDatabase()
                var files: [(String, Data)] = []
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 90
                let session = URLSession(configuration: config)
                defer { session.invalidateAndCancel() }
                for registry in VendorDatabase.registries {
                    let (data, response) = try await session.data(from: registry.url)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                          data.count <= 20_000_000, let csv = String(data: data, encoding: .utf8) else {
                        throw ScanError.unavailable("IEEE 厂商库下载失败，请重试或导入 CSV。")
                    }
                    try replacement.load(csv: csv)
                    files.append((registry.name, data))
                }
                try FileManager.default.createDirectory(at: vendorDirectory, withIntermediateDirectories: true)
                for (name, data) in files { try data.write(to: vendorDirectory.appendingPathComponent("\(name).csv"), options: .atomic) }
                if let custom = try? String(contentsOf: vendorDirectory.appendingPathComponent("import.csv"), encoding: .utf8) { try replacement.load(csv: custom) }
                vendorDB = replacement; vendorCount = replacement.count
                vendorStatus = M("已更新 · %@ 条 · %@", vendorCount.formatted(), Date().formatted(date: .numeric, time: .shortened))
                applyVendors()
            } catch { message = error.localizedDescription; vendorStatus = "更新失败 · 现有厂商库保留" }
            vendorBusy = false
        }
    }
    func importVendors() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.commaSeparatedText]; panel.allowsMultipleSelection = false
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.loadVendorFile(url)
        }
    }
    private func loadVendorFile(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 20_000_000, let csv = String(data: data, encoding: .utf8) else { throw ScanError.unavailable("请导入小于 20 MB 的 UTF-8 CSV。") }
            var replacement = vendorDB; try replacement.load(csv: csv)
            try FileManager.default.createDirectory(at: vendorDirectory, withIntermediateDirectories: true)
            try data.write(to: vendorDirectory.appendingPathComponent("import.csv"), options: .atomic)
            vendorDB = replacement; vendorCount = replacement.count; vendorStatus = M("已导入 · %@ 条", vendorCount.formatted())
            applyVendors()
        } catch { message = error.localizedDescription }
    }
    private func applyVendors() {
        guard !demo else { return }
        devices = devices.map { d in var d = d; d.vendor = vendorDB.vendor(for: d.mac); return d }
        networks = networks.map { n in var n = n; n.vendor = vendorDB.vendor(for: n.bssid); return n }
    }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    func useLiveData() {
        guard !lanBusy, !wifiBusy else { return }
        lanRun = UUID(); gatewayIP = nil
        demo = false; devices = []; networks = []; history = [:]; confirmedAPs = APConfirmations(); selectedDevice = nil; selectedNetwork = nil; search = ""
        macImportStatus = nil
        completed = 0; total = 0; wifiScannedAt = nil; supportedBands = []; supportedChannels = [:]; interfaceName = "—"; message = nil
        lanStatus = "准备就绪"; wifiStatus = "等待扫描"; refreshInterfaces()
    }
    func loadDemo() {
        guard !lanBusy, !wifiBusy else { return }
        lanRun = UUID(); gatewayIP = nil; macImportStatus = nil
        endLocationRequest()
        setAutoRefresh(false); demo = true; message = nil; search = ""; history = [:]; confirmedAPs = APConfirmations()
        rangeText = "192.168.50.0/24"; completed = 254; total = 254
        devices = [
            LANDevice(ip: "192.168.50.1", hostname: "gateway.local", mac: "10:27:F5:42:10:01", vendor: "ASUSTek COMPUTER INC.", latency: 1.2, openPorts: [80, 443], evidence: ["ICMP", "TCP"]),
            LANDevice(ip: "192.168.50.8", hostname: "studio-mac.local", mac: "A4:83:E7:12:34:56", vendor: "Apple, Inc.", latency: 0.5, openPorts: [22, 445], evidence: ["ICMP", "TCP"]),
            LANDevice(ip: "192.168.50.12", hostname: "nas.local", mac: "00:11:32:AB:CD:EF", vendor: "Synology Incorporated", latency: 1.8, openPorts: [22, 443, 445], evidence: ["ICMP", "TCP"]),
            LANDevice(ip: "192.168.50.21", hostname: "laser-printer.local", mac: "3C:2A:F4:70:02:01", vendor: "Brother Industries, LTD.", latency: 4.3, openPorts: [80, 443], evidence: ["ICMP", "TCP"]),
            LANDevice(ip: "192.168.50.33", hostname: "living-room.local", mac: "02:11:22:33:44:55", vendor: "本地管理 / 随机 MAC", latency: 6.1, evidence: ["ICMP"])
        ]
        networks = [
            WiFiNetwork(id: "demo-1", ssid: "Studio", bssid: "10:27:F5:42:10:01", vendor: "ASUSTek COMPUTER INC.", band: .five, channel: 149, widthMHz: 80, rssi: -42, noise: -94, country: "CN", security: "WPA2/WPA3", phy: "802.11ax", beaconMS: 100, manufacturer: "ASUS", model: "RT-AX88U", connected: true, spectrumSegments: [SpectrumSegment(centerMHz: 5775, widthMHz: 80)], channelUtilizationPercent: 24, apReportedTransmitPowerDBm: 20),
            WiFiNetwork(id: "demo-2", ssid: "Studio · 6E", bssid: "10:27:F5:42:10:03", vendor: "ASUSTek COMPUTER INC.", band: .six, channel: 37, widthMHz: 160, rssi: -51, noise: -95, country: "US", security: "WPA3 Personal", phy: "802.11ax", beaconMS: 100, spectrumSegments: [SpectrumSegment(centerMHz: 6185, widthMHz: 160)], channelUtilizationPercent: 15),
            WiFiNetwork(id: "demo-3", ssid: "Studio · IoT", bssid: "10:27:F5:42:10:02", vendor: "ASUSTek COMPUTER INC.", band: .two, channel: 1, widthMHz: 20, rssi: -45, noise: -91, country: "CN", security: "WPA2 Personal", phy: "802.11n"),
            WiFiNetwork(id: "demo-4", ssid: "Neighbor_A", bssid: "50:C7:BF:21:32:40", vendor: "TP-LINK TECHNOLOGIES CO.,LTD.", band: .two, channel: 6, widthMHz: 40, rssi: -66, noise: -93, country: "CN", security: "WPA2 Personal", phy: "802.11ax", spectrumSegments: [SpectrumSegment(centerMHz: 2447, widthMHz: 40)], channelUtilizationPercent: 61),
            WiFiNetwork(id: "demo-5", ssid: "Guest", bssid: "64:66:B3:77:08:09", vendor: "TP-LINK TECHNOLOGIES CO.,LTD.", band: .two, channel: 6, widthMHz: 20, rssi: -74, noise: -93, country: "CN", security: "开放网络", phy: "802.11n"),
            WiFiNetwork(id: "demo-6", ssid: "Home_5G", bssid: "24:05:0F:AA:20:11", vendor: "NETGEAR", band: .five, channel: 36, widthMHz: 80, rssi: -62, noise: -96, country: "US", security: "WPA2 Personal", phy: "802.11ac", spectrumSegments: [SpectrumSegment(centerMHz: 5210, widthMHz: 80)]),
            WiFiNetwork(id: "demo-7", ssid: nil, bssid: "C8:3A:35:AA:11:22", vendor: "Tenda", band: .two, channel: 11, widthMHz: 20, rssi: -82, noise: -95, country: "CN", security: "WPA2 Personal", phy: "802.11n", ssidVisibility: .hidden),
            WiFiNetwork(id: "demo-8", ssid: "Studio · Wi-Fi 7", bssid: "10:27:F5:42:10:08", vendor: "ASUSTek COMPUTER INC.", band: .six, channel: 165, widthMHz: 320, rssi: -57, noise: -96, country: "US", security: "WPA3 Personal", phy: "802.11be", spectrumSegments: [SpectrumSegment(centerMHz: 6905, widthMHz: 320)], channelUtilizationPercent: 9),
            WiFiNetwork(id: "demo-9", ssid: "Mesh · split", bssid: "24:05:0F:AA:20:12", vendor: "NETGEAR", band: .five, channel: 100, rssi: -70, noise: -95, country: "US", security: "WPA2 Personal", phy: "802.11ac", spectrumSegments: [SpectrumSegment(centerMHz: 5530, widthMHz: 80), SpectrumSegment(centerMHz: 5775, widthMHz: 80)]),
            WiFiNetwork(id: "demo-10", ssid: nil, bssid: "24:05:0F:AA:20:13", band: .five, channel: 161, widthMHz: 20, rssi: -77, security: "WPA2 Personal", phy: "802.11ac", ssidVisibility: .unavailable)
        ]
        let now = Date()
        for network in networks {
            if let bssid = network.bssid, let rssi = network.rssi {
                history[bssid] = (0..<12).map { SignalSample(time: now.addingTimeInterval(Double($0 - 11) * 10), rssi: rssi + [0, 1, -2, 2, -1, 0][$0 % 6]) }
            }
        }
        selectedDevice = devices.first?.id; selectedNetwork = networks.first?.id
        lanStatus = "演示数据 · 5 台设备"; wifiStatus = M("Demo data • %@ access points", networks.count)
        wifiScannedAt = now; interfaceName = "en0（演示）"; supportedBands = [.two, .five, .six]
    }
}
