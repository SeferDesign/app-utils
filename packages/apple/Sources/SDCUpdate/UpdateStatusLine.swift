import SDCUpdateCore
import SeferUI
import SwiftUI

// Glue only: these hand the updater's state to SeferUI's controls and SwiftUI's own dialogs. Anything drawn belongs in SeferUI.

/// The build at the foot of the sidebar, shown only when it is not an up-to-date release: "Update available: …", a
/// development build (a click offers the newest release, after asking), the progress of an update, or for a moment what a check or
/// an update said.
public struct UpdateStatusLine: View {
    var updater: AppUpdater
    @State private var asking = false
    @State private var id = UUID()
    @State private var probe = VisibilityProbe.Handle()

    public init(_ updater: AppUpdater) { self.updater = updater }

    public var body: some View {
        // The stack stays put as the line changes, and so does the probe behind it; on `content` it would be made anew each time.
        VStack(alignment: .leading, spacing: 0) { content }
            .background(alignment: .center) { VisibilityProbe(handle: probe).frame(width: 0, height: 0) }
            .onAppear { updater.lines[id] = { [probe] in probe.isShowing } }
            .onDisappear { updater.lines[id] = nil }
            .task(id: updater.toast?.id) { await show(updater.toast) }
    }

    /// The message to show here. Progress has its bar, and "Update available" is what the line says anyway.
    private var message: Toast? {
        guard let toast = updater.toast, toast.kind != .progress else { return nil }
        if case .behind = updater.status, toast.action != nil { return nil }
        return toast
    }

    /// Reads the message out and takes it away when its time is up, as the toast would.
    private func show(_ toast: Toast?) async {
        guard let toast, toast.kind != .progress, probe.isShowing else { return }
        AccessibilityNotification.Announcement(toast.text).post()
        guard let seconds = toast.seconds, (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
        if updater.toast?.id == toast.id { updater.toast = nil }
    }

    @ViewBuilder private var content: some View {
        if let progress = updater.progress {
            StepProgressBar(progress.text, fraction: progress.fraction)
                .padding(.horizontal, SidebarMetrics.rowPadding).padding(.vertical, 4)
        } else if let message {
            SidebarStatusLine(message.text, icon: message.kind == .failure ? "triangle-alert" : "circle-check",
                              tone: message.kind == .failure ? .danger : message.action == nil ? .success : .muted,
                              trailingIcon: message.action == nil ? nil : "download", lines: 6) {
                updater.toast = nil
                message.action?.perform()
            }
        } else {
            switch updater.status {
            case .behind(let release):
                SidebarStatusLine("Update available: \(release.version)", icon: "download", tone: .attention) { Task { await updater.installUpdate() } }
                    .help("You have \(updater.running). Update to \(release.version)")
            case .development(let release?):
                SidebarStatusLine(updater.label, icon: "code-xml", tone: .muted, isBusy: updater.checking, trailingIcon: "download") { asking = true }
                    .help("This is a development build. Install the newest release, \(release.version)")
                    .confirmationDialog("Install release \(release.version)?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Install \(release.version)") { Task { await updater.installUpdate() } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("You have a development build (\(updater.running)). The release will be installed over it.")
                    }
            // An up-to-date release says nothing, unless a check is under way: the line is for what is unusual (brand, guidelines/ux.md).
            case .current where !updater.checking, .unknown where !updater.checking:
                EmptyView()
            case .development(nil), .current, .unknown:
                SidebarStatusLine(updater.checking ? "Checking for updates…" : updater.label,
                                  icon: BuildStatus.isDevelopment(updater.running) ? "code-xml" : "package",
                                  isBusy: updater.checking,
                                  action: updater.canCheck ? { Task { await updater.checkForUpdate() } } : nil)
                    .help(updater.canCheck ? "Check for a newer release" : updater.label)
            }
        }
    }
}

private struct AppUpdatesModifier: ViewModifier {
    @Bindable var updater: AppUpdater
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            // Only while there is no line to say it. The message is read first, so a change to it is always seen.
            .toast(Binding(get: { let toast = updater.toast; return updater.isLineShowing ? nil : toast }, set: { updater.toast = $0 }))
            .task(id: scenePhase == .background) {
                if scenePhase != .background { await updater.watch() }
            }
            .alert("Switch to \(updater.branchQuestion?.defaultBranch ?? "main") to update?",
                   isPresented: Binding(get: { updater.branchQuestion != nil }, set: { if !$0 { updater.branchQuestion = nil } }),
                   presenting: updater.branchQuestion) { question in
                Button("Switch and update") { Task { await updater.installUpdate(switchBranch: true) } }
                Button("Cancel", role: .cancel) {}
            } message: { question in
                Text("The checkout is on \(question.branch).")
            }
    }
}

extension View {
    /// Toasts where there is no sidebar line, the branch question and the periodic check. Put it once, on the app's main view.
    public func appUpdates(_ updater: AppUpdater) -> some View { modifier(AppUpdatesModifier(updater: updater)) }
}
