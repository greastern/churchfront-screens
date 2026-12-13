import Foundation

/// Songs from a VerseVIEW library: its song database (song/default.db in VerseVIEW's own data folder), a SQLite
/// file the church made and owns. Opened read-only; nothing in it is changed. The table and fields used here were
/// learned from such a library file, not from VerseVIEW's program: table `sm` with name, title2, cat, font,
/// lyrics and lyrics2 (the romanized words), key, copy and notes; slides split by `<slide>`, lines by `<BR>`.
public enum VerseViewImport {
    public struct Held: Hashable, Sendable { public var title: String; public var reason: String }
    public struct Report: Sendable {
        public var songs: [CatalogSong] = []
        public var held: [Held] = []                 // not imported (words in an old non-Unicode font)
        public var unpaired: [String] = []           // their own romanized lines didn't line up; made automatically instead
        public var generated = 0                     // Malayalam songs given automatic Manglish (some or all lines)
    }

    /// Fonts that drew a language with Latin letters before Unicode; their text needs converting first.
    static let legacyFonts = ["tamil bible", "tamil-ananthi", "bamini", "kannadanudi", "nudi", "ml-tt", "karthika", "manorama", "ism"]

    public static func read(url: URL) throws -> Report {
        let db = try CatalogDB(url: url, readOnly: true)
        let rows = try db.query("SELECT name, title2, cat, font, lyrics, lyrics2, key, copy, notes FROM sm ORDER BY id")
        var report = Report()
        for r in rows {
            let title = clean(r[0].text ?? "")
            let words = r[4].text ?? "", roman = r[5].text ?? ""
            guard !title.isEmpty, !clean(words).isEmpty else { continue }
            let cat = (r[2].text ?? "").lowercased(), font = (r[3].text ?? "").lowercased()

            let script = CatalogText.script(words)
            let catLanguage = language(category: cat)
            if script == "Latin" || script == "", let lang = catLanguage, ["Tamil", "Kannada", "Malayalam", "Hindi", "Telugu"].contains(lang),
               legacyFonts.contains(where: { font.contains($0) }) {
                report.held.append(Held(title: title, reason: "\(lang) in the old \(r[3].text ?? "") font"))
                continue
            }
            var song = CatalogSong(title: title)
            let alt = clean(r[1].text ?? "")
            if !alt.isEmpty, CatalogText.folded(alt) != CatalogText.folded(title) { song.altTitles = [alt] }
            song.language = language(script: script) ?? catLanguage ?? ""
            song.key = nonEmpty(r[6].text)
            song.copyright = nonEmpty(r[7].text)
            song.notes = nonEmpty(r[8].text)
            song.source = "VerseVIEW"
            let (groups, order, paired) = structure(words: words, roman: roman)
            song.groups = groups
            song.order = order
            if !paired && !clean(roman).isEmpty { report.unpaired.append(title) }
            // Every Malayalam line gets Manglish: the song's own where it lines up, made automatically otherwise.
            if song.language == "Malayalam", fillRoman(&song) { report.generated += 1 }
            report.songs.append(song)
        }
        return report
    }

    /// Fills in Manglish for any Malayalam line without it. Returns whether anything was added.
    @discardableResult
    public static func fillRoman(_ song: inout CatalogSong) -> Bool {
        var added = false
        for g in song.groups.indices {
            for sl in song.groups[g].slides.indices {
                for l in song.groups[g].slides[sl].indices where song.groups[g].slides[sl][l].roman == nil {
                    let t = song.groups[g].slides[sl][l].text
                    guard t.unicodeScalars.contains(where: { (0x0D00...0x0D7F).contains($0.value) }) else { continue }
                    song.groups[g].slides[sl][l].roman = Manglish.romanize(t)
                    added = true
                }
            }
        }
        return added
    }

    // MARK: Structure

