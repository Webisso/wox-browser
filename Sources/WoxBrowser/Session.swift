import Foundation

/// Kapatıp açınca geri gelecek sekmeler.
struct Session: Codable, Equatable {
    struct SavedTab: Codable, Equatable {
        var url: URL?
        var title: String
        var group: TabGroup.ID?
    }
    var tabs: [SavedTab]
    var activeIndex: Int
    var groups: [TabGroup]?
}
