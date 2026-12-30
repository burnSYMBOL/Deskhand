import AppKit

/// Better spellings for one selected word. Everything happens on this Mac: macOS' own checker first,
/// then a short list of common words for typing so tangled that the checker gives up on it.
/// Nothing is loaded before the first word is selected, and the list is let go again after each use.
enum Spelling {
    static let most = 3

    /// The word in the selection and whatever is around it, or nil when it isn't one single word.
    static func word(in t: String) -> (before: String, word: String, after: String)? {
        guard t.count <= 60, let a = t.firstIndex(where: \.isLetter), let z = t.lastIndex(where: \.isLetter) else { return nil }
        let w = t[a...z], end = t.index(after: z)
        guard (3...40).contains(w.count), w.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) else { return nil }
        let around = t[..<a] + t[end...]
        guard around.allSatisfy({ $0.isWhitespace || $0.isPunctuation }), !around.contains(where: { "@/\\_#".contains($0) }) else { return nil }
        return (String(t[..<a]), String(w), String(t[end...]))
    }

    /// Call from one queue only. Empty when the word is right, or nothing comes close.
    static func ideas(for t: String) -> [String] {
        guard let w = word(in: t)?.word else { return [] }
        let c = NSSpellChecker.shared, r = NSRange(location: 0, length: (w as NSString).length)
        let languages = Self.languages(Locale.preferredLanguages, c.availableLanguages).filter { !right("xqzvkjwq", $0) } // one without a dictionary finds everything right
        // Right in any of the languages someone writes in is right.
        if languages.contains(where: { right(w, $0) }) { return [] }
        var sure: [String] = [], more: [String] = []
        for l in languages {
            if let best = c.correction(forWordRange: r, in: w, language: l, inSpellDocumentWithTag: 0) { sure.append(best) }
        }
        for l in languages { more += (c.guesses(forWordRange: r, in: w, language: l, inSpellDocumentWithTag: 0) ?? []).prefix(most) }
        return pick(w, sure, more, languages.contains { $0.hasPrefix("en") } ? common() : [])
    }

    private static func right(_ w: String, _ language: String) -> Bool {
        var n = 0
        return NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: &n).location == NSNotFound
    }
    /// The languages chosen in System Settings, by the names the checker has for them. (The checker's own list holds every language at first.)
    static func languages(_ chosen: [String], _ known: [String]) -> [String] {
        var out: [String] = []
        for c in chosen.prefix(4) {
            let x = c.replacingOccurrences(of: "-", with: "_"), short = String(x.prefix { $0 != "_" })
            if let l = known.first(where: { $0 == x }) ?? known.first(where: { $0 == short }) ?? known.first(where: { $0.hasPrefix(short + "_") }), !out.contains(l) { out.append(l) }
        }
        return out
    }

    /// Best first: what the checker is sure of, the closest common word, the checker's other ideas, then more common words. Each once, written like the word was.
    static func pick(_ w: String, _ sure: [String], _ ideas: [String], _ list: [String]) -> [String] {
        let near = near(w, list)
        var out: [String] = []
        for x in sure + near.prefix(1) + ideas + near {
            let y = cased(x, like: w)
            if y != w, !out.contains(where: { $0.lowercased() == y.lowercased() }) { out.append(y) }
            if out.count == most { break }
        }
        return out
    }

    static func cased(_ x: String, like w: String) -> String {
        guard x == x.lowercased(), let f = w.first, f.isUppercase else { return x }
        return w == w.uppercased() ? x.uppercased() : x.prefix(1).uppercased() + x.dropFirst()
    }

    private static func common() -> [String] {
        guard let u = Bundle.main.url(forResource: "words", withExtension: "txt"), let t = try? String(contentsOf: u, encoding: .utf8) else { return [] }
        return t.split(separator: "\n").map(String.init)
    }

    static func near(_ w: String, _ list: [String]) -> [String] {
        let t = Array(w.lowercased().utf8)
        guard t.count >= 4, t.allSatisfy({ (97...122).contains($0) }) else { return [] }
        return list.compactMap { x -> (String, Double)? in
            let y = Array(x.utf8)
            guard y.first == t[0] || y.count > 1 && y[0] == t[1] && y[1] == t[0], abs(y.count - t.count) <= 4 else { return nil }
            let s = cost(t, y) / Double(y.count)
            return s <= 0.3 ? (x, s) : nil
        }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.prefix(most).map(\.0)
    }

    /// How far the typing is from the word. Left-out letters and swapped neighbors are the usual slips, so they count less,
    /// and a key that was hit again mostly stands for another letter ("evvvhing").
    static func cost(_ t: [UInt8], _ y: [UInt8]) -> Double {
        var two: [Double] = [], one = (0...y.count).map { Double($0) * 0.6 }
        for i in 1...t.count {
            let again = i > 1 && t[i - 1] == t[i - 2]
            var row = [one[0] + (again ? 0.3 : 1)]
            for j in 1...y.count {
                var c = min(one[j] + (again ? 0.3 : 1), row[j - 1] + 0.6, one[j - 1] + (t[i - 1] == y[j - 1] ? 0 : again ? 0.4 : 1))
                if i > 1, j > 1, t[i - 1] == y[j - 2], t[i - 2] == y[j - 1] { c = min(c, two[j - 2] + 0.5) }
                row.append(c)
            }
            two = one; one = row
        }
        return one[y.count]
    }
}
