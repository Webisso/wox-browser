import Foundation

/// Kapatıp açınca geri gelecek sekmeler.
struct Session: Codable, Equatable {
    struct SavedTab: Codable, Equatable {
        var url: URL?
        var title: String
    }
    var tabs: [SavedTab]
    var activeIndex: Int
}
