# iRemote

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/images/icon-dark.png">
    <img src="Docs/images/icon.png" width="128" alt="iRemote app icon">
  </picture>
</p>

iRemote is a remote desktop app for iPhone, iPad and iPhone Duo. It is built first for the Screen
Sharing server that ships with every Mac, speaking Apple's own protocol, including High Performance
mode, and works with any VNC server as a fallback.

<p align="center">
  <img src="Docs/images/duo-library.jpg" width="49%"
       alt="The library on an open iPhone Duo: three saved Macs, and two more found on the network">
  <img src="Docs/images/duo-session.jpg" width="49%"
       alt="A Mac's desktop filling an open iPhone Duo, with the control strip down one side">
</p>
<p align="center">
  <img src="Docs/images/duo-keyboard.jpg" width="30%"
       alt="A session on an iPhone Duo held upright, with the system keyboard and its bar of modifier keys">
  <img src="Docs/images/duo-laptop-pose.jpg" width="30%"
       alt="A half-open iPhone Duo: the Mac's desktop above the fold and a full Mac keyboard below it">
</p>
<p align="center">
  <em>On iPhone Duo: the library, a session, the system keyboard, and the Mac keyboard below the fold.</em>
</p>

## Features

- **Apple Screen Sharing.** Signs in with the Mac's account (SRP), encrypts the whole session, and
  supports both of the Mac's modes:
  - *High Performance*: low-latency HEVC 4:4:4 video (H.264 where the device cannot decode it), the
    Mac's sound, Retina virtual displays sized to this device or like the Mac's own, and up to two
    displays.
  - *Standard*: Full or Adaptive quality, any of the Mac's physical displays, and curtain mode.
  - Asking the signed-in user for permission, or opening a session of one's own.
- **Any VNC server**, through LibVNCClient, at Full quality or Adaptive, which lowers JPEG quality and
  then colours as the network slows.
- **SSH.** Tunnels a session over SSH, and browses, uploads and downloads the computer's files over SFTP,
  with Ed25519, ECDSA, RSA and Secure Enclave keys, and known hosts. Passwords and keys can require
  Face ID or Touch ID and be kept out of backups; keys can also go to iCloud Keychain.
- **VPN.** Starts a computer's IKEv2 or IPSec VPN before connecting, except on the Wi-Fi networks the
  computer is reached from directly, and stops it afterwards. Each computer can have a VPN of its own,
  set up by hand or from a configuration profile.
- **Files and clipboard.** Sends files to a Mac and drags them in and out with Apple's native file
  transfer; shares the clipboard on request or automatically.
- **Input.** Touch or Mac-style trackpad, with magnify, rotate, smart zoom, swipe and momentum scrolling
  passed through as real trackpad gestures; a hardware keyboard, mouse, trackpad or Apple Pencil; a
  keyboard bar with modifiers and function keys; a full Mac keyboard with a trackpad beside its keys,
  below the fold on iPhone Duo.
- **Displays.** Fits the remote display to the device, shows a second display in its own window on
  iPad, and drives an external monitor (mirrored, external only, or both displays).
- **Discovery.** Finds Macs and SSH servers nearby with Bonjour, unless turned off in Settings; passwords and keys stay in the keychain.
- **Resilience.** Falls back from High Performance to Standard on a poor network and reconnects after
  interruptions.

## Building

Needs a Mac with Xcode 27.1 or later (with the iOS platform), and nothing else: every dependency is
in the repository, so a clone builds without a network connection. The app runs on iOS and iPadOS 26
or later.

```
git clone <repository> && cd <repository>
open iRemote.xcodeproj     # choose your team under Signing & Capabilities, then run the iRemote scheme
```

To run on a device, the team needs a paid developer account: the app uses the Personal VPN and
Access Wi-Fi Information capabilities, which a free one does not have. A simulator needs neither.

`App/iRemote` and `App/iRemoteUITests` are folders Xcode keeps in step with the disk: a file
added there belongs to its target without further steps. To sign from the command line, pass
`IREMOTE_PROVISIONING_PROFILE=<uuid>` to `xcodebuild` in place of `PROVISIONING_PROFILE`.

On the Mac you connect to, turn on **Screen Sharing** (System Settings › General › Sharing). Turn on
**Remote Login** as well to use SSH tunnels and file browsing.

## Upstream

This copy follows [Marionette](https://github.com/TuringSoftware/Marionette), the git remote
`upstream`, and differs from it in its name and in what lets it build with Xcode alone: the C
libraries and BigInt are in the repository rather than fetched, the Xcode project is kept in Xcode
rather than generated from `project.yml`, and there is no continuous integration.
`Scripts/sync-upstream.sh` merges upstream's changes, carries these differences through and says what
is left to do by hand, such as a change to `project.yml` that the Xcode project needs too, or
upstream's name in lines the merge brought in.

## Documentation

- [Architecture](Docs/architecture.md): the layers, the packages and the decisions behind them.
- [Testing](Docs/testing.md): unit, UI, screenshot and live tests, `iremotectl` and releases.
- [Test machines](Docs/test-machines.md): setting up the Macs and VNC servers the live tests use.
- [Apple Screen Sharing protocol](Docs/protocol/apple-screen-sharing.md): what the app relies on, and
  how each part was verified.
- [Coding guide](Docs/coding-guide.md)
- [Contributing](CONTRIBUTING.md): what a pull request needs, and how AI assistance is attributed.

## Licence

Copyright © 2026 Turing Software, LLC.

iRemote as a whole is licensed under the [GNU General Public License, version 3 or later](LICENSE),
because it links LibVNCClient (GPL-2.0-or-later). Source that contains no GPL code, which includes
every package under `Packages/` except `SwiftVNCClient`, is licensed under the
[Apache License 2.0](LICENSE-APACHE). Each source file states its licence in an SPDX header.
Third-party work is listed in [NOTICE](NOTICE).
