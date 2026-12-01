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
