import AVFoundation
import GameController
import UIKit

/// Full-screen landscape UIKit host for the live OpenBF2 engine session on iPhone 16 Pro.
/// Coordinates MetalGameView, FpsPadView, software keyboard proxy (UIKeyInput), hardware keyboards,
/// GameController / ProMotion display link, AVAudioSession, and safe background Metal draining.
final class GameViewController: UIViewController {
    private let metalView = MetalGameView()
    private let fpsPad = FpsPadView()
    private let keyboardProxy = HiddenKeyboardProxy()

    private let graphicsSettings: GraphicsSettings
    private let touchSettings: TouchSettings
    private let modName: String
    private let onEngineExit: ((Int32) -> Void)?

    private var stateTimer: Timer?
    private var launched = false
    private var lastInGame = false
    private var observers: [NSObjectProtocol] = []

    private static weak var activeInstance: GameViewController?

    init(
        graphics: GraphicsSettings,
        touch: TouchSettings,
        modName: String = "bf2",
        onEngineExit: ((Int32) -> Void)? = nil
    ) {
        self.graphicsSettings = graphics
        self.touchSettings = touch
        self.modName = modName
        self.onEngineExit = onEngineExit
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    // MARK: - Full-screen Landscape & Edge Gesture Deferral (iPhone 16 Pro)
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation { .landscapeRight }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Self.activeInstance = self

        metalView.translatesAutoresizingMaskIntoConstraints = false
        fpsPad.translatesAutoresizingMaskIntoConstraints = false
        keyboardProxy.frame = CGRect(x: -10, y: -10, width: 1, height: 1)

        view.addSubview(metalView)
        view.addSubview(fpsPad)
        view.addSubview(keyboardProxy)

        NSLayoutConstraint.activate([
            metalView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            metalView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            metalView.topAnchor.constraint(equalTo: view.topAnchor),
            metalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            fpsPad.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fpsPad.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fpsPad.topAnchor.constraint(equalTo: view.topAnchor),
            fpsPad.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        fpsPad.settings = touchSettings
        fpsPad.onRequestKeyboard = { [weak self] in
            self?.toggleSoftwareKeyboard()
        }

        configureAudioSession()
        installLifecycleObservers()
        installAlertBridge()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()

        guard !launched else { return }
        launched = true

        // Start 20 Hz engine state polling before entering bf2_ios_main's runloop-pumping main loop.
        stateTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.pollEngineState()
        }

        // Launch the engine on the next main-loop turn once our landscape bounds are laid out.
        DispatchQueue.main.async { [weak self] in
            self?.launchEngine()
        }
    }

    deinit {
        stateTimer?.invalidate()
        for obs in observers { NotificationCenter.default.removeObserver(obs) }
        bf2IosSetAlertCallback(nil)
        if Self.activeInstance === self { Self.activeInstance = nil }
    }

    // MARK: - Audio Session
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setPreferredSampleRate(44_100)
            try session.setPreferredIOBufferDuration(0.010)
            try session.setActive(true)
        } catch {
            bf2IosLog("AVAudioSession setup warning: \(error.localizedDescription)")
        }
    }

    // MARK: - Lifecycle (Prevents background Metal GPU crashes)
    private func installLifecycleObservers() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.fpsPad.releaseAllInputs()
            bf2IosSetBackgrounded(true)
        })
        observers.append(nc.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.fpsPad.releaseAllInputs()
            bf2IosSetBackgrounded(true)
        })
        observers.append(nc.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.configureAudioSession()
            bf2IosSetBackgrounded(false)
        })
        observers.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            if type == .ended {
                self?.configureAudioSession()
            }
        })
    }

    private func installAlertBridge() {
        bf2IosSetAlertCallback { titlePtr, msgPtr in
            let title = titlePtr.map { String(cString: $0) } ?? "Battlefield 2"
            let message = msgPtr.map { String(cString: $0) } ?? ""
            DispatchQueue.main.async {
                guard let vc = GameViewController.activeInstance else { return }
                let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                vc.present(alert, animated: true)
            }
        }
    }

    // MARK: - Engine Launch
    private func launchEngine() {
        GamePaths.ensureBaseDirs()
        graphicsSettings.applyBeforeLaunch()

        let gamePath = GamePaths.gameDir.path
        let logPath = GamePaths.logFile.path
        let cachePath = GamePaths.fxCacheDir.path
        bf2IosPrepareEnvironment(gamePath, logPath, cachePath)

        let rawView = Unmanaged.passUnretained(metalView).toOpaque()
        bf2IosSetMetalView(rawView)
        metalView.engineOwnsDrawableSize = true

        let dims = graphicsSettings.resolution.dimensions()
        let args = [
            "OpenBF2",
            "+fullscreen", "1",
            "+szx", "\(dims.width)",
            "+szy", "\(dims.height)",
            "+modPath", "mods/\(modName)",
            "+menu", "1",
            "+restart", "0",
        ]

        bf2IosLog("Launching OpenBF2 iOS Metal 3 (\(dims.width)x\(dims.height) @ \(graphicsSettings.targetFps)Hz, mod=\(modName))")

        var cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        defer { cStrings.forEach { if let p = $0 { free(p) } } }

        let exitCode: Int32 = cStrings.withUnsafeBufferPointer { buf in
            let ptr = UnsafeRawPointer(buf.baseAddress!).assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            return bf2_ios_main(Int32(args.count), ptr)
        }

        bf2IosLog("OpenBF2 exited with status \(exitCode)")
        stateTimer?.invalidate()
        fpsPad.releaseAllInputs()
        bf2IosSetMetalView(nil)
        onEngineExit?(exitCode)
        dismiss(animated: true)
    }

    // MARK: - Engine State Polling
    private func pollEngineState() {
        let inGame = bf2IosInGame() != 0
        let cmap = Int(bf2IosControlMap())
        let hud = Int(bf2IosGetHudPointer())
        var states = [Int32](repeating: 0, count: 4)
        states.withUnsafeMutableBufferPointer { buf in
            bf2IosGetPlayerStates(buf.baseAddress)
        }
        if inGame != lastInGame {
            lastInGame = inGame
            if inGame && keyboardProxy.isFirstResponder {
                keyboardProxy.resignFirstResponder()
            }
        }
        fpsPad.updateEngineState(inGame: inGame, controlMap: cmap, hudMode: hud, states: states)
    }

    // MARK: - Software Keyboard Toggle (for BF2 profile creation, chat, console)
    private func toggleSoftwareKeyboard() {
        if keyboardProxy.isFirstResponder {
            keyboardProxy.resignFirstResponder()
        } else {
            keyboardProxy.becomeFirstResponder()
        }
    }

    // MARK: - Hardware Keyboard Forwarding (Bluetooth / USB-C keyboards on iPhone 16 Pro)
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if let key = press.key {
                let dik = DIK.fromHID(key.keyCode)
                if dik != 0 {
                    bf2IosKeyDown(dik)
                    handled = true
                }
                if !key.characters.isEmpty && dik != DIK.enter && dik != DIK.backspace && dik != DIK.tab {
                    let utf16 = Array(key.characters.utf16)
                    utf16.withUnsafeBufferPointer { buf in
                        bf2IosTextInput(buf.baseAddress, Int32(buf.count))
                    }
                }
            }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if let key = press.key {
                let dik = DIK.fromHID(key.keyCode)
                if dik != 0 {
                    bf2IosKeyUp(dik)
                    handled = true
                }
            }
        }
        if !handled { super.pressesEnded(presses, with: event) }
    }
}

/// Invisible UIKeyInput responder so tapping the "KB" button brings up the native iOS keyboard
/// and forwards characters, Backspace, and Enter directly into BF2's menus and in-game chat.
private final class HiddenKeyboardProxy: UIView, UIKeyInput {
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var returnKeyType: UIReturnKeyType = .done

    func insertText(_ text: String) {
        if text == "\n" {
            bf2IosKeyDown(DIK.enter)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { bf2IosKeyUp(DIK.enter) }
            resignFirstResponder()
            return
        }
        let utf16 = Array(text.utf16)
        utf16.withUnsafeBufferPointer { buf in
            bf2IosTextInput(buf.baseAddress, Int32(buf.count))
        }
    }

    func deleteBackward() {
        bf2IosKeyDown(DIK.backspace)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { bf2IosKeyUp(DIK.backspace) }
    }
}
