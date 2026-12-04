import CoreImage.CIFilterBuiltins
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case script = "Script", helper = "Helper", settings = "Settings"
    var id: String { rawValue }
}

/// Window-level UI state the menu bar and hotkeys can drive too.
@MainActor
final class WindowState: ObservableObject {
    @Published var tab: MainTab = .script
    @Published var showPaceTest = false
}

struct MainActions {
    var toggleReading: () -> Void
    var startHelper: () -> Void
    var stopHelper: () -> Void
    var newCode: () -> Void
    var togglePrompter: () -> Void
}

struct MainView: View {
    @ObservedObject var store: ScriptStore
    @ObservedObject var model: PrompterModel
    @ObservedObject var remote: RemoteServer
    @ObservedObject var ui: WindowState
    let actions: MainActions

    var body: some View {
        NavigationSplitView {
            Sidebar(store: store, model: model, ui: ui)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } detail: {
            VStack(spacing: 0) {
                ZStack {
                    Picker("", selection: $ui.tab) {
                        ForEach(MainTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    HStack {
                        Spacer()
                        Button(action: actions.togglePrompter) {
                            Label(model.prompterVisible ? "Hide Prompter" : "Show Prompter",
                                  systemImage: model.prompterVisible ? "eye.slash" : "eye")
                        }
                        .help("⌃⌥H from any app")
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 12)
                Divider()
                switch ui.tab {
                case .script: ScriptTab(store: store, model: model, ui: ui, actions: actions)
                case .helper: HelperTab(model: model, remote: remote, actions: actions)
                case .settings: SettingsTab(model: model, ui: ui)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 520)
        .sheet(isPresented: $ui.showPaceTest) {
            PaceTestView { result in
                model.wpm = Double(result)
                model.paceTested = true
            }
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @ObservedObject var store: ScriptStore
    @ObservedObject var model: PrompterModel
    @ObservedObject var ui: WindowState
    @State private var pendingDelete: Script?

    var body: some View {
        List(selection: Binding(get: { store.selectedID }, set: { id in
            // The list also sets this when it first appears; only a real change should switch tabs.
            guard let id, id != store.selectedID else { return }
            store.selectedID = id
            ui.tab = .script
        })) {
            Section("Scripts") {
                ForEach(store.scripts) { script in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(script.displayTitle).lineLimit(1)
                        Text("\(script.wordCount) words · \(duration(words: script.wordCount, wpm: model.wpm))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .tag(script.id)
                    .contextMenu {
                        Button("Delete…") { pendingDelete = script }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    store.add()
                    ui.tab = .script
                } label: {
                    Label("New Script", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(10)
        }
        .confirmationDialog("Delete “\(pendingDelete?.displayTitle ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let s = pendingDelete { store.delete(s.id) }
                pendingDelete = nil
            }
        } message: {
            Text("You can't undo this.")
        }
    }
}

func duration(words: Int, wpm: Double) -> String {
    let seconds = Int((Double(words) / max(wpm, 1) * 60).rounded())
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

// MARK: - Script tab

struct ScriptTab: View {
    @ObservedObject var store: ScriptStore
    @ObservedObject var model: PrompterModel
    @ObservedObject var ui: WindowState
    let actions: MainActions

    private var script: Script? { store.selected }
    private var reading: Bool { model.isRunning || model.countdown != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.paceTested {
                GroupBox {
                    HStack {
                        Text("Cue scrolls at \(Int(model.wpm)) words per minute until you set your own pace.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Take Pace Test…") { ui.showPaceTest = true }
                    }
                    .padding(4)
                }
            }

            HStack(alignment: .firstTextBaseline) {
                TextField("Untitled script", text: Binding(
                    get: { store.selected?.title ?? "" },
                    set: { store.update(store.selectedID, title: $0) }))
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))
                Spacer()
                Button(action: actions.toggleReading) {
                    Label(reading ? "Pause" : "Start", systemImage: reading ? "pause.fill" : "play.fill")
                        .frame(minWidth: 70)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .help("⌘Return here, or ⌃⌥Space from any app")
            }

            HStack(spacing: 12) {
                Text("\(script?.wordCount ?? 0) words, about \(duration(words: script?.wordCount ?? 0, wpm: model.wpm))")
                    .foregroundStyle(.secondary)
                Spacer()
                if model.mode == .steady {
                    Stepper("\(Int(model.wpm)) wpm",
                            onIncrement: { model.adjustSpeed(by: 5) },
                            onDecrement: { model.adjustSpeed(by: -5) })
                        .monospacedDigit()
                        .fixedSize()
                        .help("Scrolling speed. ⌃⌥← and ⌃⌥→ change it while you read.")
                }
                Picker("Scrolling", selection: $model.mode) {
                    ForEach(ScrollMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .font(.callout)

            TextEditor(text: Binding(
                get: { store.selected?.text ?? "" },
                set: { store.update(store.selectedID, text: $0) }))
                .font(.body)
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))

            HStack {
                Button("Paste from Clipboard") {
                    if let s = NSPasteboard.general.string(forType: .string) {
                        store.update(store.selectedID, text: s)
                    }
                }
                Spacer()
                Text("A blank line starts a new paragraph in the prompter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

// MARK: - Helper tab

struct HelperTab: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject var remote: RemoteServer
    let actions: MainActions
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                if remote.isRunning {
                    LabeledContent("Code") {
                        Text(remote.code)
                            .font(.title2.monospaced().weight(.semibold))
                            .textSelection(.enabled)
                    }
                    if let link = remote.link {
                        LabeledContent("Link") {
                            HStack {
                                Text(link)
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button(copied ? "Copied" : "Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(link, forType: .string)
                                    copied = true
                                }
                            }
                        }
                        if let qr = qrImage(link) {
                            LabeledContent("Scan") {
                                Image(nsImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 132, height: 132)
                                    .padding(6)
                                    .background(Color.white)
                            }
                        }
                    } else if let error = remote.error {
                        Text(error).foregroundStyle(.red)
                    }
                    LabeledContent("Connected") {
                        Text(model.helpers == 0 ? "No one yet" : "\(model.helpers)")
                    }
                    HStack {
                        Button("New Code", action: actions.newCode)
                        Spacer()
                        Button("End Session", role: .destructive, action: actions.stopHelper)
                    }
                } else {
                    Text("Someone on the same Wi-Fi can open a link on their phone or laptop, type a code, and then send you notes, change the script, or start and pause scrolling.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Start Session", action: actions.startHelper)
                }
            } header: {
                Text("Session")
            } footer: {
                Text("Cue serves the helper page from this Mac. Nothing goes over the internet.")
            }

            Section {
                if let live = model.liveNote {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(live.from), updating live").font(.caption).foregroundStyle(.secondary)
                            Text(live.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(model.noteHidden ? "Show in Notch" : "Hide in Notch") {
                            model.setNoteHidden(!model.noteHidden)
                        }
                    }
                } else {
                    Text(model.helpers > 0
                         ? "Nothing right now. Whatever your helper types appears here and next to your script as they type."
                         : "When a helper types a note, it appears here and next to your script as they type.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Note on screen")
            }

            if !model.notes.isEmpty {
                Section {
                    ForEach(model.notes) { note in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(note.from), \(note.date.formatted(date: .omitted, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(note.text)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Button("Show") { model.resurface(note) }
                        }
                    }
                } header: {
                    HStack {
                        Text("Earlier notes")
                        Spacer()
                        Button("Clear") { model.clearNotes() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func qrImage(_ string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - Settings tab

struct SettingsTab: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject var ui: WindowState

    var body: some View {
        VStack(spacing: 0) {
            PrompterPreview(model: model)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            Divider()
            settingsForm
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                           label: String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: step).frame(maxWidth: 260)
                Text(label).monospacedDigit().frame(width: 64, alignment: .trailing)
            }
        }
    }

    private var settingsForm: some View {
        Form {
            Section {
                LabeledContent("Speed") {
                    HStack {
                        Slider(value: $model.wpm, in: 60...240, step: 5)
                            .frame(maxWidth: 260)
                        Text("\(Int(model.wpm)) wpm")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                }
                LabeledContent("Pace test") {
                    Button(model.paceTested ? "Take Again…" : "Take Pace Test…") { ui.showPaceTest = true }
                }
            } header: {
                Text("Reading pace")
            } footer: {
                Text("Most people read aloud at 130 to 160 words per minute. ⌃⌥← and ⌃⌥→ change it while you read.")
            }

            Section {
                Picker("Mode", selection: $model.mode) {
                    Text("Automatic").tag(ScrollMode.steady)
                    Text("AI listening (beta)").tag(ScrollMode.voice)
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("Scrolling")
            } footer: {
                Text(modeHelp)
            }

            Section("Text") {
                Picker("Font", selection: $model.fontStyle) {
                    ForEach(FontStyle.allCases) { style in
                        Text(style.title).font(.system(.body, design: style.design)).tag(style)
                    }
                }
                Picker("Weight", selection: $model.textWeight) {
                    ForEach(TextWeight.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                sliderRow("Size", value: Binding(get: { Double(model.fontSize) }, set: { model.setFontSize(CGFloat($0)) }),
                          in: 14...40, step: 1, label: "\(Int(model.fontSize)) pt")
                sliderRow("Line spacing", value: $model.lineSpacing, in: 1.1...1.8, step: 0.05,
                          label: String(format: "%.2f×", model.lineSpacing))
            }

            Section("Prompter") {
                sliderRow("Width", value: Binding(get: { Double(model.panelWidth) }, set: { model.setPanelWidth(CGFloat($0)) }),
                          in: 400...960, step: 20, label: "\(Int(model.panelWidth)) pt")
                Stepper("Lines shown: \(model.visibleLines)",
                        value: Binding(get: { model.visibleLines }, set: { model.setVisibleLines($0) }), in: 2...6)
                Toggle("Count down 3, 2, 1 before scrolling", isOn: $model.countdownEnabled)
                Toggle("Hide from screen sharing and recordings", isOn: $model.hideFromCapture)
                Toggle("Make it smaller while a helper is connected", isOn: $model.shrinkForHelper)
            }

            Section {
                Toggle("Glow around the prompter", isOn: $model.glowEnabled)
                if model.glowEnabled {
                    LabeledContent("Color") {
                        HStack(spacing: 10) {
                            ForEach(GlowColor.allCases) { c in
                                Button { model.glowColor = c } label: {
                                    Circle()
                                        .fill(c.color)
                                        .frame(width: 18, height: 18)
                                        .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                                        .padding(3)
                                        .overlay(Circle().stroke(Color.accentColor, lineWidth: model.glowColor == c ? 2 : 0))
                                }
                                .buttonStyle(.plain)
                                .help(c.title)
                                .accessibilityLabel(c.title)
                            }
                        }
                    }
                    sliderRow("Strength", value: $model.glowStrength, in: 0.2...1, step: 0.05,
                              label: "\(Int(model.glowStrength * 100))%")
                }
            } header: {
                Text("Glow")
            } footer: {
                Text("Shows while you're reading. With AI listening it gets brighter when you talk.")
            }

            Section("Keyboard shortcuts (work in any app)") {
                ForEach([
                    ("Start or pause", "⌃⌥Space"),
                    ("Back to the top", "⌃⌥R"),
                    ("Previous or next line", "⌃⌥↑  ⌃⌥↓"),
                    ("Slower or faster", "⌃⌥←  ⌃⌥→"),
                    ("Hide helper notes", "⌃⌥X"),
                    ("Hide or show the prompter", "⌃⌥H"),
                    ("Open this window", "⌃⌥E"),
                ], id: \.0) { action, keys in
                    LabeledContent(action) { Text(keys).monospaced() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var modeHelp: String {
        switch model.mode {
        case .steady:
            return "Scrolls at the speed above whether you're talking or not. ⌃⌥Space pauses it. The microphone isn't used."
        case .voice:
            return "Uses Apple's speech recognition on this Mac to follow your words. Works best in a quiet room and can lose its place with names or jargon."
        }
    }
}

// MARK: - Pace test

struct PaceTestView: View {
    let onSave: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable { case intro, reading, result }
    @State private var phase: Phase = .intro
    @State private var started = Date()
    @State private var measured = 0
    @State private var chosen: Double = 140

    static let passage = """
    Good morning, and thanks for joining. I want to walk you through three changes we made this quarter. \
    First, we write things down before we present them, because a clear page makes for a clear talk. \
    Second, we slow down for the parts people will remember later: the numbers, the names and the dates. \
    And third, we look up. People trust you a little more when you look at them, which is why this app sits \
    right under your camera. That's the plan. Let's get started.
    """
    static let wordCount = passage.split(whereSeparator: \.isWhitespace).count

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch phase {
            case .intro:
                Text("Pace test").font(.title2.weight(.semibold))
                Text("Press Begin and read the passage out loud right away, at the speed you'd use on a call. Press Done when you finish. Cue works out your words per minute and scrolls at that speed.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Begin") {
                        started = Date()
                        phase = .reading
                    }
                    .keyboardShortcut(.defaultAction)
                }

            case .reading:
                HStack {
                    Text("Read this out loud").font(.headline)
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                        let s = ctx.date.timeIntervalSince(started)
                        Text(String(format: "%d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Text(Self.passage)
                    .font(.system(size: 18))
                    .lineSpacing(6)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                Spacer(minLength: 0)
                HStack {
                    Button("Start Over") { started = Date(); phase = .reading }
                    Spacer()
                    Button("Done") { finish() }
                        .keyboardShortcut(.space, modifiers: [])
                        .buttonStyle(.borderedProminent)
                }
                Text("Space also works.").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)

            case .result:
                Text("You read at \(measured) words per minute").font(.title2.weight(.semibold))
                Text(verdict)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LabeledContent("Scroll speed") {
                    HStack {
                        Slider(value: $chosen, in: 60...240, step: 5).frame(width: 240)
                        Text("\(Int(chosen)) wpm").monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                }
                Text("Reading from the notch can feel a bit faster than reading off a page. Knock off 5 or 10 if it does. You can change this later in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Button("Try Again") { started = Date(); phase = .reading }
                    Spacer()
                    Button("Use \(Int(chosen)) wpm") {
                        onSave(Int(chosen))
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 560, height: 420)
    }

    private var verdict: String {
        switch measured {
        case ..<115: return "That's on the slow, careful side, which suits big rooms and detailed explanations."
        case 115..<165: return "That's a normal conversational speed. It should feel natural on calls."
        default: return "That's quick. If you stumble while reading, bring the speed down a little."
        }
    }

    private func finish() {
        let minutes = max(Date().timeIntervalSince(started), 5) / 60
        measured = min(240, max(60, Int((Double(Self.wordCount) / minutes).rounded())))
        chosen = (Double(measured) / 5).rounded() * 5
        phase = .result
    }
}
