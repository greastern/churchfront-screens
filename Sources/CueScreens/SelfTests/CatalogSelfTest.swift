// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import ChurchfrontKit
import Foundation
import AppKit

/// Development check for the song catalog and Bible files: CUESCREENS_CATALOGTEST=<report.json> on a throwaway
/// library (CUESCREENS_LIBRARY). Opens no ports. Dedupe by words across titles, spacing, punctuation and both
/// Malayalam spellings; search in Malayalam script, Manglish and English; paging; delete; songs becoming
/// presentations with their romanized lines and sung order; storage size; a Bible converted and read back.
/// Every lyric here is made up. Writes every check as true or false plus "failed", then quits.
@MainActor
enum CatalogSelfTest {
    static func runIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CATALOGTEST"] else { return }
        Task { @MainActor in
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-test-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }

            // Stage display link: with no controller file the Stage tile keeps this app's own layout.
            let link = StageDisplayLink.shared
            check("stage link off without a controller", !link.configured && !link.connected && link.label == "controller off")
            check("stage link reads no file from an empty folder", StageDisplayLink.shared.stageURL == nil)
            // Only pages and streams on this Mac are used: the token is never sent anywhere else.
            check("stage link takes loopback urls", StageDisplayLink.loopbackURL("http://127.0.0.1:8787/stage?k=x") != nil
                  && StageDisplayLink.loopbackURL("http://localhost:8786/api/events") != nil
                  && StageDisplayLink.loopbackURL("http://[::1]:8787/") != nil)
            check("stage link refuses other hosts", StageDisplayLink.loopbackURL("http://192.168.1.20:8787/stage") == nil
                  && StageDisplayLink.loopbackURL("https://example.com/") == nil
                  && StageDisplayLink.loopbackURL("file:///etc/hosts") == nil
                  && StageDisplayLink.loopbackURL("http://127.0.0.1.example.com/") == nil)
            // A lost controller never leaves the tile LIVE.
            check("stage link not live when disconnected", !StageDisplayLink.onAir(connected: false, power: .on, showing: "stage")
                  && StageDisplayLink.onAir(connected: true, power: .on, showing: "stage")
                  && !StageDisplayLink.onAir(connected: true, power: .standby, showing: "stage"))
            // Event-stream lines with or without the space after the colon; comments ignored.
            check("stage link event lines", StageDisplayLink.eventField("event: status")! == ("event", "status")
                  && StageDisplayLink.eventField("data:{\"power\":\"on\"}")! == ("data", "{\"power\":\"on\"}")
                  && StageDisplayLink.eventField(": heartbeat") == nil)

