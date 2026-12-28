import SwiftUI

/// The defaults describe an area view on its own, outside the stack of kept-alive areas.
extension EnvironmentValues {
    /// How the enclosing area is shown.
    @Entry var areaPresence: AreaPresence = .settled
    /// Whether the enclosing area puts its items into the window toolbar.
    @Entry var showsAreaToolbar: Bool = true
}

extension View {
    /// Tells a kept-alive area when it was arrived at or left.
    ///
    /// `arrive` runs at once on the first visit, so that no empty state flashes. On later visits
    /// it runs once the area has settled, with its content already on screen. `leave` runs when a
    /// shown area is hidden or removed.
    func onAreaVisit(
        arrive: @escaping () -> Void = {}, leave: @escaping () -> Void = {}
    ) -> some View {
        modifier(AreaVisit(arrive: arrive, leave: leave))
    }

    /// Closes the popover, sheet or dialog behind `isShown` when the area is left.
    func dismissedOnAreaLeave(_ isShown: Binding<Bool>) -> some View {
        onAreaVisit(leave: { isShown.wrappedValue = false })
    }

    /// Calls `action` after every `interval` for as long as the area is settled on.
    ///
    /// `action` and `interval` are captured when the area settles, so `action` has to read
    /// changing state through a reference.
    func pollWhileAreaSettled(
        every interval: Duration, _ action: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(AreaPolling(interval: interval, action: action))
    }
}

private struct AreaVisit: ViewModifier {
    let arrive: () -> Void
    let leave: () -> Void

    @Environment(\.areaPresence) private var presence
    @State private var isShown = false
    @State private var hasArrivedSinceHidden = false

    func body(content: Content) -> some View {
        content
            .onChange(of: presence, initial: true) { previous, current in
                // Only the initial call, when the view appears, passes the same value twice.
                follow(current, isAppearing: previous == current)
            }
            .onDisappear { depart() }
    }

    private func follow(_ presence: AreaPresence, isAppearing: Bool) {
        guard presence != .hidden else { return depart() }
        isShown = true
        guard !hasArrivedSinceHidden, isAppearing || presence == .settled else { return }
        hasArrivedSinceHidden = true
        arrive()
    }

    private func depart() {
        guard isShown else { return }
        isShown = false
        hasArrivedSinceHidden = false
        leave()
    }
}

private struct AreaPolling: ViewModifier {
    let interval: Duration
    let action: @MainActor () -> Void

    @Environment(\.areaPresence) private var presence

    func body(content: Content) -> some View {
        let isSettled = presence == .settled
        return content.task(id: isSettled) { [interval, action] in
            guard isSettled else { return }
            await pollUntilCancelled(every: interval, action)
        }
    }
}

/// Calls `action` after every `interval` until the task is cancelled, and never after that.
@MainActor func pollUntilCancelled(
    every interval: Duration, _ action: @MainActor () -> Void
) async {
    // The sleep does not throw when it had already ended and only the main actor was busy, so the
    // task is checked again before the action.
    while (try? await Task.sleep(for: interval)) != nil, !Task.isCancelled {
        action()
    }
}
