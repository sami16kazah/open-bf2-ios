import UIKit

/// Graphics, resolution, and ProMotion settings tailored for iPhone 16 Pro (A18 Pro, Metal 3,
/// 2622x1206 Super Retina XDR 120 Hz OLED, 8 GB RAM).
struct GraphicsSettings: Equatable {
    enum Quality: Int, CaseIterable, Identifiable {
        case low = 0
        case medium = 1
        case high = 2

        var id: Int { rawValue }
        var label: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High (Recommended)"
            }
        }
        var shortLabel: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            }
        }
    }

    enum ResolutionPreset: String, CaseIterable, Identifiable {
        case p720 = "720p"
        case p900 = "900p"
        case p1080 = "1080p"
        case native = "native"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .p720: return "720p (Cool / Battery)"
            case .p900: return "900p (Balanced 120 Hz)"
            case .p1080: return "1080p (Crisp)"
            case .native: return "Native XDR (2622x1206)"
            }
        }

        func dimensions(for screen: UIScreen = .main) -> (width: Int, height: Int) {
            let nativeBounds = screen.nativeBounds
            let longPx = max(Int(nativeBounds.width), Int(nativeBounds.height))
            let shortPx = min(Int(nativeBounds.width), Int(nativeBounds.height))
            let aspect = shortPx > 0 ? Double(longPx) / Double(shortPx) : (2622.0 / 1206.0)

            let targetShort: Int
            switch self {
            case .p720: targetShort = 720
            case .p900: targetShort = 904
            case .p1080: targetShort = 1080
            case .native: return (even(max(longPx, 1280)), even(max(shortPx, 720)))
            }
            let clampedShort = min(targetShort, max(shortPx, 720))
            let targetLong = even(Int(round(Double(clampedShort) * aspect)))
            return (max(targetLong, 800), even(clampedShort))
        }

        private func even(_ v: Int) -> Int { v & ~1 }
    }

    enum AntiAliasing: String, CaseIterable, Identifiable {
        case off = "Off"
        case msaa2x = "2Samples"
        case msaa4x = "4Samples"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .off: return "Off"
            case .msaa2x: return "2x MSAA"
            case .msaa4x: return "4x MSAA"
            }
        }
    }

    var quality: Quality = .high
    var resolution: ResolutionPreset = .p900
    var targetFps: Int = 120
    var antiAliasing: AntiAliasing = .off
    var textureMemorySaver: Bool = false

    private enum Keys {
        static let quality = "gfx.quality"
        static let resolution = "gfx.resolution"
        static let targetFps = "gfx.targetFps"
        static let aa = "gfx.aa"
        static let texSaver = "gfx.texSaver"
    }

    static var supportsProMotion: Bool {
        UIScreen.main.maximumFramesPerSecond >= 120
    }

    static func load() -> GraphicsSettings {
        let d = UserDefaults.standard
        var s = GraphicsSettings()
        if d.object(forKey: Keys.quality) != nil,
           let q = Quality(rawValue: d.integer(forKey: Keys.quality)) {
            s.quality = q
        } else {
            s.quality = .high
        }
        if let raw = d.string(forKey: Keys.resolution),
           let r = ResolutionPreset(rawValue: raw) {
            s.resolution = r
        }
        if d.object(forKey: Keys.targetFps) != nil {
            s.targetFps = d.integer(forKey: Keys.targetFps) == 120 ? 120 : 60
        } else {
            s.targetFps = supportsProMotion ? 120 : 60
        }
        if let rawAA = d.string(forKey: Keys.aa),
           let aa = AntiAliasing(rawValue: rawAA) {
            s.antiAliasing = aa
        }
        s.textureMemorySaver = d.bool(forKey: Keys.texSaver)
        return s
    }

    func save() {
        let d = UserDefaults.standard
        d.set(quality.rawValue, forKey: Keys.quality)
        d.set(resolution.rawValue, forKey: Keys.resolution)
        d.set(targetFps, forKey: Keys.targetFps)
        d.set(antiAliasing.rawValue, forKey: Keys.aa)
        d.set(textureMemorySaver, forKey: Keys.texSaver)
    }

    /// Applies environment variables and writes Video.con across existing BF2 profiles before launch.
    func applyBeforeLaunch(gameDir: URL = GamePaths.gameDir) {
        let dims = resolution.dimensions()
        let hz = (targetFps >= 120 && Self.supportsProMotion) ? 120 : 60
        bf2IosSetRenderSize(Int32(dims.width), Int32(dims.height), Int32(hz))

        setenv("BF2_VIDEO_SCHEME", "\(quality.rawValue)", 1)
        setenv("BF2_SKIP_MIP_LEVELS", textureMemorySaver ? "1" : "0", 1)
        if antiAliasing == .off {
            setenv("BF2_DISABLE_AUTO_AA", "1", 1)
        } else {
            unsetenv("BF2_DISABLE_AUTO_AA")
        }
        if Unlocks.isEnabled(in: gameDir) {
            setenv("BF2_UNLOCK_ALL", "1", 1)
        } else {
            unsetenv("BF2_UNLOCK_ALL")
        }

        updateProfileVideoConfigs(width: dims.width, height: dims.height, hz: hz)
    }

    private func updateProfileVideoConfigs(width: Int, height: Int, hz: Int) {
        let fm = FileManager.default
        let profilesDir = GamePaths.profilesRoot
        guard let entries = try? fm.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }
        let modeValue = "\(width)x\(height)@\(hz)Hz"
        let schemeLevel: String
        switch quality {
        case .low: schemeLevel = "1"
        case .medium: schemeLevel = "2"
        case .high: schemeLevel = "3"
        }

        for dir in entries {
            let videoCon = dir.appendingPathComponent("Video.con")
            guard fm.fileExists(atPath: videoCon.path),
                  let orig = try? String(contentsOf: videoCon, encoding: .isoLatin1) else {
                continue
            }
            var lines = orig.components(separatedBy: .newlines)
            let hadTrailing = orig.hasSuffix("\n")
            if hadTrailing, lines.last == "" { lines.removeLast() }

            let replacements: [(prefix: String, line: String)] = [
                ("VideoSettings.setResolution", "VideoSettings.setResolution \(modeValue)"),
                ("VideoSettings.setAntialiasing", "VideoSettings.setAntialiasing \(antiAliasing.rawValue)"),
                ("VideoSettings.setTerrainQuality", "VideoSettings.setTerrainQuality \(schemeLevel)"),
                ("VideoSettings.setGeometryQuality", "VideoSettings.setGeometryQuality \(schemeLevel)"),
                ("VideoSettings.setLightingQuality", "VideoSettings.setLightingQuality \(schemeLevel)"),
                ("VideoSettings.setDynamicLightingQuality", "VideoSettings.setDynamicLightingQuality \(schemeLevel)"),
                ("VideoSettings.setDynamicShadowsQuality", "VideoSettings.setDynamicShadowsQuality \(quality == .low ? "0" : schemeLevel)"),
                ("VideoSettings.setEffectsQuality", "VideoSettings.setEffectsQuality \(schemeLevel)"),
                ("VideoSettings.setTextureQuality", "VideoSettings.setTextureQuality \(schemeLevel)"),
                ("VideoSettings.setTextureFilteringQuality", "VideoSettings.setTextureFilteringQuality \(schemeLevel)"),
            ]

            for (prefix, replacement) in replacements {
                var found = false
                for i in lines.indices where lines[i].hasPrefix(prefix) {
                    lines[i] = replacement
                    found = true
                }
                if !found {
                    lines.append(replacement)
                }
            }
            let updated = lines.joined(separator: "\n") + "\n"
            try? updated.write(to: videoCon, atomically: true, encoding: .isoLatin1)
        }
    }
}
