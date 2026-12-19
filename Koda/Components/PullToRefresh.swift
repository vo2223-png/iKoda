import SwiftUI

extension View {
    /// Pull down to reload. On the iPhone and iPad a round arrow in a glass circle follows the pull and
    /// spins while it loads; the content is never pushed down to make room for it, so the screen can't
    /// be left hanging when the load ends. On the Mac the system's own refresh.
    @ViewBuilder
    func pullToRefresh(_ action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        #if os(iOS)
        modifier(PullToRefresh(action: action))
        #else
        refreshable(action: action)
        #endif
    }
}

#if os(iOS)
private struct PullToRefresh: ViewModifier {
    let action: @MainActor @Sendable () async -> Void
    @State private var pull = Pull(distance: 0, inset: 0)
    @State private var refreshing = false

    /// How far past the top the scroll view is, and how tall the bars over it are.
    private struct Pull: Equatable {
        var distance: CGFloat
        var inset: CGFloat
    }

    /// The pull that counts, and the room the circle takes while it loads.
    private static let trigger: CGFloat = 72
    private static let hold: CGFloat = 56
    private static let size: CGFloat = 40
    /// The load shows at least this long, so a fast one is still seen to have happened.
    private static let shortest: Duration = .milliseconds(700)

    private var armed: Bool { pull.distance >= Self.trigger }

    func body(content: Content) -> some View {
        content
            // While it loads the page sits a little lower, to make room, and comes back when it is done.
            // Moved, not inset: nothing of the scroll view is changed, so there is nothing to be left behind.
            .offset(y: refreshing ? Self.hold : 0)
            .onScrollGeometryChange(for: Pull.self) { geometry in
                Pull(distance: max(0, -(geometry.contentOffset.y + geometry.contentInsets.top)), inset: geometry.contentInsets.top)
            } action: { _, new in
                pull = new
            }
            // The finger lifting after a long enough pull starts the load.
            .onScrollPhaseChange { old, new in
                guard old == .interacting, new != .interacting, armed, !refreshing else { return }
                refresh()
            }
            .overlay(alignment: .top) { indicator }
            .sensoryFeedback(.impact(weight: .light), trigger: armed) { _, now in now && !refreshing }
    }

    @ViewBuilder
    private var indicator: some View {
        if refreshing || pull.distance > 4 {
            let progress = min(1, pull.distance / Self.trigger)
            RefreshArrow(progress: refreshing ? 1 : progress, spinning: refreshing)
                .frame(width: Self.size, height: Self.size)
                .glassEffect(.regular, in: .circle)
                .scaleEffect(refreshing ? 1 : 0.6 + 0.4 * progress)
                .opacity(refreshing ? 1 : progress)
                .offset(y: pull.inset + (Self.hold - Self.size) / 2 + (refreshing ? 0 : min(pull.distance, 96) * 0.3))
                .animation(.smooth(duration: 0.25), value: refreshing)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func refresh() {
        withAnimation(.smooth(duration: 0.25)) { refreshing = true }
        Task {
            let clock = ContinuousClock()
            let began = clock.now
            await action()
            let left = Self.shortest - (clock.now - began)
            if left > .zero { try? await Task.sleep(for: left) }
            withAnimation(.smooth(duration: 0.3)) { refreshing = false }
        }
    }
}

/// A line drawn round in a circle, ending in an arrowhead: it lengthens as the pull does and turns
/// while it loads. With Reduce Motion it is drawn whole and stays still.
private struct RefreshArrow: View {
    let progress: CGFloat
    let spinning: Bool
    @State private var turn: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ArcArrow(sweep: 0.14 + 0.66 * progress)
            .stroke(.primary, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 18, height: 18)
            .rotationEffect(.degrees(spinning ? 270 + turn : progress * 270))
            .task(id: spinning) {
                guard spinning, !reduceMotion else { return }
                turn = 0
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turn = 360 }
            }
    }
}

/// An arc from the top, clockwise for `sweep` of the circle, with an arrowhead where it ends.
private nonisolated struct ArcArrow: Shape {
    var sweep: CGFloat

    var animatableData: CGFloat {
        get { sweep }
        set { sweep = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let end = Angle.degrees(-90 + 360 * Double(sweep))
        var path = Path()
        // SwiftUI's paths are drawn in a flipped plane: "not clockwise" is clockwise on the screen.
        path.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: end, clockwise: false)

        // The head: two short strokes back from the tip, either side of the way the arc is going.
        let angle = end.radians
        let tip = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        let back = CGPoint(x: sin(angle), y: -cos(angle))
        let length: CGFloat = 5.5
        for turn in [0.75, -0.75] {
            let c = cos(turn), s = sin(turn)
            let direction = CGPoint(x: back.x * c - back.y * s, y: back.x * s + back.y * c)
            path.move(to: CGPoint(x: tip.x + direction.x * length, y: tip.y + direction.y * length))
            path.addLine(to: tip)
        }
        return path
    }
}
#endif
