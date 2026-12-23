## What this is
- Shared utilities for Sefer Design Co. apps, as one Swift package, laid out like SeferDesign/brand: `Package.swift` stays at the root (SwiftPM reads it there) and points into `packages/apple`.

## Rules
- Nothing drawn lives here. A control goes in `SeferUI` (SeferDesign/brand), taking its data as props; here there is only logic and the glue that hands it that data (`UpdateStatusLine.swift`).
- Nothing app-specific: no app's API, types or names.
- A request from an app carries only its bundle identifier and what it wants. Never let it name a path, a command, a branch or a make target.
- iOS 27 and macOS 27 only. `SDCUpdate` must build for both; `sdc-update` is Mac only.
- Nothing private in tracked files: no team ids, emails, hostnames or secrets.

## Checks
- `swift test`. CI does not run it, so run it before merging.
- To build against a local brand checkout: `swift package edit brand --path ../brand` (`swift package unedit brand` to go back).

## Releases
- Git tags `vYEAR.MONTH.N`, cut with `scripts/release.sh`. Don't tag or push a tag unless asked.
