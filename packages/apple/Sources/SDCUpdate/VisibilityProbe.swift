import SwiftUI

/// Tells whether the view it is behind can be seen. SwiftUI says nothing when a sidebar collapses (no `onDisappear`, the same
/// frame), so this asks AppKit or UIKit.
struct VisibilityProbe {
    @MainActor final class Handle {
        weak var view: PlatformView?

        var isShowing: Bool {
            guard let view, let window = view.window else { return false }
            #if os(macOS)
            return window.isVisible && !view.isHiddenOrHasHiddenAncestor
            #else
            var next: UIView? = view
            while let each = next {
                if each.isHidden { return false }
                next = each.superview
            }
            return window.bounds.contains(view.convert(view.bounds.origin, to: nil))
            #endif
        }
    }

    var handle: Handle
}

#if os(macOS)
typealias PlatformView = NSView

extension VisibilityProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        handle.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#else
typealias PlatformView = UIView

extension VisibilityProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        handle.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
#endif
