import Foundation

/// Lets one action through and stops the rest, so a fast double tap can't do a thing twice (Fable, PR #168 pass,
/// Dec 17, 2026: a double tap on Save with "birthday" typed in the line could add two people).
struct OnceGate {
    private(set) var isOpen = true

    /// True the first time only.
    mutating func pass() -> Bool {
        guard isOpen else { return false }
        isOpen = false
        return true
    }
}
