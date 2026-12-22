import SwiftUI
import ScrcpyCore
import UniformTypeIdentifiers

struct AIMessageBubble: View {
    let source:String
    var user=false
    @State private var copied:Bool?
    @State private var destination:URL?
    @Environment(\.openURL) private var openURL

    var body:some View {
        let message=AIMessage(source,markdown:!user)
        VStack(alignment:user ? .trailing : .leading,spacing:2) {
            VStack(alignment:.leading,spacing:8) {
                ForEach(message.blocks.indices,id:\.self) { i in
                    block(message.blocks[i])
                }
            }
            .font(.subheadline).lineSpacing(3).textSelection(.enabled)
            .tint(Theme.accent)
            .environment(\.openURL,OpenURLAction { url in
                guard AIMessage.safe(url) else { return .discarded }
                destination=url
                return .handled
            })
            .padding(.horizontal,12).padding(.vertical,10)
            .background(user ? Theme.accent.opacity(0.14) : Color.white.opacity(0.065),in:RoundedRectangle(cornerRadius:14))
            HStack(spacing:2) {
                copyButton(message,rich:true)
                copyButton(message,rich:false)
                if let copied {
                    Text(copied ? L("已复制富文本","Rich text copied") : L("已复制原文","Original copied"))
                        .font(.caption2).foregroundStyle(Theme.accent)
                }
            }.foregroundStyle(Theme.muted)
        }
        .padding(.leading,user ? 20 : 0)
        .frame(maxWidth:.infinity,alignment:user ? .trailing : .leading)
        .alert(L("打开链接？","Open link?"),isPresented:Binding(get:{ destination != nil },
            set:{ if !$0 { destination=nil } }),presenting:destination) { url in
            Button(L("打开","Open")) { openURL(url) }
            Button(L("复制链接","Copy link")) { UIPasteboard.general.string=url.absoluteString }
            Button(L("取消","Cancel"),role:.cancel) {}
        } message: { url in Text(verbatim:url.absoluteString) }
        .task(id:copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for:.seconds(3))
            if !Task.isCancelled { copied=nil }
        }
    }

    private func copyButton(_ message:AIMessage,rich:Bool) -> some View {
        let title=rich ? L("复制富文本","Copy rich text") : L("复制纯文本（原文）","Copy original text")
        return Button {
            if rich {
                UIPasteboard.general.setItems([[
                    UTType.html.identifier:Data(message.html.utf8),
                    UTType.utf8PlainText.identifier:message.preview
                ]])
            } else {
                UIPasteboard.general.string=source
            }
            copied=rich
        } label: {
            Image(systemName:copied == rich ? "checkmark" : (rich ? "doc.richtext" : "doc.plaintext"))
                .font(.system(size:15)).frame(width:36,height:34).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).help(title)
            .accessibilityIdentifier(rich ? "aiCopyRich" : "aiCopyPlain")
    }

    @ViewBuilder private func block(_ item:AIMessage.Block) -> some View {
        if item.divider {
            Divider()
        } else if item.code {
            ScrollView(.horizontal) {
                Text(verbatim:String(item.text.characters).trimmingCharacters(in:.newlines))
                    .font(.system(.footnote,design:.monospaced)).padding(10)
            }.background(Theme.background,in:RoundedRectangle(cornerRadius:8))
        } else if !item.table.isEmpty {
            ScrollView(.horizontal) {
                Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:8) {
                    ForEach(item.table.indices,id:\.self) { row in
                        GridRow {
                            ForEach(item.table[row].indices,id:\.self) { col in
                                Text(item.table[row][col]).font(row == 0 ? .footnote.bold() : .footnote)
                                    .frame(maxWidth:200,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                            }
                        }
                        if row == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                    }
                }.padding(10)
            }.background(Theme.background,in:RoundedRectangle(cornerRadius:8))
        } else {
            HStack(alignment:.firstTextBaseline,spacing:7) {
                if !item.marker.isEmpty { Text(item.marker).foregroundStyle(Theme.accent) }
                Text(item.text).font(item.heading == 0 ? .subheadline : (item.heading < 3 ? .headline : .subheadline.bold()))
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityAddTraits(item.heading > 0 ? .isHeader : [])
            }
            .padding(.leading,item.quote ? 10 : 0)
            .overlay(alignment:.leading) {
                if item.quote { Capsule().fill(Theme.accent).frame(width:3) }
            }
        }
    }
}
