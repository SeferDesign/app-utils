# Adding updates to an app

The app needs `YYYY.MM.NNN` release tags, an `apple/Makefile` target that installs the Mac app (`install-mac`), and the brand package.

1. **Package.** Add `https://github.com/SeferDesign/app-utils` and link `SDCUpdate` to the app target.
2. **App group.** Add `$(DEVELOPMENT_TEAM).com.seferdesign.update` to the Mac app's `com.apple.security.application-groups` entitlement, and the same string to Info.plist as `SDCUpdateGroup`.
3. **Version.** Stamp `SDCVersion` in Info.plist with the build's release number, or `dev-<commit>`. `SDCBranch` names a development build's branch (optional).
4. **Icons.** The asset catalog needs the Lucide icons `package`, `code-xml`, `download`, `hourglass`, `circle-check` and `triangle-alert`.
5. **Views.**

   ```swift
   import SDCUpdate

   @State private var updater = AppUpdater(name: "Biz")

   RootView().appUpdates(updater)     // once: the branch question, the periodic check, toasts where there is no sidebar
   UpdateStatusLine(updater)          // at the foot of the sidebar
   ```

6. **Install script.** After installing, register the checkout and reopen the app (the update quits it). A worktree is left out, so it never becomes what updates build:

   ```sh
   helper="$HOME/.sdc-update/bin/sdc-update"
   if [[ -x "$helper" && -d "$repo/.git" ]]; then "$helper" register com.seferdesign.biz "$repo"; fi
   open "$DEST_APP"
   ```

## Progress

The bar follows the output of the install target: it moves to "Installing…" on a line `Building <app>: done` (what the apps' `run_quiet` prints). For steps of its own after that, a target prints `@sdc:step 0.92 Updating the command…`.
