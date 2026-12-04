import SwiftUI

/// Smoothed mic level that drives the glow. Kept apart from the model so only the glow redraws.
@MainActor
final class LevelMeter: ObservableObject {
    @Published private(set) var level: Float = 0

    func update(raw: Float, speaking: Bool) {
        let target = speaking ? max(0, min(1, (raw - 0.25) / 0.45)) : 0
        let k: Float = target > level ? 0.45 : 0.06
        level += (target - level) * k
    }

    func reset() { level = 0 }
}

/// Black shape that continues the physical notch down into a wider reading area.
/// `tabCenter` is measured from the shape's left edge, so the body can grow to one side.
struct NotchShape: Shape {
    var tabWidth: CGFloat
    var tabHeight: CGFloat
    var tabCenter: CGFloat?
    var fillet: CGFloat = 8
    var topCorner: CGFloat = 12
    var bottomCorner: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let top = tabHeight
        let cx = rect.minX + (tabCenter ?? rect.width / 2)
        let tl = cx - tabWidth / 2
        let tr = cx + tabWidth / 2

        if tabWidth > 0 {
            p.move(to: CGPoint(x: tl, y: 0))
            p.addLine(to: CGPoint(x: tr, y: 0))
            p.addLine(to: CGPoint(x: tr, y: top - fillet))
            p.addQuadCurve(to: CGPoint(x: tr + fillet, y: top), control: CGPoint(x: tr, y: top))
        } else {
            p.move(to: CGPoint(x: cx, y: top))
        }
        p.addLine(to: CGPoint(x: rect.maxX - topCorner, y: top))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: top + topCorner), control: CGPoint(x: rect.maxX, y: top))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomCorner))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - bottomCorner, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + bottomCorner, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - bottomCorner), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: top + topCorner))
        p.addQuadCurve(to: CGPoint(x: rect.minX + topCorner, y: top), control: CGPoint(x: rect.minX, y: top))
        if tabWidth > 0 {
            p.addLine(to: CGPoint(x: tl - fillet, y: top))
            p.addQuadCurve(to: CGPoint(x: tl, y: top - fillet), control: CGPoint(x: tl, y: top))
        }
        p.closeSubpath()
        return p
    }
}

/// An optional soft rim while reading. Off by default. With AI listening it brightens as you speak.
struct GlowLayer: View {
    let shape: NotchShape
    let active: Bool
    var color: Color = .white
    var strength: Double = 0.6
    @ObservedObject var meter: LevelMeter

    var body: some View {
        let level = strength * (0.75 + 0.25 * Double(meter.level))
        shape.stroke(color.opacity(0.9), lineWidth: 6)
            .blur(radius: 14)
            .opacity(active ? level : 0)
            .animation(.easeOut(duration: 0.3), value: active)
            .allowsHitTesting(false)
    }
}

struct LevelBars: View {
    @ObservedObject var meter: LevelMeter
    let active: Bool
    private let heights: [CGFloat] = [0.55, 1, 0.75, 0.4]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(heights.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(active ? 0.7 : 0.3))
                    .frame(width: 2, height: active ? max(2, 10 * heights[i] * CGFloat(0.25 + meter.level * 0.75)) : 2)
            }
        }
        .frame(width: 14, height: 10)
        .animation(.easeOut(duration: 0.12), value: meter.level)
    }
}

struct PrompterView: View {
    @ObservedObject var model: PrompterModel
    let meter: LevelMeter
    var onToggle: () -> Void
    var onRestart: () -> Void
    var onOpen: () -> Void
    var onHide: () -> Void
    @State private var hovering = false

    private var shape: NotchShape {
        NotchShape(tabWidth: model.notch.hasNotch ? model.notch.width : 0,
                   tabHeight: model.notch.height,
                   tabCenter: model.scriptWidth / 2)
    }

    var body: some View {
        let showingNotes = model.noteColumnWidth > 0
        ZStack(alignment: .topLeading) {
            GlowLayer(shape: shape,
                      active: model.glowEnabled && (model.isRunning || model.countdown != nil),
                      color: model.glowColor.color,
                      strength: model.glowStrength,
                      meter: meter)
            shape.fill(Color.black)

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: model.notch.height + PrompterModel.Layout.topGap)
                    ZStack {
                        ScriptLines(model: model, playhead: model.playhead)
                        if let c = model.countdown { CountdownView(value: c) }
                    }
                    .frame(height: model.textAreaHeight)
                    .padding(.horizontal, PrompterModel.Layout.hPad)
                    statusRow
                        .frame(height: PrompterModel.Layout.statusRow)
                        .padding(.horizontal, PrompterModel.Layout.hPad)
                        .padding(.bottom, PrompterModel.Layout.bottomPad)
                }
                .frame(width: model.scriptWidth)
                .overlay(alignment: .topTrailing) {
                    CloseButton(action: onHide)
                        .padding(.top, model.notch.height + 4)
                        .padding(.trailing, 4)
                }

