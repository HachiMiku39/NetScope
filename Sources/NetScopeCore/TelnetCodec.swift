import Foundation

/// Incremental RFC 854 negotiation. A TCP packet can end anywhere in an IAC sequence.
public struct TelnetCodec: Sendable {
    private enum State { case data, iac, option, sub, subIAC }
    private var state = State.data
    private var command: UInt8 = 0
    private var sub: [UInt8] = []
    private var subOverflow = false
    private var remoteOptions = Set<UInt8>()
    private var localOptions = Set<UInt8>()
    public var remoteEcho: Bool { remoteOptions.contains(1) }
    public init() {}

    public mutating func receive(_ data: Data) -> (payload: Data, reply: Data) {
        var payload = Data(), reply = Data()
        for byte in data {
            switch state {
            case .data:
                if byte == 255 { state = .iac } else { payload.append(byte) }
            case .iac:
                if byte == 255 { payload.append(255); state = .data }
                else if [251, 252, 253, 254].contains(byte) { command = byte; state = .option }
                else if byte == 250 { sub = []; subOverflow = false; state = .sub }
                else { state = .data }
            case .option:
                switch command {
                case 251: // WILL: binary, remote echo, suppress-go-ahead.
                    if [0, 1, 3].contains(byte) {
                        if remoteOptions.insert(byte).inserted { reply += Data([255, 253, byte]) }
                    } else { reply += Data([255, 254, byte]) }
                case 252: // WONT
                    if remoteOptions.remove(byte) != nil { reply += Data([255, 254, byte]) }
                case 253: // DO: binary, suppress-go-ahead, terminal type (DUMB).
                    if [0, 3, 24].contains(byte) {
                        if localOptions.insert(byte).inserted { reply += Data([255, 251, byte]) }
                    } else { reply += Data([255, 252, byte]) }
                case 254: // DONT
                    if localOptions.remove(byte) != nil { reply += Data([255, 252, byte]) }
                default: break
                }
                state = .data
            case .sub:
                if byte == 255 { state = .subIAC }
                else if sub.count < 4096 { sub.append(byte) }
                else { subOverflow = true }
            case .subIAC:
                if byte == 240 {
                    if !subOverflow, sub == [24, 1], localOptions.contains(24) {
                        reply += Data([255, 250, 24, 0] + Array("DUMB".utf8) + [255, 240])
                    }
                    sub = []; state = .data
                } else if byte == 255 {
                    if sub.count < 4096 { sub.append(255) } else { subOverflow = true }
                    state = .sub
                } else { state = .sub }
            }
        }
        return (payload, reply)
    }
    public static func encodeLine(_ text: String) -> Data {
        var bytes = [UInt8]()
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for byte in normalized.utf8 {
            if byte == 10 { bytes += [13, 10] }
            else if byte == 255 { bytes += [255, 255] }
            else { bytes.append(byte) }
        }
        if !normalized.hasSuffix("\n") { bytes += [13, 10] }
        return Data(bytes)
    }
}

/// Plain text, line-mode output. ANSI/OSC control sequences never execute.
public struct TelnetTextDecoder: Sendable {
    private enum EscapeState { case normal, escape, csi, osc, oscEscape }
    private var escape = EscapeState.normal
    private var pending: [UInt8] = []
    private var cr = false
    public init() {}
    public mutating func receive(_ data: Data) -> String {
        pending += data
        guard !pending.isEmpty else { return "" }
        var count = pending.count
        // Preserve a trailing incomplete UTF-8 code point across TCP packets.
        for length in 1...min(3, pending.count) {
            let index = pending.count - length
            let lead = pending[index]
            let expected = (0xC2...0xDF).contains(lead) ? 2 : (0xE0...0xEF).contains(lead) ? 3 : (0xF0...0xF4).contains(lead) ? 4 : 0
            if expected > length, pending[(index + 1)...].allSatisfy({ (0x80...0xBF).contains($0) }) { count = index; break }
        }
        let text = String(decoding: pending.prefix(count), as: UTF8.self)
        pending.removeFirst(count)
        var output = ""
        for scalar in text.unicodeScalars {
            let code = scalar.value
            switch escape {
            case .escape:
                if code == 91 { escape = .csi } else if code == 93 { escape = .osc } else { escape = .normal }
            case .csi: if (0x40...0x7E).contains(code) { escape = .normal }
            case .osc:
                if code == 7 { escape = .normal } else if code == 27 { escape = .oscEscape }
            case .oscEscape: escape = code == 92 ? .normal : .osc
            case .normal:
                if code == 27 { escape = .escape; continue }
                if cr {
                    output.append("\n"); cr = false
                    if code == 10 || code == 0 { continue }
                }
                if code == 13 { cr = true }
                else if code == 8 { output.unicodeScalars.append(scalar) }
                else if code == 9 || code == 10 || code >= 32 { output.unicodeScalars.append(scalar) }
            }
        }
        return output
    }
}