            func line(_ t: String, _ rom: String? = nil) -> CatalogSong.Line { .init(text: t, roman: rom) }
            do {
                let cat = try SongCatalog(url: dir.appendingPathComponent("Songs.catalog"))

                // Made-up songs.
                let morning = CatalogSong(title: "Morning Light", language: "English", groups: [
                    .init(name: "Verse 1", slides: [[line("Morning light is on the hill"), line("Quiet water, standing still")]]),
                    .init(name: "Chorus", slides: [[line("Sing it out, the day is new"), line("Every hour belongs to you")]]),
                ], order: ["Verse 1", "Chorus", "Chorus"])
                // Malayalam with Manglish, chillu written the modern way (ൻ) and "nta" as ൻ്റ.
                let ml = CatalogSong(title: "പുതിയ പ്രഭാതം", altTitles: ["Puthiya Prabhatham"], language: "Malayalam", groups: [
                    .init(name: "Pallavi", slides: [[line("പുതിയ പ്രഭാതം വന്നു", "puthiya prabhaatham vannu"),
                                                     line("എൻ്റെ മനസ്സിൽ പാട്ട്", "ente manassil paattu")]]),
                    .init(name: "Charanam 1", slides: [[line("നീലാകാശം തെളിഞ്ഞു", "neelaakaasham thelinju")]]),
                ])
                guard case .added(let mid) = try cat.add(morning), case .added(let mlid) = try cat.add(ml) else {
                    check("songs added", false); throw CancellationError()
                }
                check("songs added", true)

                // The same words under another title, with other spacing, capitals and punctuation: one copy.
                var again = morning
                again.title = "Light In The Morning"
                again.groups[0].slides[0][0].text = "MORNING light,   is on the hill!"
                check("duplicate by words", try cat.add(again) == .duplicate(mid))
                check("duplicate keeps other title", try cat.song(mid)?.altTitles.contains("Light In The Morning") == true)
                check("found by other title", try cat.search("light in the morning").first?.id == mid)

                // The same Malayalam typed the old way: chillu as consonant + virama + joiner, and ന്റ for ൻ്റ.
                var oldStyle = ml
                oldStyle.title = "Puthiya Prabhatham (old file)"
                oldStyle.groups[0].slides[0][0].text = "പുതിയ പ്രഭാതം വന്നു"
                oldStyle.groups[0].slides[0][1].text = "എന്റെ മനസ്സി\u{0D32}\u{0D4D}\u{200D} പാട്ട്"
                check("duplicate across Malayalam spellings", try cat.add(oldStyle) == .duplicate(mlid))
                check("stored chillu is modern", try cat.song(mlid)?.groups[0].slides[0][1].text.contains("\u{200D}") == false)

                // Search: Malayalam word, Manglish start of a word, English title.
                check("search Malayalam", try cat.search("പ്രഭാതം").first?.id == mlid)
                check("search Manglish prefix", try cat.search("manass paat").first?.id == mlid)
                check("search title", try cat.search("morning").first?.id == mid)
                check("search language filter", try cat.search("morning", language: "Malayalam").isEmpty)
                check("count", try cat.count() == 2)
                check("languages", try Set(cat.languages().map(\.0)) == ["English", "Malayalam"])

                // A song becomes a presentation with its Manglish under each line and its sung order.
                if let s = try cat.song(mlid) {
                    let p = SongCatalog.presentation(s)
                    check("presentation groups", p.groups.map(\.name) == ["Pallavi", "Charanam 1"])
                    check("presentation roman lines", p.groups[0].slides[0].roman == "puthiya prabhaatham vannu\nente manassil paattu")
                    check("presentation words", p.groups[0].slides[0].plainText.hasPrefix("പുതിയ"))
                }
                if let s = try cat.song(mid) {
                    let p = SongCatalog.presentation(s)
                    let order = p.arrangements.first?.groupIDs.compactMap { id in p.groups.first { $0.id == id }?.name }
                    check("presentation order", order == ["Verse 1", "Chorus", "Chorus"])
                    check("english has no roman", p.groups[0].slides[0].roman == nil)
                }

                // A slide's romanized line survives saving, and older files without it still load.
                var slide = Slide.text("ഒന്ന്")
                slide.roman = "onnu"
                let back = try JSONDecoder().decode(Slide.self, from: try JSONEncoder().encode(slide))
                check("slide roman saves", back.roman == "onnu")
                let old = try JSONDecoder().decode(Slide.self, from: Data(#"{"label":"","elements":[]}"#.utf8))
                check("old slide loads", old.roman == nil)

                // Songs with a title and no words yet are not copies of each other.
                let blankA = try cat.add(CatalogSong(title: "Blank One")), blankB = try cat.add(CatalogSong(title: "Blank Two"))
                if case .added(let a) = blankA, case .added(let b) = blankB {
                    check("wordless songs not duplicates", a != b)
                    try cat.delete(a); try cat.delete(b)
                } else {
                    check("wordless songs not duplicates", false)
                }

                // Delete takes it out of search too.
                try cat.delete(mid)
                check("delete", try cat.song(mid) == nil && cat.search("morning").isEmpty)

                // Scale: 3,000 made-up songs in one go, paging, and bytes a song.
                var many: [CatalogSong] = []
                for i in 0..<3000 {
                    many.append(CatalogSong(title: "Test Song \(i)", language: i % 2 == 0 ? "English" : "Malayalam", groups: [
                        .init(name: "Verse 1", slides: [[line("Line one of number \(i) here", "lain onnu \(i)"), line("Line two goes on \(i * 7)", "lain randu \(i)")],
                                                        [line("Another slide for \(i)"), line("Closing words \(i * 3)")]]),
                        .init(name: "Chorus", slides: [[line("Chorus for song \(i)"), line("Sung together \(i)")]]),
                    ]))
                }
                let t0 = Date()
                let res = try cat.addAll(many)
                let secs = Date().timeIntervalSince(t0)
                r["add 3000 seconds"] = Double(Int(secs * 100)) / 100
                check("bulk add", res.allSatisfy { if case .added = $0 { return true }; return false })
                check("bulk add fast", secs < 10)
                let page1 = try cat.list(offset: 0, limit: 50), page2 = try cat.list(offset: 50, limit: 50)
                check("paging", page1.count == 50 && page2.count == 50 && Set(page1.map(\.id)).isDisjoint(with: page2.map(\.id)))
                let t1 = Date()
                let hit = try cat.search("lain randu 2999")
                r["search ms"] = Int(Date().timeIntervalSince(t1) * 1000)
                check("search in big library", hit.first?.title == "Test Song 2999")
                try cat.compact(vacuum: true)
                let size = (try? FileManager.default.attributesOfItem(atPath: cat.url.path)[.size] as? Int) ?? 0
                r["catalog bytes per song"] = size / 3001
                check("catalog compact", size / 3001 < 1500)
            } catch {
                r["catalog error"] = "\(error)"
                check("catalog ran", false)
            }

            // Manglish made from Malayalam (made-up words): clusters, a word-final virama, ട said "d", യ് at a word's
            // end, the double consonant, chillus, and English passing through.
            check("manglish nta", Manglish.romanize("എന്റെ") == "ente" && Manglish.romanize("എൻ്റെ") == "ente")
            check("manglish final u", Manglish.romanize("പാട്ട്") == "paattu")
            check("manglish d between vowels", Manglish.romanize("ചുവടുകൾ") == "chuvadukal")
            check("manglish final y", Manglish.romanize("കാട്ടിയായ്") == "kaattiyaay")
            check("manglish ng nj", Manglish.romanize("ഞങ്ങൾ") == "njangal")
            check("manglish double", Manglish.romanize("വന്നു") == "vannu")
            check("manglish long vowels", Manglish.romanize("കാലം") == "kaalam" && Manglish.romanize("നീ") == "nee")
            check("manglish final y before joiner", Manglish.romanize("വായ്\u{200C},") == "vaay,")
            check("manglish keeps other text", Manglish.romanize("Hallelujah, ആമേൻ!") == "Hallelujah, aamen!")
            // Script tag: a tie goes to the non-Latin script, the same on every run.
            check("script tie prefers non-Latin", CatalogText.script("ab അആ") == "Malayalam")
            // VerseVIEW text: tags removed, then entities decoded once, so "<" written as text survives.
            check("verseview entities after tags", VerseViewImport.clean("a &lt;b&gt; c") == "a <b> c"
                  && VerseViewImport.clean("x &amp;lt; y") == "x &lt; y" && VerseViewImport.clean("<i>Holy</i> &amp; true") == "Holy & true")
            // A file that can't be opened throws cleanly (its handle is closed once, not twice).
            check("catalog open failure throws", (try? SongCatalog(url: dir.appendingPathComponent("missing/none.catalog"), readOnly: true)) == nil)
            var noRoman = CatalogSong(title: "t", language: "Malayalam", groups: [.init(name: "Chorus", slides: [[.init(text: "പുതിയ ദിനം"), .init(text: "ഒന്ന്", roman: "own")]])])
            VerseViewImport.fillRoman(&noRoman)
            check("fill keeps own manglish", noRoman.groups[0].slides[0][1].roman == "own")
            check("fill makes missing manglish", noRoman.groups[0].slides[0][0].roman == "puthiya dinam")

            // Drawing: each line with its romanized line under it, smaller; the slide itself keeps them apart.
            var two = Slide.text("ഒന്ന്\nരണ്ട്")
            two.roman = "onnu\nrandu"
            let drawn = two.withRoman
            check("drawn interleaved", drawn.elements[0].text == "ഒന്ന്\nonnu\nരണ്ട്\nrandu")
            check("drawn roman smaller", drawn.elements[0].spans?.filter { $0.scale == Slide.romanScale }.count == 2)
            check("slide words unchanged", two.plainText == "ഒന്ന്\nരണ്ട്")
            check("no roman drawn as is", Slide.text("plain").withRoman.elements[0].spans == nil)

            // A Bible: the app's KJV converted to a store file and read back.
            if let kjv = Bundle.main.url(forResource: "KJV", withExtension: "json", subdirectory: "Bibles")
                ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Bibles/KJV.json") as URL? {
                do {
                    let file = dir.appendingPathComponent("KJV.bible")
                    try BibleStore.convert(json: kjv, to: file, language: "English")
                    let b = try BibleStore(url: file)
                    check("bible books", b.info.books.count == 66 && b.info.books.first == "Genesis")
                    check("bible verse", b.chapter(book: 1, chapter: 1).first?.hasPrefix("In the beginning God created") == true)
                    check("bible john 3", b.chapter(book: 43, chapter: 3).count == 36)
                    check("bible chapters", b.chapterCount(book: 19) == 150)
                    let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                    r["bible bytes"] = size
                    check("bible small", size < 2_000_000)
                } catch {
                    r["bible error"] = "\(error)"
                    check("bible ran", false)
                }
            }

            // Optional: a real VerseVIEW library (CUESCREENS_CATALOG_SAMPLE=<path to its song db>) imported into a
            // throwaway catalog, for sizes and counts only. Nothing from it is written to the report but numbers.
            if let sample = ProcessInfo.processInfo.environment["CUESCREENS_CATALOG_SAMPLE"] {
                do {
                    let t0 = Date()
                    let rep = try VerseViewImport.read(url: URL(fileURLWithPath: sample))
                    let cat = try SongCatalog(url: dir.appendingPathComponent("Sample.catalog"))
                    let res = try cat.addAll(rep.songs)
                    try cat.compact(vacuum: true)
                    let size = (try? FileManager.default.attributesOfItem(atPath: cat.url.path)[.size] as? Int) ?? 0
                    r["sample songs read"] = rep.songs.count
                    r["sample added"] = res.filter { if case .added = $0 { return true }; return false }.count
                    r["sample duplicates"] = res.filter { if case .duplicate = $0 { return true }; return false }.count
                    r["sample held back"] = rep.held.count
                    r["sample unpaired"] = rep.unpaired.count
                    r["sample given automatic manglish"] = rep.generated
                    r["sample languages"] = try cat.languages().map { "\($0.0): \($0.1)" }.joined(separator: ", ")
                    r["sample catalog bytes"] = size
                    r["sample storage"] = cat.storage().sorted { $0.value > $1.value }.map { "\($0.key) \($0.value / 1024) KB" }.joined(separator: "; ")
                    r["sample seconds"] = Double(Int(Date().timeIntervalSince(t0) * 10)) / 10
                    let withRoman = rep.songs.filter { $0.groups.contains { $0.slides.contains { $0.contains { $0.roman != nil } } } }.count
                    r["sample with romanized lines"] = withRoman
                } catch { r["sample error"] = "\(error)" }
            }

            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let data = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: out))
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
