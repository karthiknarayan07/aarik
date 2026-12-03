import Foundation

/// Which pages are picked in the grid, with the click rules of a Mac list: a plain click picks one page, ⌘-click
/// toggles one, ⇧-click extends from the last page clicked. On iPhone a tap toggles.
struct PDFPageSelection: Equatable {
    private(set) var selected: Set<Int> = []
    private var anchor: Int?

    var isEmpty: Bool { selected.isEmpty }
    var count: Int { selected.count }
    var ordered: [Int] { selected.sorted() }

    func contains(_ index: Int) -> Bool { selected.contains(index) }

    mutating func click(_ index: Int, command: Bool, shift: Bool) {
        if shift, let anchor {
            let range = min(anchor, index)...max(anchor, index)
            if command { selected.formUnion(range) } else { selected = Set(range) }
            return
        }
        if command {
            toggle(index)
        } else {
            selected = [index]
            anchor = index
        }
    }

    mutating func toggle(_ index: Int) {
        if selected.remove(index) == nil { selected.insert(index) }
        anchor = index
    }

    mutating func selectAll(count: Int) {
        selected = Set(0..<max(count, 0))
        anchor = nil
    }

    mutating func invert(count: Int) {
        selected = Set(0..<max(count, 0)).subtracting(selected)
        anchor = nil
    }

    mutating func selectAlternating(count: Int, odd: Bool) {
        selected = Set((0..<max(count, 0)).filter { $0.isMultiple(of: 2) == odd })
        anchor = nil
    }

    mutating func clear() {
        selected = []
        anchor = nil
    }
}
