import SwiftUI
import AppKit
import NetScopeCore

enum AppTheme: String, CaseIterable, Identifiable {
    case day, night, miku
    var id: String { rawValue }
    var name: String { switch self { case .day: return T("Day"); case .night: return T("Night"); case .miku: return "Miku" } }
    var icon: String { switch self { case .day: return "sun.max"; case .night: return "moon.stars"; case .miku: return "music.note" } }
    var colorScheme: ColorScheme { self == .day ? .light : .dark }
}

@MainActor final class AppAppearance: ObservableObject {
    static let shared = AppAppearance()
    @Published var theme: AppTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "NetScope.theme"); applyAppearance() }
    }
    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "NetScope.language")
            UserDefaults.standard.set([language.rawValue, "en"], forKey: "AppleLanguages")
        }
    }
    var locale: Locale { Locale(identifier: language.rawValue) }
    private init() {
        theme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "NetScope.theme") ?? "day") ?? .day
        language = NetScopeLocalization.language
        UserDefaults.standard.set([language.rawValue, "en"], forKey: "AppleLanguages")
    }
    func applyAppearance() { NSApplication.shared.appearance = NSAppearance(named: theme == .day ? .aqua : .darkAqua) }
}

enum Palette {
    static var theme: AppTheme { AppTheme(rawValue: UserDefaults.standard.string(forKey: "NetScope.theme") ?? "day") ?? .day }
    static var background: Color {
        switch theme { case .day: return Color(red: 0.96, green: 0.97, blue: 0.985)
        case .night: return Color(red: 0.065, green: 0.075, blue: 0.095)
        case .miku: return Color(red: 0.025, green: 0.095, blue: 0.11) }
    }
    static var sidebar: Color { theme == .day ? .white.opacity(0.45) : .white.opacity(0.025) }
    static var panel: Color {
        switch theme { case .day: return .white.opacity(0.85); case .night: return Color(red: 0.12, green: 0.135, blue: 0.16)
        case .miku: return Color(red: 0.045, green: 0.14, blue: 0.16) }
    }
    static var line: Color { theme == .day ? .black.opacity(0.08) : .white.opacity(0.08) }
    static var accent: Color {
        theme == .miku ? Color(red: 0.20, green: 0.83, blue: 0.78)
        : theme == .day ? Color(red: 0.13, green: 0.43, blue: 0.87) : Color(red: 0.40, green: 0.66, blue: 1)
    }
    static var secondaryAccent: Color { theme == .miku ? Color(red: 0.96, green: 0.38, blue: 0.57) : .purple }
    static var muted: Color { Color(nsColor: .secondaryLabelColor) }
    static func band(_ band: WiFiBand) -> Color {
        switch band { case .two: return accent; case .five: return theme == .miku ? secondaryAccent : .indigo
        case .six: return theme == .miku ? Color(red: 0.56, green: 0.9, blue: 0.8) : .purple; case .unknown: return .gray }
    }
    static func signal(_ rssi: Int?) -> Color {
        guard let rssi else { return .gray }
        if rssi >= -60 { return accent }; if rssi >= -75 { return theme == .day ? .orange : .yellow }; return .orange
    }
    static let bandwidths = ["20 MHz", "40 MHz", "80 MHz", "160 MHz", "320 MHz", "80+80 MHz", "Unknown"]
    static func bandwidth(_ width: String) -> Color {
        let colors: [Color] = [accent, .cyan, .indigo, secondaryAccent, .orange, .purple, .gray]
        return colors[bandwidths.firstIndex(of: width) ?? 6]
    }
    static func network(_ id: String) -> Color {
        var hash: UInt64 = 14695981039346656037
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let palette: [Color] = [accent, secondaryAccent, .orange, .indigo, .green, .purple, .cyan, .pink]
        return palette[Int(hash % UInt64(palette.count))]
    }
}

private struct GlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Palette.panel, in: RoundedRectangle(cornerRadius: 14))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(Palette.accent.opacity(0.04)), in: RoundedRectangle(cornerRadius: 14))
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
extension View {
    func netScopeGlass() -> some View { modifier(GlassSurface()) }
    func netScopePanel(radius: Double = 18) -> some View {
        background(Palette.panel, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Palette.line, lineWidth: 0.5))
    }
}

struct AppearanceMenus: View {
    @ObservedObject var appearance = AppAppearance.shared
    var body: some View {
        HStack(spacing: 12) {
            Menu {
                Picker(T("Theme"), selection: $appearance.theme) {
                    ForEach(AppTheme.allCases) { theme in Label(theme.name, systemImage: theme.icon).tag(theme) }
                }
            } label: { Label(appearance.theme.name, systemImage: appearance.theme.icon) }.help(T("Choose a theme"))
            Menu {
                Picker(T("Language"), selection: $appearance.language) {
                    ForEach(AppLanguage.allCases) { language in Text(language.nativeName).tag(language) }
                }
            } label: { Label(T("Language"), systemImage: "globe") }.help(T("Choose a language"))
        }
    }
}

struct AppearanceSettings: View {
    @ObservedObject var appearance = AppAppearance.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(T("Appearance & Language"), systemImage: "paintpalette").font(.system(size: 14, weight: .semibold))
            Picker(T("Theme"), selection: $appearance.theme) {
                ForEach(AppTheme.allCases) { theme in Label(theme.name, systemImage: theme.icon).tag(theme) }
            }.pickerStyle(.segmented)
            HStack {
                Text(T("Language")); Spacer()
                Picker(T("Language"), selection: $appearance.language) {
                    ForEach(AppLanguage.allCases) { language in Text(language.nativeName).tag(language) }
                }.labelsHidden().frame(width: 230)
            }
            Text(T("Language and theme apply immediately. English is the default language."))
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            Text(T("macOS controls permission dialog titles and buttons; they may use its language. Reopen NetScope after changing language to refresh localized system text."))
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            Text(T("Liquid Glass on macOS 26 and later; adaptive materials on earlier versions. Reduce Transparency is respected."))
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
        }.font(.system(size: 12)).padding(20).netScopePanel()
    }
}

// These panels already have their own header and padding; keep scan data unobscured.
private struct ClearScrollEdges: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.scrollEdgeEffectHidden() }
        else { content }
    }
}
extension View {
    func netScopeScrollEdges() -> some View { modifier(ClearScrollEdges()) }
}
