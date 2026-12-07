import AppKit
import SwiftUI
import WebKit

/// A scripted walkthrough of the real app, used to record the README video.
///
/// `Tools/make-video.sh` starts Cue with `--tour <folder>` in a throwaway home folder, records the
/// screen while the tour plays, then adds the zooms and captions the tour writes to `timeline.json`.
/// The tour changes settings and adds a script, so it refuses to run in your real home folder.
@MainActor
final class DemoTour {
    private unowned let app: AppController
    private let screen: NSScreen
    private let outDir: URL
    private var backdrop: NSWindow?
    private let cursor = TourCursor()
    private var phone: NSPanel?
    private var web: WKWebView?
    private var t0 = Date()
    private var events: [[String: Any]] = []
    private var inputMonitor: Any?

    private let phoneSize = NSSize(width: 290, height: 600)
    private let windowSize = NSSize(width: 900, height: 590)
    private let phoneZoom: CGFloat = 0.74

    init?(app: AppController) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--tour"), i + 1 < args.count else { return nil }
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            print("The tour changes settings and scripts. Run it with Tools/make-video.sh instead.")
            return nil
        }
        guard let screen = NotchGeometry.detect().0 else { return nil }
        self.app = app
        self.screen = screen
        self.outDir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    // MARK: Setup

    func prepare() {
        let model = app.model
        model.mode = .steady
        model.wpm = 150
        model.countdownEnabled = false
        model.hideFromCapture = false
        model.glowEnabled = false
        model.glowColor = .white
        model.glowStrength = 0.7
        model.fontStyle = .standard
        model.textWeight = .semibold
        model.lineSpacing = 1.32
        model.shrinkForHelper = true
        model.setFontSize(20)
        model.setPanelWidth(560)
        model.setVisibleLines(3)
        model.prompterVisible = false
        app.store.add(title: "Monday update", text: Self.script)
        app.statusItem.isVisible = false

        showBackdrop()
        cursor.setUp(on: screen)
        // Clicks and typing go in the timeline too, so the soundtrack can add their sounds.
        cursor.onClick = { [weak self] in self?.log(["kind": "click"]) }

        // The tour plays by itself, so keep stray keys and clicks from changing anything.
        inputMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel]
        ) { _ in nil }
        NSApp.activate(ignoringOtherApps: true)

        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try? Data().write(to: outDir.appendingPathComponent("ready"))
        waitForGo()
    }

    /// The recorder drops a `go` file once it is capturing; time zero starts then.
    private func waitForGo() {
        let go = outDir.appendingPathComponent("go")
        Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, FileManager.default.fileExists(atPath: go.path) else { return }
                timer.invalidate()
                self.t0 = Date()
                Task { await self.play() }
            }
        }
    }

    static let script = """
    Hi everyone, thanks for making time this morning.

    We shipped the new sign up flow on Thursday. Sign ups are up twelve percent and support tickets \
    about accounts are down by a third.

    Next up is the mobile app. We want a beta in front of twenty customers before the end of the month.

    Before we take questions, a big thank you to the design team for turning this around so fast.
    """

    // MARK: The walkthrough

    private func play() async {
        let model = app.model
        zoom(nil, dur: 0)

        await at(0.5)
        app.showMainWindow()
        guard let window = app.mainWindow else { return finish() }
        window.setFrame(windowFrame(centered: true), display: true)
        window.makeFirstResponder(nil)

        await at(0.9)
        caption("Cue is a teleprompter that sits in the notch", dur: 2.6)
        await at(1.3)
        cursor.show(at: NSPoint(x: window.frame.maxX - 120, y: window.frame.minY + 90))
        await at(1.6)
        await cursor.move(to: spot(830, 189, in: window), dur: 0.9)
        await cursor.click()
        app.toggle()

        await at(3.0)
        zoom(panelFocus(), dur: 1.1)
        await at(3.8)
        caption("It scrolls at your reading speed, right under the camera", dur: 3.2)
        await at(7.4)
        caption("⌃⌥→  a little faster", dur: 2.0)
        await at(7.7)
        model.adjustSpeed(by: 5)
        await at(8.2)
        model.adjustSpeed(by: 5)

        await at(10.2)
        caption("⌃⌥Space pauses", dur: 1.6)
        await at(10.5)
        app.pause()
        zoom(nil, dur: 1.0)

        // Settings: the look, with the live preview.
        await at(11.5)
        await cursor.move(to: spot(636, 76, in: window), dur: 0.8)
        await cursor.click()
        app.ui.tab = .settings
        await at(12.7)
        zoom(window.frame.insetBy(dx: -10, dy: -10), dur: 1.0)
        await at(13.0)
        caption("Pick the font, weight and glow. The preview changes as you go.", dur: 6.0)
        await at(13.4)
        scrollSettings(to: 280, in: window)
        await at(14.4)
        await cursor.move(to: spot(855, 350, in: window), dur: 0.7)
        await cursor.click()
        model.fontStyle = .rounded
        await at(15.8)
        await cursor.move(to: spot(831, 389, in: window), dur: 0.6)
        await cursor.click()
        model.textWeight = .bold
        await at(17.0)
        scrollSettings(to: 520, in: window)
        await at(18.0)
        await cursor.move(to: spot(852, 566, in: window), dur: 0.6)
        await cursor.click()
        model.glowEnabled = true
        await at(18.9)
        scrollSettings(to: 640, in: window)
        await at(19.7)
        await cursor.move(to: spot(756, 483, in: window), dur: 0.5)
        await cursor.click()
        model.glowColor = .blue
        await at(20.2)
        let preview = NSRect(x: window.frame.minX + 288, y: window.frame.maxY - 256, width: 552, height: 143)
        zoom(preview.insetBy(dx: -60, dy: -40), dur: 0.9)
        await at(23.0)
        zoom(nil, dur: 1.0)

        // Helper: someone follows along on their phone.
        await at(23.6)
        await cursor.move(to: spot(564, 76, in: window), dur: 0.7)
        await cursor.click()
        app.ui.tab = .helper
        await at(24.8)
        await cursor.move(to: spot(310, 222, in: window), dur: 0.6)
        await cursor.click()
        app.startHelper()
        await at(25.8)
        caption("Someone can help from their phone", dur: 2.8)
        log(["kind": "whoosh"])
        await slidePhoneIn(window: window)
        await waitUntilPhoneJoined(by: 28.0)

        await at(28.2)
        await cursor.move(to: phonePoint("#toggle"), dur: 0.8)
        await cursor.click()
        await js("document.getElementById('toggle').click()")
        await at(29.2)
        zoom(teamFocus(), dur: 1.1)
        await at(30.2)
        await cursor.move(to: phonePoint("#noteText"), dur: 0.6)
        await cursor.click()
        await at(30.9)
        caption("Their note shows up while they type", dur: 3.4)
        let note = "Nice pace. Slow down a little for the numbers."
        log(["kind": "typing", "dur": Double(note.count) * 0.058])
        await js("window.__type('\(note)', 55)")
        await at(34.6)
        zoom(panelFocus(), dur: 0.9)
        await at(37.4)
        zoom(teamFocus(), dur: 0.9)
        await at(38.2)
        caption("If they scroll, your prompter goes there too", dur: 3.4)
        let view = phonePoint("#scriptView")
        await cursor.move(to: view, dur: 0.5)
        await js("window.__scroll(-150, 1100)")
        await cursor.move(to: NSPoint(x: view.x, y: view.y - 60), dur: 1.1)
        await at(40.4)
        await js("window.__scroll(260, 1100)")
        await cursor.move(to: NSPoint(x: view.x, y: view.y + 40), dur: 1.1)
        await at(41.9)
        await cursor.move(to: phonePoint("#clearNote"), dur: 0.6)
        await cursor.click()
        await js("document.getElementById('clearNote').click()")
        await js("document.getElementById('toggle').click()")
        await at(42.8)
        await slidePhoneOut(window: window)

        // Out of the way when you don't need it.
        await at(43.0)
        zoom(nil, dur: 1.0)
        await at(43.6)
        await cursor.move(to: NSPoint(x: app.panel.frame.maxX - 40.5, y: app.panel.frame.maxY - 44), dur: 0.8)
        await cursor.click()
        app.hidePrompter()
        caption("× hides it. ⌃⌥H brings it back.", dur: 2.6)
        await at(46.4)
        app.togglePanel()
        await at(47.4)
        log(["kind": "end"])
        await at(51.0)
        finish()
    }

    private func finish() {
        let out: [String: Any] = [
            "screen": [screen.frame.width, screen.frame.height],
            "events": events,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted]) {
            try? data.write(to: outDir.appendingPathComponent("timeline.json"))
        }
        try? Data().write(to: outDir.appendingPathComponent("done"))
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        app.remote.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }

    // MARK: Timing and the timeline file

    private var now: Double { Date().timeIntervalSince(t0) }

    private func at(_ t: Double) async {
        let wait = t - now
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
    }

    private func log(_ event: [String: Any]) {
        var e = event
        e["t"] = (now * 1000).rounded() / 1000
        events.append(e)
    }

    /// Asks the editor to zoom on a screen rect (AppKit coordinates), or back out with nil.
    private func zoom(_ rect: NSRect?, dur: Double) {
        var e: [String: Any] = ["kind": "zoom", "dur": dur]
        if let rect { e["rect"] = topLeft(rect) }
        log(e)
    }

    private func caption(_ text: String, dur: Double) {
        log(["kind": "caption", "text": text, "dur": dur])
    }

    /// Screen rect with the origin at the top left, which is how video frames are laid out.
    private func topLeft(_ r: NSRect) -> [Double] {
        [Double(r.minX - screen.frame.minX), Double(screen.frame.maxY - r.maxY), Double(r.width), Double(r.height)]
    }

    // MARK: Where things are

    private func windowFrame(centered: Bool) -> NSRect {
        let s = screen.frame
        let menu = app.model.notch.height
        let y = s.minY + (s.height - menu - windowSize.height) / 2
        let x = centered ? s.midX - windowSize.width / 2 : s.minX + 150
        return NSRect(x: x, y: y, width: windowSize.width, height: windowSize.height)
    }

    private func phoneFrame() -> NSRect {
        let s = screen.frame
        let menu = app.model.notch.height
        return NSRect(x: s.maxX - phoneSize.width - 70, y: s.minY + (s.height - menu - phoneSize.height) / 2 - 10,
                      width: phoneSize.width, height: phoneSize.height)
    }

    /// The prompter with some room around it.
    private func panelFocus() -> NSRect {
        let p = app.panel.frame
        let w = max(p.width + 160, 760)
        return NSRect(x: p.midX - w / 2, y: p.maxY - w / 1.6, width: w, height: w / 1.6)
    }

    /// The prompter and the phone's note box together.
    private func teamFocus() -> NSRect {
        let p = app.panel.frame
        let phone = phoneFrame()
        let right = phone.maxX + 30
        let h: CGFloat = 690
        let w = max(h * screen.frame.width / screen.frame.height, right - p.minX + 20)
        return NSRect(x: right - w, y: screen.frame.maxY - h, width: w, height: h)
    }

    /// A point in the main window, measured from its top left corner in a screenshot.
    /// The tour always uses the same window size, so these stay put.
    private func spot(_ x: CGFloat, _ y: CGFloat, in window: NSWindow) -> NSPoint {
        NSPoint(x: window.frame.minX + x, y: window.frame.maxY - y)
    }

    /// Scrolls the settings form to an offset, smoothly.
    private func scrollSettings(to offset: CGFloat, in window: NSWindow) {
        guard let scroll = settingsScrollView(in: window.contentView) else { return }
        let clip = scroll.contentView
        let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.7
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: min(maxY, offset)))
        }
    }

    private func settingsScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var best: NSScrollView?
        func visit(_ v: NSView) {
            if let s = v as? NSScrollView, (s.documentView?.frame.height ?? 0) > s.contentView.bounds.height + 40,
               s.frame.width > (best?.frame.width ?? 0) {
                best = s
            }
            v.subviews.forEach(visit)
        }
        visit(view)
        return best
    }

    // MARK: The phone

    private func slidePhoneIn(window: NSWindow) async {
        for _ in 0..<50 where app.remote.port == 0 { try? await Task.sleep(nanoseconds: 20_000_000) }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            WKUserScript(source: Self.phoneHelpers, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let target = phoneFrame()
        let inset: CGFloat = 11
        let web = WKWebView(frame: NSRect(x: inset, y: inset, width: target.width - 2 * inset,
                                          height: target.height - 2 * inset), configuration: config)
        web.pageZoom = phoneZoom
        web.wantsLayer = true
        web.layer?.cornerRadius = 38
        web.layer?.masksToBounds = true
        web.setValue(false, forKey: "drawsBackground")
        web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(app.remote.port)/?code=\(app.remote.code)")!))
        self.web = web

        let body = NSView(frame: NSRect(origin: .zero, size: target.size))
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
        body.layer?.cornerRadius = 48
        body.layer?.borderWidth = 2
        body.layer?.borderColor = NSColor(white: 0.32, alpha: 1).cgColor
        let screenBack = NSView(frame: web.frame)
        screenBack.wantsLayer = true
        screenBack.layer?.cornerRadius = 38
        screenBack.layer?.backgroundColor = NSColor.black.cgColor
        body.addSubview(screenBack)
        body.addSubview(web)
        let chrome = NSHostingView(rootView: PhoneChrome())
        chrome.frame = web.frame
        body.addSubview(chrome)

        let p = NSPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.contentView = body
        p.alphaValue = 0
        p.setFrame(target.offsetBy(dx: 120, dy: 0), display: true)
        p.orderFrontRegardless()
        phone = p

        await NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.7
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            p.animator().setFrame(target, display: true)
            p.animator().alphaValue = 1
            window.animator().setFrame(windowFrame(centered: false), display: true)
        }
    }

    private func slidePhoneOut(window: NSWindow) async {
        guard let p = phone else { return }
        app.model.setLiveNote("", from: "")
        app.remote.stop()
        await NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            p.animator().setFrame(p.frame.offsetBy(dx: 140, dy: 0), display: true)
            p.animator().alphaValue = 0
            window.animator().setFrame(windowFrame(centered: true), display: true)
        }
        p.orderOut(nil)
        phone = nil
        web = nil
    }

    private func waitUntilPhoneJoined(by deadline: Double) async {
        while now < deadline + 3 {
            let joined = await js("!document.getElementById('app').classList.contains('hidden') && document.querySelectorAll('#scriptBody span').length > 0")
            if joined as? Bool == true { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Page helpers: type into the note box and scroll the script the way a finger would.
    private static let phoneHelpers = """
    // Room for the status bar, and a shorter script view so the note box fits on screen.
    const style = document.createElement('style');
    style.textContent = 'body { padding-top: 30px; } #scriptView { height: 34vh; }';
    document.head.appendChild(style);
    window.__type = async (text, ms) => {
      const t = document.getElementById('noteText'); t.focus();
      for (const ch of text) { t.value += ch; t.dispatchEvent(new Event('input')); await new Promise(r => setTimeout(r, ms)); }
    };
    window.__scroll = (dy, ms) => {
      const v = document.getElementById('scriptView'); const from = v.scrollTop; const t0 = performance.now();
      const step = (now) => {
        const p = Math.min(1, (now - t0) / ms); const e = p < .5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2;
        v.dispatchEvent(new WheelEvent('wheel')); v.scrollTop = from + dy * e;
        if (p < 1) requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    };
    true;
    """

    @discardableResult
    private func js(_ source: String) async -> Any? {
        guard let web else { return nil }
        return try? await web.evaluateJavaScript(source)
    }

    /// Screen point of an element on the phone page, from its CSS box.
    private func phonePoint(_ selector: String) -> NSPoint {
        guard let web, let window = web.window else { return cursor.position }
        let box = window.convertToScreen(web.convert(web.bounds, to: nil))
        var result = cursor.position
        let script = "(() => { const r = document.querySelector('\(selector)').getBoundingClientRect(); return [r.left + r.width / 2, r.top + Math.min(r.height / 2, 40)]; })()"
        var done = false
        web.evaluateJavaScript(script) { value, _ in
            if let a = value as? [Double], a.count == 2 {
                result = NSPoint(x: box.minX + CGFloat(a[0]) * self.phoneZoom, y: box.maxY - CGFloat(a[1]) * self.phoneZoom)
            }
            done = true
        }
        let until = Date().addingTimeInterval(1)
        while !done && Date() < until { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        return result
    }

    // MARK: Backdrop

    private func showBackdrop() {
        let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: TourBackdrop(notch: app.model.notch))
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        backdrop = w
    }
}

/// Wallpaper, a plain menu bar and the notch, so the video doesn't show anything from your own desktop.
private struct TourBackdrop: View {
    let notch: NotchGeometry

    static func clock(_ format: String) -> String {
        let f = DateFormatter()
        f.dateFormat = format
        return f.string(from: Date())
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.11, green: 0.16, blue: 0.29), Color(red: 0.05, green: 0.07, blue: 0.13)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.16, green: 0.50, blue: 0.56).opacity(0.55), .clear],
                           center: UnitPoint(x: 0.12, y: 0.9), startRadius: 0, endRadius: 720)
            RadialGradient(colors: [Color(red: 0.36, green: 0.25, blue: 0.62).opacity(0.5), .clear],
                           center: UnitPoint(x: 0.88, y: 0.18), startRadius: 0, endRadius: 640)
            menuBar
            UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                .fill(Color.black)
                .frame(width: notch.width, height: notch.height)
        }
        .ignoresSafeArea()
    }

    private var menuBar: some View {
        // The recording includes the real menu bar's logo, so the titles start just after it.
        HStack(spacing: 20) {
            Text("Cue").fontWeight(.bold).padding(.leading, 26)
            Text("File")
            Text("Edit")
            Text("Window")
            Spacer()
            Image(systemName: "text.bubble")
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Text(Self.clock("EEE d MMM  h:mm a"))
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Color.white.opacity(0.92))
        .padding(.horizontal, 18)
        .frame(height: notch.height)
        .background(Color.black.opacity(0.2))
    }
}

