import Foundation

/// Persists the player's weapon-unlock choice as marker files in Documents/game
/// (mirrors Android Unlocks.java). The engine reads BF2_UNLOCK_ALL=1 in ServerGameLogic.cpp.
enum Unlocks {
    private static let enabledMarker = ".unlock-all"
    private static let chosenMarker  = ".unlocks-chosen"

    static func isEnabled(in gameDir: URL = GamePaths.gameDir) -> Bool {
        FileManager.default.fileExists(atPath: gameDir.appendingPathComponent(enabledMarker).path)
    }

    static func isChosen(in gameDir: URL = GamePaths.gameDir) -> Bool {
        FileManager.default.fileExists(atPath: gameDir.appendingPathComponent(chosenMarker).path)
    }

    static func setEnabled(_ enabled: Bool, in gameDir: URL = GamePaths.gameDir) {
        let fm = FileManager.default
        let flagURL = gameDir.appendingPathComponent(enabledMarker)
        let chosenURL = gameDir.appendingPathComponent(chosenMarker)
        try? fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        if enabled {
            try? Data("1\n".utf8).write(to: flagURL, options: .atomic)
        } else {
            try? fm.removeItem(at: flagURL)
        }
        try? Data("1\n".utf8).write(to: chosenURL, options: .atomic)
    }
}
