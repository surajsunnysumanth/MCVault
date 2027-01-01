import Foundation

/// Selection over an ordered list of assets, with the modifier behaviour a Mac DAM is expected to
/// have: plain click replaces, ⌘ toggles, ⇧ extends from the last plain/⌘ click.
///
/// In the core rather than the view so the rules can be tested: range selection is where
/// multi-select UIs usually go wrong (anchor lost, shift after command, deselecting the primary).
public struct SelectionState: Sendable, Equatable {
    /// Every selected id. Can be read as a set for drawing.
    public private(set) var ids: Set<Int64> = []
    /// The focused id — the one the inspector describes and the one ⇧ ranges from.
    public private(set) var primary: Int64?
    /// The anchor ⇧ extends from. Set by plain and ⌘ clicks, deliberately not by ⇧.
    public private(set) var anchor: Int64?

    public init() {}

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }
    public func contains(_ id: Int64) -> Bool { ids.contains(id) }

    /// Apply a click. `order` is the list of ids as currently displayed, in display order.
    public mutating func click(_ id: Int64, order: [Int64], command: Bool = false, shift: Bool = false) {
        guard order.contains(id) else { return }

        if shift, let from = anchor, let a = order.firstIndex(of: from), let b = order.firstIndex(of: id) {
            let range = a <= b ? a ... b : b ... a
            let span = Set(order[range])
            // ⌘⇧ adds a range to the existing selection; plain ⇧ replaces it.
            ids = command ? ids.union(span) : span
            primary = id
            return   // the anchor stays put so repeated ⇧ clicks re-range from the same place
        }

        if command {
            if ids.contains(id) {
                ids.remove(id)
                if primary == id { primary = ids.min() }
            } else {
                ids.insert(id)
                primary = id
            }
            anchor = id
            return
        }

        ids = [id]
        primary = id
        anchor = id
    }

    public mutating func selectAll(_ order: [Int64]) {
        ids = Set(order)
        primary = order.first
        anchor = order.first
    }

    public mutating func clear() {
        ids = []
        primary = nil
        anchor = nil
    }

    /// Follow rows that another row now stands for, such as the copy on a drive that is still connected.
    public mutating func follow(_ replacement: (Int64) -> Int64) {
        ids = Set(ids.map(replacement))
        primary = primary.map(replacement)
        anchor = anchor.map(replacement)
    }

    /// Keep the selection honest after a filter change: drop ids that are no longer displayed and
    /// never leave a dangling primary.
    public mutating func reconcile(with order: [Int64], autoSelectFirst: Bool = true) {
        let present = Set(order)
        ids.formIntersection(present)
        if let p = primary, !present.contains(p) { primary = ids.first }
        if let a = anchor, !present.contains(a) { anchor = primary }
        if ids.isEmpty, autoSelectFirst, let first = order.first {
            ids = [first]
            primary = first
            anchor = first
        }
    }
}
