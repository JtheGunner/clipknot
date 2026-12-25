/// How a kept-alive area is currently shown.
enum AreaPresence: Equatable {
    /// Alive but not selected.
    case hidden
    /// Selected, but not yet settled on.
    case arriving
    /// Selected and settled on.
    case settled
}

/// The areas kept alive once visited, and the one the window has settled on. The settled area
/// owns the toolbar, so a newly selected area leaves it to the previous one until `settle(on:)`.
///
/// The queries take the selected area because the view body runs before `onChange` updates the
/// stack.
struct AreaStack: Equatable {
    private(set) var visited: Set<AppArea>
    private(set) var settled: AppArea

    /// A stack that starts on `selected`, the area the window opens with.
    init(selected: AppArea) {
        visited = [selected]
        settled = selected
    }

    /// Records a change of selection; both areas stay alive.
    mutating func visit(from previous: AppArea, to next: AppArea) {
        visited.formUnion([previous, next])
    }

    mutating func settle(on area: AppArea) {
        settled = area
    }

    /// Drops the areas that are no longer offered. A dropped settled area hands over to
    /// `selected`.
    mutating func keep(available: [AppArea], selected: AppArea) {
        visited.formIntersection(available)
        if !available.contains(settled) {
            settled = selected
        }
    }

    /// The areas to keep in the view hierarchy, in the order of `available`.
    func kept(available: [AppArea], selected: AppArea) -> [AppArea] {
        available.filter { visited.contains($0) || $0 == selected }
    }

    func presence(of area: AppArea, selected: AppArea) -> AreaPresence {
        guard area == selected else { return .hidden }
        return area == settled ? .settled : .arriving
    }

    func ownsToolbar(_ area: AppArea) -> Bool {
        area == settled
    }
}
