import SDCUpdateCore
import SeferUI
import SwiftUI

// Glue only: these hand the updater's state to SeferUI's controls and SwiftUI's own dialogs. Anything drawn belongs in SeferUI.

/// The build at the foot of the sidebar: "Release 2026.12.092" (a click looks for a newer one), "Update available: …", a
/// development build (a click offers the newest release, after asking), or the progress of an update.
public struct UpdateStatusLine: View {
    var updater: AppUpdater
    @State private var asking = false

    public init(_ updater: AppUpdater) { self.updater = updater }

    public var body: some View {
        if let progress = updater.progress {
            StepProgressBar(progress.text, fraction: progress.fraction)
                .padding(.horizontal, SidebarMetrics.rowPadding).padding(.vertical, 4)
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
            .toast($updater.toast)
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
    /// Toasts, the branch question and the periodic check. Put it once, on the app's main view.
    public func appUpdates(_ updater: AppUpdater) -> some View { modifier(AppUpdatesModifier(updater: updater)) }
}
