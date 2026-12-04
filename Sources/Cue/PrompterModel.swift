import AppKit
import SwiftUI

enum ScrollMode: String, CaseIterable, Identifiable {
    case steady   // Automatic: scrolls at the speed you set, talking or not
    case voice    // AI listening: follows the words you say

    var id: String { rawValue }
    var title: String {
        switch self {
        case .steady: return "Automatic"
        case .voice: return "AI listening"
        }
    }
}

/// Typeface for the prompter text.
enum FontStyle: String, CaseIterable, Identifiable {
    case standard, rounded, serif, mono
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "Default"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .mono: return "Monospaced"
        }
    }
    var design: Font.Design {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
    var nsDesign: NSFontDescriptor.SystemDesign {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
}

enum TextWeight: String, CaseIterable, Identifiable {
    case regular, medium, semibold, bold
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var weight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
    var nsWeight: NSFont.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

enum GlowColor: String, CaseIterable, Identifiable {
    case white, blue, green, purple, pink
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .white: return .white
        case .blue: return Color(red: 0.35, green: 0.62, blue: 1)
        case .green: return Color(red: 0.35, green: 0.9, blue: 0.6)
        case .purple: return Color(red: 0.7, green: 0.5, blue: 1)
        case .pink: return Color(red: 1, green: 0.5, blue: 0.75)
        }
    }
}

struct HelperNote: Identifiable, Equatable {
    let id = UUID()
    var from: String
    var text: String
    var date: Date
}

struct NotchGeometry: Equatable {
    var width: CGFloat = 0
    var height: CGFloat = 24
    var hasNotch = false

    /// Prefers the built-in screen with a notch, since that is where the camera is.
    static func detect() -> (NSScreen?, NotchGeometry) {
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        guard let screen else { return (nil, NotchGeometry()) }
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return (screen, NotchGeometry(width: max(0, right.minX - left.maxX),
                                          height: screen.safeAreaInsets.top, hasNotch: true))
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return (screen, NotchGeometry(width: 0, height: max(menuBar, NSStatusBar.system.thickness), hasNotch: false))
    }
}

/// The smoothed scroll position of the prompter, in lines. Kept apart from the model
/// because it changes every frame and only the script lines need to redraw.
@MainActor
final class Playhead: ObservableObject {
    @Published var line: Double = 0
}

@MainActor
final class PrompterModel: ObservableObject {
    enum Layout {
        static let hPad: CGFloat = 20
        static let topGap: CGFloat = 8
        static let statusRow: CGFloat = 16
        static let bottomPad: CGFloat = 8
        static let glow: CGFloat = 28          // room around the panel for the glow to spill into
        static let noteColumn: CGFloat = 230
        static let compactNoteColumn: CGFloat = 210
    }

    let playhead = Playhead()

    @Published private(set) var scriptText = ""
    @Published private(set) var words: [String] = []
    @Published private(set) var lines: [Range<Int>] = []
    @Published private(set) var position = 0
    @Published private(set) var notch = NotchGeometry()
    @Published private(set) var layoutVersion = 0
    @Published private(set) var paceWPM = 0
    @Published var isRunning = false
    @Published var speaking = false
    @Published var message: String?
    @Published var countdown: Int?
    @Published var helpers = 0 {
        didSet { if (oldValue > 0) != (helpers > 0) { rewrap() } }
    }
    @Published var prompterVisible = true
    /// What the helper is typing right now. It updates live and shows beside the script.
    @Published private(set) var liveNote: HelperNote?
    /// Earlier notes, newest first.
    @Published private(set) var notes: [HelperNote] = []
    @Published private(set) var noteHidden = false

    // Settings, saved as you change them.
    @Published var mode: ScrollMode { didSet { save(mode.rawValue, "mode") } }
    @Published var wpm: Double { didSet { save(wpm, "wpm") } }
    @Published var paceTested: Bool { didSet { save(paceTested, "paceTested") } }
    @Published var glowEnabled: Bool { didSet { save(glowEnabled, "glowEnabled") } }
    @Published var glowColor: GlowColor { didSet { save(glowColor.rawValue, "glowColor") } }
    @Published var glowStrength: Double { didSet { save(glowStrength, "glowStrength") } }
    @Published var fontStyle: FontStyle { didSet { save(fontStyle.rawValue, "fontStyle"); rewrap() } }
    @Published var textWeight: TextWeight { didSet { save(textWeight.rawValue, "textWeight"); rewrap() } }
    @Published var lineSpacing: Double { didSet { save(lineSpacing, "lineSpacing"); layoutVersion += 1 } }
    @Published var countdownEnabled: Bool { didSet { save(countdownEnabled, "countdownEnabled") } }
    @Published var hideFromCapture: Bool { didSet { save(hideFromCapture, "hideFromCapture") } }
    @Published var shrinkForHelper: Bool { didSet { save(shrinkForHelper, "shrinkForHelper"); rewrap() } }
    @Published private(set) var fontSize: CGFloat
    @Published private(set) var panelWidth: CGFloat
    @Published private(set) var visibleLines: Int

