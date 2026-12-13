import Foundation

/// Malayalam script to Manglish: the informal romanization people type and read (കാലം → kaalam, എന്റെ → ente,
/// പാട്ട് → paattu), not a scholarly transliteration. Rule-based and deterministic: the same words always give
/// the same line, so it can be made at display time instead of stored. Text that isn't Malayalam passes through.
public enum Manglish {
    private static let vowels: [UInt32: String] = [
        0x0D05: "a", 0x0D06: "aa", 0x0D07: "i", 0x0D08: "ee", 0x0D09: "u", 0x0D0A: "oo", 0x0D0B: "ru",
        0x0D0E: "e", 0x0D0F: "e", 0x0D10: "ai", 0x0D12: "o", 0x0D13: "o", 0x0D14: "au",
    ]
    private static let signs: [UInt32: String] = [
        0x0D3E: "aa", 0x0D3F: "i", 0x0D40: "ee", 0x0D41: "u", 0x0D42: "oo", 0x0D43: "ru",
        0x0D46: "e", 0x0D47: "e", 0x0D48: "ai", 0x0D4A: "o", 0x0D4B: "o", 0x0D4C: "au", 0x0D57: "au",
    ]
    private static let consonants: [UInt32: String] = [
        0x0D15: "k", 0x0D16: "kh", 0x0D17: "g", 0x0D18: "gh", 0x0D19: "ng",
        0x0D1A: "ch", 0x0D1B: "chh", 0x0D1C: "j", 0x0D1D: "jh", 0x0D1E: "nj",
        0x0D1F: "t", 0x0D20: "th", 0x0D21: "d", 0x0D22: "dh", 0x0D23: "n",
        0x0D24: "th", 0x0D25: "th", 0x0D26: "d", 0x0D27: "dh", 0x0D28: "n",
        0x0D2A: "p", 0x0D2B: "f", 0x0D2C: "b", 0x0D2D: "bh", 0x0D2E: "m",
        0x0D2F: "y", 0x0D30: "r", 0x0D32: "l", 0x0D35: "v", 0x0D36: "sh", 0x0D37: "sh", 0x0D38: "s", 0x0D39: "h",
        0x0D33: "l", 0x0D34: "zh", 0x0D31: "r",
    ]
    private static let chillus: [UInt32: String] = [0x0D7A: "n", 0x0D7B: "n", 0x0D7C: "r", 0x0D7D: "l", 0x0D7E: "l", 0x0D7F: "k"]
    /// Consonant pairs read differently from their letters (virama between them).
    private static let clusters: [String: String] = [
        "\u{0D28}\u{0D4D}\u{0D31}": "nt",      // ന്റ  (എന്റെ → ente)
        "\u{0D7B}\u{0D4D}\u{0D31}": "nt",      // ൻ്റ  (same, newer spelling)
        "\u{0D31}\u{0D4D}\u{0D31}": "tt",      // റ്റ  (കാറ്റ് → kaattu)
        "\u{0D19}\u{0D4D}\u{0D19}": "ng",      // ങ്ങ  (ഞങ്ങൾ → njangal)
        "\u{0D1E}\u{0D4D}\u{0D1E}": "nj",      // ഞ്ഞ
        "\u{0D1A}\u{0D4D}\u{0D1A}": "cch",     // ച്ച
        "\u{0D24}\u{0D4D}\u{0D24}": "tth",     // ത്ത
        "\u{0D1F}\u{0D4D}\u{0D1F}": "tt",      // ട്ട
        "\u{0D28}\u{0D4D}\u{0D24}": "nth",     // ന്ത
        "\u{0D19}\u{0D4D}\u{0D15}": "nk",      // ങ്ക
    ]

    /// One line (or many, separated by newlines) in Manglish. Malayalam letters are converted; everything else
    /// (spaces, punctuation, English words, digits) is kept as it is.
    public static func romanize(_ text: String) -> String {
        let s = Array(CatalogText.normalized(text).unicodeScalars)
        var out = ""
        var i = 0
        func at(_ k: Int) -> UInt32? { k < s.count ? s[k].value : nil }
        func isMalayalamLetter(_ v: UInt32?) -> Bool { v.map { (0x0D00...0x0D7F).contains($0) } ?? false }

        while i < s.count {
            let v = s[i].value
            // A cluster of consonant + virama + consonant read as a unit.
            if i + 2 < s.count {
                let tri = String(String.UnicodeScalarView(s[i...(i + 2)]))
                if let c = clusters[tri] {
                    out += c
                    i += 3
                    out += vowelAfter(&i, s)
                    continue
                }
            }
            if var c = consonants[v] {
                // A single ട between vowels is said, and written, "d" (അവന്റെ… ചുവടുകൾ → chuvadukal).
                if v == 0x0D1F, i > 0, at(i + 1) != 0x0D4D, Self.endsInVowelSound(s[i - 1].value) { c = "d" }
                out += c
                i += 1
                // Same consonant twice (virama between): written double, as in kk, nn, ll, pp, mm.
                if at(i) == 0x0D4D, at(i + 1) == v {
                    out += c.count == 1 ? c : String(c.prefix(1))
                    i += 2
                }
                out += vowelAfter(&i, s)
                continue
            }
            if let vw = vowels[v] { out += vw; i += 1; continue }
            if let ch = chillus[v] { out += ch; i += 1; continue }
            switch v {
            case 0x0D02: out += "m"            // ം anusvara
            case 0x0D03: out += "h"            // ഃ visarga
            case 0x200C, 0x200D: break         // joiners
            case 0x0D4D: break                 // a stray virama
            default:
                if !isMalayalamLetter(v) { out.unicodeScalars.append(s[i]) }
            }
            i += 1
        }
        return out
    }

    /// Whether a letter ends in a vowel sound (a vowel, a vowel sign, or a consonant with its inherent "a").
    private static func endsInVowelSound(_ v: UInt32) -> Bool {
        vowels[v] != nil || signs[v] != nil || consonants[v] != nil
    }

    /// The vowel sound after a consonant at s[i]: its sign, nothing before another consonant (virama), "u" for a
    /// virama that ends a word (പാട്ട് → paattu), or the inherent "a".
    private static func vowelAfter(_ i: inout Int, _ s: [Unicode.Scalar]) -> String {
        guard i < s.count else { return "a" }
        let consonant = i > 0 ? s[i - 1].value : 0
        let v = s[i].value
        if let sign = signs[v] { i += 1; return sign }
        if v == 0x0D4D {
            i += 1
            let next = i < s.count ? s[i].value : 0
            let endsWord = i >= s.count || !(0x0D00...0x0D7F).contains(next) || next == 0x200C
            if next == 0x200C || next == 0x200D { i += 1 }
            // A word ending in യ് is written without the "u" (കാട്ടിയായ് → kaattiyaay).
            if endsWord, consonant == 0x0D2F { return "" }
            return endsWord ? "u" : ""
        }
        return "a"
    }
}
