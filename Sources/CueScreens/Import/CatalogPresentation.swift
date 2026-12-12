import ChurchfrontKit
import Foundation

/// Catalog songs (ChurchfrontKit) into the app's presentations, when a song is used in a service.
extension SongCatalog {
    /// The song as an ordinary presentation, ready for a service. The romanized line goes under each line.
    static func presentation(_ s: CatalogSong) -> Presentation {
        var groups: [SlideGroup] = []
        for g in s.groups {
            var sg = SlideGroup(name: g.name, color: SlideGroup.defaultColor(for: g.name))
            for lines in g.slides {
                var slide = Slide.text(lines.map(\.text).joined(separator: "\n"))
                let roman = lines.map { $0.roman ?? "" }
                if roman.contains(where: { !$0.isEmpty }) { slide.roman = roman.joined(separator: "\n") }
                sg.slides.append(slide)
            }
            groups.append(sg)
        }
        var p = Presentation(name: s.title, kind: .song, groups: groups)
        if let order = s.order, !order.isEmpty {
            let ids = order.compactMap { name in groups.first { $0.name == name }?.id }
            if !ids.isEmpty {
                let a = Arrangement(name: "Default", groupIDs: ids)
                p.arrangements = [a]
                p.arrangementID = a.id
            }
        }
        p.key = s.key
        if let c = s.copyright { p.ccli.publisher = c }
        if let n = s.ccli { p.ccli.songNumber = n }
        p.themeID = nil
        return p
    }
}
