# tailrsync

<img src="Icon/AppIcon-1024.png" width="128" alt="tailrsync icon: a nine-tailed fox">

A small macOS app for copying folders to machines on your Tailscale tailnet with rsync over SSH.

- Pick a destination from your tailnet (`tailscale status`), or add an SSH host or alias.
- Browse the remote filesystem (files and folders) over SSH and double-click into folders. You can also create a folder there.
- **Send** copies from this Mac: drop folders or files in, then open the destination folder on the remote machine.
- **Get** copies to this Mac: select files or folders in the remote browser (⌘-click for several), then choose a local folder (Downloads by default).
- Folders are always copied *as folders*; the app never strips a trailing slash and spills their contents.
- **Dry Run** shows what would be copied. **Copy** shows byte progress, then verifies with a second dry run. **Verify** compares the source and destination at any time. A cancelled copy resumes where it left off.
- Shows whether the Tailscale path to the machine is direct or relayed through DERP, which is slower.
- Paths with spaces work. The app quotes the remote path for openrsync and rsync < 3.2.4, and leaves it alone for newer rsync.

## Requirements

- macOS 14+, with the Tailscale app or CLI installed.
- SSH key authentication to the destination (Remote Login turned on there). The app never prompts for passwords (`BatchMode=yes`), and it accepts a host key the first time it sees it (`StrictHostKeyChecking=accept-new`).
- It uses Homebrew's rsync if installed and falls back to the system `/usr/bin/rsync` (openrsync).

The login user comes from, in order: the **User** field, a `~/.ssh/config` block whose `HostName` matches the machine (e.g. `Host m2` / `HostName studio-mac` / `User jdoe`), then ssh's own defaults.

## Updates

On launch, the app checks this repo's latest GitHub release. If there's a newer version, an **Update to x.y.z** button appears in the toolbar. It downloads `tailrsync.zip`, verifies the signature, replaces the app and relaunches. **tailrsync → Check for Updates…** checks by hand.

To publish one:

```sh
scripts/release.sh 0.3.0 "What changed"   # bumps VERSION, tests, builds, tags, creates the release
```

## Build

```sh
scripts/build-app.sh       # → build/tailrsync.app (ad-hoc signed)
swift test                 # engine tests against a simulated remote shell
swift run                  # run without bundling
swift Icon/make-icon.swift # regenerate the app icon
```
