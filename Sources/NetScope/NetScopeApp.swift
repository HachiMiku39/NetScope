import SwiftUI
import NetScopeCore
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main struct NetScopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup("NetScope") {
            ContentView().environmentObject(model).netScopeScrollEdges()
                .frame(minWidth: 1180, minHeight: 800)
                .preferredColorScheme(model.appearance.theme.colorScheme)
                .environment(\.locale, model.appearance.locale)
                .tint(Palette.accent)
        }
        .defaultSize(width: 1440, height: 960)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu(T("扫描")) {
                Button(T("扫描当前页面")) { if model.workspace == .lan { model.scanLAN() } else if model.workspace == .wifi { model.scanWiFi() } }
                    .keyboardShortcut("r", modifiers: .command)
                Button(T("停止扫描")) {
                    if model.lanBusy { model.stopLAN() }
                    if model.canStopWiFi { model.stopWiFi() }
                }
                    .keyboardShortcut(".", modifiers: .command)
                Divider()
                Button(T("导出 CSV")) { model.export(json: false) }.keyboardShortcut("e", modifiers: .command)
                Button(T("导出 JSON")) { model.export(json: true) }
            }
        }
    }
}
