import XCTest
@testable import ScrcpyCore

final class ProxyTests: XCTestCase {
    private func proxy(_ type: String) -> ProxySettings { var p=ProxySettings();p.enabled=true;p.type=type;p.host="proxy.example";return p }
    private func negotiate(_ p:ProxySettings,_ response:Data,host:String="target.example") throws -> (Data,Data) {
        var remaining=response,written=Data()
        try ProxyHandshake.negotiate(p,host:host,port:5555,read:{ count in
            guard remaining.count>=count else { throw ProxyFailure.response };let data=Data(remaining.prefix(count));remaining.removeFirst(count);return data
        },write:{written += $0})
        return (written,remaining)
    }
    func testHttpAuthenticationIPv6AndCoalescedAdbData() throws {
        var p=proxy("http");p.username="user";p.password="pass"
        let (request,tail)=try negotiate(p,Data("HTTP/1.1 200 Connected\r\nX-Test: yes\r\n\r\nCNXN".utf8),host:"::1")
        let text=String(decoding:request,as:UTF8.self)
        XCTAssertTrue(text.hasPrefix("CONNECT [::1]:5555 HTTP/1.1\r\n"));XCTAssertTrue(text.contains("Proxy-Authorization: Basic dXNlcjpwYXNz\r\n"));XCTAssertEqual(tail,Data("CNXN".utf8))
    }
    func testHttpSuccessStatusRangeAndRejectedAuthentication() throws {
        _ = try negotiate(proxy("https"),Data("HTTP/1.0 204 Connected\r\n\r\n".utf8))
        XCTAssertThrowsError(try negotiate(proxy("http"),Data("HTTP/1.1 407 Denied\r\n\r\n".utf8))) { XCTAssertEqual($0 as? ProxyFailure,.authentication) }
        XCTAssertThrowsError(try negotiate(proxy("http"),Data(repeating:120,count:16384)))
    }
    func testSocksDomainDnsAtProxyAndReplyBoundary() throws {
        let response=Data([5,0,5,0,0,3,3,97,98,99,0,1])+Data("CNXN".utf8)
        let (request,tail)=try negotiate(proxy("socks5"),response)
        XCTAssertEqual(request.prefix(8),Data([5,1,0,5,1,0,3,14]));XCTAssertTrue(String(decoding:request,as:UTF8.self).contains("target.example"));XCTAssertEqual(request.suffix(2),Data([0x15,0xb3]));XCTAssertEqual(tail,Data("CNXN".utf8))
    }
    func testSocksAuthenticationAndIpv6() throws {
        var p=proxy("socks5");p.username="u";p.password="p"
        let response=Data([5,2,1,0,5,0,0,4])+Data(repeating:0,count:18)+Data("CNXN".utf8)
        let (request,tail)=try negotiate(p,response,host:"::1")
        XCTAssertEqual(request.prefix(12),Data([5,1,2,1,1,117,1,112,5,1,0,4]));XCTAssertEqual(request[27],1);XCTAssertEqual(tail,Data("CNXN".utf8))
    }
    func testSocksRejectsMismatchDenialAndTruncation() {
        let replies:[[UInt8]] = [[5,2],[5,0,5,5,0,1],[5,0,5,0,0,9],[5,0,5,0,0,4,0]]
        for reply in replies { XCTAssertThrowsError(try negotiate(proxy("socks5"),Data(reply))) }
    }
    func testProxyProfileRoundTripAndOldProfileDefaults() throws {
        let old=try JSONDecoder().decode(Profile.self,from:Data("{\"host\":\"target.example\"}".utf8));XCTAssertFalse(old.proxy.enabled)
        var profile=old;profile.proxy=proxy("socks5");profile.proxy.username="user";profile.proxy.password="pass"
        XCTAssertEqual(try JSONDecoder().decode(Profile.self,from:JSONEncoder().encode(profile)),profile)
    }
    func testProxyValidationAndDisabledDraft() throws {
        var p=ProxySettings();p.port=0;try p.validate();p.enabled=true;XCTAssertThrowsError(try p.validate())
        p=proxy("https");p.host="https://proxy.example";XCTAssertThrowsError(try p.validate())
        p=proxy("socks5");p.username=String(repeating:"x",count:256);XCTAssertThrowsError(try p.validate())
    }
    func testInvalidTargetRejectedBeforeWriting() {
        for host in ["target.example\r\nX-Test: injected", "target.example/path", ""] {
            var written=Data()
            XCTAssertThrowsError(try ProxyHandshake.negotiate(proxy("http"),host:host,port:5555,read:{_ in Data()},write:{written += $0})) { XCTAssertEqual($0 as? ProxyFailure,.target) }
            XCTAssertTrue(written.isEmpty)
        }
    }
    func testLocalInterfacesIncludeNumericLoopbackAddress() {
        let addresses=LocalAddress.all();XCTAssertFalse(addresses.isEmpty);XCTAssertTrue(addresses.contains{$0.address=="127.0.0.1" || $0.address=="::1"})
    }
}
