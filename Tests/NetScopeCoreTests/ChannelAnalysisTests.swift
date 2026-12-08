import XCTest
@testable import NetScopeCore

final class ChannelAnalysisTests: XCTestCase {
    private func ap(band: WiFiBand = .five, primary: Int = 36, width: Int? = 80, center: Double? = 5210,
                    rssi: Int? = -55, ssid: String? = "AP", load: Double? = nil) -> WiFiNetwork {
        WiFiNetwork(ssid: ssid, bssid: "00:11:22:33:44:55", band: band, channel: primary, widthMHz: width,
                    rssi: rssi, security: "WPA3", phy: "802.11be",
                    spectrumSegments: center.map { [SpectrumSegment(centerMHz: $0, widthMHz: width ?? 80)] },
                    channelUtilizationPercent: load)
    }
    func testEmptyPlotsRetainCompleteAxes() {
        for band in [WiFiBand.two, .five, .six] {
            let bins = ChannelAnalysis.bins(networks: [], band: band)
            XCTAssertEqual(Set(bins.map(\.id)), Set(ChannelPlan.channels(for: band)))
            XCTAssertTrue(bins.allSatisfy { $0.overlappingCount == 0 && $0.strongestRSSI == nil && $0.reportedUtilization == nil })
        }
        XCTAssertEqual(ChannelPlan.channels(for: .two), Array(1...14))
        XCTAssertEqual(ChannelPlan.channels(for: .six).count, 60)
        XCTAssertTrue(ChannelPlan.channels(for: .five).contains(177))
        XCTAssertEqual(ChannelPlan.slots(band: .six).last?.channel, 233)
    }
    func testDriverAndObservedChannelsAreUnionedWithoutRemovingUnavailableChannels() {
        let slots = ChannelPlan.slots(band: .five, observed: [184], supported: [32, 36, 36])
        XCTAssertTrue(slots.contains { $0.channel == 32 && $0.available == true })
        XCTAssertTrue(slots.contains { $0.channel == 177 && $0.available == false })
        XCTAssertEqual(slots.filter { $0.channel == 36 }.count, 1)
        XCTAssertEqual(slots.first?.frequencyMHz, 4920)
        XCTAssertEqual(slots.first?.channel, 184)
        let filtered = ChannelAnalysis.bins(networks: [], band: .five, observed: [184])
        XCTAssertEqual(filtered.first?.id, 184)
        XCTAssertEqual(filtered.first?.overlappingCount, 0)
        XCTAssertEqual(ChannelPlan.slots(band: .six).first?.channel, 2)
        XCTAssertEqual(ChannelPlan.slots(band: .six).first?.coordinate, -3)
        XCTAssertEqual(ChannelPlan.slots(band: .two).last?.coordinate, 15.4)
    }
    func testWidthCoverageAndHiddenAPs() {
        for (width, primary, center, count) in [(20, 1, 5955.0, 1), (40, 1, 5965.0, 2),
                (80, 1, 5985.0, 4), (160, 1, 6025.0, 8), (320, 1, 6105.0, 16)] {
            let bins = ChannelAnalysis.bins(networks: [ap(band: .six, primary: primary, width: width, center: center, ssid: "")], band: .six)
            XCTAssertEqual(bins.filter { $0.overlappingCount == 1 }.count, count, "\(width) MHz")
            XCTAssertEqual(bins.first(where: { $0.id == primary })?.primaryCount, 1)
        }
        // A wide AP without a center must not be drawn symmetrically around its primary channel.
        let unknown = ChannelAnalysis.bins(networks: [ap(width: 160, center: nil)], band: .five)
        XCTAssertEqual(unknown.filter { $0.overlappingCount > 0 }.map(\.id), [36])
        XCTAssertTrue(ChannelAnalysis.spectrum(networks: [ap(width: 160, center: nil)], band: .five).isEmpty)
    }
    func testSplitSpectrumNeverBridgesTheGapOrDoubleCountsAnAP() {
        var network = ap(primary: 100, width: nil, center: nil)
        network.spectrumSegments = [.init(centerMHz: 5530, widthMHz: 80), .init(centerMHz: 5775, widthMHz: 80)]
        let bins = ChannelAnalysis.bins(networks: [network], band: .five)
        XCTAssertEqual(bins.first(where: { $0.id == 132 })?.overlappingCount, 0)
        XCTAssertEqual(bins.first(where: { $0.id == 100 })?.overlappingCount, 1)
        XCTAssertEqual(network.widthLabel, "80+80 MHz")
        let points = ChannelAnalysis.spectrum(networks: [network], band: .five)
        XCTAssertEqual(points.count, 10)
        XCTAssertEqual(Set(points.map(\.seriesID)).count, 2)
        XCTAssertEqual(points.filter { $0.rssi == -110 }.count, 4)
        XCTAssertEqual(points.map(\.rssi).max(), -55)
        network.spectrumSegments?.append(.init(centerMHz: 5530, widthMHz: 80))
        XCTAssertEqual(ChannelAnalysis.bins(networks: [network], band: .five).first(where: { $0.id == 100 })?.overlappingCount, 1)
    }
    func testStrongestSignalAndBroadcastLoadHaveIndependentMissingValues() {
        let bins = ChannelAnalysis.bins(networks: [ap(rssi: -80, load: 0), ap(rssi: -42, load: 60), ap(rssi: nil)], band: .five)
        let primary = bins.first { $0.id == 36 }!
        XCTAssertEqual(primary.strongestRSSI, -42)
        XCTAssertEqual(primary.reportedUtilization, 60)
        XCTAssertEqual(primary.primaryCount, 3)
        XCTAssertNil(bins.first { $0.id == 40 }?.strongestRSSI)
        XCTAssertNil(bins.first { $0.id == 40 }?.reportedUtilization)
    }
    func testChartDataPreservesUnfilteredAxisAndFilteredRadioSummaries() {
        let hidden = ap(rssi: -118, ssid: "", load: 54)
        let unknownGeometry = ap(primary: 44, center: nil, rssi: -19)
        let noRSSI = ap(primary: 52, center: 5290, rssi: nil)
        let otherWidth = ap(primary: 184, width: 20, center: nil, rssi: -134)
        let otherBand = ap(band: .two, primary: 1, width: 80, center: nil)
        let snapshot = ChannelAnalysis.chartData(networks: [hidden, unknownGeometry, noRSSI, otherWidth, otherBand],
                                                 band: .five, width: "80 MHz", supported: [32, 36])

        XCTAssertEqual(snapshot.networkCount, 3)
        XCTAssertEqual(snapshot.missingGeometryCount, 1)
        XCTAssertEqual(snapshot.legendNetworks.map(\.id), [hidden.id])
        XCTAssertEqual(Set(snapshot.points.map(\.networkID)), [hidden.id])
        XCTAssertEqual(snapshot.points.map(\.rssi).min(), -123)
        XCTAssertEqual(snapshot.signalDomain, -123 ... -14)
        XCTAssertEqual(snapshot.bins.map(\.id), ChannelPlan.slots(band: .five, observed: [184], supported: [32, 36]).map(\.channel))
        XCTAssertEqual(snapshot.bins.first { $0.id == 184 }?.overlappingCount, 0)
        XCTAssertEqual(snapshot.bins.first { $0.id == 36 }?.reportedUtilization, 54)
        XCTAssertEqual(snapshot.bins.first { $0.id == 44 }?.strongestRSSI, -19)
    }
    func testIndexedCoverageMatchesWindowOverlapForUnusualSlotsAndSegmentEdges() {
        var split = ap(primary: 6, width: nil, center: nil)
        split.band = .two
        split.spectrumSegments = [.init(centerMHz: 2412, widthMHz: 20), .init(centerMHz: 2474.005, widthMHz: 20)]
        var duplicate = ap(band: .two, primary: 14, width: 40, center: 2484)
        duplicate.spectrumSegments = [.init(centerMHz: 2484, widthMHz: 40), .init(centerMHz: 2484, widthMHz: 40)]
        for (band, items, driver) in [(WiFiBand.two, [split, duplicate], [14]),
                                       (.five, [ap(primary: 184, width: 20, center: nil), ap(primary: 36)], [32, 36, 184]),
                                       (.six, [ap(band: .six, primary: 1, width: 320, center: 6105)], [2, 3, 233])] {
            let bins = ChannelAnalysis.bins(networks: items, band: band, supported: driver)
            for bin in bins {
                let center = Double(bin.slot.frequencyMHz)
                let overlapping = items.filter { network in
                    let segments = network.effectiveSegments
                    if segments.isEmpty { return network.channel == bin.id }
                    return segments.contains { min($0.upperMHz, center + 10) - max($0.lowerMHz, center - 10) > 0.01 }
                }
                XCTAssertEqual(bin.overlappingCount, overlapping.count, "\(band) channel \(bin.id)")
                XCTAssertEqual(bin.widths, Dictionary(grouping: overlapping, by: \.widthLabel).mapValues(\.count))
            }
        }
    }
    func testHiddenVersusWithheldSSIDAndBackwardsCompatibleExport() throws {
        let hidden = ap(width: 20, ssid: "")
        let unavailable = ap(width: nil, center: nil, ssid: nil)
        XCTAssertEqual(hidden.visibility, .hidden)
        XCTAssertEqual(unavailable.visibility, .unavailable)
        XCTAssertNotEqual(hidden.displayName, unavailable.displayName)
        XCTAssertEqual(ap(ssid: "Settings").displayName, "Settings")
        let csv = CSV.parse(String(decoding: Exporter.wifiCSV([hidden, unavailable]), as: UTF8.self))
        XCTAssertEqual(csv[1][18], "hidden")
        XCTAssertEqual(csv[2][18], "unavailable")
        XCTAssertEqual(csv[2][5], "")
        XCTAssertEqual(csv[2][20], "")
        let data = try JSONEncoder().encode(hidden)
        var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        for key in ["spectrumSegments", "ssidVisibility", "channelUtilizationPercent", "puncturingBitmap"] { legacy.removeValue(forKey: key) }
        let decoded = try JSONDecoder().decode(WiFiNetwork.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(decoded.visibility, .hidden)
        XCTAssertNil(decoded.spectrumSegments)
    }
}

final class OperatingChannelTests: XCTestCase {
    private func tlv(_ tag: UInt8, _ body: [UInt8]) -> Data { Data([tag, UInt8(body.count)] + body) }
    private func eht(width: UInt8, a: UInt8, b: UInt8, bitmap: UInt16? = nil) -> InformationElements {
        var bytes: [UInt8] = [106, bitmap == nil ? 1 : 3, 0, 0, 0, 0, width, a, b]
        if let bitmap { bytes += [UInt8(bitmap & 255), UInt8(bitmap >> 8)] }
        return InformationElements(tlv(255, bytes))
    }
    func testSSIDVisibilityAndLoad() {
        XCTAssertEqual(InformationElements(tlv(0, [])).ssidVisibility, .hidden)
        XCTAssertEqual(InformationElements(tlv(0, [0, 0])).ssidVisibility, .hidden)
        XCTAssertEqual(InformationElements(tlv(0, Array("日本語".utf8))).advertisedSSID, "日本語")
        XCTAssertNil(InformationElements(nil).ssidVisibility)
        XCTAssertNil(InformationElements(tlv(0, [255])).advertisedSSID)
        XCTAssertEqual(InformationElements(tlv(11, [0, 0, 255, 0, 0])).channelUtilizationPercent, 100)
        XCTAssertEqual(InformationElements(tlv(11, [0, 0, 0, 0, 0])).channelUtilizationPercent, 0)
        XCTAssertNil(InformationElements(tlv(11, [0, 0, 255])).channelUtilizationPercent)
    }
    func testHTAndVHTCenters() {
        let ht = InformationElements(tlv(61, [6, 5] + Array(repeating: 0, count: 20)))
        XCTAssertEqual(ht.operation(for: .two)?.centers, [8])
        XCTAssertEqual(ht.operation(for: .two)?.widthMHz, 40)
        XCTAssertEqual(ht.operation(for: .two)?.segments(band: .two, primary: 6)?.first?.centerMHz, 2447)
        let vht = InformationElements(tlv(192, [1, 42, 50, 0, 0]))
        XCTAssertEqual(vht.operation(for: .five)?.centers, [50])
        XCTAssertEqual(vht.operation(for: .five)?.widthMHz, 160)
        let split = InformationElements(tlv(192, [1, 106, 155, 0, 0]))
        XCTAssertNil(split.operation(for: .five)?.widthMHz)
        XCTAssertEqual(split.operation(for: .five)?.segments(band: .five, primary: 100)?.count, 2)
    }
    func testHE160AndEHT320UseFullWidthCenter() {
        let he = InformationElements(tlv(255, [36, 0, 0, 2, 0, 0, 0, 37, 3, 39, 47, 0]))
        XCTAssertEqual(he.sixGHzWidth, 160)
        XCTAssertEqual(he.operation(for: .six)?.centers, [47])
        let operation = eht(width: 4, a: 175, b: 191).operation(for: .six)
        XCTAssertEqual(operation?.widthMHz, 320)
        XCTAssertEqual(operation?.centers, [191])
        XCTAssertEqual(operation?.segments(band: .six, primary: 165)?.first?.centerMHz, 6905)
        XCTAssertNil(eht(width: 4, a: 175, b: 191).operation(for: .five))
        XCTAssertNil(operation?.segments(band: .six, primary: 37))
        XCTAssertNil(operation?.segments(band: .five, primary: 165))
    }
    func testPuncturingRetainsGapsAndValidatesPrimary() {
        let op = eht(width: 4, a: 15, b: 31, bitmap: 1 << 4).operation(for: .six)!
        let segments = op.segments(band: .six, primary: 1)!
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments.map(\.widthMHz), [80, 220])
        XCTAssertEqual(segments[1].lowerMHz - segments[0].upperMHz, 20)
        XCTAssertNil(op.segments(band: .six, primary: 17))
        XCTAssertNil(eht(width: 2, a: 7, b: 0, bitmap: 1 << 8).operation(for: .six)?.segments(band: .six, primary: 1))
    }
    func testMalformedOperationElementsNeverFabricateWidths() {
        let complete: [UInt8] = [106, 3, 0, 0, 0, 0, 4, 15, 31, 0, 0]
        for length in 0..<complete.count {
            XCTAssertNil(InformationElements(tlv(255, Array(complete.prefix(length)))).operation(for: .six))
        }
        XCTAssertNil(eht(width: 7, a: 15, b: 31).operation(for: .six))
        for count in 0..<22 { XCTAssertNil(InformationElements(tlv(61, Array(repeating: 1, count: count))).operation(for: .two)) }
    }
}

final class LocalizationTests: XCTestCase {
    func testDefaultEnglishAndSafeMessageSubstitution() {
        XCTAssertEqual(NetScopeLocalization.text("网段扫描", language: .english), "Network Scan")
        let rawName = "Settings%@;$(literal)日本語"
        let message = M("Channel %@, %@", 37, rawName)
        XCTAssertEqual(NetScopeLocalization.text(message, language: .english), "Channel 37, " + rawName)
        let nested = M("%@ • %@ responding devices • %@/%@ addresses", M("已停止"), 2, 8, 8)
        XCTAssertEqual(NetScopeLocalization.text(nested, language: .english), "Stopped • 2 responding devices • 8/8 addresses")
        XCTAssertFalse(ScanError.tooLarge(5000).localizedDescription.contains("NetScope:"))
    }
}
