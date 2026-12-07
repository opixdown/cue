// Records the scripted tour and turns it into the README video.
//
//   tour-video record <work-folder> <Cue binary>
//   tour-video render <work-folder> <out.mp4> [<out.gif> <gif-start> <gif-end>]
//
// Use Tools/make-video.sh rather than calling this directly. Recording leaves out every other app's
// windows, so nothing else on your screen ends up in the video. Rendering follows timeline.json,
// which the tour writes: it zooms where the tour asked, adds captions and ends on a title card.

import AppKit
import AVFoundation
import CoreImage
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

func waitFor(_ url: URL, timeout: Double) -> Bool {
    let until = Date().addingTimeInterval(timeout)
    while Date() < until {
        if FileManager.default.fileExists(atPath: url.path) { return true }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return false
}

// MARK: Recording

final class Recorder: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
    let work: URL
    var started: (() -> Void)?
    var finished: (() -> Void)?
    init(work: URL) { self.work = work }

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) { started?() }
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { finished?() }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        fail("Recording failed: \(error.localizedDescription)")
    }
}

func record(work: URL, binary: String) async {
    let fm = FileManager.default
    for name in ["ready", "go", "done", "timeline.json", "raw.mov"] {
        try? fm.removeItem(at: work.appendingPathComponent(name))
    }

    let cue = Process()
    cue.executableURL = URL(fileURLWithPath: binary)
    cue.arguments = ["--tour", work.path]
    var env = ProcessInfo.processInfo.environment
    env["CFFIXED_USER_HOME"] = work.appendingPathComponent("home").path
    cue.environment = env
    do { try cue.run() } catch { fail("Couldn't start Cue: \(error)") }
    defer { if cue.isRunning { cue.terminate() } }

    guard waitFor(work.appendingPathComponent("ready"), timeout: 20) else { fail("Cue didn't get ready.") }
    try? await Task.sleep(nanoseconds: 600_000_000) // let the backdrop draw

    let content: SCShareableContent
    do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) } catch {
        fail("Screen recording isn't allowed for this terminal: \(error.localizedDescription)")
    }
    guard let app = content.applications.first(where: { $0.processID == cue.processIdentifier }) else {
        fail("Couldn't find the tour's windows.")
    }
    let builtIn = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main!
    let displayID = builtIn.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
        fail("No display to record.")
    }

    // Everything except other apps. Filtering by including Cue alone draws the window buttons wrong.
    let others = content.applications.filter { $0.processID != app.processID }
    let filter = SCContentFilter(display: display, excludingApplications: others, exceptingWindows: [])
    let config = SCStreamConfiguration()
    let scale = builtIn.backingScaleFactor
    config.width = Int(CGFloat(display.width) * scale)
    config.height = Int(CGFloat(display.height) * scale)
    config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    config.showsCursor = false
    config.capturesAudio = false
    config.colorSpaceName = CGColorSpace.sRGB
    config.queueDepth = 8

    let recorder = Recorder(work: work)
    let output = SCRecordingOutputConfiguration()
    output.outputURL = work.appendingPathComponent("raw.mov")
    output.outputFileType = .mov
    output.videoCodecType = .hevc
    let recording = SCRecordingOutput(configuration: output, delegate: recorder)

    let stream = SCStream(filter: filter, configuration: config, delegate: nil)
    do { try stream.addRecordingOutput(recording) } catch { fail("Couldn't set up recording: \(error)") }

    let goFile = work.appendingPathComponent("go")
    recorder.started = { try? Data().write(to: goFile) }
    do { try await stream.startCapture() } catch { fail("Couldn't start capture: \(error.localizedDescription)") }
    print("Recording. The tour takes about a minute.")

    let doneFile = work.appendingPathComponent("done")
    guard await Task.detached(operation: { waitFor(doneFile, timeout: 120) }).value else {
        fail("The tour didn't finish.")
    }
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
        recorder.finished = { c.resume() }
        Task { try? await stream.stopCapture() }
    }
    print("Saved \(output.outputURL.path)")
}

// MARK: Rendering

struct Event {
    var t: Double
    var kind: String
    var dur: Double = 0
    var rect: CGRect?
    var text: String?
}

