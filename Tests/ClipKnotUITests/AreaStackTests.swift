import Testing

@testable import ClipKnotUI

@Suite struct AreaStackTests {
    let all = AppArea.allCases

    @Test func theFirstAreaIsSettledAndOwnsTheToolbar() {
        let stack = AreaStack(selected: .clipboard)
        #expect(stack.presence(of: .clipboard, selected: .clipboard) == .settled)
        #expect(stack.ownsToolbar(.clipboard))
        #expect(stack.kept(available: all, selected: .clipboard) == [.clipboard])
    }

    @Test func aNewSelectionArrivesWhileTheOldAreaKeepsTheToolbar() {
        var stack = AreaStack(selected: .clipboard)
        // Before onChange has run, the new area is already kept.
        #expect(stack.kept(available: all, selected: .notes) == [.clipboard, .notes])
        stack.visit(from: .clipboard, to: .notes)
        #expect(stack.presence(of: .clipboard, selected: .notes) == .hidden)
        #expect(stack.presence(of: .notes, selected: .notes) == .arriving)
        #expect(stack.ownsToolbar(.clipboard))
        stack.settle(on: .notes)
        #expect(stack.presence(of: .notes, selected: .notes) == .settled)
        #expect(stack.ownsToolbar(.notes) && !stack.ownsToolbar(.clipboard))
    }

    @Test func quickSwitchesBackAndForthSettleOnTheLastSelection() {
        var stack = AreaStack(selected: .clipboard)
        stack.visit(from: .clipboard, to: .notes)
        stack.visit(from: .notes, to: .clipboard)
        #expect(stack.presence(of: .clipboard, selected: .clipboard) == .settled)
        #expect(stack.presence(of: .notes, selected: .clipboard) == .hidden)
        #expect(all.filter { stack.ownsToolbar($0) } == [.clipboard])
    }

    @Test func keptAreasFollowTheSidebarOrder() {
        var stack = AreaStack(selected: .settings)
        stack.visit(from: .settings, to: .snippets)
        #expect(stack.kept(available: all, selected: .snippets) == [.snippets, .settings])
    }

    @Test func aSwitchedOffModuleIsDroppedAndNeverOwnsTheToolbar() {
        var stack = AreaStack(selected: .notes)
        stack.visit(from: .notes, to: .settings)
        stack.keep(available: [.clipboard, .settings], selected: .settings)
        #expect(stack.visited == [.settings])
        #expect(stack.settled == .settings)
    }

    @Test func keepingLeavesAStillAvailableSettledAreaAlone() {
        var stack = AreaStack(selected: .notes)
        stack.visit(from: .notes, to: .settings)
        stack.keep(available: [.notes, .settings], selected: .settings)
        #expect(stack.visited == [.notes, .settings])
        #expect(stack.settled == .notes)
    }
}
