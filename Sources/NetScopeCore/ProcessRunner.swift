import Foundation
import Darwin

public struct CommandResult: Sendable {
    public var status: Int32
    public var output: String
    public var timedOut: Bool
}

private final class RunningCommand: @unchecked Sendable {
    // DispatchSource, Process callbacks and cancellation all update state on this queue.
    private let queue = DispatchQueue(label: "netscope.process")
    private var continuation: CheckedContinuation<CommandResult, Never>?
    private var cancelled = false
    private let process = Process()
    private var outputReader: DispatchSourceRead?
    private var outputDescriptor: Int32 = -1
    private var outputData = Data()
    private var terminationStatus: Int32?
    private var timeoutWork: DispatchWorkItem?

    func start(path: String, arguments: [String], timeout: Double, continuation: CheckedContinuation<CommandResult, Never>) {
        queue.async { [self] in
            launch(path: path, arguments: arguments, timeout: timeout, continuation: continuation)
        }
    }

    private func launch(path: String, arguments: [String], timeout: Double, continuation: CheckedContinuation<CommandResult, Never>) {
        self.continuation = continuation
        guard !cancelled else { finish(status: -1); return }

        let pipe = Pipe()
        let output = pipe.fileHandleForReading
        let descriptor = output.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            finish(status: -1, error: error.localizedDescription)
            return
        }

        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        process.standardOutput = pipe; process.standardError = pipe
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            guard let self else { return }
            self.queue.async {
                self.terminationStatus = status
                self.finishIfReady()
            }
        }
        do {
            try process.run()
        } catch {
            finish(status: -1, error: error.localizedDescription)
            return
        }

        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        outputDescriptor = descriptor
        outputReader = reader
        reader.setEventHandler { [weak self] in
            self?.drainOutput()
            self?.finishIfReady()
        }
        reader.setCancelHandler { try? output.close() }
        reader.resume()

        let deadline = DispatchWorkItem { [weak self] in self?.stopOnQueue(timedOut: true) }
        timeoutWork = deadline
        queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
    }

    private func drainOutput() {
        guard outputReader != nil else { return }
        var buffer = [UInt8](repeating: 0, count: 16_384)
        // A bounded drain lets the timeout or cancellation run even if output never stops.
        for _ in 0..<16 {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(outputDescriptor, bytes.baseAddress, bytes.count)
            }
            if count > 0 {
                outputData.append(contentsOf: buffer.prefix(count))
            } else if count == 0 {
                closeOutput()
                return
            } else if errno != EINTR {
                if errno != EAGAIN && errno != EWOULDBLOCK { closeOutput() }
                return
            }
        }
    }

    func stop() { queue.async { [self] in stopOnQueue(timedOut: false) } }

    private func stopOnQueue(timedOut: Bool) {
        cancelled = true
        guard continuation != nil else { return }
        drainOutput()
        if process.isRunning {
            process.terminate()
            let pid = process.processIdentifier
            queue.asyncAfter(deadline: .now() + 0.15) { [process] in
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
        // A descendant may still hold the writer after the direct child has exited.
        finish(status: -1, timedOut: timedOut)
    }

    private func finishIfReady() {
        guard let status = terminationStatus, outputReader == nil else { return }
        finish(status: status)
    }

    private func closeOutput() {
        outputReader?.cancel()
        outputReader = nil
        outputDescriptor = -1
    }

    private func finish(status: Int32, timedOut: Bool = false, error: String? = nil) {
        guard let callback = continuation else { return }
        continuation = nil
        timeoutWork?.cancel(); timeoutWork = nil
        closeOutput()
        let output = error ?? String(decoding: outputData, as: UTF8.self)
        callback.resume(returning: CommandResult(status: status, output: output, timedOut: timedOut))
    }
}

public enum ProcessRunner {
    /// Executable and argv are separate; device input is never passed to a shell.
    public static func run(_ path: String, _ arguments: [String], timeout: Double = 1.5) async -> CommandResult {
        let command = RunningCommand()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { command.start(path: path, arguments: arguments, timeout: timeout, continuation: $0) }
        } onCancel: { command.stop() }
    }
}
