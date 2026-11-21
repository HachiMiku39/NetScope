import SwiftUI
import Charts
import NetScopeCore

struct WiFiView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 12) {
            scanControls
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        MetricCard(title: T("Access points"), value: String(model.networks.count), note: "AP", icon: "wifi")
                        ForEach([WiFiBand.two, .five, .six]) { band in
                            MetricCard(title: band.rawValue, value: String(model.networks.filter { $0.band == band }.count),
                                note: "AP", icon: "dot.radiowaves.left.and.right", color: Palette.band(band))
                        }
                    }
                    if !model.demo, !model.locationAuthorized || model.locationServicesEnabled == false {
                        HStack(spacing: 12) {
                            Image(systemName: "location.circle").font(.system(size: 23)).foregroundStyle(Palette.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(F("Location access: %@", T(model.locationLabel))).font(.system(size: 12, weight: .medium))
                                Text(T("Allow location access to read SSID, BSSID and country codes. Coordinates are not stored."))
                                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Button(T("Request access")) { model.requestLocationAuthorization(scanAfterAuthorization: true) }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.locationRequestInFlight || model.locationStatus == .denied || model.locationStatus == .restricted || model.locationServicesEnabled == false)
                            Button(T("Location settings")) { model.openLocationSettings() }
                        }.padding(16).netScopePanel()
                    }
                    WirelessCharts().frame(minHeight: 374)
                    networkTable
                    Text(T("Hidden access points are included. A hidden name cannot be recovered from an empty SSID broadcast; BSSID identifies the AP."))
                        .font(.system(size: 10)).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.bottom, 4)
            }
            .netScopeScrollEdges()
        }
    }
    private var scanControls: some View {
        HStack(spacing: 12) {
            if model.wifiBusy || model.wifiScanPending { ProgressView().controlSize(.small) }
            Text(T(model.wifiStatus)).font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
            Spacer()
            Toggle(T("Refresh every 10 s"), isOn: Binding(get: { model.autoRefresh }, set: { model.setAutoRefresh($0) }))
                .toggleStyle(.switch).controlSize(.small).disabled(model.demo)
            if model.wifiBusy || model.wifiScanPending {
                Button { model.stopWiFi() } label: { Label(T("Stop"), systemImage: "stop.fill") }
            } else {
                Button { model.scanWiFi() } label: { Label(T(model.demo ? "Live scan" : "Scan Wi-Fi"), systemImage: "arrow.clockwise") }.buttonStyle(.borderedProminent)
            }
        }.font(.system(size: 11)).padding(12).netScopeGlass()
    }
    private var networkTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(T("Wireless networks")).font(.system(size: 13, weight: .semibold))
                Picker(T("Band"), selection: $model.bandFilter) {
                    Text(T("All bands")).tag("全部")
                    ForEach([WiFiBand.two, .five, .six, .unknown]) { band in Text(T(band.rawValue)).tag(band.rawValue) }
                }.labelsHidden().frame(width: 120)
                Picker(T("Bandwidth"), selection: $model.widthFilter) {
                    Text(T("All widths")).tag("All")
                    ForEach(Palette.bandwidths, id: \.self) { width in Text(T(width)).tag(width) }
                }.labelsHidden().frame(width: 126)
                Spacer()
                SearchBox(text: $model.search, prompt: T("Search SSID, BSSID, vendor or country"))
                Button { model.showWiFiInspector.toggle() } label: { Image(systemName: "sidebar.right") }.help(T("Show radio details"))
            }.padding(14)
            Divider().overlay(Palette.line)
            if model.networks.isEmpty {
                EmptyState(icon: "wifi", title: T(model.wifiBusy ? "Reading the wireless environment" : "No scan results yet"),
                    note: T("Choose a band above to explore all channels, then scan your wireless environment."))
                    .frame(height: 180)
            } else {
                Table(model.filteredNetworks, selection: $model.selectedNetwork) {
                    TableColumn(T("SSID")) { network in
                        HStack(spacing: 6) {
                            if network.connected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent) }
                            if network.visibility == .hidden { Image(systemName: "eye.slash").foregroundStyle(Palette.muted) }
                            Text(network.displayName).lineLimit(1)
                        }.font(.system(size: 12)).help(network.displayName)
                    }.width(min: 135, ideal: 185)
                    TableColumn(T("BSSID / Device ID")) { network in Text(network.bssid ?? "—").font(.system(size: 10, design: .monospaced)) }.width(min: 128, ideal: 138)
                    TableColumn(T("Band")) { network in Text(T(network.band.rawValue)).foregroundStyle(Palette.band(network.band)) }.width(65)
                    TableColumn(T("Channel")) { network in Text(network.channel.map(String.init) ?? "—").monospacedDigit() }.width(60)
                    TableColumn(T("Bandwidth")) { network in Text(T(network.widthLabel)).font(.system(size: 10)).help(T(network.widthLabel)) }.width(85)
                    TableColumn("RSSI") { network in Text(network.rssi.map { "\($0) dBm" } ?? "—").foregroundStyle(Palette.signal(network.rssi)).monospacedDigit() }.width(76)
                    TableColumn(T("AP TX")) { network in
                        Text(network.apReportedTransmitPowerDBm.map { "\($0) dBm" } ?? "—").monospacedDigit()
                            .help(T("AP-reported management-frame power (TPC Report). Not RSSI, a regulatory limit, or this Mac's transmit power."))
                    }.width(82)
                    TableColumn(T("AP load")) { network in Text(network.channelUtilizationPercent.map { String(format: "%.0f%%", $0) } ?? "—").monospacedDigit() }.width(65)
                    Group {
                        TableColumn(T("Country")) { (network: WiFiNetwork) in Text(network.country ?? "—") }.width(63)
                        TableColumn(T("Security")) { (network: WiFiNetwork) in Text(T(network.security)).lineLimit(1).help(T(network.security)) }.width(min: 86, ideal: 130)
                        TableColumn(T("Vendor / OUI")) { (network: WiFiNetwork) in Text(network.vendor.map(T) ?? "—").lineLimit(1).help(network.vendor ?? "—") }.width(min: 105, ideal: 160)
                    }
                }.font(.system(size: 11)).tableStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(height: min(330, max(190, CGFloat(model.filteredNetworks.count) * 28 + 48)))
            }
        }.netScopePanel().clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct WidthCount: Identifiable {
    var id: String { width }; let width: String; let count: Int
}

