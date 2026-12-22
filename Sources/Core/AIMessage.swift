import Foundation

/// Shared representation for message bubbles, previews and clipboard HTML.
public struct AIMessage {
    public struct Block {
        public var text = AttributedString()
        public var heading = 0
        public var marker = ""
        public var quote = false
        public var code = false
        public var divider = false
        public var table = [[AttributedString]]()
    }
    public private(set) var blocks = [Block]()

    public init(_ source:String, markdown:Bool = true) {
        guard markdown, let parsed=try? AttributedString(markdown:source), !parsed.characters.isEmpty else {
            blocks=[Block(text:AttributedString(source))]
            return
        }
        var previous:Int?
        var lastRow:Int?
        for run in parsed.runs {
            let parts=run.presentationIntent?.components ?? []
            let table=parts.first { if case .table = $0.kind { return true }; return false }
            let key=table?.identity ?? parts.first?.identity
            if blocks.isEmpty || key != previous {
                var block=Block()
                var ordered=false
                for part in parts.reversed() {
                    switch part.kind {
                    case .header(let level): block.heading=level
                    case .orderedList: ordered=true
                    case .unorderedList: ordered=false
                    case .listItem(let n): block.marker=ordered ? "\(n)." : "•"
                    case .blockQuote: block.quote=true
                    case .codeBlock: block.code=true
                    case .thematicBreak: block.divider=true
                    default: break
                    }
                }
                blocks.append(block)
                previous=key
                lastRow=nil
            }
            let i=blocks.count-1
            let raw=String(parsed[run.range].characters)
            let flags=run.inlinePresentationIntent ?? []
            let text:AttributedString
            if blocks[i].code || flags.contains(.code) {
                text=AttributedString(raw)
            } else if flags.contains(.softBreak) || flags.contains(.lineBreak) {
                text=AttributedString("\n")
            } else if run.imageURL != nil {
                text=AttributedString("▧ "+raw)
            } else {
                text=Self.links(raw, explicit:run.link)
            }
            var styled=text
            styled.inlinePresentationIntent=flags.intersection([.code,.stronglyEmphasized,.emphasized,.strikethrough])
            if let table, case .table(let columns)=table.kind,
               let cell=parts.first,case .tableCell(let column)=cell.kind,
               parts.count>1,columns.indices.contains(column) {
                let row=parts[1].identity
                if row != lastRow {
                    blocks[i].table.append(Array(repeating:AttributedString(),count:columns.count))
                    lastRow=row
                }
                let r=blocks[i].table.count-1
                blocks[i].table[r][column].append(styled)
            } else if !blocks[i].divider {
                blocks[i].text.append(styled)
            }
        }
    }

    public static func safe(_ url:URL) -> Bool {
        ["https","http"].contains(url.scheme?.lowercased()) && url.host?.isEmpty == false &&
            url.user == nil && url.password == nil
    }

    // Some agents return (label)[URL]. Also separate CJK punctuation from bare URLs.
    private static let pattern=try! NSRegularExpression(
        pattern:#"\(([^()\n]+)\)\[(https?://[^\]\s]+)\]|https?://[^\s<>"'\[\]{}`，。；：！？、（）【】《》“”‘’]+"#,
        options:.caseInsensitive)

    private static func links(_ raw:String, explicit:URL?) -> AttributedString {
        if let explicit, URL(string:raw) != explicit, explicit.absoluteString != raw && explicit.absoluteString.removingPercentEncoding != raw {
            var value=AttributedString(raw)
            if safe(explicit) { value.link=explicit }
            return value
        }
        var result=AttributedString()
        var cursor=raw.startIndex
        for match in pattern.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)) {
            guard let range=Range(match.range,in:raw) else { continue }
            var token=raw[range]
            let label:String
            let target:String
            if let name=Range(match.range(at:1),in:raw),let url=Range(match.range(at:2),in:raw) {
                label=String(raw[name])
                target=String(raw[url])
            } else {
                var excess=token.filter { $0==")" }.count-token.filter { $0=="(" }.count
                while let c=token.last {
                    if c==")" && excess>0 { excess-=1 }
                    else if !".,;:!?".contains(c) { break }
                    token=token.dropLast()
                }
                label=String(token)
                target=label
            }
            guard let url=URL(string:target),safe(url) else { continue }
            result.append(AttributedString(String(raw[cursor..<range.lowerBound])))
            var link=AttributedString(label)
            link.link=url
            result.append(link)
            cursor=token.endIndex
        }
        result.append(AttributedString(String(raw[cursor...])))
        return result
    }

    public var preview:String {
        blocks.compactMap { block in
            if block.divider { return nil }
            if !block.table.isEmpty {
                return block.table.map { $0.map { String($0.characters) }.joined(separator:" · ") }.joined(separator:"\n")
            }
            return (block.marker.isEmpty ? "" : block.marker+" ")+String(block.text.characters)
        }.joined(separator:"\n")
    }

    private static func escape(_ text:String) -> String {
        text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
            .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }

    private static func inlineHTML(_ value:AttributedString) -> String {
        value.runs.map { run in
            var html=escape(String(value[run.range].characters)).replacingOccurrences(of:"\n",with:"<br>")
            let flags=run.inlinePresentationIntent ?? []
            if flags.contains(.stronglyEmphasized) { html="<strong>\(html)</strong>" }
            if flags.contains(.emphasized) { html="<em>\(html)</em>" }
            if flags.contains(.strikethrough) { html="<s>\(html)</s>" }
            if flags.contains(.code) { html="<code>\(html)</code>" }
            if let link=run.link,safe(link) { html="<a href=\"\(escape(link.absoluteString))\">\(html)</a>" }
            return html
        }.joined()
    }

    public var html:String {
        var output="<meta charset=\"utf-8\">"
        for block in blocks {
            if block.divider { output+="<hr>"; continue }
            if !block.table.isEmpty {
                output+="<table border=\"1\" cellpadding=\"5\">"
                for (index,row) in block.table.enumerated() {
                    let tag=index==0 ? "th" : "td"
                    output+="<tr>"+row.map { "<\(tag)>\(Self.inlineHTML($0))</\(tag)>" }.joined()+"</tr>"
                }
                output+="</table>"
                continue
            }
            if block.code { output+="<pre><code>\(Self.escape(String(block.text.characters)))</code></pre>"; continue }
            let tag=block.heading>0 ? "h\(block.heading)" : (block.quote ? "blockquote" : "p")
            let prefix=block.marker.isEmpty ? "" : block.marker+" "
            output+="<\(tag)>\(prefix)\(Self.inlineHTML(block.text))</\(tag)>"
        }
        return output
    }
}