                if showingNotes, let note = model.liveNote {
                    NotesColumn(note: note, earlier: model.notes.count, topInset: model.notch.height)
                        .frame(width: model.noteColumnWidth)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .clipShape(shape)
        }
        .frame(width: model.shapeWidth, height: model.panelHeight, alignment: .topLeading)
        .padding(.horizontal, PrompterModel.Layout.glow)
        .padding(.bottom, PrompterModel.Layout.glow)
        .animation(.spring(duration: 0.3), value: model.countdown)
        .animation(.easeOut(duration: 0.2), value: model.liveNote?.id)
        .animation(.easeOut(duration: 0.25), value: model.helperLayout)
        .onHover { hovering = $0 }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if model.message != nil {
                Circle().fill(Color.red).frame(width: 6, height: 6)
            } else {
                LevelBars(meter: meter, active: model.isRunning && model.usesMic)
            }
            Text(statusText)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(model.message == nil ? Notch.secondary : Color.red)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.helpers > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "person.2.fill")
                    Text("\(model.helpers)")
                }
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Notch.secondary)
            }
            if hovering {
                controlButton("backward.end.fill", action: onRestart)
                controlButton(model.isRunning ? "pause.fill" : "play.fill", action: onToggle)
                controlButton("macwindow", action: onOpen)
            } else {
                ProgressCapsule(progress: model.progress)
            }
        }
    }

    private func controlButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 20, height: 16)
                .background(Color.white.opacity(0.08), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var statusText: String {
        if let m = model.message { return m }
        if model.countdown != nil { return "Get ready" }
        if model.isFinished { return "End of script · ⌃⌥R to go back to the top" }
        guard model.isRunning else { return "Paused · ⌃⌥Space to start" }
        switch model.mode {
        case .steady:
            return "Automatic · \(Int(model.wpm)) wpm · ⌃⌥← → to change"
        case .voice:
            return "AI listening" + (model.paceWPM > 0 ? " · \(model.paceWPM) wpm" : "")
        }
    }
}

/// Only the lines near the playhead are drawn, offset by the fractional scroll position.
struct ScriptLines: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject var playhead: Playhead

    var body: some View {
        let lh = model.lineHeight
        let top = max(0, playhead.line)
        let base = Int(top.rounded(.down))
        let first = max(0, base - 1)
        let last = min(model.lines.count - 1, base + model.visibleLines + 1)
        let current = model.currentLine

        VStack(alignment: .leading, spacing: 0) {
            if first <= last {
                ForEach(first...last, id: \.self) { i in
                    Text(model.attributed(line: i, current: current))
                        .font(model.prompterFont(size: model.textSize))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: lh)
                        .contentShape(Rectangle())
                        .onTapGesture { model.jump(toLine: i) }
                }
            }
        }
        .offset(y: -CGFloat(top - Double(first)) * lh)
        .frame(height: model.textAreaHeight, alignment: .top)
        .clipped()
        .mask(EdgeFade(lines: model.visibleLines))
    }
}

/// Fades the partial lines that peek in at the top and bottom while the text scrolls,
/// and leaves the whole lines in between alone.
struct EdgeFade: View {
    let lines: Int

    var body: some View {
        let edge = 0.35 / Double(max(1, lines))
        LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: edge),
            .init(color: .black, location: 1 - edge),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

struct NotesColumn: View {
    let note: HelperNote
    let earlier: Int
    let topInset: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.15))
                .frame(width: 1)
                .padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(note.from.uppercased()).tracking(1.1)
                    Text(note.date, style: .time).opacity(0.6)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Notch.secondary)
                .lineLimit(1)
                // Follows the end of the note as the helper keeps typing.
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        Text(note.text)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("end")
                    }
                    .onChange(of: note.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
                HStack {
                    if earlier > 0 { Text("\(earlier) earlier") }
                    Spacer(minLength: 0)
                    Text("⌃⌥X to hide")
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.4))
                .lineLimit(1)
            }
            .padding(.leading, 14)
            .padding(.trailing, 18)
            .padding(.top, topInset + PrompterModel.Layout.topGap)
            .padding(.bottom, PrompterModel.Layout.bottomPad)
        }
    }
}

/// Hides the prompter. Always visible but faint, so it's easy to find and doesn't distract.
struct CloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.white.opacity(hovering ? 0.9 : 0.35))
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.18 : 0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Hide the prompter (⌃⌥H brings it back)")
    }
}

struct ProgressCapsule: View {
    let progress: Double

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.12))
            Capsule()
                .fill(Color.white.opacity(0.6))
                .frame(width: max(3, 44 * progress))
        }
        .frame(width: 44, height: 3)
        .animation(.easeOut(duration: 0.3), value: progress)
    }
}

struct CountdownView: View {
    let value: Int

    var body: some View {
        ZStack {
            Color.black
            Text("\(value)")
                .font(.system(size: 40, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white)
                .id(value)
                .transition(.scale(scale: 1.6).combined(with: .opacity))
        }
    }
}