    private(set) var norms: [String] = []
    private var compact: [Int] = []          // word indices that have a speakable form
    private var compactNorms: [String] = []
    private var paragraphStarts = Set<Int>()
    private var wordPos: Double = 0          // fractional reading position, for smooth steady scrolling
    private var paceSamples: [(Date, Int)] = []
    private var noiseFloor: Float = 0.2
    private var lastVoice = Date.distantPast
    private let defaults = UserDefaults.standard

    init() {
        let d = UserDefaults.standard
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        func num(_ key: String, _ fallback: Double) -> Double { d.double(forKey: key) > 0 ? d.double(forKey: key) : fallback }

        mode = ScrollMode(rawValue: d.string(forKey: "mode") ?? "") ?? .steady
        wpm = num("wpm", num("autoWPM", 140))
        paceTested = bool("paceTested", false)
        glowEnabled = bool("glowEnabled", false)
        glowColor = GlowColor(rawValue: d.string(forKey: "glowColor") ?? "") ?? .white
        glowStrength = num("glowStrength", 0.6)
        fontStyle = FontStyle(rawValue: d.string(forKey: "fontStyle") ?? "") ?? .standard
        textWeight = TextWeight(rawValue: d.string(forKey: "textWeight") ?? "") ?? .semibold
        lineSpacing = num("lineSpacing", 1.32)
        countdownEnabled = bool("countdownEnabled", false)
        hideFromCapture = bool("hideFromCapture", true)
        shrinkForHelper = bool("shrinkForHelper", true)
        fontSize = num("fontSize", 20)
        panelWidth = num("panelWidth", 560)
        visibleLines = Int(num("visibleLines", 3))
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    // MARK: Layout

    /// While a helper is connected the script column gets smaller to make room for their notes.
    var helperLayout: Bool { shrinkForHelper && helpers > 0 }
    var textSize: CGFloat { helperLayout ? (fontSize * 0.85).rounded() : fontSize }
    var scriptWidth: CGFloat { helperLayout ? max(360, (panelWidth * 0.72).rounded()) : panelWidth }
    var noteShowing: Bool { liveNote != nil && !noteHidden }

    var lineHeight: CGFloat { ceil(textSize * lineSpacing) }

    func prompterFont(size: CGFloat) -> Font { .system(size: size, weight: textWeight.weight, design: fontStyle.design) }

    func prompterNSFont(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: textWeight.nsWeight)
        guard let descriptor = base.fontDescriptor.withDesign(fontStyle.nsDesign) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    /// Breaks words into lines that fit `maxWidth`. A paragraph always starts a new line.
    func wrap(_ words: [String], paragraphStarts: Set<Int>, size: CGFloat, maxWidth: CGFloat) -> [Range<Int>] {
        let attrs: [NSAttributedString.Key: Any] = [.font: prompterNSFont(size: size)]
        let space = (" " as NSString).size(withAttributes: attrs).width
        var result: [Range<Int>] = []
        var start = 0
        var x: CGFloat = 0
        for i in words.indices {
            let ww = (words[i] as NSString).size(withAttributes: attrs).width
            if i > start && (paragraphStarts.contains(i) || x + space + ww > maxWidth) {
                result.append(start..<i)
                start = i
                x = ww
            } else {
                x += (i > start ? space : 0) + ww
            }
        }
        if start < words.count { result.append(start..<words.count) }
        return result
    }
    var textAreaHeight: CGFloat { lineHeight * CGFloat(visibleLines) }
    var noteColumnWidth: CGFloat {
        guard noteShowing else { return 0 }
        return helperLayout ? Layout.compactNoteColumn : Layout.noteColumn
    }
    var shapeWidth: CGFloat { scriptWidth + noteColumnWidth }
    var panelHeight: CGFloat {
        notch.height + Layout.topGap + textAreaHeight + Layout.statusRow + Layout.bottomPad
    }
    var currentLine: Int { lineIndex(ofWord: position) }
    var progress: Double { words.isEmpty ? 0 : Double(position) / Double(words.count) }
    var isFinished: Bool { !words.isEmpty && position >= words.count }
    var usesMic: Bool { mode == .voice }

    func lineIndex(ofWord w: Int) -> Int {
        guard !lines.isEmpty, !words.isEmpty else { return 0 }
        let target = min(max(0, w), words.count - 1)
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].lowerBound <= target { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Fractional line for a fractional word position, so automatic mode can glide between lines.
    private func continuousLine(_ w: Double) -> Double {
        guard !lines.isEmpty else { return 0 }
        let li = lineIndex(ofWord: Int(w))
        let r = lines[li]
        let frac = (w - Double(r.lowerBound)) / Double(max(1, r.count))
        return Double(li) + min(1, max(0, frac))
    }

    func setNotch(_ g: NotchGeometry) {
        guard g != notch else { return }
        notch = g
        layoutVersion += 1
    }

    func setFontSize(_ size: CGFloat) {
        fontSize = min(40, max(14, size.rounded()))
        save(fontSize, "fontSize")
        rewrap()
    }

    func setPanelWidth(_ width: CGFloat) {
        panelWidth = min(960, max(400, width.rounded()))
        save(panelWidth, "panelWidth")
        rewrap()
    }

    func setVisibleLines(_ n: Int) {
        visibleLines = min(6, max(2, n))
        save(visibleLines, "visibleLines")
        layoutVersion += 1
    }

    func adjustSpeed(by delta: Double) {
        wpm = min(240, max(60, (wpm + delta).rounded()))
    }

    // MARK: Script

    /// Loads a script. `position` is where to resume; nil keeps the current place (clamped).
    func setScript(_ text: String, position newPosition: Int? = nil) {
        guard text != scriptText || newPosition != nil else { return }
        scriptText = text
        rebuild()
        if let newPosition {
            setPosition(newPosition)
            playhead.line = Double(currentLine)
        } else {
            setPosition(min(position, words.count))
        }
    }

    /// Distinctive words help the recognizer with names and jargon.
    var contextualWords: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for w in words {
            let clean = w.trimmingCharacters(in: .punctuationCharacters)
            guard clean.count >= 6 || (clean.first?.isUppercase ?? false && clean.count >= 3) else { continue }
            if seen.insert(clean.lowercased()).inserted { out.append(clean) }
            if out.count == 100 { break }
        }
        return out
    }

    func attributed(line i: Int, current: Int) -> AttributedString {
        typealias FG = AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute
        var out = AttributedString()
        guard lines.indices.contains(i) else { return out }
        let ahead = i > current
        for idx in lines[i] {
            if idx > lines[i].lowerBound { out += AttributedString(" ") }
            var piece = AttributedString(words[idx])
            if idx < position {
                piece[FG.self] = Notch.read
            } else if idx == position {
                piece[FG.self] = Notch.current
            } else {
                piece[FG.self] = ahead ? Notch.later : Notch.upcoming
            }
            out += piece
        }
        return out
    }

    private func rebuild() {
        var w: [String] = []
        var starts = Set<Int>()
        for paragraph in scriptText.components(separatedBy: .newlines) {
            let tokens = paragraph.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard !tokens.isEmpty else { continue }
            starts.insert(w.count)
            w.append(contentsOf: tokens)
        }
        words = w
        paragraphStarts = starts
        norms = w.map(Matcher.normalize)
        compact = norms.indices.filter { !norms[$0].isEmpty }
        compactNorms = compact.map { norms[$0] }
        rewrap()
    }

    private func rewrap() {
        lines = wrap(words, paragraphStarts: paragraphStarts, size: textSize, maxWidth: scriptWidth - 2 * Layout.hPad - 4)
        layoutVersion += 1
    }

    // MARK: Position

    func setPosition(_ p: Int) {
        wordPos = Double(max(0, min(p, words.count)))
        commit(Int(wordPos))
    }

    private func commit(_ p: Int) {
        guard p != position else { return }
        position = p
        let now = Date()
        paceSamples.append((now, p))
        paceSamples.removeAll { now.timeIntervalSince($0.0) > 10 }
        if let first = paceSamples.first, now.timeIntervalSince(first.0) >= 3, p > first.1 {
            paceWPM = Int(Double(p - first.1) / now.timeIntervalSince(first.0) * 60)
        }
        if isFinished { isRunning = false }
    }

    func jump(toLine i: Int) {
        guard lines.indices.contains(i) else { return }
        paceSamples.removeAll()
        setPosition(lines[i].lowerBound)
    }

    /// A helper scrolled their copy of the script to this word.
    func seek(toWord w: Int) {
        paceSamples.removeAll()
        setPosition(w)
    }

    func moveLines(by delta: Int) { jump(toLine: max(0, min(lines.count - 1, currentLine + delta))) }

    func restart() {
        paceSamples.removeAll()
        paceWPM = 0
        setPosition(0)
    }

    /// Called every frame: advances steady mode and eases the playhead toward where it should be.
    func tick(dt: Double) {
        if isRunning, mode == .steady {
            wordPos = min(Double(words.count), wordPos + wpm / 60 * dt)
            commit(Int(wordPos))
        }
        // While reading in steady mode it glides continuously, with the reading line a little below
        // the top edge. Paused, it rests on whole lines so no half line peeks out at the bottom.
        let target = mode == .steady && (isRunning || countdown != nil)
            ? max(0, continuousLine(wordPos) - 0.3)
            : Double(currentLine)
        let diff = target - playhead.line
        guard abs(diff) > 0.0005 else { return }
        if mode == .steady && isRunning && abs(diff) < 0.5 {
            playhead.line = target
        } else {
            playhead.line += diff * min(1, dt * 9)
        }
    }

    // MARK: Helper notes

    /// Called as the helper types. Empty text clears the note and files it under earlier notes.
    func setLiveNote(_ text: String, from: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? "Helper" : String(trimmedName.prefix(24))
        if body.isEmpty {
            guard liveNote != nil else { return }
            archiveLiveNote()
            liveNote = nil
            layoutVersion += 1
        } else if var note = liveNote {
            note.text = body
            note.from = name
            note.date = Date()
            liveNote = note
        } else {
            liveNote = HelperNote(from: name, text: body, date: Date())
            noteHidden = false
            layoutVersion += 1
        }
    }

    private func archiveLiveNote() {
        guard let note = liveNote else { return }
        notes.insert(note, at: 0)
        if notes.count > 100 { notes.removeLast(notes.count - 100) }
    }

    func setNoteHidden(_ hidden: Bool) {
        guard hidden != noteHidden else { return }
        noteHidden = hidden
        layoutVersion += 1
    }

    /// Puts an earlier note back beside the script.
    func resurface(_ note: HelperNote) {
        archiveLiveNote()
        notes.removeAll { $0.id == note.id }
        liveNote = note
        noteHidden = false
        layoutVersion += 1
    }

    func clearNotes() {
        liveNote = nil
        notes.removeAll()
        noteHidden = false
        layoutVersion += 1
    }

    private func lineText(_ i: Int) -> String {
        guard lines.indices.contains(i) else { return "" }
        return lines[i].map { words[$0] }.joined(separator: " ")
    }

    /// What a connected helper sees.
    var remoteState: [String: Any] {
        let line = currentLine
        let wordInLine = lines.indices.contains(line) ? max(0, position - lines[line].lowerBound) : 0
        return [
            "running": isRunning,
            "countdown": countdown ?? 0,
            "mode": mode.rawValue,
            "wpm": Int(wpm),
            "position": position,
            "total": words.count,
            "progress": progress,
            "line": lineText(line),
            "wordInLine": wordInLine,
            "next": lineText(line + 1),
            "pace": paceWPM,
            "speaking": speaking,
            "note": noteShowing ? (liveNote?.text ?? "") : "",
            "helpers": helpers,
        ]
    }

    // MARK: Inputs

    func ingest(spoken: [String]) {
        guard isRunning, mode == .voice, !compact.isEmpty else { return }
        let tail = spoken.suffix(8).map(Matcher.normalize).filter { !$0.isEmpty }
        guard !tail.isEmpty else { return }
        let cursor = compact.firstIndex(where: { $0 >= position }) ?? compact.count
        if let j = Matcher.locate(spoken: tail, script: compactNorms, cursor: cursor) {
            setPosition(compact[j] + 1)
        }
    }

    /// Voice activity from the mic level, with a noise floor that adapts to the room.
    func updateLevel(_ level: Float) {
        if level < noiseFloor {
            noiseFloor = noiseFloor * 0.9 + level * 0.1
        } else {
            noiseFloor += 0.0008
        }
        if level > max(noiseFloor + 0.15, 0.3) { lastVoice = Date() }
        let nowSpeaking = Date().timeIntervalSince(lastVoice) < 0.8
        if nowSpeaking != speaking { speaking = nowSpeaking }
    }

    static let sampleScript = """
    Hi, this is Cue. It sits in your notch, right under the camera, so you can read and still look at the person you're talking to.

    Press Control Option Space to start. The text scrolls at the speed you set. Control Option left and right arrows make it slower or faster.

    To set your speed, take the pace test in Settings. If you'd rather have Cue follow your words, turn on AI listening there.

    Someone else can join from their phone with a session code and send you notes. Notes show up in a column to the right of this text.
    """
}