struct WirelessCharts: View {
    @EnvironmentObject var model: AppModel
    private let modes = ["Coverage", "Signal", "Spectrum", "AP load"]
    private var items: [WiFiNetwork] {
        model.networks.filter { $0.band == model.chartBand && (model.widthFilter == "All" || $0.widthLabel == model.widthFilter) }
    }
    private var bins: [ChannelBin] {
        ChannelAnalysis.bins(networks: items, band: model.chartBand, supported: model.supportedChannels[model.chartBand],
            observed: model.networks.filter { $0.band == model.chartBand }.compactMap(\.channel))
    }
    private var points: [SpectrumPoint] { ChannelAnalysis.spectrum(networks: items, band: model.chartBand, floor: floor) }
    private var floor: Double { min(-110, Double(items.compactMap(\.rssi).min() ?? -100) - 5) }
    private var signalDomain: ClosedRange<Double> { floor...max(-20, Double(items.compactMap(\.rssi).max() ?? -30) + 5) }
    private var title: String {
        switch model.chartDisplay { case "Signal": return T("Signal strength"); case "Spectrum": return T("Spectrum")
        case "AP load": return T("AP-reported channel utilization"); default: return T("Channel coverage") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { chartHeading; Spacer(); bandPicker; modePicker }
                VStack(alignment: .leading, spacing: 10) {
                    HStack { chartHeading; Spacer() }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { bandPicker; modePicker; Spacer() }
                        VStack(alignment: .leading, spacing: 8) { bandPicker; modePicker }
                    }
                }
            }
            GeometryReader { geometry in
                let visibleCount = max(6, Int((geometry.size.width - 75) / 32))
                VStack(spacing: 4) {
                    HStack { Spacer(); Text(axisUnit).font(.system(size: 9)).foregroundStyle(Palette.muted) }.frame(height: 12)
                    Group {
                        switch model.chartDisplay {
                        case "Signal": signalChart.chartXVisibleDomain(length: min(bins.count, visibleCount))
                            .chartScrollPosition(initialX: labels.first ?? "1")
                        case "Spectrum": spectrumChart.chartXVisibleDomain(length: spectrumVisibleLength(count: visibleCount))
                            .chartScrollPosition(initialX: spectrumDomain.lowerBound)
                        case "AP load": utilizationChart.chartXVisibleDomain(length: min(bins.count, visibleCount))
                            .chartScrollPosition(initialX: labels.first ?? "1")
                        default: coverageChart.chartXVisibleDomain(length: min(bins.count, visibleCount))
                            .chartScrollPosition(initialX: labels.first ?? "1")
                        }
                    }.chartScrollableAxes(.horizontal).scrollIndicators(.visible)
                        .id(model.chartBand.rawValue + model.chartDisplay)
                        .frame(height: 212)
                    HStack { Text(T("Channel")).font(.system(size: 9)).foregroundStyle(Palette.muted); Spacer() }.frame(height: 12)
                }
            }.frame(height: 244)
            if model.chartDisplay == "Spectrum" { spectrumLegend }
            else if model.chartDisplay == "Coverage" { bandwidthLegend }
            else {
                Text(T(model.chartDisplay == "Signal" ? "Each bar shows the strongest AP on that primary channel. A missing bar means no RSSI sample." : "Load comes from the AP's BSS Load element. A dash means unavailable, not zero."))
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
            Text(note).font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(2)
            Text(T("All standard channels remain visible. Availability varies by hardware and region; scroll horizontally for wide bands."))
                .font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(2)
        }.padding(16).netScopePanel()
    }
    private var chartHeading: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold)).fixedSize()
            Text(F("%@ APs", items.count)).font(.system(size: 10)).foregroundStyle(Palette.muted).fixedSize()
        }
    }
    private var bandPicker: some View {
        Picker(T("Band"), selection: $model.chartBand) {
            ForEach([WiFiBand.two, .five, .six]) { band in Text(band.rawValue).tag(band) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 225)
    }
    private var modePicker: some View {
        Picker(T("Chart"), selection: $model.chartDisplay) {
            ForEach(modes, id: \.self) { mode in Text(T(mode)).tag(mode) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 350)
    }
    private var axisUnit: String {
        switch model.chartDisplay { case "Coverage": return T("Overlapping APs"); case "AP load": return "%"; default: return "dBm" }
    }
    private func spectrumVisibleLength(count: Int) -> Double {
        let positions = bins.map(\.slot.coordinate)
        let gaps = zip(positions, positions.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }
        return min(spectrumDomain.upperBound - spectrumDomain.lowerBound, (gaps.min() ?? 4) * Double(count))
    }
    private var labels: [String] { bins.map { String($0.slot.channel) } }
    private var coverageChart: some View {
        Chart {
            RuleMark(y: .value("AP", 0)).foregroundStyle(Palette.line)
            ForEach(bins) { bin in
                if bin.overlappingCount == 0 {
                    BarMark(x: .value("Channel", String(bin.id)), y: .value("AP", 0)).foregroundStyle(Palette.line)
                        .accessibilityLabel(F("Channel %@", bin.id)).accessibilityValue(F("%@ overlapping APs", 0))
                }
                ForEach(Palette.bandwidths.map { WidthCount(width: $0, count: bin.widths[$0] ?? 0) }.filter { $0.count > 0 }) { width in
                    BarMark(x: .value("Channel", String(bin.id)), y: .value("AP", width.count))
                        .foregroundStyle(by: .value("Bandwidth", width.width))
                        .accessibilityLabel(F("Channel %@, %@", bin.id, width.width)).accessibilityValue(F("%@ overlapping APs", width.count))
                }
            }
        }.chartXScale(domain: labels).chartYScale(domain: 0...max(1, (bins.map(\.overlappingCount).max() ?? 0) + 1))
            .chartForegroundStyleScale(domain: Palette.bandwidths, range: Palette.bandwidths.map(Palette.bandwidth))
            .chartLegend(.hidden).chartXAxis { channelAxis }.chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }

    }
    private var signalChart: some View {
        Chart {
            RuleMark(y: .value("RSSI", floor)).foregroundStyle(Palette.line)
            ForEach(bins) { bin in
                if let rssi = bin.strongestRSSI {
                    BarMark(x: .value("Channel", String(bin.id)), yStart: .value("Floor", floor), yEnd: .value("RSSI", Double(rssi)))
                        .foregroundStyle(Palette.signal(rssi).gradient)
                        .annotation(position: .top) { Text(String(rssi)).font(.system(size: 8)).foregroundStyle(Palette.muted) }
                        .accessibilityLabel(F("Channel %@", bin.id)).accessibilityValue("\(rssi) dBm")
                }
            }
        }.chartXScale(domain: labels).chartYScale(domain: signalDomain).chartXAxis { channelAxis }
            .chartYAxis { AxisMarks(values: [-100, -80, -60, -40, -20]) }
    }
    private var utilizationChart: some View {
        Chart {
            RuleMark(y: .value("Utilization", 0)).foregroundStyle(Palette.line)
            ForEach(bins) { bin in
                if let load = bin.reportedUtilization {
                    BarMark(x: .value("Channel", String(bin.id)), y: .value("Utilization", load)).foregroundStyle(Palette.accent.gradient)
                        .annotation(position: .top) { Text(String(format: "%.0f%%", load)).font(.system(size: 8)).foregroundStyle(Palette.muted) }
                }
            }
        }.chartXScale(domain: labels).chartYScale(domain: 0...100).chartXAxis { channelAxis }
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) }
    }
    private var spectrumChart: some View {
        Chart {
            RuleMark(y: .value("Floor", floor)).foregroundStyle(Palette.line)
            ForEach(points) { point in
                AreaMark(x: .value("Channel", point.coordinate), yStart: .value("Floor", floor), yEnd: .value("RSSI", point.rssi),
                    series: .value("AP segment", point.seriesID))
                    .foregroundStyle(Palette.network(point.networkID).opacity(0.15)).interpolationMethod(.linear)
                LineMark(x: .value("Channel", point.coordinate), y: .value("RSSI", point.rssi), series: .value("AP segment", point.seriesID))
                    .foregroundStyle(Palette.network(point.networkID)).lineStyle(StrokeStyle(lineWidth: model.selectedNetwork == point.networkID ? 2.8 : 1.4))
                    .interpolationMethod(.linear)
            }
        }.chartXScale(domain: spectrumDomain).chartYScale(domain: signalDomain)
            .chartXAxis {
                AxisMarks(values: bins.map(\.slot.coordinate)) { axis in
                    AxisGridLine().foregroundStyle(Palette.line)
                    AxisTick()
                    AxisValueLabel {
                        if let value = axis.as(Double.self), let slot = bins.first(where: { abs($0.slot.coordinate - value) < 0.001 }) {
                            Text(String(slot.id)).font(.system(size: 9, design: .monospaced)).fixedSize()
                        }
                    }
                }
            }.chartYAxis { AxisMarks(values: [-100, -80, -60, -40, -20]) }
            .chartLegend(.hidden)
    }
    private var channelAxis: some AxisContent {
        AxisMarks(values: labels) { _ in
            AxisGridLine().foregroundStyle(Palette.line); AxisTick(); AxisValueLabel().font(.system(size: 9, design: .monospaced))
        }
    }
    private var spectrumDomain: ClosedRange<Double> {
        let values = bins.map(\.slot.coordinate) + points.map(\.coordinate)
        return (values.min() ?? 0) - 2 ... (values.max() ?? 1) + 2
    }
    private var bandwidthLegend: some View {
        HStack(spacing: 14) {
            ForEach(Palette.bandwidths, id: \.self) { width in
                HStack(spacing: 4) { Circle().fill(Palette.bandwidth(width)).frame(width: 6, height: 6); Text(T(width)).font(.system(size: 9)) }
            }
            Spacer()
        }
    }
    private var spectrumLegend: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(items.filter { !$0.effectiveSegments.isEmpty && $0.rssi != nil }) { network in
                    Button {
                        model.selectedNetwork = network.id; model.bandFilter = network.band.rawValue; model.showWiFiInspector = true
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Palette.network(network.id)).frame(width: 6, height: 6)
                            Text(network.displayName + " · " + network.widthLabel + " · " + String((network.bssid ?? network.id).suffix(5)))
                                .font(.system(size: 9)).lineLimit(1)
                        }
                    }.buttonStyle(.plain).foregroundStyle(Palette.muted)
                }
            }
        }.frame(height: 18)
    }
    private var note: String {
        switch model.chartDisplay {
        case "Spectrum":
            let missing = items.filter { $0.effectiveSegments.isEmpty }.count
            return T("Estimated RSSI envelope from advertised width and center channels; not a measured RF spectrum.")
                + (missing > 0 ? " " + F("%@ APs have no usable bandwidth geometry.", missing) : "")
        case "Signal": return T("RSSI is received signal strength. Empty channels are retained on the axis.")
        case "AP load": return T("The maximum broadcast load on each primary channel is shown. This is an AP report, not a local airtime measurement.")
        default: return T("Coverage includes overlapping bandwidth and hidden APs. Unknown geometry contributes only to the primary channel; coverage is not airtime usage.")
        }
    }
}

