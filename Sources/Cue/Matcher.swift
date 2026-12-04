import Foundation

/// Finds where the speaker is in the script from the last few recognized words.
enum Matcher {
    static func normalize(_ s: String) -> String {
        let folded = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var out = String.UnicodeScalarView()
        for ch in folded.unicodeScalars where CharacterSet.alphanumerics.contains(ch) {
            out.append(ch)
        }
        return String(out)
    }

    /// Loose word equality that tolerates recognizer slips ("colour"/"color", "running"/"run").
    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a.isEmpty || b.isEmpty { return false }
        let la = a.count, lb = b.count
        if min(la, lb) < 4 { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return true }
        let limit = max(la, lb) >= 8 ? 2 : 1
        if abs(la - lb) > limit { return false }
        return levenshtein(Array(a), Array(b)) <= limit
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    /// - Parameters:
    ///   - spoken: normalized recent words, oldest first.
    ///   - script: normalized script words (no empty entries).
    ///   - cursor: index in `script` of the next word we expect to hear.
    /// - Returns: index in `script` of the word the speaker just said, or nil if unsure.
    static func locate(spoken: [String], script: [String], cursor: Int) -> Int? {
        let tail = Array(spoken.suffix(6))
        guard let last = tail.last, !script.isEmpty else { return nil }
        let lo = max(0, cursor - 12)
        let hi = min(script.count - 1, cursor + 40)
        guard lo <= hi else { return nil }

        var best: (j: Int, score: Int)?
        for j in lo...hi where similar(last, script[j]) {
            // Walk backwards, allowing one skipped script word or extra spoken words.
            var score = 1
            var h = tail.count - 2
            var k = j - 1
            var misses = 0
            while h >= 0, k >= 0, misses <= 2 {
                if similar(tail[h], script[k]) {
                    score += 1; h -= 1; k -= 1; misses = 0
                } else if k >= 1, similar(tail[h], script[k - 1]) {
                    score += 1; h -= 1; k -= 2
                } else {
                    h -= 1; misses += 1
                }
            }

            // Small steps forward are cheap; jumps need more evidence.
            let d = j - cursor
            let required: Int
            switch d {
            case 0: required = 1
            case -1...2: required = last.count >= 3 ? 1 : 2
            case 3...15: required = 2
            default: required = 3
            }
            guard score >= required else { continue }

            if let b = best {
                if score > b.score || (score == b.score && abs(d) < abs(b.j - cursor)) { best = (j, score) }
            } else {
                best = (j, score)
            }
        }
        return best?.j
    }
}
