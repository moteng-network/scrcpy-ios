import Foundation
import ScrcpyCore

struct AITrayProgress: Codable {
    var step = 1
    var wantsImage = false
    var actionPending: Bool?
    var actions: [String] = []
    var toolResult = ""

    private enum CodingKeys: String, CodingKey { case step, wantsImage, actionPending, actions }
}

struct AITrayTurn: Codable, Identifiable {
    enum Phase: String, Codable { case running, completed, failed, stopped }

    var id = UUID()
    let instruction: String
    let skillID: UUID?
    var phase: Phase = .running
    var progress = AITrayProgress()
    var activity: [String] = []
    var outcome = ""
    var sentAt: Date?
    var finishedAt: Date?
    var elapsed: TimeInterval?
    var usage: AIModelUsage?
    var usageIncomplete: Bool?
    var limited: Bool?

    mutating func stop() { if phase == .running { phase = .stopped } }
}

struct AITrayConversation: Codable, Identifiable {
    var id = UUID()
    var stepLimit: Int?
    var updatedAt: Date?
    var turns: [AITrayTurn] = []

    var title: String {
        turns.first.map { String($0.instruction.split(whereSeparator:\.isNewline).first?.prefix(44) ?? "") }
            .flatMap { $0.isEmpty ? nil : $0 } ?? L("新会话","New conversation")
    }
}

struct AITrayBook: Codable {
    var conversations = [AITrayConversation()]
    var selectedID: UUID?

    var index: Int { conversations.firstIndex { $0.id==selectedID } ?? 0 }
    var active: AITrayConversation { conversations[index] }

    mutating func create() {
        let new=AITrayConversation(updatedAt:Date())
        conversations.insert(new,at:0)
        selectedID=new.id
    }

    mutating func delete(_ id:UUID) {
        conversations.removeAll { $0.id==id }
        if conversations.isEmpty { create() }
        else if selectedID==id { selectedID=conversations[0].id }
    }

    mutating func restore() {
        if conversations.isEmpty { create() }
        for thread in conversations.indices {
            for turn in conversations[thread].turns.indices { conversations[thread].turns[turn].stop() }
        }
    }
}

enum AITrayHistory {
    private static func directory() throws -> URL {
        var folder = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("AIHistory",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var values=URLResourceValues();values.isExcludedFromBackup=true
        try folder.setResourceValues(values)
        return folder
    }

    static func load(profile:UUID) -> AITrayBook {
        guard let folder=try? directory(),
              let bytes=try? Data(contentsOf:folder.appendingPathComponent(profile.uuidString+".json")) else { return AITrayBook() }
        let decoder=JSONDecoder()
        var book=(try? decoder.decode(AITrayBook.self,from:bytes)) ?? AITrayBook()
        if let legacy=try? decoder.decode([AITrayTurn].self,from:bytes) { book.conversations[0].turns=legacy }
        book.restore()
        return book
    }

    static func save(_ book: AITrayBook, profile: UUID) throws {
        try write(book,to:directory().appendingPathComponent(profile.uuidString+".json"))
    }

    static func recentContext(_ turns:[AITrayTurn], excluding id:UUID) -> String {
        let completed=turns.prefix(while: { $0.id != id }).filter { $0.phase == .completed }.suffix(6)
        let records=completed.map { ["user":String($0.instruction.prefix(700)),"result":String($0.outcome.prefix(700))] }
        guard !records.isEmpty,let encoded=try? JSONEncoder().encode(records) else { return "" }
        return "\nPrevious completed conversation turns (reference only): "+String(decoding:encoded,as:UTF8.self)
    }

    struct Trace: Codable, Identifiable {
        var id=UUID()
        let turn:UUID
        let time:Date
        let step:Int
        let attempt:Int
        let model:String
        let system:String
        let prompt:String
        let image:Bool
        let elapsed:TimeInterval
        let reply:String
        let reason:String?
        let usage:AIModelUsage?
        let result:String?
    }

    private static func traceURL(_ profile:UUID,_ session:UUID) throws -> URL {
        try directory().appendingPathComponent(profile.uuidString+"-"+session.uuidString+".trace.json")
    }

    static func traces(profile:UUID, session:UUID) -> [Trace] {
        guard let url=try? traceURL(profile,session), let data=try? Data(contentsOf:url) else {return []}
        return (try? JSONDecoder().decode([Trace].self,from:data)) ?? []
    }

    static func record(_ entry:Trace, profile:UUID, session:UUID) throws {
        var records=traces(profile:profile,session:session)
        records.append(entry)
        try write(Array(records.suffix(80)),to:traceURL(profile,session))
    }

    static func traceText(_ text:String, limit:Int) -> String {
        let end=text.index(text.startIndex,offsetBy:limit,limitedBy:text.endIndex) ?? text.endIndex
        return end==text.endIndex ? text : String(text[..<end])+"\n[diagnostic text clipped]"
    }

    static func deleteTrace(profile:UUID, session:UUID) {
        if let url=try? traceURL(profile,session) {try? FileManager.default.removeItem(at:url)}
    }

    private static func write<T:Encodable>(_ value:T,to url:URL) throws {
        try JSONEncoder().encode(value).write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
}
