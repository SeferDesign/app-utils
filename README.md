# app-utils

Shared utilities for Sefer Design Co. apps, as a Swift package: pacing repeating work to save power, and updating an app from its own checkout on your Mac.

| Product | What it is |
| --- | --- |
| `SDCPower` | Whether anyone can see the app and whether the device is saving power or offline, and repeating work paced by that, backing off after failures |
| `SDCUpdate` | What an app links: which release it is, the periodic check, progress and messages (in the sidebar, or a toast without one) |
| `sdc-update` | The Mac helper that pulls and builds, installed once for every app |

The controls themselves (`SidebarStatusLine`, `StepProgressBar`, `Toast`) are `SeferUI`'s, in [brand](https://github.com/SeferDesign/brand).

## The helper

```sh
make install TEAM=ABCDE12345   # builds, signs, and loads a background job that waits for an app to ask
~/.sdc-update/bin/sdc-update list   # the apps it may build
```

It is not updated with the apps: after a change to `sdc-update`, run `make install` again.

Its log is `~/.sdc-update/sdc-update.log`; each app's last build output is beside it, in `<bundle-id>.log`.

## Installing an app

An app's install target builds, then hands the result over:

```sh
~/.sdc-update/bin/sdc-update replace build/Release/Biz.app /Applications/Biz.app --repo "$repo"
```

It asks the installed copy to quit and waits (`--wait`, 30 seconds), leaving any other copy running; replaces it; registers the checkout; and opens it (`--no-open` not to). `--also` names a copy under an earlier name to quit and remove.

## Adding it to an app

See [docs/adopting.md](docs/adopting.md).

## How it works

A sandboxed app cannot run `git` or `make`. It writes a request into an app group folder that only your team's apps can reach, which `sdc-update` watches (and looks in every 15 seconds, should the watch miss one) and answers in. (launchd cannot start it on demand: it does not see files arrive there.) A request names an app, never a path or a command: those come from the helper's own registry (`~/.sdc-update/apps.json`).

- **Check:** the newest `YYYY.MM.NNN` tag at the checkout's remote.
- **Update:** refuses uncommitted changes, asks before leaving another branch, then checks out the default branch, pulls and runs `make -C apple <target>`, which has 30 minutes.

Updating a phone is not covered: a phone cannot reach the Mac's folder. An app with its own server can give `AppUpdater` another `UpdateBackend`.

## Releasing

`scripts/release.sh [--push]` tags `vYEAR.MONTH.N`. Pushing the tag creates the GitHub release and its notes.