    /// Slides into sections: a slide starting with a number is that verse; the first unnumbered slide is the chorus,
    /// and the same words again are the chorus repeated; any other unnumbered slide after a verse continues it.
    /// Romanized lines are paired with the words slide by slide and line by line when they line up.
    static func structure(words: String, roman: String) -> (groups: [CatalogSong.Group], order: [String], paired: Bool) {
        let wSlides = slides(words)
        var rSlides = slides(roman)
        var paired = !rSlides.isEmpty
        // Slide counts differ but the lines match one for one overall: re-split the romanized lines like the words.
        if paired, rSlides.count != wSlides.count || zip(wSlides, rSlides).contains(where: { $0.count != $1.count }) {
            let wLines = wSlides.flatMap { $0 }, rLines = rSlides.flatMap { $0 }
            if wLines.count == rLines.count {
                var i = 0
                rSlides = wSlides.map { s in defer { i += s.count }; return Array(rLines[i..<(i + s.count)]) }
            } else {
                paired = false
            }
        }
        var groups: [CatalogSong.Group] = []
        var order: [String] = []
        var verseCount = 0, chorusCount = 0
        for (i, var lines) in wSlides.enumerated() {
            var rom: [String]? = paired ? rSlides[i] : nil
            var name: String
            if let (n, rest) = verseNumber(lines[0]) {
                lines[0] = rest
                if var r = rom, let (_, rr) = verseNumber(r[0]) { r[0] = rr; rom = r }
                verseCount = max(verseCount, n)
                name = "Verse \(n)"
            } else if let g = groups.first(where: { $0.name.hasPrefix("Chorus") && $0.slides.first.map { CatalogText.folded($0.map(\.text).joined()) } == CatalogText.folded(lines.joined()) }) {
                order.append(g.name)
                continue
            } else if let last = order.last, last.hasPrefix("Verse") {
                name = last                    // a verse running onto another slide
            } else {
                chorusCount += 1
                name = chorusCount == 1 ? "Chorus" : "Chorus \(chorusCount)"
            }
            let slide = lines.enumerated().map { j, t in CatalogSong.Line(text: t, roman: rom.flatMap { $0.indices.contains(j) ? $0[j] : nil }) }
            if let gi = groups.firstIndex(where: { $0.name == name }) {
                groups[gi].slides.append(slide)
            } else {
                groups.append(.init(name: name, slides: [slide]))
            }
            if order.last != name { order.append(name) }
        }
        let plain = groups.map(\.name)
        return (groups, order == plain ? [] : order, paired)
    }

    /// "1 words", "1. words", "1) words" → (1, "words").
    static func verseNumber(_ line: String) -> (Int, String)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        let digits = t.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2, let n = Int(digits), n > 0 else { return nil }
        var rest = t.dropFirst(digits.count)
        guard let first = rest.first, first == " " || first == "." || first == ")" else { return nil }
        rest = rest.drop { $0 == " " || $0 == "." || $0 == ")" }
        return rest.isEmpty ? nil : (n, String(rest))
    }

    static func slides(_ s: String) -> [[String]] {
        s.components(separatedBy: "<slide>").map { slide in
            slide.replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
                .components(separatedBy: "\n").map(clean).filter { !$0.isEmpty }
        }.filter { !$0.isEmpty }
    }

    /// A field's text without markup: tags removed first, then entities decoded, `&amp;` last, so words such as
    /// "&lt;3" or "a &amp;lt; b" come out as written instead of being read as tags or decoded twice.
    public static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (e, c) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            t = t.replacingOccurrences(of: e, with: c)
        }
        return CatalogText.normalized(t)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        let t = clean(s ?? "")
        return t.isEmpty || t == "null" ? nil : t
    }

    private static func language(script: String) -> String? {
        ["Malayalam": "Malayalam", "Tamil": "Tamil", "Devanagari": "Hindi", "Kannada": "Kannada", "Telugu": "Telugu"][script]
    }

    private static func language(category c: String) -> String? {
        for (k, v) in [("malayalam", "Malayalam"), ("tamil", "Tamil"), ("hindi", "Hindi"), ("kannada", "Kannada"), ("telugu", "Telugu"),
                       ("spanish", "Spanish"), ("nyishi", "Nyishi"), ("english", "English"), ("sunday school", "English")] where c.contains(k) {
            return v
        }
        return nil
    }
}
