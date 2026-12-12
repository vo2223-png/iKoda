import SwiftUI
#if os(iOS)
import UIKit
#endif

extension View {
    /// A drag that starts out sideways: reported as the finger's x across this view. One that starts
    /// out up or down never begins, so the feed it sits in scrolls as if the view had no gesture.
    /// On the iPhone and iPad only; the Mac previews by hovering instead.
    @ViewBuilder
    func sidewaysScrub(isEnabled: Bool, began: @escaping () -> Void, moved: @escaping (CGFloat) -> Void,
                       ended: @escaping () -> Void) -> some View {
        #if os(iOS)
        if isEnabled {
            gesture(SidewaysScrub(began: began, moved: moved, ended: ended))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
/// Native recognizer so it takes part in UIKit's own arbitration with the scroll view: SwiftUI's
/// `DragGesture` begins for any direction and took vertical scrolls away from the feed.
private struct SidewaysScrub: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            began()
            moved(context.converter.localLocation.x)
        case .changed:
            moved(context.converter.localLocation.x)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}
#endif
