import Foundation

/// One Bible translation in a small file: SQLite with one LZFSE-compressed block per book (about a third of
/// the text's size; per chapter would be half again bigger, small blocks compress poorly). Showing a verse
/// unpacks one book in a millisecond or two and keeps the last few, so many translations cost disk, not memory. A romanized
/// form (Manglish) is made at display time from the text, so it takes no space at all.
public final class BibleStore {
    public struct Info: Equatable, Sendable {
        public var translation: String
        public var abbreviation: String
        public var language: String
        public var source: String
        public var publicDomain: Bool
        public var books: [String]
        public init(translation: String, abbreviation: String, language: String, source: String, publicDomain: Bool, books: [String]) {
            self.translation = translation; self.abbreviation = abbreviation; self.language = language
            self.source = source; self.publicDomain = publicDomain; self.books = books
        }
    }

    public let url: URL
    public let info: Info
    private let db: CatalogDB
    private var cache: [Int: [[String]]] = [:]   // the last few books read

    public init(url: URL) throws {
        self.url = url
        db = try CatalogDB(url: url, readOnly: true)
        var meta: [String: String] = [:]
        for r in try db.query("SELECT key, value FROM meta") { meta[r[0].text ?? ""] = r[1].text ?? "" }
        let books = (try? JSONDecoder().decode([String].self, from: Data((meta["books"] ?? "[]").utf8))) ?? []
        info = Info(translation: meta["translation"] ?? "", abbreviation: meta["abbreviation"] ?? "", language: meta["language"] ?? "",
                    source: meta["source"] ?? "", publicDomain: meta["publicDomain"] == "1", books: books)
    }

    /// The verses of one chapter (book and chapter count from 1). Empty when it isn't in this translation.
    public func chapter(book: Int, chapter: Int) -> [String] {
        let chapters = self.book(book)
        return chapters.indices.contains(chapter - 1) ? chapters[chapter - 1] : []
    }

    public func chapterCount(book: Int) -> Int { self.book(book).count }

    private func book(_ n: Int) -> [[String]] {
        if let b = cache[n] { return b }
        guard let blob = try? db.query("SELECT chapters FROM books WHERE id = ?", [.int(Int64(n))]).first?[0].blob,
              let json = CatalogCompression.unpack(blob),
              let chapters = try? JSONDecoder().decode([[String]].self, from: json) else { return [] }
        if cache.count >= 3 { cache.removeAll() }
        cache[n] = chapters
        return chapters
    }

    /// Writes a translation file from its books (each a list of chapters of verses), replacing any file there.
    public static func write(to url: URL, info: Info, chapters: [[[String]]]) throws {
        try? FileManager.default.removeItem(at: url)
        let db = try CatalogDB(url: url)
        try db.exec("""
            PRAGMA journal_mode = DELETE;
            CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
            CREATE TABLE books (id INTEGER PRIMARY KEY, chapters BLOB NOT NULL);
            """)
        let books = String(decoding: try JSONEncoder().encode(info.books), as: UTF8.self)
        try db.transaction {
            for (k, v) in [("translation", info.translation), ("abbreviation", info.abbreviation), ("language", info.language),
                           ("source", info.source), ("publicDomain", info.publicDomain ? "1" : "0"), ("books", books), ("format", "1")] {
                try db.query("INSERT INTO meta (key, value) VALUES (?, ?)", [.text(k), .text(v)])
            }
            for (b, book) in chapters.enumerated() {
                let clean = book.map { $0.map(CatalogText.normalized) }
                try db.query("INSERT INTO books (id, chapters) VALUES (?, ?)",
                             [.int(Int64(b + 1)), .blob(CatalogCompression.pack(try JSONEncoder().encode(clean)))])
            }
        }
        try db.exec("VACUUM")
    }

    /// Converts a Bible in the app's JSON form (Resources/Bibles/*.json) to a store file.
    public static func convert(json: URL, to url: URL, language: String) throws {
        struct Book: Decodable { var name: String; var chapters: [[String]] }
        struct File: Decodable { var translation: String; var abbreviation: String; var source: String?; var publicDomain: Bool?; var books: [Book] }
        let f = try JSONDecoder().decode(File.self, from: Data(contentsOf: json))
        try write(to: url, info: Info(translation: f.translation, abbreviation: f.abbreviation, language: language,
                                      source: f.source ?? "", publicDomain: f.publicDomain ?? false, books: f.books.map(\.name)),
                  chapters: f.books.map(\.chapters))
    }
}
