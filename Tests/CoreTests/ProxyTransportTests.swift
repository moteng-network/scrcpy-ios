#if canImport(Network)
import XCTest
import Network
import Darwin
@testable import ScrcpyCore

final class ProxyTransportTests: XCTestCase {
    private func read(_ fd: Int32, _ length: Int) throws -> Data {
        var data=Data(count:length), offset=0
        while offset < length {
            let count=data.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress!.advanced(by:offset),length-offset) }
            guard count > 0 else { throw ProxyFailure.response };offset += count
        }
        return data
    }
    private func write(_ fd: Int32, _ data: Data) throws {
        var offset=0
        while offset < data.count {
            let count=data.withUnsafeBytes { Darwin.write(fd,$0.baseAddress!.advanced(by:offset),data.count-offset) }
            guard count > 0 else { throw ProxyFailure.response };offset += count
        }
    }
    private func server(_ handler: @escaping (Int32) throws -> Void, client: (Int) throws -> Void) throws {
        let listener=socket(AF_INET,SOCK_STREAM,0);XCTAssertGreaterThanOrEqual(listener,0)
        defer { Darwin.close(listener) }
        var address=sockaddr_in();address.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);address.sin_family=sa_family_t(AF_INET);address.sin_addr.s_addr=inet_addr("127.0.0.1")
        let bound=withUnsafePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.bind(listener,$0,socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        XCTAssertEqual(bound,0);XCTAssertEqual(listen(listener,1),0)
        var length=socklen_t(MemoryLayout<sockaddr_in>.size)
        XCTAssertEqual(withUnsafeMutablePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { getsockname(listener,$0,&length) } },0)
        let done=expectation(description:"owned proxy finished")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            let peer=accept(listener,nil,nil);guard peer >= 0 else { XCTFail("Proxy accept failed");return };defer { Darwin.close(peer) }
            var timeout=timeval(tv_sec:3,tv_usec:0), noSignal:Int32=1
            setsockopt(peer,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
            setsockopt(peer,SOL_SOCKET,SO_NOSIGPIPE,&noSignal,socklen_t(MemoryLayout<Int32>.size))
            do { try handler(peer) } catch { XCTFail("Proxy server failed: \(error)") }
        }
        defer { wait(for:[done],timeout:5) }
        try client(Int(UInt16(bigEndian:address.sin_port)))
    }
    func testDelayedControlAckAndEarlyForwardClose() throws {
        let touches = (0...121).map { i in
            Control.touch(action: i == 0 ? 0 : i == 121 ? 1 : 2, pointer: 7,
                          x: i, y: 20, width: 1080, height: 2340, pressure: i == 121 ? 0 : 1)
        }
        let expected = touches.reduce(Data(), +)
        let finished = DispatchSemaphore(value: 0)
        try server({ fd in
            var sockets = 0, control: UInt32 = 0, writes = 0, received = Data()
            while received.count < expected.count {
                let header = try self.read(fd, 24)
                let payload = try self.read(fd, Int(header.uint32LE(12)))
                let packet = try AdbPacket.decode(header: header, payload: payload)
                let id = packet.arg0
                func reply(_ command: String, _ bytes: Data = Data()) throws {
                    try self.write(fd, AdbPacket(command, id + 100, id, bytes).encoded())
                }
                switch packet.command {
                case AdbPacket.code("CNXN"):
                    try self.write(fd, AdbPacket("CNXN", 0x01000001, 4096, Data("device::\0".utf8)).encoded())
                case AdbPacket.code("OPEN"):
                    let name = String(decoding: payload, as: UTF8.self)
                    try reply("OKAY")
                    if name.hasPrefix("shell:a=") { try reply("WRTE", Data("READY\n".utf8)) }
                    if name.hasPrefix("localabstract:") {
                        sockets += 1
                        switch sockets {
                        case 1, 4: try reply("CLSE")
                        case 2:
                            // Dummy byte, device name, H.264, one non-config frame.
                            var video = Data(count: 65)
                            video += Data("h264".utf8) + Data(count: 11) + Data([1, 42])
                            try reply("WRTE", video)
                        case 3: control = id
                        case 5:
                            // Dummy byte, AAC codec ID, one audio packet.
                            let audio = Data([0, 0, 97, 97, 99]) + Data(count: 11) + Data([1, 24])
                            try reply("WRTE", audio)
                        default: XCTFail("Unexpected forward connection")
                        }
                    }
                case AdbPacket.code("WRTE"):
                    if id == control {
                        received.append(payload)
                        writes += 1
                        Thread.sleep(forTimeInterval: 0.043)
                    }
                    try reply("OKAY")
                    if payload.starts(with: "DONE".utf8) { try reply("WRTE", Data("OKAY".utf8) + Data(count: 4)) }
                default: break
                }
            }
            XCTAssertEqual(received, expected)
            XCTAssertEqual(sockets, 5)
            XCTAssertLessThan(writes, 40)
            print("Control test: \(touches.count) events in \(writes) writes at 43 ms ACK delay")
            _ = finished.wait(timeout: .now() + 2)
        }, client: { port in
            defer { finished.signal() }
            var profile = Profile()
            profile.host = "127.0.0.1"; profile.port = port; profile.forwardAudio = true
            let file = URL(fileURLWithPath: #filePath)
            let session = try ScrcpySession(profile: profile, identity: AdbIdentity(persistent: false),
                                            serverURL: file, microphoneURL: file)
            let ready = DispatchSemaphore(value: 0)
            let audioReady = DispatchSemaphore(value: 0)
            session.onAudio = { bytes, _ in
                XCTAssertEqual(bytes, Data([24]))
                audioReady.signal()
            }
            session.onReady = { _ in ready.signal() }
            session.onFailure = { XCTFail($0.localizedDescription) }
            session.start()
            defer { session.disconnect(graceful: false) }
            guard ready.wait(timeout: .now() + 4) == .success else { return XCTFail("No video after retry") }
            XCTAssertEqual(audioReady.wait(timeout: .now() + 3), .success)
            for touch in touches {
                session.send(touch)
                Thread.sleep(forTimeInterval: 1.0 / 120)
            }
            XCTAssertTrue(session.waitForControlDelivery())
        })
    }

    func testNetworkTransportHttpTunnelRetainsAdbPayload() throws {
        try server({ fd in
            var header=Data()
            while !header.suffix(4).elementsEqual([13,10,13,10]) { header += try self.read(fd,1);guard header.count < 16384 else { throw ProxyFailure.headerTooLarge } }
            let text=String(decoding:header,as:UTF8.self)
            XCTAssertTrue(text.hasPrefix("CONNECT proxy-target.invalid:5555 HTTP/1.1\r\n"));XCTAssertTrue(text.contains("Proxy-Authorization: Basic dTpw"))
            try self.write(fd,Data("HTTP/1.1 200 Connected\r\n\r\nCNXN".utf8))
        },client:{ port in
            var proxy=ProxySettings();proxy.enabled=true;proxy.type="http";proxy.host="127.0.0.1";proxy.port=port;proxy.username="u";proxy.password="p"
            let transport=try SocketTransport(host:"proxy-target.invalid",port:5555,proxy:proxy);defer { transport.close() }
            try transport.connect();XCTAssertEqual(try transport.read(4),Data("CNXN".utf8))
        })
    }
    func testNetworkTransportSocksTunnelRetainsAdbPayload() throws {
        try server({ fd in
            XCTAssertEqual(try self.read(fd,3),Data([5,1,2]));try self.write(fd,Data([5,2]))
            XCTAssertEqual(try self.read(fd,5),Data([1,1,117,1,112]));try self.write(fd,Data([1,0]))
            XCTAssertEqual(try self.read(fd,4),Data([5,1,0,3]));let count=Int(try self.read(fd,1)[0])
            XCTAssertEqual(try self.read(fd,count),Data("proxy-target.invalid".utf8));XCTAssertEqual(try self.read(fd,2),Data([0x15,0xb3]))
            try self.write(fd,Data([5,0,0,1,127,0,0,1,0,0])+Data("CNXN".utf8))
        },client:{ port in
            var proxy=ProxySettings();proxy.enabled=true;proxy.host="127.0.0.1";proxy.port=port;proxy.username="u";proxy.password="p"
            let transport=try SocketTransport(host:"proxy-target.invalid",port:5555,proxy:proxy);defer { transport.close() }
            try transport.connect();XCTAssertEqual(try transport.read(4),Data("CNXN".utf8))
        })
    }
    func testHttpsTransportStartsTlsAndRejectsPlaintextPeer() throws {
        try server({ fd in XCTAssertEqual(try self.read(fd,1),Data([0x16])) },client:{ port in
            var proxy=ProxySettings();proxy.enabled=true;proxy.type="https";proxy.host="127.0.0.1";proxy.port=port
            let transport=try SocketTransport(host:"proxy-target.invalid",port:5555,proxy:proxy);defer { transport.close() }
            XCTAssertThrowsError(try transport.connect())
        })
    }
}
#endif
