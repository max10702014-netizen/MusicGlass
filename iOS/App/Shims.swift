import Foundation

/// 괄호 안 글자까지 살린 비교용 문자열
func flatText(_ s: String) -> String {
    String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
}

/// "Miiro (미로), DIEIN" → "Miiro"
func primaryArtist(_ artist: String) -> String {
    let first = artist.components(separatedBy: ",").first ?? artist
    return first.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
}

/// 맥 앱과 공유하는 가사 코드가 찾는 자리 (아이폰은 스포티파이 로그인 없이 옮겨 온 매칭만 쓴다)
@MainActor final class SpotifyAccount {
    static let shared = SpotifyAccount()
    func spotifyID(for t: Track) async -> String? { Store.shared.spotifyID(forYouTube: t.id) }
}

struct SPTrack: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let artists: [String]
    let album: String
    let durationMs: Int
    let image: String?
    var artistText: String { artists.joined(separator: ", ") }
}

struct SPPlaylist: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let image: String?
    let count: Int?
    let owner: String?
    let readable: Bool
}

struct YTPlaylist: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let thumbnail: String?
    let count: Int?
}

/// 영상이 노래가 아닌 것(무대·직캠·가사 영상·라이브 등)처럼 보이는지
func looksNonMusic(_ title: String) -> Bool {
    let t = title.lowercased()
    let pats = [#"\blive\b"#, "라이브", #"\bm/?v\b"#, "뮤직비디오", "music video", "가사", "lyric", "방송", "직캠", "fancam",
                #"\bcam\b"#, "cover", "커버", "karaoke", "노래방", "inst", "1시간", "1 hour", "stage", "무대", "full album",
                "concert", "콘서트", "teaser", "티저", "reaction", "반응", "playlist", "플레이리스트", #"\b4k\b"#, "performance",
                "엠카운트다운", "인기가요", "뮤직뱅크", "음악중심", "스케치북", "the first take", "it's live", "killing voice", "킬링보이스"]
    return pats.contains { t.range(of: $0, options: .regularExpression) != nil }
}
