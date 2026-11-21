import SwiftUI
import AppKit
import NetScopeCore

@MainActor final class TelnetSession: ObservableObject {
    @Published var host = "192.168.1.1"
    @Published var port = "23"
    @Published var sshUser = "root"
    @Published var sshPort = "22"
    @Published var input = ""
    @Published var hideInput = false
    @Published var localEcho = false
    @Published var transcript = ""
    @Published var busy = false
    @Published var connected = false
    @Published var status = "未连接"
    @Published var remoteEcho = false
    private let client = TelnetClient()
    private var decoder = TelnetTextDecoder()
    private var run = UUID()
    private var received = 0

    func connect() {
        guard !busy else { return }
        do {
            let host = try ManagementAddress.host(host)
            guard let port = UInt16(port), port > 0 else { throw ScanError.unavailable("端口范围为 1–65535。") }
            self.host = host; input = ""; received = 0; remoteEcho = false
            decoder = TelnetTextDecoder(); busy = true; connected = false
            status = M("正在连接 %@:%@…", host, port)
            append(F("\n[连接 %@:%@]\n", host, port))
            let run = UUID(); self.run = run
            client.connect(host: host, port: port) { [weak self] event in
                Task { @MainActor in
                    guard let self, self.run == run else { return }
                    switch event {
                    case .connected: self.connected = true; self.status = M("已连接 %@:%@", host, port)
                    case .remoteEcho(let value): self.remoteEcho = value
                    case .output(let data): self.received += data.count; self.append(self.decoder.receive(data))
                    case .closed(let reason):
                        self.busy = false; self.connected = false; self.status = reason; self.input = ""
                        self.append("\n[\(T(reason))]\n")
                    }
                }
            }
        } catch { status = error.localizedDescription }
    }
    func disconnect() { client.disconnect() }
    func sendInput() {
        guard connected, input.utf8.count <= 65_536 else { return }
        let text = input; input = ""
        if localEcho, !remoteEcho, !hideInput { append(text + "\n") }
        client.send(TelnetCodec.encodeLine(text))
    }
    func sendControl(_ byte: UInt8) { if connected { client.send(Data([byte])) } }
    func pasteInput() {
        if let text = NSPasteboard.general.string(forType: .string), text.utf8.count <= 65_536 { input = text }
    }
    func clear() { transcript = "" }
    func openSSH() {
        do {
            guard let port = UInt16(sshPort), port > 0 else { throw ScanError.unavailable("SSH 端口范围为 1–65535。") }
            let url = try ManagementAddress.sshURL(host: host, port: port, user: sshUser)
            if !NSWorkspace.shared.open(url) { status = "无法打开 SSH 终端，请检查系统 Terminal 是否可用。" }
        } catch { status = error.localizedDescription }
    }
    private func append(_ text: String) {
        guard !text.isEmpty else { return }
        for char in text {
            if char == "\u{8}" { if !transcript.isEmpty { transcript.removeLast() } }
            else { transcript.append(char) }
        }
        if transcript.count > 200_000 { transcript = T("[较早输出已截断]\n") + String(transcript.suffix(150_000)) }
    }
}

struct TelnetView: View {
    @ObservedObject var session: TelnetSession
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                TextField(T("路由器 IP / 主机名"), text: $session.host).textFieldStyle(.roundedBorder).frame(minWidth: 220).disabled(session.busy)
                Text(T("Telnet 端口")).font(.system(size: 11)).foregroundStyle(Palette.muted)
                TextField("23", text: $session.port).textFieldStyle(.roundedBorder).frame(width: 65).disabled(session.busy)
                if session.busy { Button(T("断开")) { session.disconnect() } }
                else { Button(T("连接 Telnet")) { session.connect() }.buttonStyle(.borderedProminent) }
            }.padding(14).background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Circle().fill(session.connected ? Palette.accent : Palette.muted).frame(width: 6, height: 6)
                Text(T(session.status)).font(.system(size: 12)).textSelection(.enabled)
                Spacer()
                Text(T("Telnet · 明文 · 行模式")).font(.system(size: 10)).foregroundStyle(Palette.muted)
                Button(T("清空显示")) { session.clear() }
            }
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.transcript.isEmpty ? T("连接后，设备返回内容会显示在这里。") : session.transcript)
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(session.transcript.isEmpty ? Color.gray : .white)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("end")
                    }.padding(16)
                }.netScopeScrollEdges().background(Color(red: 0.055, green: 0.07, blue: 0.09), in: RoundedRectangle(cornerRadius: 10))
                    .onChange(of: session.transcript) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            HStack(spacing: 10) {
                if session.hideInput {
                    SecureField(T("隐藏输入"), text: $session.input).textFieldStyle(.roundedBorder).onSubmit { session.sendInput() }
                } else {
                    TextField(T("输入命令或回复；Enter 发送"), text: $session.input, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...4).onSubmit { session.sendInput() }
                }
                Button(T("粘贴")) { session.pasteInput() }
                Button(T("发送")) { session.sendInput() }.buttonStyle(.borderedProminent).disabled(!session.connected || session.input.utf8.count > 65_536)
            }
            HStack(spacing: 14) {
                Toggle(T("隐藏输入"), isOn: $session.hideInput).toggleStyle(.checkbox)
                Toggle(T("本地回显"), isOn: $session.localEcho).toggleStyle(.checkbox)
                Spacer()
                Button("Ctrl+C") { session.sendControl(3) }.disabled(!session.connected)
                Button("Ctrl+D") { session.sendControl(4) }.disabled(!session.connected)
                Button("Esc") { session.sendControl(27) }.disabled(!session.connected)
            }.font(.system(size: 11))
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("OpenWrt / SSH").font(.system(size: 12, weight: .medium))
                    Text(T("当前 OpenWrt 通常使用 SSH。Telnet 适用于已启用它的系统或部分旧版救援环境。"))
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                Spacer()
                TextField(T("用户"), text: $session.sshUser).textFieldStyle(.roundedBorder).frame(width: 75)
                TextField(T("SSH 端口"), text: $session.sshPort).textFieldStyle(.roundedBorder).frame(width: 60)
                Button(T("SSH 打开系统终端")) { session.openSSH() }
            }.padding(13).background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
            Text(T("粘贴内容先显示在输入框，点击发送才执行。行模式适合登录、命令与日志；vi / top 等完整终端交互请使用 SSH 入口。"))
                .font(.system(size: 10)).foregroundStyle(Palette.muted)
        }
    }
}
