import Foundation

extension Error {
    /// Short text for the screen. Grimoire errors keep their own text. Raw system text never shows.
    public func message(or fallback: String) -> String {
        switch self {
        case is SourceError, is LocalLibraryError: localizedDescription
        case let error as URLError where error.code == .notConnectedToInternet: "You’re offline. Check your connection."
        case is URLError: "Can’t reach the source. Check Tailscale."
        default: fallback
        }
    }
}