struct View { var rect: CGRect } // the part of the screen in frame, in points, top-left origin

func ease(_ x: Double) -> Double {
    let k = max(0, min(1, x))
    return k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2
}

func lerp(_ a: CGRect, _ b: CGRect, _ k: Double) -> CGRect {
    let f = CGFloat(k)
    return CGRect(x: a.minX + (b.minX - a.minX) * f, y: a.minY + (b.minY - a.minY) * f,
                  width: a.width + (b.width - a.width) * f, height: a.height + (b.height - a.height) * f)
}

/// Turns a requested focus rect into a camera rect with the screen's aspect ratio that stays on screen.
func cameraRect(for focus: CGRect?, screen: CGSize, maxZoom: CGFloat = 2.3) -> CGRect {
    guard let focus else { return CGRect(origin: .zero, size: screen) }
    let zoom = min(maxZoom, max(1, min(screen.width / focus.width, screen.height / focus.height)))
    let w = screen.width / zoom, h = screen.height / zoom
    let x = min(screen.width - w, max(0, focus.midX - w / 2))
    let y = min(screen.height - h, max(0, focus.midY - h / 2))
    return CGRect(x: x, y: y, width: w, height: h)
}

/// A rounded caption pill, drawn once per caption.
func captionImage(_ text: String, scale: CGFloat) -> CIImage {
    let font = NSFont.systemFont(ofSize: 30 * scale, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
    let str = NSAttributedString(string: text, attributes: attrs)
    let size = str.size()
    let pad = CGSize(width: 30 * scale, height: 15 * scale)
    let box = CGSize(width: ceil(size.width + 2 * pad.width), height: ceil(size.height + 2 * pad.height))
    let image = NSImage(size: box, flipped: false) { rect in
        NSColor(white: 0.05, alpha: 0.78).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        NSColor(white: 1, alpha: 0.12).setStroke()
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: rect.height / 2, yRadius: rect.height / 2)
        edge.lineWidth = 1
        edge.stroke()
        str.draw(at: NSPoint(x: pad.width, y: pad.height))
        return true
    }
    return ciImage(image, size: box)
}

func ciImage(_ image: NSImage, size: CGSize) -> CIImage {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: CGRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return CIImage(cgImage: rep.cgImage!)
}

/// The closing card: icon, name and one line about it.
func endCard(size: CGSize, icon: NSImage?) -> CIImage {
    let s = size.width / 1920
    let image = NSImage(size: size, flipped: false) { rect in
        NSColor(red: 0.04, green: 0.05, blue: 0.09, alpha: 0.82).setFill()
        rect.fill()
        let iconSize = 168 * s
        var y = rect.midY + 40 * s
        if let icon {
            icon.draw(in: CGRect(x: rect.midX - iconSize / 2, y: y, width: iconSize, height: iconSize))
        }
        y -= 30 * s
        func line(_ text: String, size pt: CGFloat, weight: NSFont.Weight, alpha: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: pt * s, weight: weight),
                .foregroundColor: NSColor(white: 1, alpha: alpha),
            ]
            let str = NSAttributedString(string: text, attributes: attrs)
            let sz = str.size()
            y -= sz.height
            str.draw(at: NSPoint(x: rect.midX - sz.width / 2, y: y))
            y -= 10 * s
        }
        line("Cue", size: 64, weight: .bold, alpha: 1)
        line("A teleprompter for the MacBook notch", size: 30, weight: .medium, alpha: 0.75)
        y -= 18 * s
        line("Free and open source · github.com/opixdown/cue", size: 22, weight: .regular, alpha: 0.5)
        return true
    }
    return ciImage(image, size: size)
}

func withAlpha(_ image: CIImage, _ a: Double) -> CIImage {
    image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
}

