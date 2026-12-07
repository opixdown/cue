import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = ScriptStore()
    let model = PrompterModel()
    let meter = LevelMeter()
    let remote = RemoteServer()
    let ui = WindowState()
    private let speech = SpeechTracker()
    var panel: NotchPanel!
    var mainWindow: NSWindow?
    var statusItem: NSStatusItem!
    private var ticker: Timer?
    private var lastTick = Date()
    private var scrollCarry: CGFloat = 0
    private var bag = Set<AnyCancellable>()
    private var tour: DemoTour?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        setupPanel()
        setupScripts()
        setupSpeech()
        setupRemote()
        setupStatusItem()
        registerHotKeys()
        startTicker()
        watchScrollWheel()

        placePanel()
        let args = CommandLine.arguments
        // `--tour <folder>` plays the scripted walkthrough used for the README video.
        if args.contains("--tour") {
            guard let tour = DemoTour(app: self) else { return NSApp.terminate(nil) }
            self.tour = tour
            tour.prepare()
            return
        }
        if args.contains("--hide-prompter") || UserDefaults.standard.bool(forKey: "prompterHidden") {
            model.prompterVisible = false
        } else {
            panel.orderFrontRegardless()
        }
        // `--tab settings` opens a tab directly (handy for docs and screenshots).
        if let i = args.firstIndex(of: "--tab"), i + 1 < args.count,
           let tab = MainTab(rawValue: args[i + 1].capitalized) {
            ui.tab = tab
        }

        // `Cue --share` starts the helper link without opening a window and prints it.
        if CommandLine.arguments.contains("--share") {
            remote.start()
        } else {
            showMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        store.update(store.selectedID, position: model.position)
        store.saveNow()
        remote.stop()
    }

    // MARK: Setup

    private func setupPanel() {
        panel = NotchPanel()
        let host = NSHostingView(rootView: PrompterView(
            model: model,
            meter: meter,
            onToggle: { [weak self] in self?.toggle() },
            onRestart: { [weak self] in self?.startOver() },
            onOpen: { [weak self] in self?.showMainWindow() },
            onHide: { [weak self] in self?.hidePrompter() }
        ))
        host.sizingOptions = []
        panel.contentView = host

        model.$layoutVersion
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.placePanel() }
            .store(in: &bag)
        model.$hideFromCapture
            .sink { [weak self] hide in self?.panel.sharingType = hide ? .none : .readOnly }
            .store(in: &bag)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func setupScripts() {
        if let s = store.selected { model.setScript(s.text, position: s.position) }
        var currentID = store.selectedID

        // Switching scripts: remember where you were in the old one, resume the new one.
        store.$selectedID
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] newID in
                guard let self else { return }
                self.pause()
                self.store.update(currentID, position: self.model.position)
                currentID = newID
                if let s = self.store.scripts.first(where: { $0.id == newID }) {
                    self.model.setScript(s.text, position: s.position)
                }
            }
            .store(in: &bag)

        // Edits flow into the prompter after a short pause in typing.
        store.$scripts
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let s = self.store.selected, s.text != self.model.scriptText else { return }
                self.model.setScript(s.text)
            }
            .store(in: &bag)
    }

    private func setupSpeech() {
        speech.onWords = { [weak self] words in self?.model.ingest(spoken: words) }
        speech.onLevel = { [weak self] level in
            guard let self else { return }
            self.model.updateLevel(level)
            self.meter.update(raw: level, speaking: self.model.speaking)
        }
        speech.onFailure = { [weak self] message in
            self?.model.message = message
            self?.pause()
        }
        model.$isRunning
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] running in
                // The model stops itself at the end of the script.
                if !running { self?.stopListening() }
            }
            .store(in: &bag)
        // Changing mode mid-read swaps the audio setup without stopping.
        model.$mode
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconfigureAudio() }
            .store(in: &bag)
    }

    private func startTicker() {
        lastTick = Date()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                self.model.tick(dt: min(0.1, now.timeIntervalSince(self.lastTick)))
                self.lastTick = now
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// Two-finger scrolling over the prompter moves through the script.
    private func watchScrollWheel() {
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            self.scrollCarry -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12)
            let step = self.model.lineHeight
            while abs(self.scrollCarry) >= step {
                self.model.moveLines(by: self.scrollCarry > 0 ? 1 : -1)
                self.scrollCarry -= self.scrollCarry > 0 ? step : -step
            }
            return nil
        }
    }

    // MARK: Reading

    func toggle() {
        if model.countdown != nil {
            model.countdown = nil
        } else if model.isRunning {
            pause()
        } else {
            run()
        }
    }

    func run() {
        guard !model.isRunning, model.countdown == nil else { return }
        model.message = nil
        if model.isFinished { model.restart() }
        showPanel()
        let begin = { [weak self] in
            guard let self else { return }
            if self.model.countdownEnabled {
                self.model.countdown = 3
                self.countdownStep()
            } else {
                self.startListening()
            }
        }
        guard model.usesMic else { return begin() }
        SpeechTracker.requestPermissions(speech: model.mode == .voice) { [weak self] error in
            if let error {
                self?.model.message = error
                return
            }
            begin()
        }
    }

    private func countdownStep() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, let c = self.model.countdown else { return } // cancelled
            if c > 1 {
                self.model.countdown = c - 1
                self.countdownStep()
            } else {
                self.model.countdown = nil
                self.startListening()
            }
        }
    }

    private func startListening() {
        if model.usesMic {
            speech.contextualStrings = model.contextualWords
            do {
                try speech.start(recognize: model.mode == .voice)
            } catch {
                model.message = error.localizedDescription
                return
            }
        }
        model.isRunning = true
    }

    private func reconfigureAudio() {
        guard model.isRunning else { return }
        speech.stop()
        model.speaking = false
        meter.reset()
        guard model.usesMic else { return }
        SpeechTracker.requestPermissions(speech: model.mode == .voice) { [weak self] error in
            guard let self, self.model.isRunning else { return }
            if let error {
                self.model.message = error
                return
            }
            self.speech.contextualStrings = self.model.contextualWords
            try? self.speech.start(recognize: self.model.mode == .voice)
        }
    }

    func pause() {
        model.countdown = nil
        model.isRunning = false
        stopListening()
    }

    private func stopListening() {
        speech.stop()
        model.speaking = false
        meter.reset()
        store.update(store.selectedID, position: model.position)
    }

    func startOver() {
        model.restart()
        model.message = nil
    }

    // MARK: Helper link

    private func setupRemote() {
        remote.stateProvider = { [weak self] in self?.model.remoteState ?? [:] }
        remote.scriptProvider = { [weak self] in self?.model.scriptText ?? "" }
        remote.onCommand = { [weak self] command in self?.handleRemote(command) }

        // Steady mode changes position many times a second; send helpers a few updates a second.
        model.objectWillChange
            .throttle(for: .milliseconds(120), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.remote.broadcastState() }
            }
            .store(in: &bag)
        model.$scriptText
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.remote.broadcastScript() }
            .store(in: &bag)
        remote.$clients
            .receive(on: DispatchQueue.main)
            .sink { [weak self] n in self?.model.helpers = n }
            .store(in: &bag)
    }

    private func handleRemote(_ command: [String: Any]) {
        switch command["action"] as? String {
        case "toggle": toggle()
        case "restart": startOver()
        case "move": model.moveLines(by: (command["delta"] as? Int) ?? 1)
        case "speed": model.adjustSpeed(by: Double((command["delta"] as? Int) ?? 0))
        case "script":
            if let text = command["text"] as? String {
                store.update(store.selectedID, text: text)
                model.setScript(text, position: 0)
            }
        case "live", "note":
            let isNew = model.liveNote == nil
            model.setLiveNote(command["text"] as? String ?? "", from: command["from"] as? String ?? "Helper")
            if isNew && model.liveNote != nil && !model.prompterVisible { showPanel() }
        case "clearNote": model.setLiveNote("", from: "")
        case "seek":
            if let word = command["word"] as? Int { model.seek(toWord: word) }
        default: break // "ping" and unknown actions
        }
    }

    func startHelper() {
        remote.start()
        ui.tab = .helper
    }

    // MARK: Windows

    @objc func showMainWindow() {
        if mainWindow == nil {
            let view = MainView(
                store: store, model: model, remote: remote, ui: ui,
                actions: MainActions(
                    toggleReading: { [weak self] in self?.toggle() },
                    startHelper: { [weak self] in self?.startHelper() },
                    stopHelper: { [weak self] in self?.remote.stop() },
                    newCode: { [weak self] in self?.remote.newCode() },
                    togglePrompter: { [weak self] in self?.togglePanel() }))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Cue"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 760, height: 520)
            window.contentView = NSHostingView(rootView: view)
            window.center()
            window.setFrameAutosaveName("CueMain")
            mainWindow = window
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            // Don't start with the title field focused and its text selected.
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func screensChanged() { placePanel() }

    private func placePanel() {
        let (screen, geometry) = NotchGeometry.detect()
        model.setNotch(geometry)
        guard let screen, let panel else { return }
        let m = PrompterModel.Layout.glow
        let w = model.shapeWidth + 2 * m
        let h = model.panelHeight + m
        // The script column stays centered under the camera; notes grow to the right.
        let frame = NSRect(x: screen.frame.midX - model.scriptWidth / 2 - m, y: screen.frame.maxY - h, width: w, height: h)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
    }

    func showPanel() {
        placePanel()
        panel.orderFrontRegardless()
        model.prompterVisible = true
        UserDefaults.standard.set(false, forKey: "prompterHidden")
        hint?.orderOut(nil)
    }

    /// Hides the prompter until ⌃⌥H, the menu, or starting to read brings it back.
    func hidePrompter() {
        pause()
        panel.orderOut(nil)
        model.prompterVisible = false
        UserDefaults.standard.set(true, forKey: "prompterHidden")
        showHint("Prompter hidden. Press ⌃⌥H to bring it back.")
    }

    @objc func togglePanel() {
        if panel.isVisible { hidePrompter() } else { showPanel() }
    }

    private var hint: NSPanel?

    /// A small message under the notch that fades out after a few seconds.
    private func showHint(_ text: String) {
        let (screen, geometry) = NotchGeometry.detect()
        guard let screen else { return }
        let label = Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.85)))
            .fixedSize()
        let host = NSHostingView(rootView: label)
        let size = host.fittingSize
        let p = hint ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = panel.level
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = host
        p.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - geometry.height - 10 - size.height,
                          width: size.width, height: size.height), display: true)
        p.alphaValue = 1
        p.orderFrontRegardless()
        hint = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak p] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; p?.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { p?.orderOut(nil) }
            }
        }
    }

    // MARK: Menus and shortcuts

    private func registerHotKeys() {
        HotKeys.register(kVK_Space) { [weak self] in self?.toggle() }
        HotKeys.register(kVK_ANSI_R) { [weak self] in self?.startOver() }
        HotKeys.register(kVK_UpArrow) { [weak self] in self?.model.moveLines(by: -1) }
        HotKeys.register(kVK_DownArrow) { [weak self] in self?.model.moveLines(by: 1) }
        HotKeys.register(kVK_LeftArrow) { [weak self] in self?.model.adjustSpeed(by: -5) }
        HotKeys.register(kVK_RightArrow) { [weak self] in self?.model.adjustSpeed(by: 5) }
        HotKeys.register(kVK_ANSI_E) { [weak self] in self?.showMainWindow() }
        HotKeys.register(kVK_ANSI_H) { [weak self] in self?.togglePanel() }
        HotKeys.register(kVK_ANSI_X) { [weak self] in self?.model.setNoteHidden(true) }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "Cue")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        func item(_ title: String, _ action: Selector, key: String = "", state: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = [.control, .option]
            i.target = self
            i.state = state ? .on : .off
            return i
        }

        menu.addItem(item(model.isRunning || model.countdown != nil ? "Pause" : "Start", #selector(menuToggle), key: " "))
        menu.addItem(item("Back to the Top", #selector(menuStartOver), key: "r"))
        menu.addItem(item("Open Cue", #selector(showMainWindow), key: "e"))
        menu.addItem(.separator())
        for mode in ScrollMode.allCases {
            let i = item(mode.title, #selector(setMode(_:)), state: model.mode == mode)
            i.representedObject = mode.rawValue
            menu.addItem(i)
        }
        menu.addItem(item("Slower (\(Int(model.wpm)) wpm)", #selector(slower)))
        menu.addItem(item("Faster (\(Int(model.wpm)) wpm)", #selector(faster)))
        menu.addItem(.separator())
        if model.noteShowing { menu.addItem(item("Hide Helper Note", #selector(hideNotes), key: "x")) }
        menu.addItem(item(remote.isRunning ? "Helper Session (\(model.helpers) connected)…" : "Invite a Helper…",
                          #selector(menuHelper)))
        menu.addItem(item(panel.isVisible ? "Hide Prompter" : "Show Prompter", #selector(togglePanel), key: "h"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Cue", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func menuToggle() { toggle() }
    @objc private func menuStartOver() { startOver() }
    @objc private func hideNotes() { model.setNoteHidden(true) }
    @objc private func slower() { model.adjustSpeed(by: -5) }
    @objc private func faster() { model.adjustSpeed(by: 5) }
    @objc private func setMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = ScrollMode(rawValue: raw) { model.mode = mode }
    }
    @objc private func menuHelper() {
        startHelper()
        showMainWindow()
    }
    @objc private func openSettings() {
        ui.tab = .settings
        showMainWindow()
    }
    @objc private func newScript() {
        store.add()
        ui.tab = .script
        showMainWindow()
    }
    @objc private func paceTest() {
        showMainWindow()
        ui.showPaceTest = true
    }

    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Cue", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        let pace = NSMenuItem(title: "Take the Pace Test…", action: #selector(paceTest), keyEquivalent: "")
        pace.target = self
        appMenu.addItem(pace)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Cue", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Cue", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        let new = NSMenuItem(title: "New Script", action: #selector(newScript), keyEquivalent: "n")
        new.target = self
        file.addItem(new)
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = file
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }
}
