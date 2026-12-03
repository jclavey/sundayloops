import Foundation

/// Editing the layer stack. Index 0 is the background: there is always exactly
/// one, it can't be removed, and nothing moves below it.
extension Project {
    /// More layers than this still work, but the preview may drop frames.
    public static let softLayerLimit = 8

    public var overLayerLimit: Bool { layers.count - 1 > Self.softLayerLimit }

    public func index(of id: UUID) -> Int? { layers.firstIndex { $0.id == id } }

    /// Adds a layer above `aboveID` (or at the top) and returns its index.
    @discardableResult
    public mutating func addLayer(_ layer: Layer, above aboveID: UUID? = nil) -> Int {
        let at = aboveID.flatMap(index(of:)).map { $0 + 1 } ?? layers.count
        layers.insert(layer, at: max(at, 1))
        return max(at, 1)
    }

    /// Removes a layer. The background can't be removed. Returns the id of the
    /// layer to select next (the one below, or the background).
    @discardableResult
    public mutating func removeLayer(_ id: UUID) -> UUID? {
        guard let i = index(of: id), i > 0 else { return nil }
        layers.remove(at: i)
        return layers[i - 1].id
    }

    /// Copies a layer, with a new id, just above it. Returns the copy's id.
    @discardableResult
    public mutating func duplicateLayer(_ id: UUID) -> UUID? {
        guard let i = index(of: id), i > 0 else { return nil }
        var copy = layers[i]
        copy.id = UUID()
        copy.name = layers[i].name + " copy"
        layers.insert(copy, at: i + 1)
        return copy.id
    }

    /// Moves a layer up (positive) or down (negative) the stack, staying above the background.
    public mutating func moveLayer(_ id: UUID, by delta: Int) {
        guard let i = index(of: id), i > 0 else { return }
        let to = min(max(i + delta, 1), layers.count - 1)
        guard to != i else { return }
        let l = layers.remove(at: i)
        layers.insert(l, at: to)
    }

    public func canMove(_ id: UUID, by delta: Int) -> Bool {
        guard let i = index(of: id), i > 0 else { return false }
        let to = i + delta
        return to >= 1 && to < layers.count
    }

    /// Moves layers given as stack indices to a destination stack index (as
    /// `Array.move(fromOffsets:toOffset:)`), keeping the background at 0.
    public mutating func moveLayers(fromOffsets source: IndexSet, toOffset destination: Int) {
        let source = source.filteredIndexSet { $0 > 0 && $0 < layers.count }
        guard !source.isEmpty else { return }
        let moving = source.map { layers[$0] }
        let dest = destination - source.count(in: 0..<min(destination, layers.count))
        for i in source.reversed() { layers.remove(at: i) }
        layers.insert(contentsOf: moving, at: min(max(dest, 1), layers.count))
    }

    /// The same, with offsets counted from the top of the stack, as the layer
    /// list shows it (the background isn't one of the rows).
    public mutating func moveLayers(fromTopDownOffsets source: IndexSet, toTopDownOffset destination: Int) {
        let n = layers.count
        // Row r is stack index n-1-r. Inserting before row d is inserting before stack index n-d.
        moveLayers(fromOffsets: IndexSet(source.map { n - 1 - $0 }), toOffset: n - destination)
    }
}