/// Status bar and home indicator drawn over the helper page.
private struct PhoneChrome: View {
    var body: some View {
        VStack {
            HStack {
                Text(TourBackdrop.clock("h:mm"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Capsule().fill(Color.black).frame(width: 78, height: 22)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "wifi")
                    Image(systemName: "battery.75percent")
                }
                .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 22)
            .padding(.top, 9)
            Spacer()
            Capsule().fill(Color.white.opacity(0.7)).frame(width: 96, height: 4).padding(.bottom, 7)
        }
        .allowsHitTesting(false)
    }
}

/// A pointer drawn in its own little window, so it shows up in the recording and moves on cue.
@MainActor
final class TourCursor {
    private var panel: NSPanel?
    private let image = CALayer()
    private let ring = CAShapeLayer()
    private let size: CGFloat = 80
    private(set) var position = NSPoint.zero
    var onClick: (() -> Void)?

    func setUp(on screen: NSScreen) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true

        let r: CGFloat = 17
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        ring.position = CGPoint(x: size / 2, y: size / 2)
        ring.fillColor = NSColor.white.withAlphaComponent(0.25).cgColor
        ring.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        ring.lineWidth = 2
        ring.opacity = 0
        view.layer?.addSublayer(ring)

        let arrow = NSCursor.arrow
        let img = arrow.image
        image.contents = img
        image.contentsScale = screen.backingScaleFactor
        image.contentsGravity = .resizeAspect
        // Put the arrow's hot spot on the middle of the window.
        image.frame = CGRect(x: size / 2 - arrow.hotSpot.x, y: size / 2 - (img.size.height - arrow.hotSpot.y),
                             width: img.size.width, height: img.size.height)
        image.anchorPoint = CGPoint(x: arrow.hotSpot.x / img.size.width, y: 1 - arrow.hotSpot.y / img.size.height)
        image.frame = CGRect(x: size / 2 - arrow.hotSpot.x, y: size / 2 - (img.size.height - arrow.hotSpot.y),
                             width: img.size.width, height: img.size.height)
        view.layer?.addSublayer(image)

