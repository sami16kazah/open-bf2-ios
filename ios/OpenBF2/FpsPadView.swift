import UIKit

/// Full context-aware Battlefield 2 touch control overlay for iPhone 16 Pro.
/// Faithfully ports the gameplay logic of Android's FpsPad.java to native UIKit + CoreGraphics:
/// - 3 modes: Menu (hidden / KB strip), In-Game HUD (spawn/map/commander tap-to-click), and Play.
/// - 12 play situations derived from the engine's 4 state words:
///   foot, skydive, canopy, ladder, dead, tank, car, gunner, passenger, jet, heli, boat.
/// - Multi-owner Press engine with minHold & 220ms W anti-AltSprint gap.
/// - Smart AIM (Toggle / Hold / Toggle+Peek), smart RELOAD, hold-to-EXIT progress ring,
///   expandable SEAT chips, WPN radial fan, MORE 5x6 drawer, commo rose steering,
///   floating move/drive/throttle stick with forward-lock notch, rate flight stick,
///   Dynamic Island safe-area avoidance, 120 Hz ProMotion CADisplayLink, and Taptic haptics.
final class FpsPadView: UIView {
    enum Mode { case menu, hud, play }

    enum Situation: Equatable {
        case foot, skydive, canopy, ladder, dead
        case tank, car, gunner, passenger, jet, heli, boat

        var isAir: Bool { self == .jet || self == .heli }
        var isVehicle: Bool {
            switch self {
            case .tank, .car, .gunner, .passenger, .jet, .heli, .boat: return true
            default: return false
            }
        }
    }

    enum ButtonAction: Equatable {
        case key(UInt8)
        case mouse(Int)
        case aim
        case reload
        case enterExit
        case chute
        case seatCycle
        case weaponFan
        case moreDrawer
        case keyboard
        case hudRightClick
        case hudZoomIn
        case hudZoomOut
        case hudClose
        case seatPick(Int)
        case weaponSlot(Int)
        case commo(UInt8)
    }

    struct PadButton {
        let id: String
        var label: String
        var sublabel: String = ""
        var rect: CGRect
        let action: ButtonAction
        var isRound: Bool = true
        var accent: UIColor = UIColor(red: 0.85, green: 0.72, blue: 0.34, alpha: 1.0)
        var highlight: Bool = false
        var active: Bool = false
        var holdConfirmSeconds: CFTimeInterval = 0
        var allowDragAim: Bool = false
    }

    // MARK: - Callbacks
    var onRequestKeyboard: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    // MARK: - Public Settings
    var settings: TouchSettings = TouchSettings.load() {
        didSet { setNeedsLayout(); setNeedsDisplay() }
    }

    // MARK: - Decoded Engine State
    private(set) var mode: Mode = .menu
    private(set) var situation: Situation = .foot

    private var playerWord: Int32 = 0
    private var weaponWord: Int32 = 0
    private var seatWord: Int32 = 0
    private var contextWord: Int32 = 0
    private var hudMode: Int = -1
    private var controlMap: Int = 0
    private var engineFps: Double = 60.0
    private var lastFrameCounter: Int = 0
    private var lastFrameCounterTime: CFTimeInterval = 0

    // MARK: - Sub-states
    private var moreOpen = false
    private var seatChipsOpen = false
    private var weaponFanOpen = false
    private var commoActiveKey: UInt8 = 0
    private var hudPointerPending = false

    // MARK: - Press Engine (multi-owner DIK & mouse state with minHold + anti-AltSprint gap)
    private final class PressState {
        var owners: UInt32 = 0
        var down = false
        var downAt: CFTimeInterval = 0
        var upAt: CFTimeInterval = -10
        var pendingTapUntil: CFTimeInterval = 0
        var releaseAt: CFTimeInterval = 0
    }
    private var keyStates: [UInt8: PressState] = [:]
    private var mouseStates: [Int: PressState] = [:]

    private let minHoldSeconds: CFTimeInterval = 0.055
    private let wGapSeconds: CFTimeInterval = 0.220 // avoids BF2 double-tap W AltSprint

    // MARK: - Touch Tracking
    private enum TouchRole {
        case moveStick(origin: CGPoint, current: CGPoint, locked: Bool)
        case lookDrag(last: CGPoint, buttonId: String?)
        case flightStick(origin: CGPoint, current: CGPoint)
        case button(id: String, startedAt: CFTimeInterval, confirmed: Bool, lastPoint: CGPoint)
        case hudTouch(origin: CGPoint, moved: Bool)
    }
    private var activeTouches: [ObjectIdentifier: TouchRole] = [:]
    private var touchOrder: [ObjectIdentifier: Int] = [:]
    private var nextTouchSlot: Int = 1

    // Left stick virtual key outputs + forward lock
    private var moveLocked = false
    private var moveOrigin: CGPoint = .zero
    private var moveCurrent: CGPoint = .zero
    private var moveActive = false

    // Rate-stick / flight stick state
    private var flightActive = false
    private var flightOrigin: CGPoint = .zero
    private var flightCurrent: CGPoint = .zero
    private var flightCarryUntil: CFTimeInterval = 0
    private var flightCarryX: Double = 0
    private var flightCarryY: Double = 0

    // Smart AIM state
    private var aimDownAt: CFTimeInterval = 0
    private var aimPeekHeld = false
    private var wantZoomed = false

    // Buttons rebuilt dynamically for current mode/situation
    private var buttons: [PadButton] = []
    private var drawerButtons: [PadButton] = []
    private var chipButtons: [PadButton] = []
    private var fanButtons: [PadButton] = []

    // Haptics
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let heavyHaptic = UIImpactFeedbackGenerator(style: .heavy)

    // Display link for smooth 120 Hz ProMotion stick servicing & press timers
    private var displayLink: CADisplayLink?
    private var lastTickTime: CFTimeInterval = 0
    private var lastVisualRedraw: CFTimeInterval = 0

    // MARK: - Lifecycle
    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        contentMode = .redraw
        lightHaptic.prepare()
        mediumHaptic.prepare()

