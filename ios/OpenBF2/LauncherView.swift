import SwiftUI
import UniformTypeIdentifiers

struct LauncherView: View {
    @State private var gameReady = false
    @State private var mapCount = 0
    @State private var installedMods: [String] = ["bf2"]
    @State private var selectedMod = "bf2"

    @State private var graphics = GraphicsSettings.load()
    @State private var bots = BotSettings()
    @State private var touch = TouchSettings.load()
    @State private var unlockAll = false

    @State private var showingFolderPicker = false
    @State private var showingTouchSettings = false
    @State private var showingLogViewer = false

    @State private var busyMessage: String? = nil
    @State private var busyProgress: Double? = nil
    @State private var errorMessage: String? = nil

    private let accentGold = Color(red: 0.85, green: 0.72, blue: 0.34)
    private let bgDark = Color(red: 0.05, green: 0.06, blue: 0.08)
    private let cardDark = Color(red: 0.10, green: 0.12, blue: 0.15)

    var body: some View {
        NavigationStack {
            ZStack {
                bgDark.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        headerCard

                        if let err = errorMessage {
                            errorBanner(err)
                        }

                        if let busy = busyMessage {
                            progressCard(busy)
                        }

                        if !gameReady {
                            setupImportCard
                        } else {
                            playActionCard
                            graphicsCard
                            botsCard
                            gameplayCard
                            maintenanceCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .preferredColorScheme(.dark)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingLogViewer = true
                    } label: {
                        Label("Log", systemImage: "doc.text.magnifyingglass")
                            .foregroundStyle(accentGold)
                    }
                }
            }
            .sheet(isPresented: $showingFolderPicker) {
                FolderPickerSheet { url in
                    importPickedFolder(url)
                }
            }
            .sheet(isPresented: $showingTouchSettings) {
                TouchSettingsView(settings: $touch)
            }
            .sheet(isPresented: $showingLogViewer) {
                LogViewerSheet()
            }
            .onAppear {
                refreshState()
            }
        }
    }

    // MARK: - Header
    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("OPENBF2")
                    .font(.system(size: 28, weight: .black, design: .default))
                    .tracking(2)
                    .foregroundStyle(accentGold)
                Text("iOS")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accentGold.opacity(0.18), in: Capsule())
                    .foregroundStyle(accentGold)
                Spacer()
                Text(GraphicsSettings.supportsProMotion ? "120 Hz Metal 3" : "60 Hz Metal 3")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Text("Battlefield 2 Native ARM64 Metal Port for iPhone 16 Pro")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if gameReady {
                HStack(spacing: 12) {
                    statusPill(icon: "checkmark.seal.fill", text: "\(mapCount) Maps Ready", color: .green)
                    statusPill(
                        icon: MapSizes.isDone() ? "person.3.fill" : "clock.arrow.circlepath",
                        text: MapSizes.isDone() ? "16/32/64 Bots Ready" : "Bot Maps Pending",
                        color: MapSizes.isDone() ? accentGold : .orange
                    )
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accentGold.opacity(0.28), lineWidth: 1))
    }

    private func statusPill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
    }

    // MARK: - Setup / Import Card
    private var setupImportCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Import Battlefield 2 v1.50 Data", systemImage: "folder.badge.plus")
                .font(.headline)
                .foregroundStyle(accentGold)

            Text("OpenBF2 requires your own Battlefield 2 v1.50 installation (`mods/bf2/...`). Choose one of two ways to add it:")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("1. Pick Folder via Files App")
                    .font(.subheadline.weight(.semibold))
                Text("Select your Battlefield 2 folder from iCloud Drive, On My iPhone, or a USB-C drive connected to iPhone 16 Pro.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("2. Direct Copy (Fastest for 3+ GB)")
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)
                Text("Connect via USB-C Finder File Sharing or open the iOS Files app → On My iPhone → OpenBF2 → game, paste your `mods/` folder there, then tap Re-scan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    showingFolderPicker = true
                } label: {
                    Label("Select BF2 Folder", systemImage: "folder.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentGold)
                .foregroundStyle(.black)
                .disabled(busyMessage != nil)

                Button {
                    refreshState()
                } label: {
                    Label("Re-scan", systemImage: "arrow.clockwise")
                        .font(.headline)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 14)
                }
                .buttonStyle(.bordered)
                .tint(accentGold)
                .disabled(busyMessage != nil)
            }
        }
        .padding(16)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Play Action Card
    private var playActionCard: some View {
        VStack(spacing: 12) {
            if installedMods.count > 1 {
                HStack {
                    Text("Active Mod")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Picker("Mod", selection: $selectedMod) {
                        ForEach(installedMods, id: \.self) { mod in
                            Text(mod).tag(mod)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(accentGold)
                }
            }

            Button {
                launchGame()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                    Text("DEPLOY TO BATTLEFIELD 2")
                        .tracking(1.2)
                }
                .font(.headline.weight(.heavy))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
            }
            .buttonStyle(.borderedProminent)
            .tint(accentGold)
            .foregroundStyle(.black)
            .disabled(busyMessage != nil)

            let dims = graphics.resolution.dimensions()
            Text("Metal 3 · \(dims.width)×\(dims.height) @ \(graphics.targetFps) Hz · \(graphics.quality.shortLabel) · \(bots.totalPlayers) Players")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accentGold.opacity(0.4), lineWidth: 1))
    }

    // MARK: - Graphics Card (iPhone 16 Pro Tuned)
    private var graphicsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Metal 3 Graphics (iPhone 16 Pro)", systemImage: "sparkles.tv")
                .font(.headline)
                .foregroundStyle(accentGold)

            VStack(alignment: .leading, spacing: 6) {
                Text("Quality Preset").font(.caption).foregroundStyle(.secondary)
                Picker("Quality", selection: $graphics.quality) {
                    ForEach(GraphicsSettings.Quality.allCases) { q in
                        Text(q.shortLabel).tag(q)
                    }
                }
                .pickerStyle(.segmented)
            }

            HStack {
                Text("Render Resolution")
                    .font(.subheadline)
                Spacer()
                Picker("Resolution", selection: $graphics.resolution) {
                    ForEach(GraphicsSettings.ResolutionPreset.allCases) { r in
                        Text(r.label).tag(r)
                    }
                }
                .pickerStyle(.menu)
                .tint(accentGold)
            }

            if GraphicsSettings.supportsProMotion {
                HStack {
                    Text("ProMotion Target FPS")
                        .font(.subheadline)
                    Spacer()
                    Picker("FPS", selection: $graphics.targetFps) {
                        Text("60 Hz").tag(60)
                        Text("120 Hz").tag(120)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }
            }

            HStack {
                Text("Anti-Aliasing")
                    .font(.subheadline)
                Spacer()
                Picker("AA", selection: $graphics.antiAliasing) {
                    ForEach(GraphicsSettings.AntiAliasing.allCases) { aa in
                        Text(aa.label).tag(aa)
                    }
                }
                .pickerStyle(.menu)
                .tint(accentGold)
            }

            Toggle("Texture Memory Saver (Half-Res Mips)", isOn: $graphics.textureMemorySaver)
                .font(.subheadline)
                .tint(accentGold)
        }
        .padding(16)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
        .onChange(of: graphics) { _, updated in updated.save() }
    }

    // MARK: - Bot Settings Card
    private var botsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Singleplayer & Co-op Bots", systemImage: "person.3.sequence.fill")
                .font(.headline)
                .foregroundStyle(accentGold)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BotSettings.presets, id: \.players) { preset in
                        Button(preset.label) {
                            bots.totalPlayers = preset.players
                            bots.save()
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            bots.totalPlayers == preset.players ? accentGold : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(bots.totalPlayers == preset.players ? .black : .white)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Total Players (You + \(bots.totalPlayers - 1) Bots)")
                        .font(.subheadline)
                    Spacer()
                    Text("\(bots.totalPlayers)")
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(accentGold)
                }
                Slider(
                    value: Binding(
                        get: { Double(bots.totalPlayers) },
                        set: { bots.totalPlayers = Int($0); bots.save() }
                    ),
                    in: 2...128, step: 2
                )
                .tint(accentGold)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Bot Skill")
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int(round(bots.botSkill * 100)))%")
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(accentGold)
                }
                Slider(
                    value: Binding(
                        get: { bots.botSkill },
                        set: { bots.botSkill = $0; bots.save() }
                    ),
                    in: 0.1...1.0, step: 0.05
                )
                .tint(accentGold)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Ticket Ratio")
                        .font(.subheadline)
                    Spacer()
                    Text("\(bots.ticketRatio)%")
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(accentGold)
                }
                Slider(
                    value: Binding(
                        get: { Double(bots.ticketRatio) },
                        set: { bots.ticketRatio = Int($0); bots.save() }
                    ),
                    in: 25...500, step: 25
                )
                .tint(accentGold)
            }
        }
        .padding(16)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Gameplay & Controls Card
    private var gameplayCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Controls & Unlocks", systemImage: "gamecontroller.fill")
                .font(.headline)
                .foregroundStyle(accentGold)

            Toggle("Unlock All Weapons in Singleplayer", isOn: Binding(
                get: { unlockAll },
                set: { val in
                    unlockAll = val
                    Unlocks.setEnabled(val)
                }
            ))
            .font(.subheadline)
            .tint(accentGold)

            Button {
                showingTouchSettings = true
            } label: {
                HStack {
                    Label("Configure Touch Controls & Sensitivity", systemImage: "hand.tap.fill")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.vertical, 4)
            }

            Text("Supports Xbox, PlayStation DualSense, Backbone USB-C controllers, and Bluetooth/USB-C keyboards & mice automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Maintenance Card
    private var maintenanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Game Data & Tools", systemImage: "wrench.and.screwdriver.fill")
                .font(.headline)
                .foregroundStyle(accentGold)

            HStack(spacing: 10) {
                Button("Rebuild 16/32/64 Bot Maps") {
                    MapSizes.reset()
                    runMapSizesAsync()
                }
                .buttonStyle(.bordered)
                .tint(accentGold)
                .font(.caption.weight(.semibold))
                .disabled(busyMessage != nil)

                Button("Re-import Data") {
                    showingFolderPicker = true
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
                .font(.caption.weight(.semibold))
                .disabled(busyMessage != nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 14))
    }

    private func progressCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ProgressView().tint(accentGold)
                Text(message)
                    .font(.caption.monospaced())
                    .foregroundStyle(.white)
                    .lineLimit(3)
            }
            if let p = busyProgress {
                ProgressView(value: p).tint(accentGold)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardDark, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(accentGold.opacity(0.5), lineWidth: 1))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).font(.caption).foregroundStyle(.white)
            Spacer()
            Button("Dismiss") { errorMessage = nil }.font(.caption.bold())
        }
        .padding(12)
        .background(Color.red.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Actions
    private func refreshState() {
        GamePaths.ensureBaseDirs()
        gameReady = GamePaths.isGameDataReady()
        if gameReady {
            mapCount = GamePaths.installedMapCount()
            installedMods = GamePaths.installedModNames()
            if !installedMods.contains(selectedMod), let first = installedMods.first {
                selectedMod = first
            }
            bots = BotSettings.load()
            if !Unlocks.isChosen() {
                Unlocks.setEnabled(true)
            }
            unlockAll = Unlocks.isEnabled()
            if !MapSizes.isDone() && busyMessage == nil {
                runMapSizesAsync()
            }
        }
    }

    private func importPickedFolder(_ pickedURL: URL) {
        errorMessage = nil
        busyMessage = "Scanning selected folder..."
        busyProgress = 0
        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = pickedURL.startAccessingSecurityScopedResource()
            defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }

            guard let root = GamePaths.locateGameRoot(inside: pickedURL) else {
                DispatchQueue.main.async {
                    busyMessage = nil
                    busyProgress = nil
                    errorMessage = "Could not find mods/bf2/Levels inside '\(pickedURL.lastPathComponent)'. Select your Battlefield 2 folder."
                }
                return
            }

            do {
                MapSizes.reset()
                try GamePaths.importGameFolder(from: root, to: GamePaths.gameDir) { copied, total, rel in
                    DispatchQueue.main.async {
                        busyProgress = Double(copied) / Double(total)
                        busyMessage = "Copying (\(copied)/\(total)): \(rel)"
                    }
                }
                DispatchQueue.main.async {
                    busyMessage = nil
                    busyProgress = nil
                    refreshState()
                }
            } catch {
                DispatchQueue.main.async {
                    busyMessage = nil
                    busyProgress = nil
                    errorMessage = "Import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func runMapSizesAsync() {
        busyMessage = "Preparing bots for 16/32/64 maps..."
        busyProgress = nil
        DispatchQueue.global(qos: .userInitiated).async {
            MapSizes.apply(in: GamePaths.gameDir) { msg in
                DispatchQueue.main.async {
                    busyMessage = msg
                }
            }
            DispatchQueue.main.async {
                busyMessage = nil
                mapCount = GamePaths.installedMapCount()
            }
        }
    }

    private func launchGame() {
        graphics.save()
        bots.save()
        touch.save()

        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootVC = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return
        }

        OpenBF2AppDelegate.orientationLock = .landscape
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }

        let gameVC = GameViewController(
            graphics: graphics,
            touch: touch,
            modName: selectedMod
        ) { _ in
            OpenBF2AppDelegate.orientationLock = .allButUpsideDown
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }
        rootVC.present(gameVC, animated: true)
    }
}

/// UIKit folder picker bridge for selecting a Battlefield 2 installation directory.
private struct FolderPickerSheet: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}