func render(work: URL, out: URL, gif: (URL, Double, Double)?, icon: URL?) async {
    guard let data = try? Data(contentsOf: work.appendingPathComponent("timeline.json")),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let screenArr = json["screen"] as? [Double], let raw = json["events"] as? [[String: Any]] else {
        fail("No timeline.json. Record first.")
    }
    let screen = CGSize(width: screenArr[0], height: screenArr[1])
    let events: [Event] = raw.compactMap { e in
        guard let t = e["t"] as? Double, let kind = e["kind"] as? String else { return nil }
        var ev = Event(t: t, kind: kind, dur: e["dur"] as? Double ?? 0, text: e["text"] as? String)
        if let r = e["rect"] as? [Double] { ev.rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) }
        return ev
    }
    guard let endAt = events.first(where: { $0.kind == "end" })?.t else { fail("Timeline has no end.") }

    let asset = AVURLAsset(url: work.appendingPathComponent("raw.mov"))
    guard let track = try? await asset.loadTracks(withMediaType: .video).first else { fail("No video in raw.mov.") }
    let srcSize = (try? await track.load(.naturalSize)) ?? .zero
    let px = srcSize.width / screen.width

    let fps = 60.0
    let outW = 1920
    let outH = Int((CGFloat(outW) * screen.height / screen.width / 2).rounded()) * 2
    let outSize = CGSize(width: outW, height: outH)
    let total = endAt + 3.6

    // Camera keyframes: each zoom eases from wherever the camera is to its new rect.
    let zooms = events.filter { $0.kind == "zoom" }
    func camera(at t: Double) -> CGRect {
        var current = CGRect(origin: .zero, size: screen)
        for z in zooms where z.t <= t {
            let target = cameraRect(for: z.rect, screen: screen)
            let k = z.dur <= 0 ? 1 : ease((t - z.t) / z.dur)
            current = lerp(current, target, k)
        }
        return current
    }

    let captions: [(Event, CIImage)] = events.filter { $0.kind == "caption" }.map {
        ($0, captionImage($0.text ?? "", scale: CGFloat(outW) / 1920))
    }
    let card = endCard(size: outSize, icon: icon.flatMap { NSImage(contentsOf: $0) })

    // Reader
    let reader: AVAssetReader
    do { reader = try AVAssetReader(asset: asset) } catch { fail("Can't read raw.mov: \(error)") }
    let trackOut = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    reader.add(trackOut)
    reader.startReading()

    // Writer
    try? FileManager.default.removeItem(at: out)
    let writer: AVAssetWriter
    do { writer = try AVAssetWriter(outputURL: out, fileType: .mp4) } catch { fail("Can't write \(out.path): \(error)") }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: outW,
        AVVideoHeightKey: outH,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 7_000_000,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoExpectedSourceFrameRateKey: 60,
            AVVideoMaxKeyFrameIntervalKey: 120,
        ],
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: outW,
        kCVPixelBufferHeightKey as String: outH,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    var gifDest: CGImageDestination?
    var gifFrames = 0
    if let (url, _, _) = gif {
        try? FileManager.default.removeItem(at: url)
        gifDest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 100_000, nil)
        CGImageDestinationSetProperties(gifDest!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    }

    var firstPTS: CMTime?
    var current: CIImage?
    var pending: (CMTime, CIImage)?
    func nextSource() -> (CMTime, CIImage)? {
        guard let sample = trackOut.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        if firstPTS == nil { firstPTS = pts }
        return (CMTimeSubtract(pts, firstPTS!), CIImage(cvPixelBuffer: buffer))
    }
    pending = nextSource()

    let frames = Int(total * fps)
    for n in 0..<frames {
        let t = Double(n) / fps
        while let p = pending, p.0.seconds <= t + 0.0005 {
            current = p.1
            pending = nextSource()
        }
        guard let src = current else { continue }

        // Crop to the camera and scale to the output size.
        let cam = camera(at: t)
        let k = CGFloat(outW) / (cam.width * px)
        let ciY = srcSize.height - (cam.minY + cam.height) * px
        var frame = src
            .transformed(by: CGAffineTransform(translationX: -cam.minX * px, y: -ciY).concatenating(.init(scaleX: k, y: k)))
            .cropped(to: CGRect(origin: .zero, size: outSize))

        for (e, img) in captions where t >= e.t && t <= e.t + e.dur {
            let a = min(1, (t - e.t) / 0.25, (e.t + e.dur - t) / 0.25)
            let pos = CGAffineTransform(translationX: (CGFloat(outW) - img.extent.width) / 2, y: 64 * CGFloat(outW) / 1920)
            let lift = CGAffineTransform(translationX: 0, y: CGFloat(1 - ease(a)) * -14)
            frame = withAlpha(img.transformed(by: pos.concatenating(lift)), a).composited(over: frame)
        }
        if t >= endAt {
            let a = ease((t - endAt) / 0.7)
            frame = withAlpha(card, a).composited(over: frame)
        }

        while !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 2_000_000) }
        guard let pool = adaptor.pixelBufferPool else { fail("No pixel buffer pool.") }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { fail("Out of pixel buffers.") }
        context.render(frame, to: pb, bounds: CGRect(origin: .zero, size: outSize), colorSpace: sRGB)
        adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 60))

        if let dest = gifDest, let (_, from, to) = gif, t >= from, t < to, n % 5 == 0 {
            let gw: CGFloat = 760
            let small = frame.transformed(by: .init(scaleX: gw / CGFloat(outW), y: gw / CGFloat(outW)))
            if let cg = context.createCGImage(small, from: CGRect(x: 0, y: 0, width: gw, height: (gw * CGFloat(outH) / CGFloat(outW)).rounded()), format: .RGBA8, colorSpace: sRGB) {
                CGImageDestinationAddImage(dest, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 5.0 / fps]] as CFDictionary)
                gifFrames += 1
            }
        }
        if n % 300 == 0 { print("  \(Int(t))s of \(Int(total))s") }
    }

    input.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { fail("Writing failed: \(writer.error?.localizedDescription ?? "unknown")") }
    if let dest = gifDest, gifFrames > 0, !CGImageDestinationFinalize(dest) { fail("Couldn't write the GIF.") }
    print("Wrote \(out.path)")
}

