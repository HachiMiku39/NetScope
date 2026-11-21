import Foundation
import Network

public enum TelnetEvent: Sendable {
    case connected, output(Data), remoteEcho(Bool), closed(String)
}

public final class TelnetClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "netscope.telnet")
    private var connection: NWConnection?
    private var codec = TelnetCodec()
    private var callback: (@Sendable (TelnetEvent) -> Void)?
    private var deadline: DispatchWorkItem?
    private var generation = UUID()
    private var ready = false
    public init() {}
    public func connect(host: String, port: UInt16, events: @escaping @Sendable (TelnetEvent) -> Void) {
        queue.async { [self] in
            close("连接已替换")
            generation = UUID(); let run = generation
            codec = TelnetCodec(); callback = events; ready = false
            let connection = NWConnection(host: .init(host), port: .init(rawValue: port)!, using: .tcp)
            self.connection = connection
            connection.stateUpdateHandler = { [weak self] state in
                guard let self, self.generation == run else { return }
                switch state {
                case .ready:
                    self.ready = true; self.deadline?.cancel(); self.deadline = nil
                    self.callback?(.connected); self.receive(run)
                case .failed(let error): self.close(error.localizedDescription)
                case .waiting(let error):
                    if case .posix(.ECONNREFUSED) = error { self.close("连接被拒绝，目标端口没有可用的 Telnet 服务。") }
                case .cancelled: self.close("连接已关闭")
                default: break
                }
            }
            let deadline = DispatchWorkItem { [weak self] in
                guard let self, self.generation == run, !self.ready else { return }
                self.close("连接超时，请检查目标地址、端口与网络。")
            }
            self.deadline = deadline
            queue.asyncAfter(deadline: .now() + 8, execute: deadline)
            connection.start(queue: queue)
        }
    }
    private func receive(_ run: UUID) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self, self.generation == run else { return }
            if let data, !data.isEmpty {
                let previousEcho = self.codec.remoteEcho
                let parsed = self.codec.receive(data)
                if !parsed.reply.isEmpty { self.sendOnQueue(parsed.reply, run: run) }
                if previousEcho != self.codec.remoteEcho { self.callback?(.remoteEcho(self.codec.remoteEcho)) }
                if !parsed.payload.isEmpty { self.callback?(.output(parsed.payload)) }
            }
            if let error { self.close(error.localizedDescription) }
            else if complete { self.close("远端已关闭连接") }
            else { self.receive(run) }
        }
    }
    private func sendOnQueue(_ data: Data, run: UUID) {
        guard ready, let connection else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error, let self, self.generation == run { self.close(error.localizedDescription) }
        })
    }
    public func send(_ data: Data) { queue.async { [self] in sendOnQueue(data, run: generation) } }
    public func disconnect() { queue.async { [self] in close("已断开连接") } }
    private func close(_ reason: String) {
        generation = UUID(); ready = false
        deadline?.cancel(); deadline = nil
        connection?.stateUpdateHandler = nil; connection?.cancel(); connection = nil
        let events = callback; callback = nil
        events?(.closed(reason))
    }
}
