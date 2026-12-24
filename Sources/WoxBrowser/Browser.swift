import Foundation
import Observation

/// Pencerenin durumu.
@Observable
final class Browser {
    let tab = Tab(url: URL(string: "https://example.com")!)
}
