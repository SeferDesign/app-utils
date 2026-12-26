import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    /// Says whether any of the window this view is in can be seen. On the Mac that is not the case when it is closed, minimized,
    /// hidden with the app, wholly covered, on another space, or while the display sleeps (SwiftUI's `scenePhase` says none of that).
    /// On an iPhone or iPad it says so once, as true: use `scenePhase` there.
    public func onWindowVisibilityChange(_ action: @escaping (Bool) -> Void) -> some View {
        #if os(macOS)
        background(WindowVisibilityReader(changed: action).accessibilityHidden(true))
        #else
        onAppear { action(true) }
        #endif
    }
}

#if os(macOS)
private struct WindowVisibilityReader: NSViewRepresentable {
    var changed: (Bool) -> Void

    func makeNSView(context: Context) -> WindowVisibilityView {
        let view = WindowVisibilityView()
        view.changed = changed
        return view
    }

    func updateNSView(_ view: WindowVisibilityView, context: Context) { view.changed = changed }
}

private final class WindowVisibilityView: NSView {
    var changed: (Bool) -> Void = { _ in }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(report), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        // After this turn: SwiftUI state cannot be set while the view is being put in its window.
        Task { @MainActor [weak self] in self?.report() }
    }

    @objc private func report() {
        changed(window?.occlusionState.contains(.visible) ?? false)
    }
}
#endif
