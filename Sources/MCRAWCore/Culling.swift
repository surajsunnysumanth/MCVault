import Foundation

/// The arithmetic of a culling pass, kept out of the window so it can be argued about in a test.
///
/// A cull is a loop: act on the clip under the cursor, land on the next one, repeat. The two things worth
/// pinning down are that it never wraps (a fast pass would otherwise jump back to the top of a shoot without
/// anyone noticing) and that it says plainly when a filter has emptied the view underneath it.
public enum Culling {

    /// What a keystroke does. The letters mirror the culling keys photographers already know:
    /// `P` pick, `X` reject, `U` unflag.
    public enum Action: Equatable {
        case pick, reject, clear

        /// The flag value to store; `clear` stores 0, which is "no flag".
        public var flag: Int {
            switch self {
            case .pick: return 1
            case .reject: return -1
            case .clear: return 0
            }
        }

        /// Clearing is deliberate housekeeping, not part of the rhythm, so it does not move the cursor.
        public var advances: Bool { self != .clear }
    }

    /// Lower-case only: the caller resolves ⇧ into `.pick` before asking, so a table with two entries for the
    /// same letter would be a bug waiting to happen.
    public static func action(for character: String) -> Action? {
        switch character {
        case "x": return .reject
        case "p": return .pick
        case "u": return .clear
        default: return nil
        }
    }

    /// Where the selection lands after acting on `index` in a list that now holds `count` rows.
    ///
    /// Clamped, never wrapped; nil when there is nothing left to stand on (the filter removed everything).
    /// `stayed` is false when the mark itself took the row out of the view (a Picks filter, and the clip was
    /// rejected): the next clip has then moved up into its place, and going one further would skip it.
    public static func nextIndex(after index: Int, count: Int, stayed: Bool = true) -> Int? {
        guard count > 0 else { return nil }
        return min(max(index, 0) + (stayed ? 1 : 0), count - 1)
    }
}
