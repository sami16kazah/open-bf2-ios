import Compression
import Foundation

/// Bots on every map size (16 / 32 / 64 players). Swift port of the Android app's MapSizes.java (v9).
/// v9: the shipped navigation data (AIPathFinding) covers only the 16-player area, so bots could not move on
/// the 32/64 conquest layouts. 32/64-player bot layers now copy the level's 16-player bot layout (DICE's
/// areas) and more bots play the area they can move in; generated areas remain only as the last resort.
/// v10: a 32/64 bot layer that came with the level or an addon (community 64-player co-op maps bring their own
/// navigation data for the whole map) is never replaced, and singleplayer at that size copies it.
/// Copies conquest layouts to gpm_coop / sp2 / sp3, generates AI StrategicAreas.ai named by each
/// control point's own ObjectTemplate.controlPointId, appends them to server.zip in place, and
/// updates Info/*.desc + menu map PNGs. Zero third-party dependencies (uses Compression + libz).
enum MapSizes {
    private static let doneMarker = ".mapsizes-v10"
    static let generatedTag = "generated from the control points (OpenBF2 iOS port)"
    private static let sizes = ["16", "32", "64"]

    static func isDone(in gameDir: URL = GamePaths.gameDir) -> Bool {
        FileManager.default.fileExists(atPath: gameDir.appendingPathComponent(doneMarker).path)
    }

