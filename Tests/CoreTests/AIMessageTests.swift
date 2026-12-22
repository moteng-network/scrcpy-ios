import XCTest
@testable import ScrcpyCore

final class AIMessageTests:XCTestCase {
    func testLinksAndCopy() {
        let message=AIMessage("**重点** [站点](https://example.org/a?b=1&c=2) (参考)[https://example.com] https://example.org，继续。")
        XCTAssertEqual(message.preview,"重点 站点 参考 https://example.org，继续。")
        XCTAssertTrue(message.html.contains("<strong>重点</strong>"))
        XCTAssertTrue(message.html.contains("a?b=1&amp;c=2"))
        XCTAssertTrue(message.html.contains(">参考</a>"))
        XCTAssertTrue(message.html.contains("https://example.org</a>，继续"))
    }

    func testUntrustedAndLiteralContent() {
        let message=AIMessage("[x](javascript:alert) [local](file:///tmp/a) ![pic](https://example.org/img) `https://example.com`\n\n<script>hello</script>")
        XCTAssertFalse(message.html.contains("<a "))
        XCTAssertFalse(message.html.contains("<img"))
        XCTAssertFalse(message.html.contains("<script>"))
        XCTAssertTrue(message.html.contains("<code>https://example.com</code>"))
        let raw="**literal** <b> https://example.org"
        let user=AIMessage(raw,markdown:false)
        XCTAssertEqual(user.preview,raw)
        XCTAssertTrue(user.html.contains("&lt;b&gt;"))
    }

    func testBlockFormatting() {
        let message=AIMessage("## 标题\n\n1. 第一项\n2. 第二项\n\n> 引用\n\n| a | b |\n|---|---|\n| 1 | **2** |\n\n```swift\nlet a = 1 < 2\n```")
        XCTAssertTrue(message.html.contains("<h2>标题</h2>"))
        XCTAssertTrue(message.preview.contains("2. 第二项"))
        XCTAssertTrue(message.html.contains("<blockquote>引用</blockquote>"))
        XCTAssertTrue(message.html.contains("<td><strong>2</strong></td>"))
        XCTAssertTrue(message.html.contains("<pre><code>let a = 1 &lt; 2"))
    }
}
