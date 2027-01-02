# Adding updates to an app

The app needs `YYYY.MM.NNN` releases (call the shared workflow, `.github/workflows/app-release.yml`, on a push to the default branch), an `apple/Makefile` target that installs the Mac app (`install-mac`), and the brand package.

1. **Package.** Add `https://github.com/SeferDesign/app-utils` and link `SDCUpdate` to the app target. Ask for a version range up to `3000.0.0` (`"2027.1.1"..<"3000.0.0"` in a `Package.swift`): the version is the date, so "up to next major" stops at the end of the year.
2. **App group.** Add `$(DEVELOPMENT_TEAM).com.seferdesign.update` to the Mac app's `com.apple.security.application-groups` entitlement, and the same string to Info.plist as `SDCUpdateGroup`.
3. **Version.** Stamp `SDCVersion` in Info.plist with `sdc-update version <checkout>` (the release, or `dev-<commit>`), and `SDCBranch` with `sdc-update version <checkout> --branch` (optional).
4. **Icons.** The asset catalog needs the Lucide icons `package`, `code-xml`, `download`, `hourglass`, `circle-check` and `triangle-alert`.
5. **Views.**

   ```swift
   import SDCUpdate

   @State private var updater = AppUpdater(name: "Biz")

   RootView().appUpdates(updater)     // once: the branch question, the periodic check, toasts where there is no sidebar
   UpdateStatusLine(updater)          // at the foot of the sidebar
   ```

6. **Install script.** Hand the built app to the helper, which quits the installed copy, replaces it, registers the checkout and reopens it (see the [README](../README.md#installing-an-app)):

   ```sh
   "$HOME/.sdc-update/bin/sdc-update" replace "$BUILT_APP" /Applications/Biz.app --repo "$repo"
   ```

## Progress

The bar follows the output of the install target: it moves to "Installing…" on a line `Building <app>: done` (what the apps' `run_quiet` prints). For steps of its own after that, a target prints `@sdc:step 0.92 Updating the command…`.