        let link = CADisplayLink(target: self, selector: #selector(onDisplayLink(_:)))
        if UIScreen.main.maximumFramesPerSecond >= 120 {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        } else {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    deinit {
        displayLink?.invalidate()
        releaseAllInputs()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        rebuildLayout()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildLayout()
    }

    // MARK: - Hit Testing (Pass through to MetalGameView in menu mode except top utility pills)
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if !settings.showTouchControls {
            // Only intercept top utility buttons when touch controls are hidden for controller play.
            return buttons.contains { $0.rect.insetBy(dx: -8, dy: -8).contains(point) }
        }
        if mode == .menu {
            return buttons.contains { $0.rect.insetBy(dx: -8, dy: -8).contains(point) }
        }
        return bounds.contains(point)
    }

    // MARK: - Engine State Polling (called at ~20 Hz by GameViewController)
    func updateEngineState(inGame: Bool, controlMap: Int, hudMode: Int, states: [Int32]) {
        self.controlMap = controlMap
        self.hudMode = hudMode
        if states.count >= 4 {
            playerWord = states[0]
            weaponWord = states[1]
            seatWord = states[2]
            contextWord = states[3]
        }

        // Track engine FPS from seatWord bits 16..31 so flight/rate stick scales smoothly.
        let now = CACurrentMediaTime()
        let frameCounter = Int((UInt32(bitPattern: seatWord) >> 16) & 0xffff)
        if lastFrameCounterTime > 0 {
            let dt = now - lastFrameCounterTime
            if dt >= 0.25 {
                let df = (frameCounter - lastFrameCounter) & 0xffff
                if df > 0 && df < 1000 {
                    let measured = Double(df) / dt
                    engineFps = engineFps * 0.65 + min(max(measured, 15.0), 120.0) * 0.35
                }
                lastFrameCounter = frameCounter
                lastFrameCounterTime = now
            }
        } else {
            lastFrameCounter = frameCounter
            lastFrameCounterTime = now
        }

        let newMode: Mode
        if !inGame {
            newMode = .menu
        } else if hudMode >= 0 {
            newMode = .hud
        } else {
            newMode = .play
        }

        let newSit = classifySituation()
        let changed = (newMode != mode) || (newSit != situation)
        if newMode != mode {
            if newMode != .play {
                releaseAllInputs()
                moreOpen = false
                seatChipsOpen = false
                weaponFanOpen = false
                moveLocked = false
                wantZoomed = false
            }
            mode = newMode
        }
        if newSit != situation {
            if newSit != .foot { wantZoomed = false }
            if !newSit.isVehicle { seatChipsOpen = false }
            situation = newSit
        }
        rebuildLayout()
        if changed || now - lastVisualRedraw > 0.12 {
            lastVisualRedraw = now
            setNeedsDisplay()
        }
    }

    private func classifySituation() -> Situation {
        let p = UInt32(bitPattern: playerWord)
        let kind = Int(p & 7)
        let alive = (p & (1 << 3)) != 0
        let manDown = (p & (1 << 4)) != 0
        let skydiving = (p & (1 << 5)) != 0
        let isDriver = (p & (1 << 7)) != 0
        let childSoldier = (p & (1 << 8)) != 0
        let hasFire = (p & (1 << 9)) != 0
        let category = Int((p >> 24) & 7) // 0 land, 1 sea, 2 jet, 3 heli, 4 none
        let vehHudType = Int((UInt32(bitPattern: contextWord) >> 16) & 15) // 0 tank, 1 APC, 2 heli, 3 jeep, 4 jet, 5 AA, 6 boat

        if kind == 0 || kind == 1 || !alive || manDown { return .dead }
        if kind == 4 { return .canopy }
        if kind == 5 { return .ladder }
        if kind == 2 { return skydiving ? .skydive : .foot }

        // kind == 3: vehicle seat
        if isDriver {
            if category == 2 || controlMap == 2 || vehHudType == 4 { return .jet }
            if category == 3 || controlMap == 3 || vehHudType == 2 { return .heli }
            if category == 1 || controlMap == 4 || vehHudType == 6 { return .boat }
            if vehHudType == 0 || vehHudType == 1 || vehHudType == 5 { return .tank }
            return .car
        }
        if hasFire || !childSoldier {
            return .gunner
        }
        return .passenger
    }

    // MARK: - Dynamic Layout (Dynamic Island Safe-Area Aware)
    private func rebuildLayout() {
        buttons.removeAll(keepingCapacity: true)
        drawerButtons.removeAll(keepingCapacity: true)
        chipButtons.removeAll(keepingCapacity: true)
        fanButtons.removeAll(keepingCapacity: true)

        let w = bounds.width
        let h = bounds.height
        guard w > 100 && h > 100 else { return }

        let safe = safeAreaInsets
        let leftInset = max(safe.left, 14)
        let rightInset = max(safe.right, 14)
        let topInset = max(safe.top, 10)
        let bottomInset = max(safe.bottom, 10)
        let scale = CGFloat(settings.buttonScale)

        let pillW: CGFloat = 52 * scale
        let pillH: CGFloat = 30 * scale
        let gold = UIColor(red: 0.88, green: 0.75, blue: 0.36, alpha: 1.0)
        let steel = UIColor(red: 0.72, green: 0.78, blue: 0.86, alpha: 1.0)
        let crimson = UIColor(red: 0.94, green: 0.34, blue: 0.28, alpha: 1.0)
        let emerald = UIColor(red: 0.32, green: 0.84, blue: 0.54, alpha: 1.0)

        // Menu mode: unobtrusive top-right KB + ESC + Touch Config pills so Swiff menus stay clean.
        if mode == .menu {
            let y = topInset + 6
            buttons.append(PadButton(
                id: "menu_kb", label: "KB",
                rect: CGRect(x: w - rightInset - pillW, y: y, width: pillW, height: pillH),
                action: .keyboard, isRound: false, accent: gold
            ))
            buttons.append(PadButton(
                id: "menu_esc", label: "ESC",
                rect: CGRect(x: w - rightInset - pillW * 2 - 8, y: y, width: pillW, height: pillH),
                action: .key(DIK.escape), isRound: false, accent: steel
            ))
            return
        }

        // Top-center / top-right compact utility strip (always available in HUD & Play).
        let utilY = topInset + 4
        let utilGap: CGFloat = 6
        let utilW: CGFloat = 46 * scale
        let utilH: CGFloat = 28 * scale
        let utilCenterX = w * 0.5
        let utilItems: [(String, String, ButtonAction, UIColor)] = [
            ("u_esc", "ESC", .key(DIK.escape), steel),
            ("u_tab", "TAB", .key(DIK.tab), steel),
            ("u_map", "MAP", .key(DIK.m), steel),
            ("u_kb",  "KB",  .keyboard, gold),
            ("u_more", moreOpen ? "CLOSE" : "MORE", .moreDrawer, moreOpen ? crimson : gold),
        ]
        let totalUtilW = CGFloat(utilItems.count) * utilW + CGFloat(utilItems.count - 1) * utilGap
        var ux = utilCenterX - totalUtilW * 0.5
        for item in utilItems {
            buttons.append(PadButton(
                id: item.0, label: item.1,
                rect: CGRect(x: ux, y: utilY, width: utilW, height: utilH),
                action: item.2, isRound: false, accent: item.3, active: (item.0 == "u_more" && moreOpen)
            ))
            ux += utilW + utilGap
        }

        // If user turned off touch controls (for Xbox/PS5 controller), keep only the utility strip.
        if !settings.showTouchControls { return }

        // HUD pointer mode (Spawn screen, Big map, Commander screen): tap anywhere to click,
        // plus right-click, zoom +/-, and quick-close on the right edge.
        if mode == .hud {
            let bw: CGFloat = 76 * scale
            let bh: CGFloat = 40 * scale
            let rx = w - rightInset - bw
            var ry = h - bottomInset - bh - 8
            buttons.append(PadButton(id: "hud_done", label: "DONE", rect: CGRect(x: rx, y: ry, width: bw, height: bh), action: .hudClose, isRound: false, accent: emerald))
            ry -= bh + 10
            buttons.append(PadButton(id: "hud_rclick", label: "R-CLICK", rect: CGRect(x: rx, y: ry, width: bw, height: bh), action: .hudRightClick, isRound: false, accent: gold))
            ry -= bh + 10
            buttons.append(PadButton(id: "hud_zout", label: "ZOOM -", rect: CGRect(x: rx, y: ry, width: bw, height: bh), action: .hudZoomOut, isRound: false, accent: steel))
            ry -= bh + 10
            buttons.append(PadButton(id: "hud_zin", label: "ZOOM +", rect: CGRect(x: rx, y: ry, width: bw, height: bh), action: .hudZoomIn, isRound: false, accent: steel))
            if moreOpen { buildMoreDrawer(w: w, h: h, leftInset: leftInset, rightInset: rightInset, topInset: utilY + utilH + 10) }
            return
        }

        // MARK: - PLAY MODE LAYOUT
        let p = UInt32(bitPattern: playerWord)
        let wp = UInt32(bitPattern: weaponWord)
        let cx = UInt32(bitPattern: contextWord)

        let canChute   = (p & (1 << 6)) != 0
        let hasFire    = (p & (1 << 9)) != 0 || situation == .foot
        let hasAltFire = (p & (1 << 10)) != 0 || (wp & (1 << 5)) != 0
        let hasFlares  = (p & (1 << 11)) != 0
        let canCycleW  = (p & (1 << 12)) != 0
        let canEnterE  = (p & (1 << 13)) != 0
        let canPickupG = (p & (1 << 14)) != 0
        let seatCount  = Int((p >> 20) & 15)
        let seatIdx    = Int((p >> 16) & 15)

        let hasZoom    = (wp & (1 << 1)) != 0
        let isZoomed   = (wp & (1 << 2)) != 0
        let canReload  = (wp & (1 << 3)) != 0
        let reloading  = (wp & (1 << 4)) != 0
        let magRounds  = Int((wp >> 8) & 255)
        let spareMags  = Int((wp >> 16) & 255)
        let pose       = Int((cx >> 14) & 3) // 0 stand, 1 crouch, 2 prone, 3 swim
        let questionUp = (cx & (1 << 10)) != 0

        let mirror = settings.leftHanded
        func sideX(_ offsetFromRight: CGFloat, _ size: CGFloat) -> CGFloat {
            mirror ? (leftInset + offsetFromRight) : (w - rightInset - offsetFromRight - size)
        }
        func otherX(_ offsetFromLeft: CGFloat, _ size: CGFloat) -> CGFloat {
            mirror ? (w - rightInset - offsetFromLeft - size) : (leftInset + offsetFromLeft)
        }

        let fireSize: CGFloat = 86 * scale
        let medSize: CGFloat  = 56 * scale
        let smSize: CGFloat   = 46 * scale

        // Primary FIRE button (bottom-right cluster, draggable to aim while shooting).
        if situation != .dead && situation != .ladder && situation != .skydive && hasFire {
            let fx = sideX(14, fireSize)
            let fy = h - bottomInset - fireSize - 26
            let sub = (magRounds < 255 && situation == .foot)
                ? "\(magRounds)/\(spareMags < 255 ? "\(spareMags)" : "∞")"
                : ""
            buttons.append(PadButton(
                id: "fire", label: "FIRE", sublabel: sub,
                rect: CGRect(x: fx, y: fy, width: fireSize, height: fireSize),
                action: .mouse(0), isRound: true, accent: crimson,
                allowDragAim: settings.rightFireAim
            ))

            // Left-side secondary FIRE (classic 3-finger claw / thumb tap fire above move zone).
            let lfx = otherX(10, medSize)
            let lfy = topInset + 54
            buttons.append(PadButton(
                id: "fire_left", label: "FIRE",
                rect: CGRect(x: lfx, y: lfy, width: medSize, height: medSize),
                action: .mouse(0), isRound: true, accent: crimson
            ))
        }

        // AIM / ALT-FIRE button
        if situation == .foot && (hasZoom || hasAltFire) {
            let ax = sideX(fireSize + 28, medSize)
            let ay = h - bottomInset - medSize - 74
            buttons.append(PadButton(
                id: "aim", label: hasZoom ? "AIM" : "ALT",
                rect: CGRect(x: ax, y: ay, width: medSize, height: medSize),
                action: hasZoom ? .aim : .mouse(1),
                isRound: true, accent: gold, active: isZoomed
            ))
        } else if situation.isVehicle && (hasAltFire || hasZoom) {
            let ax = sideX(fireSize + 28, medSize)
            let ay = h - bottomInset - medSize - 74
            buttons.append(PadButton(
                id: "veh_alt", label: hasZoom ? "ZOOM" : "ALT",
                rect: CGRect(x: ax, y: ay, width: medSize, height: medSize),
                action: .mouse(1), isRound: true, accent: gold, active: isZoomed
            ))
        }

        // Situation-specific right-hand arc
        switch situation {
        case .foot:
            // JUMP, CROUCH, PRONE, RELOAD, WPN, SPRINT
            let jumpX = sideX(14, smSize)
            let jumpY = h - bottomInset - fireSize - 26 - smSize - 14
            buttons.append(PadButton(id: "jump", label: "JUMP", rect: CGRect(x: jumpX, y: jumpY, width: smSize, height: smSize), action: .key(DIK.space), accent: steel))

            let crouchX = sideX(fireSize + 26, smSize)
            let crouchY = h - bottomInset - smSize - 10
            buttons.append(PadButton(id: "crouch", label: "CRCH", rect: CGRect(x: crouchX, y: crouchY, width: smSize, height: smSize), action: .key(DIK.lControl), accent: steel, active: pose == 1))

            let proneX = sideX(fireSize + 26 + smSize + 10, smSize)
            let proneY = h - bottomInset - smSize - 10
            buttons.append(PadButton(id: "prone", label: "PRN", rect: CGRect(x: proneX, y: proneY, width: smSize, height: smSize), action: .key(DIK.z), accent: steel, active: pose == 2))

            let reloadX = sideX(fireSize + 28 + medSize + 10, smSize)
            let reloadY = h - bottomInset - medSize - 68
            buttons.append(PadButton(
                id: "reload", label: reloading ? "RLD…" : "RLD",
                rect: CGRect(x: reloadX, y: reloadY, width: smSize, height: smSize),
                action: .reload, accent: canReload ? gold : steel, highlight: canReload && magRounds == 0
            ))

            let wpnX = sideX(14 + smSize + 12, smSize)
            let wpnY = jumpY - 4
            buttons.append(PadButton(
                id: "wpn", label: "WPN",
                rect: CGRect(x: wpnX, y: wpnY, width: smSize, height: smSize),
                action: .weaponFan, accent: gold, active: weaponFanOpen
            ))

            if canPickupG {
                let gx = sideX(fireSize + 92, 54 * scale)
                let gy = topInset + 48
                buttons.append(PadButton(id: "pickup", label: "KIT (G)", rect: CGRect(x: gx, y: gy, width: 54 * scale, height: 34 * scale), action: .key(DIK.g), isRound: false, accent: emerald, highlight: true))
            }

        case .skydive:
            let cxBtn = sideX(32, fireSize)
            let cyBtn = h - bottomInset - fireSize - 40
            buttons.append(PadButton(
                id: "chute", label: "CHUTE",
                rect: CGRect(x: cxBtn, y: cyBtn, width: fireSize, height: fireSize),
                action: .chute, accent: emerald, highlight: canChute
            ))

        case .canopy:
            let cutX = sideX(26, medSize)
            let cutY = h - bottomInset - medSize - 32
            buttons.append(PadButton(
                id: "chute_cut", label: "CUT",
                rect: CGRect(x: cutX, y: cutY, width: medSize, height: medSize),
                action: .enterExit, accent: crimson, holdConfirmSeconds: 0.35
            ))

        case .ladder:
            let jumpX = sideX(26, medSize)
            let jumpY = h - bottomInset - medSize - 32
            buttons.append(PadButton(id: "lad_off", label: "JUMP", rect: CGRect(x: jumpX, y: jumpY, width: medSize, height: medSize), action: .key(DIK.space), accent: gold))

        case .dead:
            let spawnX = sideX(20, 90 * scale)
            let spawnY = h - bottomInset - 44 * scale - 16
            buttons.append(PadButton(id: "respawn", label: "SPAWN (ENT)", rect: CGRect(x: spawnX, y: spawnY, width: 98 * scale, height: 40 * scale), action: .key(DIK.enter), isRound: false, accent: emerald, highlight: true))

        case .tank, .car, .boat, .gunner, .passenger, .jet, .heli:
            let camX = sideX(14, smSize)
            let camY = topInset + 48
            buttons.append(PadButton(id: "cam", label: "CAM", rect: CGRect(x: camX, y: camY, width: smSize, height: 32 * scale), action: .key(DIK.c), isRound: false, accent: steel))

            if hasFlares {
                let flX = sideX(14, medSize)
                let flY = h - bottomInset - fireSize - 26 - medSize - 14
                buttons.append(PadButton(id: "flares", label: "FLARE", rect: CGRect(x: flX, y: flY, width: medSize, height: medSize), action: .key(DIK.x), accent: gold, highlight: true))
            }
            if canCycleW {
                let cycX = sideX(fireSize + 28, smSize)
                let cycY = h - bottomInset - smSize - 10
                buttons.append(PadButton(id: "veh_wpn", label: "WPN", rect: CGRect(x: cycX, y: cycY, width: smSize, height: smSize), action: .key(DIK.f), accent: gold))
            }
            if situation == .jet {
                let abX = otherX(10, medSize)
                let abY = topInset + 54 + medSize + 12
                buttons.append(PadButton(id: "afterburner", label: "BOOST", rect: CGRect(x: abX, y: abY, width: medSize, height: medSize), action: .key(DIK.lShift), accent: crimson))
            }
            if seatCount > 1 {
                let sX = sideX(14 + smSize + 10, 56 * scale)
                let sY = topInset + 48
                buttons.append(PadButton(
                    id: "seat", label: "SEAT \(seatIdx + 1)/\(seatCount)",
                    rect: CGRect(x: sX, y: sY, width: 64 * scale, height: 32 * scale),
                    action: .seatCycle, isRound: false, accent: gold, active: seatChipsOpen
                ))
            }
        }

        // ENTER / EXIT button whenever relevant
        if canEnterE && situation != .dead {
            let ex = sideX(situation.isVehicle ? (14 + smSize + 84) : 14, 62 * scale)
            let ey = topInset + 48
            buttons.append(PadButton(
                id: "enter_exit",
                label: situation.isVehicle ? "EXIT" : "ENTER",
                rect: CGRect(x: ex, y: ey, width: 62 * scale, height: 32 * scale),
                action: .enterExit, isRound: false,
                accent: situation.isVehicle ? crimson : emerald,
                highlight: !situation.isVehicle,
                holdConfirmSeconds: situation.isAir ? 0.50 : (situation.isVehicle ? 0.25 : 0.0)
            ))
        }

        // Commo Rose Q (spot/orders) and T (squad/commander) on left-top rail
        if situation != .dead {
            let qx = otherX(10, 42 * scale)
            let qy = topInset + 6
            buttons.append(PadButton(id: "commo_q", label: "Q", rect: CGRect(x: qx, y: qy, width: 42 * scale, height: 30 * scale), action: .commo(DIK.q), isRound: false, accent: steel, active: commoActiveKey == DIK.q))
            buttons.append(PadButton(id: "commo_t", label: "T", rect: CGRect(x: qx + 48 * scale, y: qy, width: 42 * scale, height: 30 * scale), action: .commo(DIK.t), isRound: false, accent: steel, active: commoActiveKey == DIK.t))
        }

        // Yes / No vote prompt (PageUp / PageDown) when active
        if questionUp {
            let qy = utilY + utilH + 10
            buttons.append(PadButton(id: "vote_yes", label: "YES (PgUp)", rect: CGRect(x: utilCenterX - 94, y: qy, width: 88, height: 32), action: .key(DIK.pageUp), isRound: false, accent: emerald, highlight: true))
            buttons.append(PadButton(id: "vote_no", label: "NO (PgDn)", rect: CGRect(x: utilCenterX + 6, y: qy, width: 88, height: 32), action: .key(DIK.pageDown), isRound: false, accent: crimson))
        }

        // Expandable Seat Chips (F1..F8)
        if seatChipsOpen && seatCount > 1 {
            let existMask = UInt32(bitPattern: seatWord) & 0xff
            let takenMask = (UInt32(bitPattern: seatWord) >> 8) & 0xff
            var cxPos = sideX(14, 40 * scale)
            let cyPos = topInset + 86
            for i in 0..<8 where (existMask & (1 << i)) != 0 {
                let occupied = (takenMask & (1 << i)) != 0
                let isMine = (i == seatIdx)
                chipButtons.append(PadButton(
                    id: "seat_\(i)",
                    label: "F\(i + 1)",
                    sublabel: isMine ? "YOU" : (occupied ? "BOT" : ""),
                    rect: CGRect(x: cxPos, y: cyPos, width: 42 * scale, height: 36 * scale),
                    action: .seatPick(i), isRound: false,
                    accent: isMine ? emerald : (occupied ? steel : gold),
                    active: isMine
                ))
                cxPos += mirror ? (46 * scale) : -(46 * scale)
            }
        }

        // Expandable Weapon Fan (slots 1..9 carried by soldier)
        if weaponFanOpen && situation == .foot {
            let activeSlot = Int((wp >> 24) & 15)
            let slots = (1...9).filter { (cx & (1 << $0)) != 0 }
            let total = slots.count
            if total > 0 {
                let fanW: CGFloat = 44 * scale
                let fanH: CGFloat = 38 * scale
                let gap: CGFloat = 6
                let rowW = CGFloat(total) * fanW + CGFloat(total - 1) * gap
                var fx = w * 0.5 - rowW * 0.5
                let fy = h - bottomInset - fanH - 12
                for s in slots {
                    fanButtons.append(PadButton(
                        id: "slot_\(s)", label: "\(s)",
                        rect: CGRect(x: fx, y: fy, width: fanW, height: fanH),
                        action: .weaponSlot(s), isRound: false,
                        accent: s == activeSlot ? emerald : gold,
                        active: s == activeSlot
                    ))
                    fx += fanW + gap
                }
            }
        }

        if moreOpen {
            buildMoreDrawer(w: w, h: h, leftInset: leftInset, rightInset: rightInset, topInset: utilY + utilH + 10)
        }
    }

    private func buildMoreDrawer(w: CGFloat, h: CGFloat, leftInset: CGFloat, rightInset: CGFloat, topInset: CGFloat) {
        let keys: [(String, UInt8)] = [
            ("F1", DIK.f1), ("F2", DIK.f2), ("F3", DIK.f3), ("F4", DIK.f4), ("F5", DIK.f5), ("F6", DIK.f6),
            ("1", DIK.key1), ("2", DIK.key2), ("3", DIK.key3), ("4", DIK.key4), ("5", DIK.key5), ("6", DIK.key6),
            ("7", DIK.key7), ("8", DIK.key8), ("9", DIK.key9), ("G", DIK.g), ("E", DIK.e), ("F", DIK.f),
            ("Q", DIK.q), ("T", DIK.t), ("J ALL", DIK.j), ("K TEAM", DIK.k), ("L SQD", DIK.l), ("CAPS", DIK.capsLock),
            ("N ZOOM", DIK.n), ("M MAP", DIK.m), ("C CAM", DIK.c), ("X FLR", DIK.x), ("PGUP", DIK.pageUp), ("PGDN", DIK.pageDown),
        ]
        let cols = 6
        let rows = 5
        let padW = min(w - leftInset - rightInset - 24, 460)
        let padH = min(h - topInset - 24, 210)
        let startX = (w - padW) * 0.5
        let gap: CGFloat = 6
        let cellW = (padW - CGFloat(cols - 1) * gap) / CGFloat(cols)
        let cellH = (padH - CGFloat(rows - 1) * gap) / CGFloat(rows)
        let steel = UIColor(red: 0.72, green: 0.78, blue: 0.86, alpha: 1.0)

        for (i, item) in keys.enumerated() {
            let r = i / cols
            let c = i % cols
            let rect = CGRect(
                x: startX + CGFloat(c) * (cellW + gap),
                y: topInset + CGFloat(r) * (cellH + gap),
                width: cellW, height: cellH
            )
            drawerButtons.append(PadButton(
                id: "more_\(i)", label: item.0, rect: rect,
                action: .key(item.1), isRound: false, accent: steel
            ))
        }
    }

    // MARK: - Press Engine
    private func keyState(_ dik: UInt8) -> PressState {
        if let st = keyStates[dik] { return st }
        let st = PressState()
        keyStates[dik] = st
        return st
    }

    private func mouseState(_ btn: Int) -> PressState {
        if let st = mouseStates[btn] { return st }
        let st = PressState()
        mouseStates[btn] = st
        return st
    }

    private func setKeyOwner(_ dik: UInt8, ownerBit: UInt32, held: Bool) {
        let st = keyState(dik)
        if held { st.owners |= ownerBit } else { st.owners &= ~ownerBit }
        syncKey(dik, st, now: CACurrentMediaTime())
    }

    private func tapKey(_ dik: UInt8, hold: CFTimeInterval = 0.06) {
        let st = keyState(dik)
        let now = CACurrentMediaTime()
        st.pendingTapUntil = max(st.pendingTapUntil, now + hold)
        syncKey(dik, st, now: now)
    }

    private func setMouseOwner(_ btn: Int, ownerBit: UInt32, held: Bool) {
        let st = mouseState(btn)
        if held { st.owners |= ownerBit } else { st.owners &= ~ownerBit }
        syncMouse(btn, st, now: CACurrentMediaTime())
    }

    private func tapMouse(_ btn: Int, hold: CFTimeInterval = 0.055) {
        let st = mouseState(btn)
        let now = CACurrentMediaTime()
        st.pendingTapUntil = max(st.pendingTapUntil, now + hold)
        syncMouse(btn, st, now: now)
    }

    private func syncKey(_ dik: UInt8, _ st: PressState, now: CFTimeInterval) {
        let wantDown = (st.owners != 0) || (now < st.pendingTapUntil)
        if wantDown && !st.down {
            // Respect W anti-AltSprint gap so quick move restarts don't trigger BF2 double-tap sprint.
            if dik == DIK.w && (now - st.upAt) < wGapSeconds { return }
            st.down = true
            st.downAt = now
            bf2IosKeyDown(dik)
        } else if !wantDown && st.down {
            if (now - st.downAt) < minHoldSeconds { return }
            st.down = false
            st.upAt = now
            bf2IosKeyUp(dik)
        }
    }

    private func syncMouse(_ btn: Int, _ st: PressState, now: CFTimeInterval) {
        let wantDown = (st.owners != 0) || (now < st.pendingTapUntil)
        if wantDown && !st.down {
            st.down = true
            st.downAt = now
            bf2IosMouseButton(Int32(btn), true, 0, 0, true)
        } else if !wantDown && st.down {
            if (now - st.downAt) < minHoldSeconds { return }
            st.down = false
            st.upAt = now
            bf2IosMouseButton(Int32(btn), false, 0, 0, true)
        }
    }

    func releaseAllInputs() {
        activeTouches.removeAll()
        moveActive = false
        moveLocked = false
        flightActive = false
        commoActiveKey = 0
        for (dik, st) in keyStates {
            st.owners = 0
            st.pendingTapUntil = 0
            if st.down {
                st.down = false
                bf2IosKeyUp(dik)
            }
        }
        for (btn, st) in mouseStates {
            st.owners = 0
            st.pendingTapUntil = 0
            if st.down {
                st.down = false
                bf2IosMouseButton(Int32(btn), false, 0, 0, true)
            }
        }
        setNeedsDisplay()
    }

    // MARK: - 120 Hz ProMotion DisplayLink Service
    @objc private func onDisplayLink(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTickTime > 0 ? min(max(now - lastTickTime, 0.001), 0.05) : (1.0 / 60.0)
        lastTickTime = now

        // Flush key/mouse timers (minHold & W gap).
        for (dik, st) in keyStates { syncKey(dik, st, now: now) }
        for (btn, st) in mouseStates { syncMouse(btn, st, now: now) }

        guard mode == .play else { return }

        // Service hold-confirm buttons (e.g. hold EXIT in helicopter/jet so you never bail accidentally).
        var needsRedraw = false
        for (id, role) in activeTouches {
            if case let .button(btnId, startedAt, confirmed, pt) = role, !confirmed,
               let btn = findButton(id: btnId), btn.holdConfirmSeconds > 0 {
                if (now - startedAt) >= btn.holdConfirmSeconds {
                    activeTouches[id] = .button(id: btnId, startedAt: startedAt, confirmed: true, lastPoint: pt)
                    fireHaptic(.heavy)
                    tapKey(DIK.e, hold: 0.08)
                }
                needsRedraw = true
            }
        }

        // Service flight rate-stick (continuous pitch & roll proportional to deflection).
        if situation.isAir {
            var dx = 0.0, dy = 0.0
            if flightActive {
                let radius = Double(72.0 * settings.buttonScale)
                dx = max(-1.0, min(1.0, Double(flightCurrent.x - flightOrigin.x) / radius))
                dy = max(-1.0, min(1.0, Double(flightCurrent.y - flightOrigin.y) / radius))
                flightCarryX = dx
                flightCarryY = dy
                flightCarryUntil = now + 0.12
            } else if now < flightCarryUntil {
                let decay = (flightCarryUntil - now) / 0.12
                dx = flightCarryX * decay
                dy = flightCarryY * decay
            }
            if abs(dx) > 0.05 || abs(dy) > 0.05 {
                let pitchSign = settings.invertFlightPitch ? -1.0 : 1.0
                let rate = 950.0 * settings.aimSensitivity * dt
                let mx = Float(dx * rate)
                let my = Float(dy * pitchSign * rate)
                bf2IosMouseMove(mx, my, 0, 0, true)
            }
        }

        // Keep move-lock (auto-run / cruise / full throttle) driving W cleanly.
        if moveLocked && !moveActive {
            setKeyOwner(DIK.w, ownerBit: 1 << 30, held: true)
            if situation == .foot {
                setKeyOwner(DIK.lShift, ownerBit: 1 << 30, held: true)
            }
        } else if !moveLocked {
            setKeyOwner(DIK.w, ownerBit: 1 << 30, held: false)
            setKeyOwner(DIK.lShift, ownerBit: 1 << 30, held: false)
        }

        if needsRedraw { setNeedsDisplay() }
    }

    // MARK: - Touch Handling
    private func ownerBit(for touch: UITouch) -> UInt32 {
        let oid = ObjectIdentifier(touch)
        if let slot = touchOrder[oid] { return UInt32(1) << UInt32(slot & 27) }
        let slot = nextTouchSlot
        nextTouchSlot = (nextTouchSlot % 26) + 1
        touchOrder[oid] = slot
        return UInt32(1) << UInt32(slot)
    }

    private func findButton(at point: CGPoint) -> PadButton? {
        for b in drawerButtons where b.rect.insetBy(dx: -4, dy: -4).contains(point) { return b }
        for b in chipButtons where b.rect.insetBy(dx: -4, dy: -4).contains(point) { return b }
        for b in fanButtons where b.rect.insetBy(dx: -4, dy: -4).contains(point) { return b }
        for b in buttons where b.rect.insetBy(dx: -6, dy: -6).contains(point) { return b }
        return nil
    }

    private func findButton(id: String) -> PadButton? {
        drawerButtons.first(where: { $0.id == id })
            ?? chipButtons.first(where: { $0.id == id })
            ?? fanButtons.first(where: { $0.id == id })
            ?? buttons.first(where: { $0.id == id })
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let now = CACurrentMediaTime()
        for touch in touches {
            let pt = touch.location(in: self)
            let oid = ObjectIdentifier(touch)
            let bit = ownerBit(for: touch)

            if let btn = findButton(at: pt) {
                activeTouches[oid] = .button(id: btn.id, startedAt: now, confirmed: false, lastPoint: pt)
                handleButtonDown(btn, ownerBit: bit, now: now)
                setNeedsDisplay()
                continue
            }

            if mode == .hud {
                activeTouches[oid] = .hudTouch(origin: pt, moved: false)
                placeHudPointer(at: pt)
                continue
            }

            guard mode == .play && settings.showTouchControls else { continue }

            // Close open drawers when tapping empty battlefield space.
            if moreOpen || seatChipsOpen || weaponFanOpen {
                moreOpen = false
                seatChipsOpen = false
                weaponFanOpen = false
                rebuildLayout()
            }

            let isLeftHalf = settings.leftHanded ? (pt.x > bounds.width * 0.5) : (pt.x < bounds.width * 0.5)
            if isLeftHalf && !moveActive && situation != .dead {
                moveActive = true
                moveLocked = false
                moveOrigin = pt
                moveCurrent = pt
                activeTouches[oid] = .moveStick(origin: pt, current: pt, locked: false)
                applyMoveStick(dx: 0, dy: 0, ownerBit: bit)
            } else if situation.isAir && !flightActive {
                flightActive = true
                flightOrigin = pt
                flightCurrent = pt
                activeTouches[oid] = .flightStick(origin: pt, current: pt)
            } else {
                activeTouches[oid] = .lookDrag(last: pt, buttonId: nil)
            }
        }
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let pt = touch.location(in: self)
            let oid = ObjectIdentifier(touch)
            let bit = ownerBit(for: touch)
            guard let role = activeTouches[oid] else { continue }

            switch role {
            case let .moveStick(origin, _, _):
                let dx = pt.x - origin.x
                let dy = pt.y - origin.y
                let lockDist: CGFloat = 92 * CGFloat(settings.buttonScale)
                let locked = (-dy > lockDist) && (abs(dx) < 38)
                moveCurrent = pt
                moveLocked = locked
                activeTouches[oid] = .moveStick(origin: origin, current: pt, locked: locked)
                applyMoveStick(dx: dx, dy: dy, ownerBit: bit)

            case let .flightStick(origin, _):
                flightCurrent = pt
                activeTouches[oid] = .flightStick(origin: origin, current: pt)

            case let .lookDrag(last, btnId):
                sendLookDelta(dx: pt.x - last.x, dy: pt.y - last.y)
                activeTouches[oid] = .lookDrag(last: pt, buttonId: btnId)

            case let .button(btnId, startedAt, confirmed, lastPt):
                if let btn = findButton(id: btnId), btn.allowDragAim {
                    sendLookDelta(dx: pt.x - lastPt.x, dy: pt.y - lastPt.y)
                    activeTouches[oid] = .button(id: btnId, startedAt: startedAt, confirmed: confirmed, lastPoint: pt)
                }

            case let .hudTouch(origin, moved):
                let movedNow = moved || hypot(pt.x - origin.x, pt.y - origin.y) > 8
                activeTouches[oid] = .hudTouch(origin: origin, moved: movedNow)
                placeHudPointer(at: pt)
            }
        }
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches, cancelled: true)
    }

    private func finishTouches(_ touches: Set<UITouch>, cancelled: Bool) {
        let now = CACurrentMediaTime()
        for touch in touches {
            let pt = touch.location(in: self)
            let oid = ObjectIdentifier(touch)
            let bit = ownerBit(for: touch)
            guard let role = activeTouches.removeValue(forKey: oid) else { continue }
            touchOrder.removeValue(forKey: oid)

            switch role {
            case .moveStick:
                moveActive = false
                applyMoveStick(dx: 0, dy: 0, ownerBit: bit)

            case .flightStick:
                flightActive = false

            case .lookDrag:
                break

            case let .button(btnId, _, _, _):
                if let btn = findButton(id: btnId) {
                    handleButtonUp(btn, ownerBit: bit, now: now, cancelled: cancelled)
                }

            case .hudTouch:
                if !cancelled {
                    placeHudPointer(at: pt)
                    tapMouse(0, hold: 0.06)
                    fireHaptic(.light)
                }
            }
        }
        setNeedsDisplay()
    }

    // MARK: - Actions
    private func handleButtonDown(_ btn: PadButton, ownerBit: UInt32, now: CFTimeInterval) {
        fireHaptic(.light)
        switch btn.action {
        case let .key(dik):
            setKeyOwner(dik, ownerBit: ownerBit, held: true)

        case let .mouse(mBtn):
            setMouseOwner(mBtn, ownerBit: ownerBit, held: true)
            if mBtn == 0 && settings.autoFireZoomed && situation == .foot {
                let isZoomed = (UInt32(bitPattern: weaponWord) & (1 << 2)) != 0
                if !isZoomed { tapMouse(1, hold: 0.05) }
            }

        case .aim:
            aimDownAt = now
            switch settings.aimStyle {
            case .hold:
                setMouseOwner(1, ownerBit: ownerBit, held: true)
            case .toggle:
                tapMouse(1, hold: 0.055)
            case .togglePeek:
                let isZoomed = (UInt32(bitPattern: weaponWord) & (1 << 2)) != 0
                aimPeekHeld = !isZoomed
                tapMouse(1, hold: 0.055)
            }

        case .reload:
            // Cut fire briefly so reload registers immediately.
            if let fireSt = mouseStates[0], fireSt.down {
                fireSt.down = false
                bf2IosMouseButton(0, false, 0, 0, true)
            }
            tapKey(DIK.r, hold: 0.08)

        case .enterExit:
            if btn.holdConfirmSeconds <= 0 {
                tapKey(DIK.e, hold: 0.08)
            }

        case .chute:
            fireHaptic(.heavy)
            tapKey(DIK.key9, hold: 0.09)

        case .seatCycle:
            seatChipsOpen.toggle()
            weaponFanOpen = false
            moreOpen = false
            rebuildLayout()

        case .weaponFan:
            weaponFanOpen.toggle()
            seatChipsOpen = false
            moreOpen = false
            rebuildLayout()

        case .moreDrawer:
            moreOpen.toggle()
            seatChipsOpen = false
            weaponFanOpen = false
            rebuildLayout()

        case .keyboard:
            onRequestKeyboard?()

        case .hudRightClick:
            tapMouse(1, hold: 0.06)

        case .hudZoomIn:
            bf2IosMouseWheel(120)

        case .hudZoomOut:
            bf2IosMouseWheel(-120)

        case .hudClose:
            tapKey(DIK.enter, hold: 0.06)

        case let .seatPick(idx):
            tapKey(DIK.fKey(idx + 1), hold: 0.07)
            seatChipsOpen = false
            rebuildLayout()

        case let .weaponSlot(slot):
            tapKey(DIK.digitKey(slot), hold: 0.07)
            weaponFanOpen = false
            rebuildLayout()

        case let .commo(dik):
            commoActiveKey = dik
            setKeyOwner(dik, ownerBit: ownerBit, held: true)
            rebuildLayout()
        }
    }

    private func handleButtonUp(_ btn: PadButton, ownerBit: UInt32, now: CFTimeInterval, cancelled: Bool) {
        switch btn.action {
        case let .key(dik):
            setKeyOwner(dik, ownerBit: ownerBit, held: false)

        case let .mouse(mBtn):
            setMouseOwner(mBtn, ownerBit: ownerBit, held: false)

        case .aim:
            if settings.aimStyle == .hold {
                setMouseOwner(1, ownerBit: ownerBit, held: false)
            } else if settings.aimStyle == .togglePeek && aimPeekHeld && !cancelled {
                // If user held AIM for > 260ms ("peek"), release exits ADS cleanly.
                if (now - aimDownAt) > 0.26 {
                    let isZoomed = (UInt32(bitPattern: weaponWord) & (1 << 2)) != 0
                    if isZoomed { tapMouse(1, hold: 0.055) }
                }
            }
            aimPeekHeld = false

        case let .commo(dik):
            setKeyOwner(dik, ownerBit: ownerBit, held: false)
            if commoActiveKey == dik { commoActiveKey = 0 }
            rebuildLayout()

        default:
            break
        }
    }

    private func applyMoveStick(dx: CGFloat, dy: CGFloat, ownerBit: UInt32) {
        let dead: CGFloat = 14
        let sprintThresh: CGFloat = 68 * CGFloat(settings.buttonScale)
        let fwd = (-dy > dead)
        let back = (dy > dead)
        let left = (-dx > dead)
        let right = (dx > dead)
        let sprint = situation == .foot && (-dy > sprintThresh) && (abs(dx) < 42)

        setKeyOwner(DIK.w, ownerBit: ownerBit, held: fwd)
        setKeyOwner(DIK.s, ownerBit: ownerBit, held: back)
        setKeyOwner(DIK.a, ownerBit: ownerBit, held: left)
        setKeyOwner(DIK.d, ownerBit: ownerBit, held: right)
        setKeyOwner(DIK.lShift, ownerBit: ownerBit, held: sprint)
    }

    private func sendLookDelta(dx: CGFloat, dy: CGFloat) {
        let isZoomed = (UInt32(bitPattern: weaponWord) & (1 << 2)) != 0
        let scopeMul = isZoomed ? settings.aimScopeScale : 1.0
        let ySign = settings.invertLookY ? -1.0 : 1.0
        let baseGain = 2.6 * settings.aimSensitivity * scopeMul
        let mx = Float(Double(dx) * baseGain)
        let my = Float(Double(dy) * baseGain * settings.aimYScale * ySign)
        if mx != 0 || my != 0 {
            bf2IosMouseMove(mx, my, 0, 0, true)
        }
    }

    private func placeHudPointer(at point: CGPoint) {
        guard bounds.width > 1 && bounds.height > 1 else { return }
        let nx = Float(max(0, min(1, point.x / bounds.width)))
        let ny = Float(max(0, min(1, point.y / bounds.height)))
        bf2IosSetHudPointer(nx, ny)
    }

    private func fireHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard settings.hapticsEnabled else { return }
        switch style {
        case .light: lightHaptic.impactOccurred()
        case .medium: mediumHaptic.impactOccurred()
        default: heavyHaptic.impactOccurred()
        }
    }

    // MARK: - CoreGraphics Drawing
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let alpha = CGFloat(settings.buttonOpacity)
        let now = CACurrentMediaTime()

        // Draw floating move stick if active or forward-locked.
        if mode == .play && settings.showTouchControls && (moveActive || moveLocked) {
            drawStick(ctx: ctx, origin: moveOrigin, current: moveActive ? moveCurrent : CGPoint(x: moveOrigin.x, y: moveOrigin.y - 60),
                      radius: 56 * CGFloat(settings.buttonScale),
                      label: moveLocked ? (situation.isAir ? "THR LOCK" : "RUN LOCK") : nil,
                      color: moveLocked ? UIColor(red: 0.32, green: 0.84, blue: 0.54, alpha: 1) : UIColor.white,
                      alpha: alpha)
        }

        // Draw flight rate-stick when piloting jet/helicopter.
        if mode == .play && settings.showTouchControls && situation.isAir && flightActive {
            drawStick(ctx: ctx, origin: flightOrigin, current: flightCurrent,
                      radius: 66 * CGFloat(settings.buttonScale),
                      label: situation == .jet ? "PITCH/ROLL" : "CYCLIC",
                      color: UIColor(red: 0.88, green: 0.75, blue: 0.36, alpha: 1),
                      alpha: alpha)
        }

        // Draw buttons + hold progress rings.
        for btn in buttons { drawButton(ctx: ctx, btn: btn, alpha: alpha, now: now) }
        for btn in chipButtons { drawButton(ctx: ctx, btn: btn, alpha: min(alpha + 0.15, 1), now: now) }
        for btn in fanButtons { drawButton(ctx: ctx, btn: btn, alpha: min(alpha + 0.15, 1), now: now) }

        if moreOpen && !drawerButtons.isEmpty {
            let panelRect = drawerButtons.reduce(drawerButtons[0].rect) { $0.union($1.rect) }.insetBy(dx: -10, dy: -10)
            let bg = UIBezierPath(roundedRect: panelRect, cornerRadius: 12)
            UIColor(white: 0.06, alpha: 0.84).setFill()
            bg.fill()
            UIColor(red: 0.85, green: 0.72, blue: 0.34, alpha: 0.6).setStroke()
            bg.lineWidth = 1.2
            bg.stroke()
            for btn in drawerButtons { drawButton(ctx: ctx, btn: btn, alpha: 0.92, now: now) }
        }
    }

    private func drawStick(ctx: CGContext, origin: CGPoint, current: CGPoint, radius: CGFloat, label: String?, color: UIColor, alpha: CGFloat) {
        ctx.saveGState()
        let ringRect = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
        color.withAlphaComponent(0.14 * alpha).setFill()
        ctx.fillEllipse(in: ringRect)
        color.withAlphaComponent(0.55 * alpha).setStroke()
        ctx.setLineWidth(1.8)
        ctx.strokeEllipse(in: ringRect)

        let dx = current.x - origin.x
        let dy = current.y - origin.y
        let d = hypot(dx, dy)
        let clamped = d > radius ? radius / d : 1.0
        let kx = origin.x + dx * clamped
        let ky = origin.y + dy * clamped
        let knobR = radius * 0.38
        let knobRect = CGRect(x: kx - knobR, y: ky - knobR, width: knobR * 2, height: knobR * 2)
        color.withAlphaComponent(0.45 * alpha).setFill()
        ctx.fillEllipse(in: knobRect)
        color.withAlphaComponent(0.9 * alpha).setStroke()
        ctx.strokeEllipse(in: knobRect)

        if let text = label {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: color.withAlphaComponent(0.95)
            ]
            let sz = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: CGPoint(x: origin.x - sz.width * 0.5, y: origin.y - radius - sz.height - 4), withAttributes: attrs)
        }
        ctx.restoreGState()
    }

    private func drawButton(ctx: CGContext, btn: PadButton, alpha: CGFloat, now: CFTimeInterval) {
        ctx.saveGState()
        var pressed = false
        var holdFraction: CGFloat = 0
        for role in activeTouches.values {
            if case let .button(id, startedAt, confirmed, _) = role, id == btn.id {
                pressed = true
                if btn.holdConfirmSeconds > 0 {
                    holdFraction = confirmed ? 1.0 : CGFloat(min(1.0, max(0.0, (now - startedAt) / btn.holdConfirmSeconds)))
                }
            }
        }

        let path = btn.isRound
            ? UIBezierPath(ovalIn: btn.rect)
            : UIBezierPath(roundedRect: btn.rect, cornerRadius: 8)

        let fillColor: UIColor
        if pressed || btn.active {
            fillColor = btn.accent.withAlphaComponent(0.48 * alpha)
        } else if btn.highlight {
            fillColor = btn.accent.withAlphaComponent(0.28 * alpha)
        } else {
            fillColor = UIColor(white: 0.08, alpha: 0.48 * alpha)
        }
        fillColor.setFill()
        path.fill()

        btn.accent.withAlphaComponent((pressed || btn.highlight || btn.active) ? 0.95 : 0.65 * alpha).setStroke()
        path.lineWidth = (pressed || btn.highlight) ? 2.2 : 1.3
        path.stroke()

        // Hold-to-confirm progress arc (e.g. EXIT in aircraft)
        if holdFraction > 0 {
            let center = CGPoint(x: btn.rect.midX, y: btn.rect.midY)
            let r = min(btn.rect.width, btn.rect.height) * 0.5 + 3
            let arc = UIBezierPath(arcCenter: center, radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + .pi * 2 * holdFraction, clockwise: true)
            UIColor.white.setStroke()
            arc.lineWidth = 3.0
            arc.stroke()
        }

        let fontSize: CGFloat = btn.rect.height > 60 ? 15 : (btn.rect.height > 40 ? 12 : 10.5)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: UIColor.white.withAlphaComponent(min(alpha + 0.25, 1.0))
        ]
        let titleSz = (btn.label as NSString).size(withAttributes: titleAttrs)
        if btn.sublabel.isEmpty {
            let pt = CGPoint(x: btn.rect.midX - titleSz.width * 0.5, y: btn.rect.midY - titleSz.height * 0.5)
            (btn.label as NSString).draw(at: pt, withAttributes: titleAttrs)
        } else {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: max(9, fontSize - 3), weight: .semibold),
                .foregroundColor: btn.accent.withAlphaComponent(0.95)
            ]
            let subSz = (btn.sublabel as NSString).size(withAttributes: subAttrs)
            let totalH = titleSz.height + subSz.height + 1
            let topY = btn.rect.midY - totalH * 0.5
            (btn.label as NSString).draw(at: CGPoint(x: btn.rect.midX - titleSz.width * 0.5, y: topY), withAttributes: titleAttrs)
            (btn.sublabel as NSString).draw(at: CGPoint(x: btn.rect.midX - subSz.width * 0.5, y: topY + titleSz.height + 1), withAttributes: subAttrs)
        }
        ctx.restoreGState()
    }
}
