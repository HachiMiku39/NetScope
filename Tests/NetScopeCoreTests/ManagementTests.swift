import XCTest
@testable import NetScopeCore

final class TelnetProtocolTests: XCTestCase {
    func testNegotiationAcrossEveryPacketBoundary() {
        let stream = Data([255, 251, 1, 255, 251, 3, 255, 253, 24] + Array("login: ".utf8) + [255, 255])
        for split in 0...stream.count {
            var codec = TelnetCodec()
            let a = codec.receive(stream.prefix(split)), b = codec.receive(stream.dropFirst(split))
            XCTAssertEqual(a.reply + b.reply, Data([255, 253, 1, 255, 253, 3, 255, 251, 24]))
            XCTAssertEqual(a.payload + b.payload, Data(Array("login: ".utf8) + [255]))
            XCTAssertTrue(codec.remoteEcho)
        }
    }
    func testDuplicateAndDisabledOptionsDoNotLoop() {
        var codec = TelnetCodec()
        XCTAssertEqual(codec.receive(Data([255, 251, 1, 255, 251, 1])).reply, Data([255, 253, 1]))
        XCTAssertEqual(codec.receive(Data([255, 252, 1, 255, 252, 1])).reply, Data([255, 254, 1]))
        XCTAssertFalse(codec.remoteEcho)
        XCTAssertEqual(codec.receive(Data([255, 253, 3, 255, 253, 3])).reply, Data([255, 251, 3]))
        XCTAssertEqual(codec.receive(Data([255, 254, 3, 255, 254, 3])).reply, Data([255, 252, 3]))
        XCTAssertEqual(codec.receive(Data([255, 251, 99, 255, 253, 1])).reply, Data([255, 254, 99, 255, 252, 1]))
    }
    func testTerminalTypeAndOversizedSubnegotiation() {
        var codec = TelnetCodec()
        _ = codec.receive(Data([255, 253, 24]))
        var response = Data()
        for byte in [UInt8(255), 250, 24, 1, 255, 240] { response += codec.receive(Data([byte])).reply }
        XCTAssertEqual(response, Data([255, 250, 24, 0] + Array("DUMB".utf8) + [255, 240]))
        let oversized = Data([255, 250, 24, 1] + Array(repeating: UInt8(0), count: 10_000) + [255, 240] + Array("ok".utf8))
        let result = codec.receive(oversized)
        XCTAssertEqual(result.payload, Data("ok".utf8)); XCTAssertTrue(result.reply.isEmpty)
    }
    func testNVTLineEndingsAndEmptyInput() {
        XCTAssertEqual(TelnetCodec.encodeLine("echo test"), Data("echo test\r\n".utf8))
        XCTAssertEqual(TelnetCodec.encodeLine("a\r\nb\rc\n"), Data("a\r\nb\r\nc\r\n".utf8))
        XCTAssertEqual(TelnetCodec.encodeLine(""), Data([13, 10]))
    }
    func testUnicodeAndEscapeSequencesAcrossPackets() {
        let input = Data("路由器🙂\r\n\u{1b}[31mred\u{1b}[0m\u{1b}]0;ignored title\u{7}!\r\u{0}next\u{8}\u{1}".utf8)
        for split in 0...input.count {
            var decoder = TelnetTextDecoder()
            let output = decoder.receive(input.prefix(split)) + decoder.receive(input.dropFirst(split))
            XCTAssertEqual(output, "路由器🙂\nred!\nnext\u{8}", "split \(split)")
        }
        var decoder = TelnetTextDecoder()
        XCTAssertEqual(decoder.receive(Data()), "")
        XCTAssertEqual(decoder.receive(Data([0xFF, 65])), "�A")
    }
}

final class ManagementAddressTests: XCTestCase {
    func testWebAddressAcceptsHTTPAndHTTPSOnly() throws {
        XCTAssertEqual(try ManagementAddress.webURL(" 192.168.1.1/cgi-bin/luci ").absoluteString, "http://192.168.1.1/cgi-bin/luci")
        XCTAssertEqual(try ManagementAddress.webURL("https://router.local:8443/").port, 8443)
        for value in ["", "file:///tmp/test", "javascript://alert(1)", "ftp://router.local", "http://user:password@router.local", "http://router.local:0", "http://router.local:65536", "http://router.local/a b"] {
            XCTAssertThrowsError(try ManagementAddress.webURL(value), value)
        }
    }
    func testSSHAddressDoesNotInterpolateShellSyntax() throws {
        let url = try ManagementAddress.sshURL(host: "192.168.1.1", port: 2222, user: "root")
        XCTAssertEqual(url.absoluteString, "ssh://root@192.168.1.1:2222")
        for host in ["-oProxyCommand=x", "router;id", "$(id)", "root@router", "router/test", "router name"] {
            XCTAssertThrowsError(try ManagementAddress.host(host))
        }
        XCTAssertThrowsError(try ManagementAddress.sshURL(host: "router.local", port: 22, user: "root;id"))
    }
    func testGatewayMustBeAnIPv4Address() {
        XCTAssertEqual(ManagementAddress.gateway(fromRoute: "route to: default\n   gateway: 192.168.1.1\n interface: en0\n"), "192.168.1.1")
        XCTAssertNil(ManagementAddress.gateway(fromRoute: " gateway: link#1\n"))
        XCTAssertNil(ManagementAddress.gateway(fromRoute: " gateway: 192.168.1.256\n"))
    }
}