        p.contentView = view
        p.alphaValue = 0
        panel = p
    }

    func show(at point: NSPoint) {
        place(point)
        panel?.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel?.animator().alphaValue = 1 }
    }

    private func place(_ point: NSPoint) {
        position = point
        panel?.setFrameOrigin(NSPoint(x: point.x - size / 2, y: point.y - size / 2))
    }

    /// Glides along a slight curve with ease in and out, like a hand on a trackpad.
    func move(to target: NSPoint, dur: Double) async {
        let from = position
        let dx = target.x - from.x, dy = target.y - from.y
        let bend: CGFloat = 0.12
        let control = NSPoint(x: from.x + dx / 2 - dy * bend, y: from.y + dy / 2 + dx * bend)
        let start = Date()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
                MainActor.assumeIsolated {
                    let k = min(1, Date().timeIntervalSince(start) / dur)
                    let e = CGFloat(k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2)
                    let a = (1 - e) * (1 - e), b = 2 * (1 - e) * e, c = e * e
                    self.place(NSPoint(x: a * from.x + b * control.x + c * target.x,
                                       y: a * from.y + b * control.y + c * target.y))
                    if k >= 1 {
                        timer.invalidate()
                        done.resume()
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func click() async {
        onClick?()
        let press = CABasicAnimation(keyPath: "transform.scale")
        press.fromValue = 1
        press.toValue = 0.82
        press.duration = 0.1
        press.autoreverses = true
        image.add(press, forKey: "press")

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.4
        grow.toValue = 1.25
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(group, forKey: "ring")
        try? await Task.sleep(nanoseconds: 160_000_000)
    }
}
