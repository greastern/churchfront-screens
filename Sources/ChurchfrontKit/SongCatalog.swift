import Foundation

/// A song as the catalog keeps it: only the words and what is needed to rebuild the presentation. No styling
/// (that comes from the theme when the song is used), no ids. Each line can carry a romanized line to show
/// under it (Manglish under Malayalam). Stored as compact JSON compressed with LZFSE, a few hundred bytes a song.
public struct CatalogSong: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var text: String
        public var roman: String?
        public init(text: String, roman: String? = nil) { self.text = text; self.roman = roman }
        enum CodingKeys: String, CodingKey { case text = "t", roman = "r" }
    }
    public struct Group: Codable, Equatable, Sendable {
        public var name: String
        public var slides: [[Line]]
        public init(name: String, slides: [[Line]]) { self.name = name; self.slides = slides }
        enum CodingKeys: String, CodingKey { case name = "n", slides = "s" }
    }
    public var title: String
    public var altTitles: [String] = []
    public var language: String = ""
    public var groups: [Group] = []
    public var order: [String]? = nil            // group names in sung order; nil is the groups as listed
    public var key: String? = nil
    public var copyright: String? = nil
    public var ccli: String? = nil
    public var notes: String? = nil
    public var source: String? = nil             // where it was imported from

    public init(title: String, altTitles: [String] = [], language: String = "", groups: [Group] = [], order: [String]? = nil,
                key: String? = nil, copyright: String? = nil, ccli: String? = nil, notes: String? = nil, source: String? = nil) {
        self.title = title; self.altTitles = altTitles; self.language = language; self.groups = groups; self.order = order
        self.key = key; self.copyright = copyright; self.ccli = ccli; self.notes = notes; self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case title = "ti", altTitles = "at", language = "la", groups = "g", order = "o", key = "k",
             copyright = "c", ccli = "cc", notes = "no", source = "so"
    }

    /// The sung words, in order, for the fingerprint: the main lines, or the romanized ones if a song has only those.
    public var words: String {
        let main = groups.flatMap { $0.slides.flatMap { $0.map(\.text) } }.joined(separator: "\n")
        if !CatalogText.folded(main).isEmpty { return main }
        return groups.flatMap { $0.slides.flatMap { $0.compactMap(\.roman) } }.joined(separator: "\n")
    }
    public var firstLine: String { groups.first?.slides.first?.first?.text ?? "" }
    /// What search looks through besides the titles: every line and its romanized line.
    public var searchWords: String {
        groups.flatMap { $0.slides.flatMap { $0.flatMap { [$0.text, $0.roman ?? ""] } } }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// A row in a catalog listing: enough to show and pick, without unpacking the song.
public struct CatalogEntry: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var title: String
    public var altTitles: String
    public var language: String
    public var firstLine: String
}

/// The song library on disk: one SQLite file holding every song compressed, a fingerprint index that refuses a
/// second copy of the same words, and a search index over titles, lines and romanized lines. Nothing is loaded
/// up front; listings are read a page at a time, so the size of the library never affects memory or launch.
/// Songs become ordinary presentations only when they are used (`presentation(_:)`).
public final class SongCatalog {
    public enum AddResult: Equatable, Sendable { case added(Int64), duplicate(Int64) }

    public let url: URL
    private let db: CatalogDB
    public static let schemaVersion = "1"

    public init(url: URL, readOnly: Bool = false) throws {
        self.url = url
        db = try CatalogDB(url: url, readOnly: readOnly)
        if !readOnly { try migrate() }
    }

