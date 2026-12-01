import Foundation

/// Reads and writes singleplayer / co-op bot settings across every installed BF2 mod
/// (mods/*/AI/AIDefault.ai and mods/*/Settings/ServerSettings.con). Direct port of BotSettings.java.
struct BotSettings: Equatable {
    var totalPlayers: Int = 32   // includes human player (16, 32, 64, up to 128)
    var botSkill: Double = 0.5   // 0.1 (Recruit) .. 1.0 (Veteran)
    var ticketRatio: Int = 100   // 25 .. 500 %
    var spawnTime: Int = 15      // 1 .. 60 seconds

    static let presets: [(label: String, players: Int)] = [
        ("16 Players", 16),
        ("32 Players", 32),
        ("64 Players", 64),
        ("96 Players (Pro)", 96),
    ]

    static func load(from gameDir: URL = GamePaths.gameDir) -> BotSettings {
        var s = BotSettings()
        let aiURL = gameDir.appendingPathComponent("mods/bf2/AI/AIDefault.ai")
        if let text = try? String(contentsOf: aiURL, encoding: .isoLatin1) {
            if let v = readInt(in: text, key: "aiSettings.setMaxNBots") {
                s.totalPlayers = min(max(v + 1, 2), 128)
            }
            if let v = readDouble(in: text, key: "aiSettings.setBotSkill") {
                s.botSkill = min(max(v, 0.1), 1.0)
            }
        }
        let srvURL = gameDir.appendingPathComponent("mods/bf2/Settings/ServerSettings.con")
        if let text = try? String(contentsOf: srvURL, encoding: .isoLatin1) {
            if let v = readInt(in: text, key: "sv.ticketRatio") {
                s.ticketRatio = min(max(v, 25), 500)
            }
            if let v = readInt(in: text, key: "sv.spawnTime") {
                s.spawnTime = min(max(v, 1), 60)
            }
        }
        return s
    }

    func save(to gameDir: URL = GamePaths.gameDir) {
        let clampedPlayers = min(max(totalPlayers, 2), 128)
        let bots = clampedPlayers - 1
        let skill = String(format: "%.2f", min(max(botSkill, 0.1), 1.0))
        let ratio = min(max(ticketRatio, 25), 500)
        let spawn = min(max(spawnTime, 1), 60)

        let mods = GamePaths.installedModNames(at: gameDir)
        let targets = mods.isEmpty ? ["bf2"] : mods

        for mod in targets {
            let modDir = gameDir.appendingPathComponent("mods/\(mod)", isDirectory: true)
            let aiURL = modDir.appendingPathComponent("AI/AIDefault.ai")
            if FileManager.default.fileExists(atPath: aiURL.path),
               let orig = try? String(contentsOf: aiURL, encoding: .isoLatin1) {
                var out = Self.replaceOrAppend(orig, key: "aiSettings.setMaxNBots", value: "\(bots)")
                out = Self.replaceOrAppend(out, key: "aiSettings.setBotSkill", value: skill)
                out = Self.replaceOrAppend(out, key: "aiSettings.overrideMenuSettings", value: "1")
                try? out.write(to: aiURL, atomically: true, encoding: .isoLatin1)
            }

            let srvURL = modDir.appendingPathComponent("Settings/ServerSettings.con")
            if FileManager.default.fileExists(atPath: srvURL.path),
               let orig = try? String(contentsOf: srvURL, encoding: .isoLatin1) {
                var out = Self.replaceOrAppend(orig, key: "sv.ticketRatio", value: "\(ratio)")
                out = Self.replaceOrAppend(out, key: "sv.spawnTime", value: "\(spawn)")
                out = Self.replaceOrAppend(out, key: "sv.coopBotCount", value: "\(bots)")
                out = Self.replaceOrAppend(out, key: "sv.coopBotDifficulty", value: "\(Int(round(min(max(botSkill, 0.1), 1.0) * 100)))")
                try? out.write(to: srvURL, atomically: true, encoding: .isoLatin1)
            }
        }
    }

    private static func readInt(in text: String, key: String) -> Int? {
        guard let d = readDouble(in: text, key: key) else { return nil }
        return Int(round(d))
    }

    private static func readDouble(in text: String, key: String) -> Double? {
        let lowerKey = key.lowercased()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix(lowerKey) {
                let rest = trimmed.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                let token = rest.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                if let val = Double(token) { return val }
            }
        }
        return nil
    }

    private static func replaceOrAppend(_ text: String, key: String, value: String) -> String {
        let lowerKey = key.lowercased()
        let lineEnding = text.contains("\r\n") ? "\r\n" : "\n"
        var lines = text.components(separatedBy: .newlines)
        // Remove trailing empty line created by trailing newline so we don't duplicate newlines.
        let hadTrailing = text.hasSuffix("\n")
        if hadTrailing, lines.last == "" { lines.removeLast() }

        var replaced = false
        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix(lowerKey) {
                let after = trimmed.dropFirst(key.count)
                if after.isEmpty || after.first?.isWhitespace == true {
                    lines[i] = "\(key) \(value)"
                    replaced = true
                }
            }
        }
        if !replaced {
            lines.append("\(key) \(value)")
        }
        return lines.joined(separator: lineEnding) + lineEnding
    }
}
