import Foundation

/// One directory in the location hierarchy.
///
/// `depth` is relative to its volume root so the sidebar can indent without walking parents on
/// every draw. Counts are two numbers on purpose: `direct` is what sits in this folder, `subtotal`
/// is everything at or below it — a folder row showing 0 while holding 400 clips underneath is
/// the bug this avoids.
public struct FolderNode: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let depth: Int
    public var direct: Int = 0
    public var subtotal: Int = 0
    public var children: [String] = []

    public var hasChildren: Bool { !children.isEmpty }
    public var id: String { path }

    public init(path: String, name: String, depth: Int) {
        self.path = path
        self.name = name
        self.depth = depth
    }
}

public enum LocationTree {
    /// Builds the hierarchy from clip paths, creating intermediate directories even when they hold
    /// no clips directly — otherwise a deep tree collapses into a flat list of leaves, which is
    /// exactly what makes a folder pane read as raw and unstructured.
    public static func build(paths: [String], volumes: [String]) -> (roots: [String], index: [String: FolderNode]) {
        var index: [String: FolderNode] = [:]

        for (path, volume) in zip(paths, volumes) {
            let dir = (path as NSString).deletingLastPathComponent
            let chain = ancestorChain(of: dir, volume: volume)
            guard let leaf = chain.last else { continue }

            for (depth, step) in chain.enumerated() where index[step] == nil {
                index[step] = FolderNode(path: step, name: (step as NSString).lastPathComponent, depth: depth)
            }
            for i in 1 ..< chain.count {
                let parent = chain[i - 1]
                var kids = index[parent]?.children ?? []
                if !kids.contains(chain[i]) { kids.append(chain[i]) }
                index[parent]?.children = kids
            }
            index[leaf]?.direct += 1
        }

        // Subtotals, deepest first so children are complete before their parent sums them.
        let names = index.mapValues { $0.name }
        for path in index.keys.sorted(by: { index[$0]!.depth > index[$1]!.depth }) {
            guard var node = index[path] else { continue }
            node.subtotal = node.direct
            for child in node.children { node.subtotal += index[child]?.subtotal ?? 0 }
            node.children.sort { (names[$0] ?? "").localizedStandardCompare(names[$1] ?? "") == .orderedAscending }
            index[path] = node
        }

        let roots = index.values
            .filter { node in !index.values.contains { $0.children.contains(node.path) } }
            .map(\.path)
            .sorted { (names[$0] ?? "").localizedStandardCompare(names[$1] ?? "") == .orderedAscending }

        return (roots, index)
    }

    /// Preorder list of what the sidebar should draw, collapsing anything not expanded.
    public static func visible(roots: [String], index: [String: FolderNode], expanded: Set<String>) -> [FolderNode] {
        var out: [FolderNode] = []
        func visit(_ path: String) {
            guard let node = index[path] else { return }
            out.append(node)
            guard expanded.contains(path) else { return }
            for child in node.children { visit(child) }
        }
        for root in roots { visit(root) }
        return out
    }

    /// Directories between the volume root and `dir`, root first. Falls back to `dir` alone when the
    /// volume prefix does not match, so an unusual mount point never loses a folder.
    static func ancestorChain(of dir: String, volume: String) -> [String] {
        var candidates: [String] = []
        if volume.hasPrefix("/") { candidates.append(volume) }
        candidates.append("/Volumes/\(volume)")
        if !volume.isEmpty { candidates.append(volume) }

        let root = candidates.first { dir == $0 || dir.hasPrefix($0 + "/") } ?? dir
        guard dir != root else { return [root] }

        var chain: [String] = [dir]
        var walk = dir
        // Guard against a pathological loop if the prefix never matches.
        var guardCount = 0
        while walk != root, walk.hasPrefix(root + "/"), guardCount < 64 {
            walk = (walk as NSString).deletingLastPathComponent
            chain.insert(walk, at: 0)
            guardCount += 1
        }
        return chain.first == root ? chain : [root] + chain
    }
}
