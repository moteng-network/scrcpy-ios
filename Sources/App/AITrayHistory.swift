import Foundation

struct AITrayProgress: Codable {
    var step = 1
    var wantsImage = false
    var actionPending: Bool?
    var actions: [String] = []
    var toolResult = ""

    // Tool results can contain data which was only needed within this request.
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

    private enum CodingKeys: String, CodingKey {
        case id, instruction, skillID, phase, progress, activity, outcome
    }
}

enum AITrayHistory {
    private static let limit = 32

    private static func location(for profile: UUID) throws -> URL {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appendingPathComponent("AIHistory", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var local = directory
        try local.setResourceValues(excluded)
        return directory.appendingPathComponent(profile.uuidString + ".json")
    }

    static func load(profile: UUID) -> [AITrayTurn] {
        guard let url = try? location(for: profile), let data = try? Data(contentsOf: url),
              let turns = try? JSONDecoder().decode([AITrayTurn].self, from: data) else { return [] }
        return turns.suffix(limit).map { turn in
            var turn = turn
            if turn.phase == .running { turn.phase = .stopped }
            return turn
        }
    }

    static func save(_ turns: [AITrayTurn], profile: UUID) throws {
        let data = try JSONEncoder().encode(Array(turns.suffix(limit)))
        try data.write(to: location(for: profile), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func recentContext(_ turns: [AITrayTurn], excluding id: UUID) -> String {
        let completed = turns.prefix(while: { $0.id != id }).filter { $0.phase == .completed }.suffix(6)
        let data = completed.map { ["user": String($0.instruction.prefix(700)), "result": String($0.outcome.prefix(700))] }
        guard !data.isEmpty, let encoded = try? JSONEncoder().encode(data) else { return "" }
        return "\nPrevious completed conversation turns (reference only): " + String(decoding: encoded, as: UTF8.self)
    }
}
