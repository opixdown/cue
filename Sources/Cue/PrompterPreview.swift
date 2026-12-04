import SwiftUI

/// A running copy of the prompter for the Settings tab. It loops a short sample at the current speed
/// and picks up every look setting as soon as it changes.
struct PrompterPreview: View {
    @ObservedObject var model: PrompterModel
    @StateObject private var meter = LevelMeter()
    @State private var available: CGFloat = 600
    @State private var startedAt = Date()

    static let sample = """
    This is how your script will look in the notch. The line you're reading stays bright and the words \
    you've already read fade out.
    Change the font, size or glow below and this preview updates straight away. It scrolls at your \
    current speed, so you can tell whether it's comfortable before you go on a call.
    """

    private static let paragraphs = sample.components(separatedBy: .newlines)
    private static let words: [String] = paragraphs.flatMap { $0.split(separator: " ").map(String.init) }
    private static let starts: Set<Int> = {
        var set = Set<Int>(), n = 0
        for p in paragraphs { set.insert(n); n += p.split(separator: " ").count }
        return set
    }()

    private let pad = PrompterModel.Layout.glow

    var body: some View {
        let size = model.fontSize
        let width = model.panelWidth
        let lineHeight = ceil(size * model.lineSpacing)
        let lines = model.wrap(Self.words, paragraphStarts: Self.starts, size: size,
                               maxWidth: width - 2 * PrompterModel.Layout.hPad - 4)
        let tab = model.notch.hasNotch ? model.notch : NotchGeometry(width: 185, height: 32, hasNotch: true)
        let textHeight = lineHeight * CGFloat(model.visibleLines)
        let height = tab.height + PrompterModel.Layout.topGap + textHeight
            + PrompterModel.Layout.statusRow + PrompterModel.Layout.bottomPad
        let fullWidth = width + 2 * pad
        let fullHeight = height + pad
        let scale = min(1, max(0.3, (available - 24) / fullWidth))
        let shape = NotchShape(tabWidth: tab.width, tabHeight: tab.height)

        ZStack(alignment: .topLeading) {
            GlowLayer(shape: shape, active: model.glowEnabled, color: model.glowColor.color,
                      strength: model.glowStrength, meter: meter)
            shape.fill(Color.black)
            VStack(spacing: 0) {
                Color.clear.frame(height: tab.height + PrompterModel.Layout.topGap)
                TimelineView(.animation) { context in
                    lineStack(lines: lines, lineHeight: lineHeight, textHeight: textHeight, at: context.date)
                }
                .frame(height: textHeight)
                .padding(.horizontal, PrompterModel.Layout.hPad)
                HStack {
                    Text("Preview · \(Int(model.wpm)) wpm")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(Notch.secondary)
                    Spacer()
                }
                .frame(height: PrompterModel.Layout.statusRow)
                .padding(.horizontal, PrompterModel.Layout.hPad)
                .padding(.bottom, PrompterModel.Layout.bottomPad)
            }
            .clipShape(shape)
        }
        .frame(width: width, height: height)
        .padding(.horizontal, pad)
        .padding(.bottom, pad)
        .scaleEffect(scale, anchor: .top)
        .frame(width: fullWidth * scale, height: fullHeight * scale, alignment: .top)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { available = g.size.width }
                .onChange(of: g.size.width) { _, w in available = w }
        })
        .animation(.easeOut(duration: 0.2), value: model.glowEnabled)
        .accessibilityLabel("Live preview of the prompter")
    }

    private func lineStack(lines: [Range<Int>], lineHeight: CGFloat, textHeight: CGFloat, at date: Date) -> some View {
        let words = Self.words
        // Loop: read through the sample, hold on the last line for a moment, then start again.
        let loopWords = Double(words.count + 8)
        let elapsed = date.timeIntervalSince(startedAt)
        let pos = (elapsed * model.wpm / 60).truncatingRemainder(dividingBy: loopWords)
        let position = min(Int(pos), words.count)
        let li = lines.lastIndex { $0.lowerBound <= min(position, words.count - 1) } ?? 0
        let r = lines[li]
        let frac = min(1, max(0, (pos - Double(r.lowerBound)) / Double(max(1, r.count))))
        let lastTop = Double(max(0, lines.count - model.visibleLines))
        let top = min(lastTop, max(0, Double(li) + frac - 0.3))
        let first = max(0, Int(top) - 1)
        let last = min(lines.count - 1, Int(top) + model.visibleLines + 1)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(first...last, id: \.self) { i in
                Text(attributed(lines[i], position: position, ahead: i > li))
                    .font(model.prompterFont(size: model.fontSize))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: lineHeight)
            }
        }
        .offset(y: -CGFloat(top - Double(first)) * lineHeight)
        .frame(height: textHeight, alignment: .top)
        .clipped()
        .mask(EdgeFade(lines: model.visibleLines))
    }

    private func attributed(_ range: Range<Int>, position: Int, ahead: Bool) -> AttributedString {
        var out = AttributedString()
        for idx in range {
            if idx > range.lowerBound { out += AttributedString(" ") }
            var piece = AttributedString(Self.words[idx])
            piece.foregroundColor = idx < position ? Notch.read
                : idx == position ? Notch.current
                : ahead ? Notch.later : Notch.upcoming
            out += piece
        }
        return out
    }
}