    static func reset(in gameDir: URL = GamePaths.gameDir) {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: gameDir, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(".mapsizes-") {
                try? fm.removeItem(at: item)
            }
        }
    }

    private static func targets(for size: String) -> [String] {
        switch size {
        case "32": return ["gpm_coop", "sp2"]
        case "64": return ["gpm_coop", "sp3"]
        default:   return ["gpm_coop"]
        }
    }

    static func apply(in gameDir: URL = GamePaths.gameDir, progress: (String) -> Void) {
        if isDone(in: gameDir) { return }
        let fm = FileManager.default
        let modsDir = gameDir.appendingPathComponent("mods", isDirectory: true)
        guard let modURLs = try? fm.contentsOfDirectory(at: modsDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }

        for modURL in modURLs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let levelsDir = modURL.appendingPathComponent("Levels", isDirectory: true)
            guard let levelURLs = try? fm.contentsOfDirectory(at: levelsDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
                continue
            }
            for levelURL in levelURLs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: levelURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                progress("Preparing bots for 16/32/64 maps...\n\(modURL.lastPathComponent) / \(levelURL.lastPathComponent)")
                try? processLevel(levelURL)
            }
        }

        try? Data().write(to: gameDir.appendingPathComponent(doneMarker), options: .atomic)
    }

    private static func processLevel(_ levelURL: URL) throws {
        let serverZip = levelURL.appendingPathComponent("server.zip")
        guard FileManager.default.fileExists(atPath: serverZip.path) else { return }

        let archive = try MiniZipArchive(url: serverZip)
        let names = archive.lowercaseMap

        // Bots require navigation meshes (AIPathFinding/ or GTSData/).
        let hasNav = names.keys.contains { $0.hasPrefix("aipathfinding/") || $0.hasPrefix("gtsdata/") }
        guard hasNav else { return }

        var add: [(name: String, data: Data)] = []
        var drop = Set<String>()
        var listedSizes: [String] = []

        for size in sizes {
            guard let cqObjectsName = names["gamemodes/gpm_cq/\(size)/gameplayobjects.con"] else {
                continue
            }
            let cqAreasLookup = names["gamemodes/gpm_cq/\(size)/ai/strategicareas.ai"]
            let objects = try archive.readEntry(named: cqObjectsName)
            let cqAreaData = try cqAreasLookup.map { try archive.readEntry(named: $0) } ?? Data()

            let cqAreasName: String
            if let existing = cqAreasLookup {
                cqAreasName = existing
            } else {
                let prefixLen = cqObjectsName.count - "GamePlayObjects.con".count
                cqAreasName = String(cqObjectsName.prefix(max(prefixLen, 0))) + "AI/StrategicAreas.ai"
            }

            let retailAreas = hasAreas(cqAreaData) && !isGenerated(cqAreaData)
            var listed = false

            for mode in targets(for: size) {
                let objectsName = modeName(cqObjectsName, mode: mode)
                let areasName = modeName(cqAreasName, mode: mode)
                let oldObjectsName = names[objectsName.lowercased()]
                let oldAreasName = names[areasName.lowercased()]
                let oldObjectData = try oldObjectsName.map { try archive.readEntry(named: $0) }
                let oldAreaData = try oldAreasName.map { try archive.readEntry(named: $0) }

                // a layout without control points is an empty placeholder (Dragon Valley, Highway Tampa)
                let stub = oldObjectData.map { !hasControlPoints($0) } ?? false
                // what an earlier version wrote here: generated areas, or at 32/64 a copy of a 16-player
                // layout. Anything else came with the level or an addon (a community 32/64 layer brings its
                // own navigation data) and is kept.
                let generatedAreas = oldAreaData.map { isGenerated($0) } ?? false
                var copied16 = false
                if size != "16", let old = oldObjectData {
                    copied16 = try copyOf16(archive, names, old)
                }
                let ours = generatedAreas || copied16
                let newObjects: Data
                let newAreas: Data?
                if let old = oldObjectData, !stub, !ours {
                    if oldAreaData != nil {
                        listed = true
                        continue
                    }
                    newObjects = old
                    newAreas = strategicAreas(from: old)
                } else if retailAreas {
                    newObjects = objects          // DICE made bot areas for this conquest size
                    newAreas = cqAreaData
                } else {
                    // an addon's bot layer of this size in the other bot mode comes with navigation data for
                    // it; otherwise the 16-player bot layout (the shipped navigation data covers only the
                    // 16-player area), otherwise generated areas
                    var bots = try shippedLayer(archive, names, mode: mode, size: size)
                    if bots == nil {
                        bots = try botLayout16(archive, names, mode: mode, size: size)
                    }
                    if let found = bots {
                        newObjects = found.objects
                        newAreas = found.areas
                    } else {
                        newObjects = objects
                        newAreas = strategicAreas(from: objects)
                    }
                }
                guard let resolvedAreas = newAreas else { continue }

                // what this version would write already there stays (a second pass is a no-op)
                if oldObjectData != newObjects {
                    add.append((objectsName, newObjects))
                    if let old = oldObjectsName { drop.insert(old.lowercased()) }
                }
                if oldAreaData != resolvedAreas {
                    add.append((areasName, resolvedAreas))
                    if let old = oldAreasName { drop.insert(old.lowercased()) }
                }
                listed = true
            }

            if listed { listedSizes.append(size) }
        }

        if !add.isEmpty {
            let tmp = levelURL.appendingPathComponent("server.zip.tmp")
            let fm = FileManager.default
            if fm.fileExists(atPath: tmp.path) { try? fm.removeItem(at: tmp) }
            try fm.copyItem(at: serverZip, to: tmp)
            try MiniZipArchive.append(to: tmp, entries: add, dropLowercase: drop)
            _ = try fm.replaceItemAt(serverZip, withItemAt: tmp)
        }
        if !listedSizes.isEmpty {
            try updateDesc(in: levelURL, sizes: listedSizes)
        }
    }

    private static let areaIdRegex = try! NSRegularExpression(pattern: #"createFromControlPoint\s+\S+\s+(-?\d+)"#, options: [.caseInsensitive])

    /// The objects are a copy of one of the level's 16-player layouts (what v9 wrote for 32/64).
    private static func copyOf16(_ archive: MiniZipArchive, _ names: [String: String], _ objects: Data) throws -> Bool {
        for from in ["sp1", "gpm_coop", "gpm_cq"] {
            guard let o = names["gamemodes/\(from)/16/gameplayobjects.con"] else { continue }
            if try archive.readEntry(named: o) == objects { return true }
        }
        return false
    }

    /// The other bot mode's layer of this size (sp2/sp3 for co-op, co-op for singleplayer) when the level or an
    /// addon ships it with hand-made areas that hold; nil otherwise.
    private static func shippedLayer(_ archive: MiniZipArchive, _ names: [String: String], mode: String, size: String) throws -> (objects: Data, areas: Data)? {
        if size == "16" { return nil }
        let other = mode == "gpm_coop" ? (size == "32" ? "sp2" : "sp3") : "gpm_coop"
        guard let o = names["gamemodes/\(other)/\(size)/gameplayobjects.con"],
              let a = names["gamemodes/\(other)/\(size)/ai/strategicareas.ai"] else { return nil }
        let objects = try archive.readEntry(named: o)
        let areas = try archive.readEntry(named: a)
        if isGenerated(areas) || !hasControlPoints(objects) { return nil }
        if try copyOf16(archive, names, objects) { return nil }
        return resolves(objects, areas) ? (objects, areas) : nil
    }

    /// The level's 16-player bot layout to play at 32/64 players: singleplayer sp1/16 or co-op gpm_coop/16
    /// (co-op first for co-op) when its hand-made areas all name its control points; else conquest's 16-player
    /// layout with its own areas when they hold, otherwise generated ones. Never the layer being written.
    private static func botLayout16(_ archive: MiniZipArchive, _ names: [String: String], mode: String, size: String) throws -> (objects: Data, areas: Data)? {
        let order = mode == "gpm_coop" ? ["gpm_coop", "sp1"] : ["sp1", "gpm_coop"]
        for from in order {
            if from == mode && size == "16" { continue }
            guard let o = names["gamemodes/\(from)/16/gameplayobjects.con"],
                  let a = names["gamemodes/\(from)/16/ai/strategicareas.ai"] else { continue }
            let objects = try archive.readEntry(named: o)
            let areas = try archive.readEntry(named: a)
            if !isGenerated(areas) && hasControlPoints(objects) && resolves(objects, areas) {
                return (objects, areas)
            }
        }
        guard size != "16", let o = names["gamemodes/gpm_cq/16/gameplayobjects.con"] else { return nil }
        let objects = try archive.readEntry(named: o)
        var areas = try names["gamemodes/gpm_cq/16/ai/strategicareas.ai"].map { try archive.readEntry(named: $0) }
        if let current = areas, !isGenerated(current), resolves(objects, current) {
            // the conquest layout's own areas hold
        } else {
            areas = strategicAreas(from: objects)
        }
        guard let found = areas else { return nil }
        return (objects, found)
    }

    /// Every control-point area names a control point the layout defines, and there is at least one area.
    private static func resolves(_ objects: Data, _ areas: Data) -> Bool {
        let objectsText = (String(data: objects, encoding: .isoLatin1) ?? "").replacingOccurrences(of: "\r", with: "")
        let ids = Set(controlPointIds(in: objectsText).values)
        let text = String(data: areas, encoding: .isoLatin1) ?? ""
        let ns = text as NSString
        var any = false
        for m in areaIdRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let id = Int(ns.substring(with: m.range(at: 1))), ids.contains(id) else { return false }
            any = true
        }
        return any || text.lowercased().contains("aistrategicarea.create ")
    }

    private static func hasAreas(_ data: Data) -> Bool {
        (String(data: data, encoding: .isoLatin1) ?? "").lowercased().contains("createfromcontrolpoint")
    }

    private static func isGenerated(_ data: Data) -> Bool {
        let text = String(data: data, encoding: .isoLatin1) ?? ""
        return text.contains("generated from the control points (OpenBF2")
    }

    private static func hasControlPoints(_ data: Data) -> Bool {
        let text = String(data: data, encoding: .isoLatin1) ?? ""
        return firstRegexMatch(cpTemplateRegex, in: text) != nil
    }

    private static let cpTemplateRegex = try! NSRegularExpression(pattern: #"ObjectTemplate\.create\s+ControlPoint\s+(\S+)"#)
    private static let templateLineRegex = try! NSRegularExpression(pattern: #"^\s*ObjectTemplate\.(?:create|activeSafe)\s+(\S+)\s+(\S+)"#, options: [.caseInsensitive])
    private static let objectLineRegex = try! NSRegularExpression(pattern: #"^\s*Object\.create\s"#, options: [.caseInsensitive])
    private static let cpIdRegex = try! NSRegularExpression(pattern: #"^\s*ObjectTemplate\.controlPointId\s+(-?\d+)"#, options: [.caseInsensitive])
    private static let placedRegex = try! NSRegularExpression(pattern: #"Object\.create\s+(\S+)\s*\n(.*?)(?=\n\s*\n|\n\s*rem|\z)"#, options: [.dotMatchesLineSeparators])
    private static let positionRegex = try! NSRegularExpression(pattern: #"Object\.absolutePosition\s+(\S+)/(\S+)/(\S+)"#)
    private static let layerRegex = try! NSRegularExpression(pattern: #"Object\.layer\s+(\d+)"#)
    private static let mapTypeRegex = try! NSRegularExpression(pattern: #"<maptype([^>]*)>(.*?)</maptype>"#, options: [.dotMatchesLineSeparators])

    private static func controlPointIds(in text: String) -> [String: Int] {
        var ids: [String: Int] = [:]
        var current: String? = nil
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if let m = firstRegexMatch(templateLineRegex, in: line) {
                let kind = substring(line, m.range(at: 1))
                let name = substring(line, m.range(at: 2))
                current = kind.caseInsensitiveCompare("ControlPoint") == .orderedSame ? name.lowercased() : nil
                continue
            }
            if firstRegexMatch(objectLineRegex, in: line) != nil {
                current = nil
                continue
            }
            guard let cur = current else { continue }
            if let idMatch = firstRegexMatch(cpIdRegex, in: line),
               let val = Int(substring(line, idMatch.range(at: 1))) {
                ids[cur] = val
            }
        }
        return ids
    }

    static func strategicAreas(from objects: Data) -> Data? {
        let text = (String(data: objects, encoding: .isoLatin1) ?? "").replacingOccurrences(of: "\r", with: "")
        let templates = controlPointIds(in: text)

        var names: [String] = []
        var ids: [Int] = []
        var positions: [(Double, Double, Double)] = []

        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        for m in placedRegex.matches(in: text, range: fullRange) {
            let objName = substring(text, m.range(at: 1))
            guard let id = templates[objName.lowercased()], id >= 0, !ids.contains(id) else {
                continue
            }
            let body = substring(text, m.range(at: 2))
            guard let pm = firstRegexMatch(positionRegex, in: body),
                  let x = Double(substring(body, pm.range(at: 1))),
                  let y = Double(substring(body, pm.range(at: 2))),
                  let z = Double(substring(body, pm.range(at: 3))) else {
                continue
            }
            names.append(objName)
            ids.append(id)
            positions.append((x, y, z))
        }

        let n = names.count
        guard n >= 2 else { return nil }

        var links = Array(repeating: Set<String>(), count: n)
        var inside = Array(repeating: false, count: n)
        inside[0] = true

        // Prim's minimum spanning tree so every strategic area is reachable.
        for _ in 1..<n {
            var bi = -1, bj = -1
            var best = Double.greatestFiniteMagnitude
            for i in 0..<n where inside[i] {
                for j in 0..<n where !inside[j] {
                    let d = distXZ(positions[i], positions[j])
                    if d < best { best = d; bi = i; bj = j }
                }
            }
            guard bi >= 0 && bj >= 0 else { break }
            inside[bj] = true
            links[bi].insert(names[bj])
            links[bj].insert(names[bi])
        }

        // Also connect each point's two nearest neighbours symmetrically.
        for i in 0..<n {
            let sorted = (0..<n).filter { $0 != i }.sorted {
                distXZ(positions[i], positions[$0]) < distXZ(positions[i], positions[$1])
            }
            for j in sorted.prefix(2) {
                links[i].insert(names[j])
                links[j].insert(names[i])
            }
        }

        var out = "rem *** Create strategic areas ***\r\nrem \(generatedTag)\r\n"
        for i in 0..<n {
            // AIStrategicObjectManager::addNeighbour rejects edges whose areas have different
            // layer tags; keep every generated area in a mode on layer 1 so 32/64 graphs connect.
            out += "aiStrategicArea.createFromControlPoint \(names[i]) \(ids[i]) 50\r\n"
            out += "aiStrategicArea.layer 1\r\n\r\n"
        }
        for i in 0..<n {
            let p = positions[i]
            let pos = String(format: "%.3f/%.3f/%.3f", p.0, p.1, p.2)
            out += "aiStrategicArea.setActive \(names[i])\r\n"
            for nb in links[i].sorted() {
                out += "AIStrategicArea.addNeighbour \(nb)\r\n"
            }
            out += "aiStrategicArea.addObjectTypeFlag ControlPoint\r\n"
            out += "AIStrategicArea.setOrderPosition Infantry \(pos)\r\n"
            out += "AIStrategicArea.setOrderPosition Vehicle \(pos)\r\n"
            out += "aiStrategicArea.setSide 0\r\naiStrategicArea.vehicleSearchRadius 10\r\n\r\n"
        }
        return out.data(using: .isoLatin1)
    }

    private static func distXZ(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let dx = a.0 - b.0
        let dz = a.2 - b.2
        return (dx * dx + dz * dz).squareRoot()
    }

    private static func modeName(_ cq: String, mode: String) -> String {
        guard let range = cq.range(of: "gpm_cq/", options: .caseInsensitive) else { return cq }
        return cq[..<range.lowerBound] + mode + "/" + cq[range.upperBound...]
    }

    private static func updateDesc(in levelURL: URL, sizes: [String]) throws {
        let fm = FileManager.default
        let infoDir = levelURL.appendingPathComponent("Info", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: infoDir, includingPropertiesForKeys: nil),
              let descURL = files.first(where: { $0.pathExtension.lowercased() == "desc" }),
              var text = try? String(contentsOf: descURL, encoding: .isoLatin1),
              var cq = modeBlock(in: text, mode: "gpm_cq") else {
            return
        }

        var changed = false
        for size in sizes {
            let srcPng = infoDir.appendingPathComponent("gpm_cq_\(size)_menuMap.png")
            let spPng = infoDir.appendingPathComponent("sp1_\(size)_menuMap.png")
            if fm.fileExists(atPath: srcPng.path) && !fm.fileExists(atPath: spPng.path) {
                try? fm.copyItem(at: srcPng, to: spPng)
            }
        }

        var flagged = cq
        for size in sizes {
            let rx = try NSRegularExpression(pattern: #"<maptype(?![^>]*\bai=)([^>]*players="\#(size)")"#)
            let range = NSRange(location: 0, length: (flagged as NSString).length)
            flagged = rx.stringByReplacingMatches(in: flagged, range: range, withTemplate: #"<maptype ai="1"$1"#)
        }
        if flagged != cq {
            text = text.replacingOccurrences(of: cq, with: flagged)
            cq = flagged
            changed = true
        }

        for mode in ["gpm_coop", "sp2", "sp3"] {
            let block = modeBlock(in: text, mode: mode)
            var entries = ""
            for size in sizes {
                guard targets(for: size).contains(mode) else { continue }
                if let b = block, b.contains("players=\"\(size)\"") { continue }
                let cqRange = NSRange(location: 0, length: (cq as NSString).length)
                for m in mapTypeRegex.matches(in: cq, range: cqRange) {
                    let rawAttrs = substring(cq, m.range(at: 1))
                    guard rawAttrs.contains("players=\"\(size)\"") else { continue }
                    let body = substring(cq, m.range(at: 2))
                    let aiStrip = try NSRegularExpression(pattern: #"\s*ai="[^"]*""#)
                    let attrs = aiStrip.stringByReplacingMatches(
                        in: rawAttrs,
                        range: NSRange(location: 0, length: (rawAttrs as NSString).length),
                        withTemplate: ""
                    )
                    entries += "\t\t\t<maptype ai=\"1\"\(attrs)>\(body)</maptype>\n"
                    let srcPng = infoDir.appendingPathComponent("gpm_cq_\(size)_menuMap.png")
                    let dstPng = infoDir.appendingPathComponent("\(mode)_\(size)_menuMap.png")
                    if fm.fileExists(atPath: srcPng.path) && !fm.fileExists(atPath: dstPng.path) {
                        try? fm.copyItem(at: srcPng, to: dstPng)
                    }
                    break
                }
            }
            if entries.isEmpty { continue }
            if let b = block, let blockRange = text.range(of: b),
               let endTag = text.range(of: "</mode>", range: blockRange.lowerBound..<text.endIndex) {
                text.insert(contentsOf: entries + "\t\t", at: endTag.lowerBound)
                changed = true
            } else if let endModes = text.range(of: "</modes>") {
                let inserted = "\t\t<mode type=\"\(mode)\">\n\(entries)\t\t</mode>\n\t"
                text.insert(contentsOf: inserted, at: endModes.lowerBound)
                changed = true
            }
        }

        if changed {
            try text.write(to: descURL, atomically: true, encoding: .isoLatin1)
        }
    }

    private static func modeBlock(in text: String, mode: String) -> String? {
        guard let rx = try? NSRegularExpression(
            pattern: #"<mode\s+type="\#(mode)"\s*>.*?</mode>"#,
            options: [.dotMatchesLineSeparators, .caseInsensitive]
        ) else { return nil }
        guard let m = firstRegexMatch(rx, in: text) else { return nil }
        return substring(text, m.range)
    }

    private static func firstRegexMatch(_ rx: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func substring(_ text: String, _ range: NSRange) -> String {
        (text as NSString).substring(with: range)
    }
}

/// Minimal random-access ZIP reader (stored + raw deflate via Apple Compression) and in-place
/// stored-entry appender (rewriting only the central directory, mirroring ZipAppend in MapSizes.java).
private final class MiniZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt32
    }

    enum ZipError: Error {
        case invalidArchive
        case unsupportedCompression(UInt16)
        case decompressionFailed
        case entryNotFound
    }

    private let url: URL
    private(set) var entriesByName: [String: Entry] = [:]
    private(set) var lowercaseMap: [String: String] = [:]

    init(url: URL) throws {
        self.url = url
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }

        let fileSize = try fh.seekToEnd()
        let tailLen = UInt64(min(fileSize, 65_557))
        try fh.seek(toOffset: fileSize - tailLen)
        guard let tail = try fh.read(upToCount: Int(tailLen)) else { throw ZipError.invalidArchive }

        var eocdOffset = -1
        if tail.count >= 22 {
            for i in stride(from: tail.count - 22, through: 0, by: -1) {
                if Self.u32(tail, i) == 0x0605_4b50 {
                    eocdOffset = i
                    break
                }
            }
        }
        guard eocdOffset >= 0 else { throw ZipError.invalidArchive }

        let cdSize = Int(Self.u32(tail, eocdOffset + 12))
        let cdOffset = UInt64(Self.u32(tail, eocdOffset + 16))
        try fh.seek(toOffset: cdOffset)
        guard let cd = try fh.read(upToCount: cdSize), cd.count == cdSize else {
            throw ZipError.invalidArchive
        }

        var at = 0
        while at + 46 <= cd.count && Self.u32(cd, at) == 0x0201_4b50 {
            let method = Self.u16(cd, at + 10)
            let compSize = Self.u32(cd, at + 20)
            let uncompSize = Self.u32(cd, at + 24)
            let nameLen = Int(Self.u16(cd, at + 28))
            let extraLen = Int(Self.u16(cd, at + 30))
            let commentLen = Int(Self.u16(cd, at + 32))
            let localOff = Self.u32(cd, at + 42)
            let recSize = 46 + nameLen + extraLen + commentLen
            guard at + recSize <= cd.count else { break }

            let nameData = cd.subdata(in: (at + 46)..<(at + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8)
                    ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            let entry = Entry(
                name: name,
                method: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOff
            )
            entriesByName[name] = entry
            lowercaseMap[name.lowercased()] = name
            at += recSize
        }
    }

    func readEntry(named name: String) throws -> Data {
        guard let entry = entriesByName[name] else { throw ZipError.entryNotFound }
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }

        try fh.seek(toOffset: UInt64(entry.localHeaderOffset))
        guard let header = try fh.read(upToCount: 30), header.count == 30,
              Self.u32(header, 0) == 0x0403_4b50 else {
            throw ZipError.invalidArchive
        }
        let nameLen = UInt64(Self.u16(header, 26))
        let extraLen = UInt64(Self.u16(header, 28))
        try fh.seek(toOffset: UInt64(entry.localHeaderOffset) + 30 + nameLen + extraLen)

        let raw = try fh.read(upToCount: Int(entry.compressedSize)) ?? Data()
        if entry.method == 0 {
            return raw
        } else if entry.method == 8 {
            if entry.uncompressedSize == 0 { return Data() }
            let outCap = max(Int(entry.uncompressedSize), 16)
            var out = Data(count: outCap)
            let decodedCount: Int = raw.withUnsafeBytes { srcBuf in
                out.withUnsafeMutableBytes { dstBuf in
                    guard let srcPtr = srcBuf.bindMemory(to: UInt8.self).baseAddress,
                          let dstPtr = dstBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(
                        dstPtr, outCap,
                        srcPtr, raw.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard decodedCount == Int(entry.uncompressedSize) else {
                throw ZipError.decompressionFailed
            }
            return out
        } else {
            throw ZipError.unsupportedCompression(entry.method)
        }
    }

    static func append(to zipURL: URL, entries: [(name: String, data: Data)], dropLowercase: Set<String>) throws {
        let fh = try FileHandle(forUpdating: zipURL)
        defer { try? fh.close() }

        let fileSize = try fh.seekToEnd()
        let tailLen = UInt64(min(fileSize, 65_557))
        try fh.seek(toOffset: fileSize - tailLen)
        guard let tail = try fh.read(upToCount: Int(tailLen)) else { throw ZipError.invalidArchive }

        var eocd = -1
        if tail.count >= 22 {
            for i in stride(from: tail.count - 22, through: 0, by: -1) {
                if u32(tail, i) == 0x0605_4b50 { eocd = i; break }
            }
        }
        guard eocd >= 0 else { throw ZipError.invalidArchive }

        let origCount = Int(u16(tail, eocd + 10))
        let cdSize = Int(u32(tail, eocd + 12))
        let cdOffset = UInt64(u32(tail, eocd + 16))

        try fh.seek(toOffset: cdOffset)
        guard let directory = try fh.read(upToCount: cdSize), directory.count == cdSize else {
            throw ZipError.invalidArchive
        }

        var central = Data()
        var at = 0, records = 0, kept = 0
        while at + 46 <= directory.count && u32(directory, at) == 0x0201_4b50 {
            let nameLen = Int(u16(directory, at + 28))
            let recSize = 46 + nameLen + Int(u16(directory, at + 30)) + Int(u16(directory, at + 32))
            if at + recSize > directory.count { break }
            let nameData = directory.subdata(in: (at + 46)..<(at + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8)
                    ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            if !dropLowercase.contains(name.lowercased()) {
                central.append(directory.subdata(in: at..<(at + recSize)))
                kept += 1
            }
            records += 1
            at += recSize
        }
        guard at == directory.count && records == origCount else {
            throw ZipError.invalidArchive
        }

        try fh.truncate(atOffset: cdOffset)
        try fh.seek(toOffset: cdOffset)
        var offset = UInt32(cdOffset)

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let payload = entry.data
            let crc: UInt32 = payload.withUnsafeBytes { buf in
                guard let base = buf.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                return UInt32(crc32(0, base, uInt(payload.count)))
            }

            var local = Data()
            w32(&local, 0x0403_4b50)
            w16(&local, 20); w16(&local, 0); w16(&local, 0); w16(&local, 0); w16(&local, 0x21)
            w32(&local, crc)
            w32(&local, UInt32(payload.count))
            w32(&local, UInt32(payload.count))
            w16(&local, UInt16(nameBytes.count))
            w16(&local, 0)
            local.append(nameBytes)
            local.append(payload)
            try fh.write(contentsOf: local)

            w32(&central, 0x0201_4b50)
            w16(&central, 20); w16(&central, 20); w16(&central, 0); w16(&central, 0)
            w16(&central, 0); w16(&central, 0x21)
            w32(&central, crc)
            w32(&central, UInt32(payload.count))
            w32(&central, UInt32(payload.count))
            w16(&central, UInt16(nameBytes.count))
            w16(&central, 0); w16(&central, 0); w16(&central, 0); w16(&central, 0)
            w32(&central, 0)
            w32(&central, offset)
            central.append(nameBytes)

            offset &+= UInt32(local.count)
        }

        let totalEntries = UInt16(kept + entries.count)
        var eocdOut = Data()
        w32(&eocdOut, 0x0605_4b50)
        w16(&eocdOut, 0); w16(&eocdOut, 0)
        w16(&eocdOut, totalEntries); w16(&eocdOut, totalEntries)
        w32(&eocdOut, UInt32(central.count))
        w32(&eocdOut, offset)
        w16(&eocdOut, 0)

        try fh.write(contentsOf: central)
        try fh.write(contentsOf: eocdOut)
    }

    private static func u16(_ d: Data, _ i: Int) -> UInt16 {
        UInt16(d[i]) | (UInt16(d[i + 1]) << 8)
    }

    private static func u32(_ d: Data, _ i: Int) -> UInt32 {
        UInt32(u16(d, i)) | (UInt32(u16(d, i + 2)) << 16)
    }

    private static func w16(_ d: inout Data, _ v: UInt16) {
        d.append(UInt8(v & 0xff))
        d.append(UInt8((v >> 8) & 0xff))
    }

    private static func w32(_ d: inout Data, _ v: UInt32) {
        w16(&d, UInt16(v & 0xffff))
        w16(&d, UInt16((v >> 16) & 0xffff))
    }
}
