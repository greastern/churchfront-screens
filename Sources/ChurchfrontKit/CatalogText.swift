import CryptoKit
import Foundation

/// Text clean-up shared by the song catalog and the Bibles: one Unicode form for every way the same words
/// get typed, and a fingerprint of a song's words that is the same however it was spaced, punctuated or capitalized.
public enum CatalogText {
    /// Malayalam chillu letters typed the old way (consonant + virama + zero-width joiner) as the single
    /// characters Unicode 5.1 added for them. Both look the same; only one matches in search and dedupe.
    private static let chillu: [(String, String)] = [
        ("\u{0D23}\u{0D4D}\u{200D}", "\u{0D7A}"),   // ണ്‍ → ൺ
        ("\u{0D28}\u{0D4D}\u{200D}", "\u{0D7B}"),   // ന്‍ → ൻ
        ("\u{0D30}\u{0D4D}\u{200D}", "\u{0D7C}"),   // ര്‍ → ർ
        ("\u{0D32}\u{0D4D}\u{200D}", "\u{0D7D}"),   // ല്‍ → ൽ
        ("\u{0D33}\u{0D4D}\u{200D}", "\u{0D7E}"),   // ള്‍ → ൾ
        ("\u{0D15}\u{0D4D}\u{200D}", "\u{0D7F}"),   // ക്‍ → ൿ
    ]

    /// The form text is stored in: NFC, modern chillus, no stray zero-width characters at word edges,
    /// single spaces, no trailing space. Joiners inside a word stay (they change how some letters are drawn).
    public static func normalized(_ s: String) -> String {
        var t = s.precomposedStringWithCanonicalMapping
        for (old, new) in chillu { t = t.replacingOccurrences(of: old, with: new) }
        t = t.replacingOccurrences(of: "\u{FEFF}", with: "")
        t = t.replacingOccurrences(of: "\u{00A0}", with: " ")
        let lines = t.components(separatedBy: "\n").map { line -> String in
            var l = line.trimmingCharacters(in: .whitespaces)
            while l.contains("  ") { l = l.replacingOccurrences(of: "  ", with: " ") }
            // Zero-width characters next to a space or line edge do nothing but break matching.
            l = l.replacingOccurrences(of: " \u{200C}", with: " ").replacingOccurrences(of: "\u{200C} ", with: " ")
            l = l.replacingOccurrences(of: " \u{200D}", with: " ").replacingOccurrences(of: "\u{200D} ", with: " ")
            return l.trimmingCharacters(in: CharacterSet(charactersIn: "\u{200C}\u{200D}").union(.whitespaces))
        }
        return lines.joined(separator: "\n")
    }

    /// Letters and digits only, lower case, joiners removed and the two spellings of "nta" (ൻ്റ and ന്റ) made one.
    /// Used for the fingerprint and for comparing titles.
    public static func folded(_ s: String) -> String {
        var t = normalized(s).lowercased()
        t = t.replacingOccurrences(of: "\u{0D7B}\u{0D4D}\u{0D31}", with: "\u{0D28}\u{0D4D}\u{0D31}")
        t = t.replacingOccurrences(of: "\u{200C}", with: "").replacingOccurrences(of: "\u{200D}", with: "")
        let keep = CharacterSet.letters.union(.decimalDigits).union(.nonBaseCharacters)
        return String(String.UnicodeScalarView(t.unicodeScalars.filter { keep.contains($0) }))
    }

    /// 16 bytes identifying a song's words. Two copies of a song share it whatever their titles, spacing,
    /// punctuation, capitals or slide breaks; songs with different words never do in practice.
    public static func fingerprint(_ words: String) -> Data {
        Data(SHA256.hash(data: Data(folded(words).utf8)).prefix(16))
    }

    /// The main script of a piece of text, for tagging a song's language when the source doesn't say.
    public static func script(_ s: String) -> String {
        var counts: [String: Int] = [:]
        for u in s.unicodeScalars {
            let v = u.value
            let k: String?
            switch v {
            case 0x0D00...0x0D7F: k = "Malayalam"
            case 0x0B80...0x0BFF: k = "Tamil"
            case 0x0900...0x097F: k = "Devanagari"
            case 0x0C80...0x0CFF: k = "Kannada"
            case 0x0C00...0x0C7F: k = "Telugu"
            case 0x0041...0x005A, 0x0061...0x007A: k = "Latin"
            default: k = nil
            }
            if let k { counts[k, default: 0] += 1 }
        }
        // Ties go to the non-Latin script (an Indian-language song with a few English words), then by name, so the
        // answer doesn't depend on dictionary order, which changes from run to run.
        return counts.max { a, b in
            if a.value != b.value { return a.value < b.value }
            if (a.key == "Latin") != (b.key == "Latin") { return a.key == "Latin" }
            return a.key > b.key
        }?.key ?? ""
    }
}
