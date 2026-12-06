import SwiftUI
import UIKit

/// Toolbox (fork): hold-then-drag scrubbing that leaves the page free to scroll.
///
/// The Today heart rate card scrubbed with a SwiftUI `LongPressGesture` sequenced before a
/// `DragGesture(minimumDistance: 0)`. On iOS 18 and later that pair claims the touch inside a
/// ScrollView, so a vertical drag that started on the card never scrolled the page. A UIKit long press
/// behaves the way the scrub always meant to: if the finger moves more than 8 pt before the 0.25 s hold
/// lands, it fails and the scroll view's pan takes the drag; once the hold lands, it owns the touch, the
/// page stays put, and every later move reports a location until the finger lifts.
@available(iOS 18.0, *)
struct TBHoldToScrub: UIGestureRecognizerRepresentable {
    /// Called with the finger's x in the view's own space while scrubbing, and with nil when it ends.
    var onScrub: (CGFloat?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        // The same hold the SwiftUI gesture used: 0.25 s within 8 pt.
        recognizer.minimumPressDuration = 0.25
        recognizer.allowableMovement = 8
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onScrub(context.converter.localLocation.x)
        case .ended, .cancelled, .failed:
            onScrub(nil)
        default:
            break
        }
    }
}