    private func migrate() throws {
        try db.exec("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS songs (
                id INTEGER PRIMARY KEY,
                title TEXT NOT NULL,
                alt TEXT NOT NULL DEFAULT '',
                lang TEXT NOT NULL DEFAULT '',
                first TEXT NOT NULL DEFAULT '',
                fp BLOB NOT NULL UNIQUE,
                added INTEGER NOT NULL,
                body BLOB NOT NULL
            );
            CREATE INDEX IF NOT EXISTS songs_title ON songs (title COLLATE NOCASE);
            CREATE INDEX IF NOT EXISTS songs_lang ON songs (lang);
            CREATE VIRTUAL TABLE IF NOT EXISTS song_search USING fts5 (
                title, alt, words, content = '', detail = column,
                -- Marks count as part of a word, or Malayalam vowel signs and the virama would split words apart.
                -- detail = column keeps which field matched (titles rank first) but not word positions: about a
                -- quarter smaller, and phrase search isn't needed.
                tokenize = "unicode61 remove_diacritics 2 categories 'L* N* Co M*'"
            );
            INSERT OR IGNORE INTO meta (key, value) VALUES ('schema', '\(SongCatalog.schemaVersion)');
            INSERT OR IGNORE INTO meta (key, value) VALUES ('body', 'json-lzma');
            """)
    }

    // MARK: Writing

    /// Adds a song unless the catalog already has the same words; a duplicate's other title is kept on the copy
    /// already there, so a search finds it either way.
    @discardableResult
    public func add(_ song: CatalogSong) throws -> AddResult {
        // The song row and its search entry are written together or not at all.
        try db.transaction { try insert(song) }
    }

    private func insert(_ song: CatalogSong) throws -> AddResult {
        var s = song
        s.title = CatalogText.normalized(s.title)
        s.altTitles = s.altTitles.map(CatalogText.normalized).filter { !$0.isEmpty && $0 != s.title }
        s.groups = s.groups.map { g in
            var g = g
            g.name = CatalogText.normalized(g.name)
            g.slides = g.slides.map { $0.map { CatalogSong.Line(text: CatalogText.normalized($0.text),
                                                                 roman: $0.roman.map(CatalogText.normalized).flatMap { $0.isEmpty ? nil : $0 }) } }
            return g
        }
        // A song with no words yet (a title only) is fingerprinted by its title, so two of them aren't taken
        // for copies of each other.
        let fp = CatalogText.folded(s.words).isEmpty ? CatalogText.fingerprint("title:" + s.title) : CatalogText.fingerprint(s.words)
        if let existing = try db.query("SELECT id FROM songs WHERE fp = ?", [.blob(fp)]).first?[0].int {
            try addAltTitles(existing, [s.title] + s.altTitles)
            return .duplicate(existing)
        }
        let body = CatalogCompression.pack(try JSONEncoder().encode(s), .lzma)
        try db.query("INSERT INTO songs (title, alt, lang, first, fp, added, body) VALUES (?, ?, ?, ?, ?, ?, ?)",
                     [.text(s.title), .text(s.altTitles.joined(separator: "\n")), .text(s.language), .text(s.firstLine),
                      .blob(fp), .int(Int64(Date().timeIntervalSince1970)), .blob(body)])
        let id = db.lastInsertID
        try db.query("INSERT INTO song_search (rowid, title, alt, words) VALUES (?, ?, ?, ?)",
                     [.int(id), .text(s.title), .text(s.altTitles.joined(separator: " ")), .text(s.searchWords)])
        return .added(id)
    }

    private func addAltTitles(_ id: Int64, _ titles: [String]) throws {
        guard var s = try song(id) else { return }
        let known = Set(([s.title] + s.altTitles).map(CatalogText.folded))
        let new = titles.filter { !$0.isEmpty && !known.contains(CatalogText.folded($0)) }
        guard !new.isEmpty else { return }
        try removeFromSearch(id, s)
        s.altTitles += new
        try db.query("UPDATE songs SET alt = ?, body = ? WHERE id = ?",
                     [.text(s.altTitles.joined(separator: "\n")), .blob(CatalogCompression.pack(try JSONEncoder().encode(s), .lzma)), .int(id)])
        try db.query("INSERT INTO song_search (rowid, title, alt, words) VALUES (?, ?, ?, ?)",
                     [.int(id), .text(s.title), .text(s.altTitles.joined(separator: " ")), .text(s.searchWords)])
    }

    /// A contentless search index forgets an entry only when given the exact values it was indexed with.
    private func removeFromSearch(_ id: Int64, _ s: CatalogSong) throws {
        try db.query("INSERT INTO song_search (song_search, rowid, title, alt, words) VALUES ('delete', ?, ?, ?, ?)",
                     [.int(id), .text(s.title), .text(s.altTitles.joined(separator: " ")), .text(s.searchWords)])
    }

    public func delete(_ id: Int64) throws {
        guard let s = try song(id) else { return }
        try db.transaction {
            try removeFromSearch(id, s)
            try db.query("DELETE FROM songs WHERE id = ?", [.int(id)])
        }
    }

    /// Adds many songs in one transaction (thousands a second).
    public func addAll(_ songs: [CatalogSong]) throws -> [AddResult] {
        try db.transaction { try songs.map { try insert($0) } }
    }

    /// Folds the write-ahead log into the file and gives back free space: after a big import, or before copying it.
    public func compact(vacuum: Bool = false) throws {
        try db.exec("INSERT INTO song_search (song_search) VALUES ('optimize')")   // merge the index's pieces
        try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
        if vacuum { try db.exec("VACUUM") }
    }

    /// Bytes used by each table and index (for checking storage), when SQLite's dbstat is available.
    public func storage() -> [String: Int] {
        var out: [String: Int] = [:]
        for r in (try? db.query("SELECT name, sum(pgsize) FROM dbstat GROUP BY name")) ?? [] { out[r[0].text ?? "?"] = Int(r[1].int ?? 0) }
        if let b = try? db.query("SELECT sum(length(body)) FROM songs").first?[0].int { out["(song words, compressed)"] = Int(b) }
        return out
    }

    // MARK: Reading

    public func song(_ id: Int64) throws -> CatalogSong? {
        guard let blob = try db.query("SELECT body FROM songs WHERE id = ?", [.int(id)]).first?[0].blob,
              let json = CatalogCompression.unpack(blob, .lzma) else { return nil }
        return try JSONDecoder().decode(CatalogSong.self, from: json)
    }

    public func count(language: String? = nil) throws -> Int {
        let rows = try language.map { try db.query("SELECT count(*) FROM songs WHERE lang = ?", [.text($0)]) }
            ?? db.query("SELECT count(*) FROM songs")
        return Int(rows.first?[0].int ?? 0)
    }

    public func languages() throws -> [(String, Int)] {
        try db.query("SELECT lang, count(*) FROM songs GROUP BY lang ORDER BY count(*) DESC").map { ($0[0].text ?? "", Int($0[1].int ?? 0)) }
    }

    /// One page of the library, by title, optionally one language.
    public func list(language: String? = nil, offset: Int = 0, limit: Int = 50) throws -> [CatalogEntry] {
        let rows: [[CatalogDB.Value]]
        if let language {
            rows = try db.query("SELECT id, title, alt, lang, first FROM songs WHERE lang = ? ORDER BY title COLLATE NOCASE LIMIT ? OFFSET ?",
                                [.text(language), .int(Int64(limit)), .int(Int64(offset))])
        } else {
            rows = try db.query("SELECT id, title, alt, lang, first FROM songs ORDER BY title COLLATE NOCASE LIMIT ? OFFSET ?",
                                [.int(Int64(limit)), .int(Int64(offset))])
        }
        return rows.map(entry)
    }

    /// Search titles, other titles, lines and romanized lines. Every word typed must match the start of a word,
    /// so "ennu kan" finds a song with "ennu kaanum" in its Manglish. Best matches first.
    public func search(_ text: String, language: String? = nil, limit: Int = 50) throws -> [CatalogEntry] {
        let terms = CatalogText.normalized(text).lowercased()
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .filter { !$0.isEmpty }
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"*" }
        guard !terms.isEmpty else { return try list(language: language, limit: limit) }
        let match = terms.joined(separator: " ")
        var sql = """
            SELECT s.id, s.title, s.alt, s.lang, s.first FROM song_search f JOIN songs s ON s.id = f.rowid
            WHERE song_search MATCH ?
            """
        var args: [CatalogDB.Value] = [.text(match)]
        if let language { sql += " AND s.lang = ?"; args.append(.text(language)) }
        // Titles weigh most, then other titles, then the words.
        sql += " ORDER BY bm25(song_search, 10.0, 5.0, 1.0) LIMIT ?"
        args.append(.int(Int64(limit)))
        return try db.query(sql, args).map(entry)
    }

    private func entry(_ r: [CatalogDB.Value]) -> CatalogEntry {
        CatalogEntry(id: r[0].int ?? 0, title: r[1].text ?? "", altTitles: r[2].text ?? "", language: r[3].text ?? "", firstLine: r[4].text ?? "")
    }
}
