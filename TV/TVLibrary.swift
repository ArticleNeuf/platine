import SwiftUI

enum MusicGenre {
    /// Une icône par genre (tags MusicBrainz et Last.fm) ; une note sinon.
    static func symbol(_ genre: String) -> String {
        let name = genre.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let table: [(String, String)] = [
            ("hip hop", "mic"), ("hip-hop", "mic"), ("rap", "mic"),
            ("metal", "bolt"), ("punk", "flame"), ("rock", "guitars"),
            ("electro", "waveform"), ("techno", "waveform"), ("house", "waveform"), ("dance", "figure.dance"),
            ("ambient", "cloud"), ("jazz", "music.quarternote.3"), ("blues", "music.quarternote.3"),
            ("classical", "building.columns"), ("classique", "building.columns"), ("opera", "theatermasks"),
            ("soul", "heart"), ("r&b", "heart"), ("funk", "sparkles"), ("disco", "sparkles"),
            ("reggae", "sun.max"), ("folk", "leaf"), ("country", "sun.dust"), ("pop", "star"),
            ("soundtrack", "film"), ("musical", "theatermasks"), ("chanson", "music.mic"), ("indie", "headphones"),
            ("alternative", "headphones"), ("latin", "sun.max"), ("world", "globe"),
        ]
        return table.first { name.contains($0.0) }?.1 ?? "music.note"
    }
}