// MARK: Soundtrack

func shell(_ path: String, _ arguments: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    let pipe = Pipe()
    p.standardOutput = pipe
    do { try p.run() } catch { fail("Couldn't run \(path): \(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if p.terminationStatus != 0 { fail("\(path) failed") }
    return String(decoding: data, as: UTF8.self)
}

/// The most natural English voice installed. Premium and Enhanced voices are free downloads in
/// System Settings > Accessibility > Spoken Content > System Voice > Manage Voices.
func pickVoice() -> String {
    let names: [String] = shell("/usr/bin/say", ["-v", "?"]).split(separator: "\n").compactMap { line in
        guard let r = line.range(of: #"\s+en_(US|GB)\s+#"#, options: .regularExpression) else { return nil }
        return String(line[..<r.lowerBound])
    }
    for tier in ["(Premium)", "(Enhanced)"] {
        if let v = names.first(where: { $0.contains(tier) && $0.contains("English (US)") || $0.hasSuffix(tier) }) { return v }
    }
    return names.first(where: { $0 == "Samantha" }) ?? names.first ?? "Samantha"
}

/// A sound file as 48 kHz stereo float samples.
func loadStereo(_ url: URL) -> [[Float]] {
    guard let file = try? AVAudioFile(forReading: url),
          let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
          (try? file.read(into: input)) != nil else { fail("Can't read \(url.path)") }
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { fail("Can't convert \(url.path)") }
    if file.processingFormat.channelCount == 1 { converter.channelMap = [0, 0] }
    let capacity = AVAudioFrameCount(Double(input.frameLength) * 48_000 / file.processingFormat.sampleRate) + 4096
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)!
    var fed = false
    var error: NSError?
    converter.convert(to: output, error: &error) { _, status in
        if fed { status.pointee = .endOfStream; return nil }
        fed = true
        status.pointee = .haveData
        return input
    }
    if let error { fail("Can't convert \(url.path): \(error)") }
    return (0..<2).map { c in Array(UnsafeBufferPointer(start: output.floatChannelData![c], count: Int(output.frameLength))) }
}

/// Speaks one line into a file. `voice` is a macOS voice name, or `kokoro:<voice>` for the
/// open-source Kokoro model (see Tools/kokoro-speak.py).
func speak(_ words: String, voice: String, to file: URL) {
    if voice.hasPrefix("kokoro:") {
        _ = shell(".build/voice/.venv/bin/python", ["Tools/kokoro-speak.py", String(voice.dropFirst(7)), file.path, words])
    } else {
        // A slower pace and a short breath after each sentence sound calmer.
        let calm = words.replacingOccurrences(of: ". ", with: ". [[slnc 250]] ")
        _ = shell("/usr/bin/say", ["-v", voice, "-r", "165", "--data-format=LEF32@48000", "-o", file.path, calm])
    }
}

/// Builds the soundtrack and adds it to the video: narration from the script, and, when the tour's
/// timeline and the sounds in Tools/audio are given, music under the voice plus clicks, typing,
/// whooshes on each new shot and a chime at the end.
func soundtrack(video: URL, script: URL, voice requested: String?, timeline: URL?, sounds: URL?) async {
    guard let text = try? String(contentsOf: script, encoding: .utf8) else { fail("Can't read \(script.path)") }
    let lines: [(Double, String)] = text.split(separator: "\n").compactMap { raw in
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.hasPrefix("#"), let bar = line.firstIndex(of: "|"),
              let t = Double(line[..<bar].trimmingCharacters(in: .whitespaces)) else { return nil }
        return (t, line[line.index(after: bar)...].trimmingCharacters(in: .whitespaces))
    }
    let voice = requested ?? pickVoice()
    print("Narrating with \(voice)")

    let asset = AVURLAsset(url: video)
    guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
          let duration = try? await asset.load(.duration) else { fail("No video in \(video.path)") }
    let rate = 48_000.0
    let seconds = duration.seconds
    var mix = [[Float]](repeating: [Float](repeating: 0, count: Int(seconds * rate)), count: 2)
    func add(_ sound: [[Float]], at t: Double, volume: Float) {
        let start = Int(t * rate)
        guard start >= 0, start < mix[0].count else { return }
        let n = min(sound[0].count, mix[0].count - start)
        for c in 0..<2 { for i in 0..<n { mix[c][start + i] += sound[c][i] * volume } }
    }

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cue-soundtrack-\(getpid())", isDirectory: true)
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    // Narration
    var free = 0.0 // when the previous line finishes
    for (i, (t, words)) in lines.enumerated() {
        let clip = tmp.appendingPathComponent(voice.hasPrefix("kokoro:") ? "\(i).wav" : "\(i).caf")
        speak(words, voice: voice, to: clip)
        let sound = loadStereo(clip)
        let length = Double(sound[0].count) / rate
        let start = max(t, free + 0.15)
        print(String(format: "  %5.1f to %5.1f  %@", start, start + length, words))
        if start > t + 0.01 { print("  line \(i + 1) starts \(String(format: "%.1f", start - t))s late") }
        if start + length > seconds { print("  line \(i + 1) runs past the end of the video") }
        add(sound, at: start, volume: 0.9)
        free = start + length
    }
    let voiceEnd = free

    // Effects and music, timed from the tour.
    if let sounds, let timeline, let data = try? Data(contentsOf: timeline),
       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let events = json["events"] as? [[String: Any]] {
        let key = loadStereo(sounds.appendingPathComponent("key.wav"))
        let whoosh = loadStereo(sounds.appendingPathComponent("whoosh.wav"))
        let ding = loadStereo(sounds.appendingPathComponent("ding.wav"))
        var rng = SystemRandomNumberGenerator()
        for e in events {
            guard let t = e["t"] as? Double, let kind = e["kind"] as? String else { continue }
            switch kind {
            case "click": add(key, at: t, volume: 0.42)
            case "zoom" where (e["dur"] as? Double ?? 0) > 0, "whoosh": add(whoosh, at: t, volume: 0.2)
            case "end": add(ding, at: t + 0.2, volume: 0.26)
            case "typing":
                // Light key taps, a little uneven like a person.
                var at = t
                while at < t + (e["dur"] as? Double ?? 0) {
                    add(key, at: at, volume: 0.1 + 0.07 * Float.random(in: 0...1, using: &rng))
                    at += 0.075 + 0.05 * Double.random(in: 0...1, using: &rng)
                }
            default: break
            }
        }

        // Music: quiet under the voice, up for the sign-off, faded at both ends.
        let music = loadStereo(sounds.appendingPathComponent("music.m4a"))
        if !music[0].isEmpty {
            for i in 0..<mix[0].count {
                let t = Double(i) / rate
                let lift = min(1, max(0, (t - voiceEnd) / 0.5))
                let level = (0.15 + (0.42 - 0.15) * lift) * min(1, t / 0.6) * min(1, max(0, (seconds - t) / 1.4))
                let j = i % music[0].count
                mix[0][i] += music[0][j] * Float(level)
                mix[1][i] += music[1][j] * Float(level)
            }
        }
    }

    let peak = mix.flatMap { $0 }.reduce(0) { max($0, abs($1)) }
    if peak > 0.97 { let k = 0.97 / peak; for c in 0..<2 { for i in mix[c].indices { mix[c][i] *= k } } }

    let audioURL = tmp.appendingPathComponent("soundtrack.m4a")
    do {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let file = try AVAudioFile(forWriting: audioURL, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 48_000
        var at = 0
        while at < mix[0].count {
            let n = min(chunk, mix[0].count - at)
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            for c in 0..<2 {
                mix[c].withUnsafeBufferPointer { src in buf.floatChannelData![c].update(from: src.baseAddress! + at, count: n) }
            }
            try file.write(from: buf)
            at += n
        }
    } catch { fail("Couldn't write the soundtrack: \(error)") }

    // Put the video and the soundtrack together without re-encoding the video.
    let comp = AVMutableComposition()
    let audioAsset = AVURLAsset(url: audioURL)
    guard let audioTrack = try? await audioAsset.loadTracks(withMediaType: .audio).first,
          let audioDuration = try? await audioAsset.load(.duration),
          let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
          let a = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
        fail("Couldn't set up the mix.")
    }
    do {
        try v.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
        try a.insertTimeRange(CMTimeRange(start: .zero, duration: min(duration, audioDuration)), of: audioTrack, at: .zero)
    } catch { fail("Couldn't build the mix: \(error)") }
    let out = tmp.appendingPathComponent("out.mp4")
    guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { fail("No exporter.") }
    do { try await export.export(to: out, as: .mp4) } catch { fail("Export failed: \(error.localizedDescription)") }
    _ = try? FileManager.default.replaceItemAt(video, withItemAt: out)
    print("Added the soundtrack to \(video.path)")
}

// MARK: Main

let args = CommandLine.arguments
func option(_ name: String) -> String? {
    args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
}
guard args.count >= 3 else { fail("usage: tour-video record <work> <Cue binary> | render <work> <out.mp4> [<out.gif> <start> <end>] [--icon <png>] | narrate <video.mp4> <voiceover.txt> [--voice <name>] [--timeline <json> --sounds <folder>]") }
if args[1] == "narrate" {
    guard args.count >= 4 else { fail("usage: tour-video narrate <video.mp4> <voiceover.txt> [--voice <name>] [--timeline <json> --sounds <folder>]") }
    await soundtrack(video: URL(fileURLWithPath: args[2]), script: URL(fileURLWithPath: args[3]), voice: option("--voice"),
                     timeline: option("--timeline").map { URL(fileURLWithPath: $0) },
                     sounds: option("--sounds").map { URL(fileURLWithPath: $0, isDirectory: true) })
    exit(0)
}
let work = URL(fileURLWithPath: args[2], isDirectory: true)
switch args[1] {
case "record":
    guard args.count >= 4 else { fail("usage: tour-video record <work> <Cue binary>") }
    _ = NSApplication.shared
    await record(work: work, binary: args[3])
case "render":
    guard args.count >= 4 else { fail("usage: tour-video render <work> <out.mp4>") }
    var rest = Array(args.dropFirst(4))
    var icon: URL?
    if let i = rest.firstIndex(of: "--icon"), i + 1 < rest.count {
        icon = URL(fileURLWithPath: rest[i + 1])
        rest.removeSubrange(i...(i + 1))
    }
    var gif: (URL, Double, Double)?
    if rest.count >= 3, let a = Double(rest[1]), let b = Double(rest[2]) { gif = (URL(fileURLWithPath: rest[0]), a, b) }
    await render(work: work, out: URL(fileURLWithPath: args[3]), gif: gif, icon: icon)
default:
    fail("Unknown command \(args[1])")
}
