import Foundation

/// Persists touch-control tuning in UserDefaults. Direct port of Android TouchSettings.java.
struct TouchSettings: Equatable {
    enum AimStyle: Int, CaseIterable, Identifiable {
        case toggle = 0
        case hold = 1
        case togglePeek = 2

        var id: Int { rawValue }
        var label: String {
            switch self {
            case .toggle: return "Toggle"
            case .hold: return "Hold"
            case .togglePeek: return "Toggle + Peek"
            }
        }
    }

    var aimSensitivity: Double = 1.0        // 0.3 .. 2.5
    var aimScopeScale: Double = 0.55        // 0.25 .. 1.0
    var aimYScale: Double = 0.85            // 0.5 .. 1.3
    var invertLookY: Bool = false
    var invertFlightPitch: Bool = true
    var aimStyle: AimStyle = .togglePeek
    var autoFireZoomed: Bool = false
    var rightFireAim: Bool = true           // drag FIRE button to aim while shooting
    var buttonScale: Double = 1.0           // 0.75 .. 1.35
    var buttonOpacity: Double = 0.75        // 0.3 .. 1.0
    var hapticsEnabled: Bool = true
    var leftHanded: Bool = false
    var showTouchControls: Bool = true      // auto-hides if user disables for controller play

    private enum Keys {
        static let aimSens = "touch.aimSens"
        static let aimScope = "touch.aimScope"
        static let aimY = "touch.aimY"
        static let invertY = "touch.invertY"
        static let invertFlight = "touch.invertFlight"
        static let aimStyle = "touch.aimStyle"
        static let autoFire = "touch.autoFire"
        static let rightFireAim = "touch.rightFireAim"
        static let scale = "touch.scale"
        static let opacity = "touch.opacity"
        static let haptics = "touch.haptics"
        static let leftHanded = "touch.leftHanded"
        static let show = "touch.show"
    }

    static func load() -> TouchSettings {
        let d = UserDefaults.standard
        var s = TouchSettings()
        if d.object(forKey: Keys.aimSens) != nil { s.aimSensitivity = clamp(d.double(forKey: Keys.aimSens), 0.3, 2.5) }
        if d.object(forKey: Keys.aimScope) != nil { s.aimScopeScale = clamp(d.double(forKey: Keys.aimScope), 0.25, 1.0) }
        if d.object(forKey: Keys.aimY) != nil { s.aimYScale = clamp(d.double(forKey: Keys.aimY), 0.5, 1.3) }
        if d.object(forKey: Keys.invertY) != nil { s.invertLookY = d.bool(forKey: Keys.invertY) }
        if d.object(forKey: Keys.invertFlight) != nil { s.invertFlightPitch = d.bool(forKey: Keys.invertFlight) }
        if d.object(forKey: Keys.aimStyle) != nil, let st = AimStyle(rawValue: d.integer(forKey: Keys.aimStyle)) {
            s.aimStyle = st
        }
        if d.object(forKey: Keys.autoFire) != nil { s.autoFireZoomed = d.bool(forKey: Keys.autoFire) }
        if d.object(forKey: Keys.rightFireAim) != nil { s.rightFireAim = d.bool(forKey: Keys.rightFireAim) }
        if d.object(forKey: Keys.scale) != nil { s.buttonScale = clamp(d.double(forKey: Keys.scale), 0.75, 1.35) }
        if d.object(forKey: Keys.opacity) != nil { s.buttonOpacity = clamp(d.double(forKey: Keys.opacity), 0.3, 1.0) }
        if d.object(forKey: Keys.haptics) != nil { s.hapticsEnabled = d.bool(forKey: Keys.haptics) }
        if d.object(forKey: Keys.leftHanded) != nil { s.leftHanded = d.bool(forKey: Keys.leftHanded) }
        if d.object(forKey: Keys.show) != nil { s.showTouchControls = d.bool(forKey: Keys.show) }
        return s
    }

    func save() {
        let d = UserDefaults.standard
        d.set(aimSensitivity, forKey: Keys.aimSens)
        d.set(aimScopeScale, forKey: Keys.aimScope)
        d.set(aimYScale, forKey: Keys.aimY)
        d.set(invertLookY, forKey: Keys.invertY)
        d.set(invertFlightPitch, forKey: Keys.invertFlight)
        d.set(aimStyle.rawValue, forKey: Keys.aimStyle)
        d.set(autoFireZoomed, forKey: Keys.autoFire)
        d.set(rightFireAim, forKey: Keys.rightFireAim)
        d.set(buttonScale, forKey: Keys.scale)
        d.set(buttonOpacity, forKey: Keys.opacity)
        d.set(hapticsEnabled, forKey: Keys.haptics)
        d.set(leftHanded, forKey: Keys.leftHanded)
        d.set(showTouchControls, forKey: Keys.show)
    }

    static func resetDefaults() -> TouchSettings {
        let fresh = TouchSettings()
        fresh.save()
        return fresh
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }
}