struct WiFiInspector: View {
    @EnvironmentObject var model: AppModel
    let network: WiFiNetwork
    private var samples: [SignalSample] { network.bssid.flatMap { model.history[$0] } ?? [] }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label(network.displayName, systemImage: network.visibility == .hidden ? "eye.slash" : "wifi").font(.headline).textSelection(.enabled)
                Text(network.bssid ?? T("BSSID unavailable")).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted).textSelection(.enabled)
                HStack {
                    if let bssid = network.bssid { Button(T("Copy BSSID")) { model.copy(bssid) } }
                    if model.canManage(network) {
                        Button(T("Manage")) { model.openNetworkWeb(network) }
                            .disabled(model.wifiBusy || model.resolvingManagementTarget)
                    }
                }.font(.system(size: 11))
                Divider()
                field(T("SSID status"), T(network.visibility.rawValue.capitalized))
                field(T("Band / primary channel"), network.band.rawValue + " · " + (network.channel.map(String.init) ?? "—"))
                field(T("Bandwidth"), T(network.widthLabel))
                field(T("Frequency"), network.frequencyMHz.map { "\($0) MHz" } ?? "—")
                field("RSSI / " + T("Noise"), "\(network.rssi.map(String.init) ?? "—") / \(network.noise.map(String.init) ?? "—") dBm")
                field(T("AP-reported TX power"), network.apReportedTransmitPowerDBm.map { "\($0) dBm · TPC Report" } ?? T("Unknown"))
                Text(T("AP-reported management-frame power (TPC Report). Not RSSI, a regulatory limit, or this Mac's transmit power."))
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
                if network.apReportedTransmitPowerDBm == nil {
                    Text(T("If absent, query the router's management interface. Joining Wi-Fi alone does not guarantee AP power data. On OpenWrt, iw dev shows each interface's configured txpower."))
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                    Button(T("Copy OpenWrt power command")) { model.copy("iw dev") }.font(.system(size: 11))
                }
                field("SNR / Beacon", "\(network.snr.map { "\($0) dB" } ?? "—") / \(network.beaconMS.map { "\($0) ms" } ?? "—")")
                field(T("AP-reported utilization"), network.channelUtilizationPercent.map { String(format: "%.1f%%", $0) } ?? T("Not broadcast"))
                if let bitmap = network.puncturingBitmap { field(T("Punctured subchannels bitmap"), String(format: "0x%04X", bitmap)) }
                field(T("Advertised country"), network.country ?? "—")
                field(T("Security / PHY"), T(network.security) + " / " + T(network.phy))
                field(T("Vendor / OUI"), network.vendor.map(T) ?? "—")
                field(T("Advertised model"), network.model ?? "—")
                field(T("Device name"), network.deviceName ?? "—")
                Divider()
                Text(T("Signal history")).font(.system(size: 12, weight: .semibold))
                if !samples.isEmpty {
                    Chart(samples) { sample in
                        BarMark(x: .value("Time", sample.time), yStart: .value("Floor", -120), yEnd: .value("RSSI", sample.rssi)).foregroundStyle(Palette.accent)
                    }.chartYScale(domain: -120 ... -20).chartXAxis(.hidden).chartYAxis { AxisMarks(values: [-100, -60, -20]) }
                        .chartYAxisLabel("dBm").frame(height: 90)
                } else { Text(T("Scan again to collect signal history.")).font(.system(size: 11)).foregroundStyle(Palette.muted) }
                Text(T("Country and model are broadcast by the AP. They do not prove manufacturing origin or physical location."))
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }.padding(20)
        }.netScopeScrollEdges().background(Palette.background)
    }
    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 10)).foregroundStyle(Palette.muted)
            Text(value).font(.system(size: 12)).textSelection(.enabled)
        }
    }
}
