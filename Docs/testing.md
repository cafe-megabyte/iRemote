# Testing

In the commands, replace each `<…>` with a value; `xcrun simctl list devices available` lists the simulators and their identifiers.

## Local settings

Scripts read the settings that belong to one person's set-up from `.env` at the root of the clone,
which git ignores. `.env.example` lists the keys; a variable set in the environment wins over the file.

| Key | What it is | Used by |
|---|---|---|
| `IREMOTE_DEVELOPMENT_PROFILE` | path to a development profile that covers `de.cafe-megabyte.iRemote` and the device | building for a device |
| `IREMOTE_DEVICE` | the device's UDID | the same |
| `IREMOTE_TEST_HOST_PROFILE` | the keychain profile `Scripts/with-test-host.sh` uses without `--profile` | live tests |

```
Scripts/env.sh set IREMOTE_DEVELOPMENT_PROFILE ~/Downloads/iRemote_Development.mobileprovision
Scripts/env.sh set IREMOTE_DEVICE --connected [model]    # the iPhone or iPad that is connected
Scripts/env.sh check IREMOTE_DEVELOPMENT_PROFILE IREMOTE_DEVICE
```

`Scripts/env.sh` prints no values, so it can be run where its output is shared. A profile's team and
UUID are read from the profile itself.

## Build folders

The scripts build into Xcode's DerivedData folder, `~/Library/Developer/Xcode/DerivedData`, and
leave nothing in the clone. `Scripts/build-folder.sh simulator`, `device` and `packages` print the
folders; delete them to free the space. `IREMOTE_BUILD_FOLDER` puts them somewhere else. For the
Swift packages, use `Scripts/swift.sh` in place of `swift`, which would leave a `.build` folder in
each package.

## Unit tests

```
Scripts/test.sh
```

Runs `swift test` for every package on this Mac; `Scripts/swift.sh test --package-path
Packages/<Name> --filter <pattern>` runs one package or one test. The script runs as many tests at a time as the Mac has
cores, through `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH`. `swift test` on its own starts all
of a package's tests at once, and iRemoteKit's then time out on a machine with few cores. Nothing here touches the network: protocol code is
tested against recorded fixtures and scripted servers (`ScriptedMac` for Apple's protocol, a scripted
RFB server for LibVNCClient, an `sshd` on the loopback interface for SSH), and network conditions
are simulated with a seeded impairment layer. Every back end also has to pass the conformance suite in
`RemoteDesktopConformance`.

## UI tests and screenshots

UI tests run the app against a simulated back end, so they need no computer to connect to. Run the
whole suite on an iPhone and on an iPad simulator with `Scripts/ui-test.sh`, which takes about half
an hour for each:

```
Scripts/ui-test.sh                      # builds, then runs the suite on the iPhone and on the iPad
Scripts/ui-test.sh --pause-vms iphone   # one device; UTM's running virtual machines stopped meanwhile
Scripts/ui-test.sh --no-build ipad -only-testing:iRemoteUITests/SessionFlowTests/testKeyboardAccessory
```

A failure from this script is the test's or the app's, not left-over state. It keeps its own
simulators, named "iRemote UI Tests …", and gives each run a fresh clone of a template that has
been through its first boot, so nothing from an earlier run, another test or someone's own use of a
simulator carries over. Results are kept in `Artifacts/ui-tests/<device>/`; open one in Xcode for a
failure's screenshots. What it cannot control, it checks:

- Run one UI test run at a time, with no other simulator booted. Two simulators, or one beside a
  virtual machine, make a Mac with 16 GB swap, and taps and waits then outlast the tests' timeouts.
  The script refuses a second run and warns about booted simulators and about swap in use.
- `--pause-vms` saves and stops a UTM virtual machine that can save its state, and asks one that
  cannot to shut down; both are started again when the run ends. A VNC server inside a guest that
  shut down has to be started again by hand.
- DeviceHub copies every booted simulator's clipboard to this Mac's and back. The copy coming back
  moves the simulator's change count after the app's own write, so the app takes it for the user's
  copy, and the tests' text lands on this Mac's clipboard. DeviceHub reads its
  `pasteboardSyncEnabled` setting only at launch, so the script quits it, turns the sync off for the
  run, and afterwards restores the setting and opens DeviceHub again. Quitting DeviceHub shuts down
  the simulators it was showing. Simulator.app syncs too: the script warns while it is open.
- The script waits for the Mac's load to fall below one and a half times its number of cores before
  it starts the tests.
- The iPhone Duo is not in the script's matrix: keys pressed from XCUITest never reach its simulator
  (see below).

```
Scripts/screenshots.sh                  # every screen, light and dark, on each simulator in the review matrix
Scripts/screenshots.sh "iPhone Duo"     # only devices whose name contains the argument
Scripts/external-display.sh <simulator udid> <label>   # attaches a monitor to the simulator and checks each mode
```

Screenshots are written to `Artifacts/screenshots/<device>/`.

The live tests, the manual set-up, the external display test and the pasteboard measurement in the
same test target skip themselves unless their environment variables are set.

`xcodebuild` passes a variable to the tests only when its name starts with `TEST_RUNNER_`, which it
strips: `TEST_RUNNER_IREMOTE_TEST_HOST=… xcodebuild test …`. The scripts do this.

### The iPhone Duo simulator

The simulator boots closed, showing its outer display. DeviceHub
(`Xcode.app/Contents/Applications/DeviceHub.app`) opens and turns it with the buttons under the
device: rotate, then closed, half open and open. `simctl` has no command for either. This is the
iOS 27.2 simulator; the iOS 27.1 one has not been tried.

- `xcrun simctl io <simulator udid> screenshot --display=primary-1 <file>` captures the inner
  display once the device is open: 2853 × 2007 pixels on its side, 2007 × 2853 upright.
  `--display=primary` is the outer display, 1398 × 2034.
- The simulator ignores `XCUIDevice.shared.orientation`, open or closed. Turn it with DeviceHub's
  rotate button before the test runs.
- Half open and upright is the laptop pose: the system reports the fold, and a session docks, the
  picture above the fold and the input deck below. No launch argument is involved.
- In that pose XCUITest's touches miss the controls they are aimed at. A click in DeviceHub's
  picture of the device is a touch, and lands where it is made.
- DeviceHub takes clicks only while this Mac's screen is unlocked, and offers System Events no
  elements to find its buttons by: a script has to click positions. Keep the display awake
  (`caffeinate -d`) for as long as a run needs DeviceHub.

### What simulators cannot do

- The iPhone Duo simulator cannot be opened or turned from the command line, so
  `Scripts/screenshots.sh` captures only its outer display. `-iRemoteFoldOverride` lays the
  session out as the app expects the system to when the device is partly open; these screenshots
  say "Simulated fold" on screen and in their file names.
- Hardware key presses from XCUITest never arrive on the iPhone Duo simulator, so the tests that
  press keys fail there. Run the suite on other simulators and only Duo-specific tests on the Duo.
- The iOS 27.0 iPad simulator crashes while tiling windows; `testDroppingFromTheFilesAppOntoTheMac`
  runs on an iOS 26 iPad.
- Simulators share this Mac's network ports, so only one of them, or `iremotectl`, can hold a
  High Performance session at a time. The others get Standard.
- The VPN needs a device, a VPN server and a network other than the computer's own: see
  [The VPN](#the-vpn).
- A hinge at an angle DeviceHub's poses do not offer, a real external monitor, HDR, a hardware
  keyboard on a Duo and hardware HEVC 4:4:4 decoding need a device.

## On a device

Run the iRemote scheme from Xcode, or, with the device and a development profile in
[local settings](#local-settings), build, install and launch from a terminal:

```
.agents/skills/run-app/scripts/install-on-device.sh [device udid] [launch arguments…]
```

or by hand:

```
xcodebuild build -project iRemote.xcodeproj -scheme iRemote -destination 'id=<device udid>' \
    -derivedDataPath "$(Scripts/build-folder.sh device)" \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=<team id> CODE_SIGN_IDENTITY="Apple Development" IREMOTE_PROVISIONING_PROFILE=<profile uuid>
xcrun devicectl device install app --device <device udid> \
    "$(Scripts/build-folder.sh device)/Build/Products/Debug-iphoneos/iRemote.app"
xcrun devicectl device process launch --device <device udid> --terminate-existing de.cafe-megabyte.iRemote
```

`xcrun devicectl list devices` lists the devices. Launching fails while the device is locked; the
install still succeeds. Launch arguments follow a `--`.

### The VPN

Tests and scenarios (`vpn`, `vpn-failed`) use `SimulatedVPN`. What iOS itself does has to be looked
at on a device whose development profile includes Personal VPN and Access Wi-Fi Information:

1. Set up the VPN in Settings. iOS asks to add a configuration, the first time only.
2. In a computer's VPN section, Add Current Network is enabled on Wi-Fi.
3. On that network, connecting leaves the VPN off; on cellular data, the VPN comes up first.
4. Disconnecting turns the VPN off, and so does leaving the app for half a minute, unless Stay
   Connected in Background is on.
5. A VPN turned on in iOS's Settings beforehand stays on after disconnecting.
6. With another VPN profile selected in iOS's Settings, steps 3 and 4 still hold.
7. With two VPNs, disconnecting from a computer that uses one and connecting at once to a computer
   that uses the other brings the second VPN up, without another question from iOS.

## Testing by hand

```
xcodebuild build-for-testing -project iRemote.xcodeproj -scheme iRemote \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$(Scripts/build-folder.sh simulator)"
Scripts/with-test-host.sh Scripts/add-test-computers.sh <simulator udid>…
```

installs the app on each simulator and adds the saved Mac, and the VNC server named by
`IREMOTE_TEST_VNC_ADDRESS`, to its library through the app's own editor. The simulators are left
booted, ready to use.

### Launch arguments

| Argument | Effect |
|---|---|
| `-iRemoteScenario <name>` | Uses the simulated back end in the named scenario (`hp`, `standard`, `vnc`, `ssh`, `bad-password`, `host-key-changed`, `session-select`, `unreliable-network`, … ; see `ScenarioCatalog` in `Packages/iRemoteKit`). |
| `-iRemoteUITestMode` | A seeded library, a fixed clock and no animations. |
| `-iRemoteAutoConnect` | Opens the scenario's computer at launch. |
| `-iRemoteFoldOverride docked\|book` | Lays a session out as on a partly open iPhone Duo. |
| `-iRemoteAppearance light\|dark` | Forces the appearance (XCUITest does not apply the simulator's). |
| `-iRemoteClipboardMode explicit\|automatic\|off` | Overrides the clipboard setting. |
| `-iRemoteExternalMode mirror\|externalOnly\|dual` | Overrides the external display mode. |
| `-iRemoteWindowed` | Behaves as in a window smaller than the screen. |
| `-iRemoteSessionCount <n>` | Starts as after `n` sessions: the system's review prompt is asked for when the fifth session ends. On a real device it replaces what the app had counted; `0` is a clean start. |
| `-iRemoteDiagnostics` | Puts what UI tests read (zoom, display size, input received) in the remote display's accessibility value, also against a real computer. Implied by `-iRemoteUITestMode`. Given by itself, it also keeps the prompt for a review away. |

## Live tests

Live tests connect to a real Mac. It needs Screen Sharing and Remote Login turned on, and the account
must be allowed to use Screen Sharing. [Test machines](test-machines.md) describes the Mac, the
second account, the desktop the drag tests expect and the VNC servers.

```
IREMOTE_TEST_HOST=<mac> IREMOTE_TEST_USER=<account> IREMOTE_TEST_PASSWORD=<password> Scripts/test.sh --live
Scripts/live-ui-test.sh <simulator udid> testHighPerformance      # one live UI test; screenshots to Artifacts/screenshots/live/
Scripts/live-app-checks.sh <simulator udid> [test name…]          # UI tests that also check the Mac's side over SSH
```

Optional variables: `IREMOTE_TEST_USER2` and `IREMOTE_TEST_PASSWORD2` name a second account for
session select; `IREMOTE_TEST_VNC_ADDRESS` (`host:port`) and `IREMOTE_TEST_VNC_PASSWORD` name a
VNC server that is not a Mac.

A Mac serves High Performance to one viewer at a time on fixed UDP ports, so run only one live session
at a time: package tests, UI tests, `iremotectl` and the app all count. A High Performance test
that ends up in Standard usually means another session held the ports.

Live tests write to the Mac: files under `~/Downloads` and on the desktop, and its clipboard. The
clipboard test also replaces the clipboard of the Mac running the simulator.

### Keeping credentials out of logs

Save a Mac's address, account and password in the login keychain once, then run commands through
`Scripts/with-test-host.sh`. It sets the variables above for that command only (and
`IREMOTE_MAC_SHELL`, an SSH shell on the Mac), and replaces the three values with placeholders in
everything the command prints. UI tests log the text they type, passwords included, so this matters.

```
Scripts/set-test-host.sh studio                       # in your own terminal; asks for each value
Scripts/with-test-host.sh --profile studio Scripts/test.sh --live
Scripts/with-test-host.sh --profile studio Scripts/live-app-checks.sh <simulator udid> testHighPerformance
Scripts/set-test-host.sh --delete studio
```

## iremotectl

`Tools/iremotectl` drives the same back ends as the app from a terminal. Run it without arguments
for the full list of commands and options.

```
Scripts/swift.sh run --package-path Tools/iremotectl iremotectl probe <mac>
Scripts/swift.sh run --package-path Tools/iremotectl iremotectl session <mac> --mode hp --stats --trace
Scripts/swift.sh run --package-path Tools/iremotectl iremotectl session <mac> --mode hp --loss 1 --seed 7   # seeded packet loss
Scripts/swift.sh run --package-path Tools/iremotectl iremotectl session <mac> --backend vnc
Scripts/swift.sh run --package-path Tools/iremotectl iremotectl session <mac> --ssh --files
Scripts/swift.sh run --package-path Tools/iremotectl iremotectl proxy <mac> --output DIR
```

`proxy` stands in for the Mac on `127.0.0.1:55900` and records, in plaintext, what Apple's Screen
Sharing.app and the Mac say to each other: open `vnc://<user>:<password>@127.0.0.1:55900` and click
Continue when Screen Sharing warns that it cannot verify the server.

`session --script` plays input such as `"key:cmd+space; text:Terminal; key:return; wait:1500"`. Every
step, including file drags, gestures and raw messages, is listed above `runInputScript` in
`Tools/iremotectl/Sources/iremotectl/Session.swift`.

- `--timeout` limits the whole run, not the connection attempt: keep it above `--seconds`.
- `proxy` prints every decrypted byte. Send its output to a file, and search `DIR/NN/log.txt` with
  `grep -a`; clipboard contents make it binary.
- A Mac ignores input for about 2 s after a login, so `session` holds scripted input until then.

## Debugging against a Mac

- The Mac logs every step of a Screen Sharing session:
  `/usr/bin/log show --last 2m --predicate 'process == "screensharingd" OR process == "ScreensharingAgent"'`.
  Over SSH use the full path: `log` is a zsh builtin.
- For High Performance, the Mac's media engine logs the stream configuration, each RTCP report it
  reads and its rate controller's state: `--predicate 'process == "avconferenced"'`.
- On a busy host (several simulators booted alongside a Mac VM) logins slow down and High
  Performance sessions time out; check the load before trusting a live timing result. Timing tests
  in the packages can time out under the same load and pass when run again alone.
- Check what the Mac received on the Mac (`pbpaste`, files on disk, typed text), not in the client.
- A wrong account and a wrong password look alike, and so does an account that may not use Screen
  Sharing.

## Releases

There is no continuous integration; `Scripts/test.sh` and, for changes to the UI, `Scripts/ui-test.sh`
are run before a change goes in. A release is archived with Product › Archive in Xcode and uploaded
to App Store Connect from the Organizer.

The version is `MARKETING_VERSION` in `Config/Version.xcconfig`, the base configuration of the whole
project, and is changed there by hand. A version entered in a target's General tab is stored in the
target and overrides it.

The build number is the local time of the build, `yyyyMMdd.HHmmss`. The scheme's build pre-action runs
`Scripts/bump_build_number.sh`, which writes a new `CURRENT_PROJECT_VERSION` to the git-ignored
`Config/BuildNumber.xcconfig` before Xcode reads the build settings, so the number applies to that
build and to all of its targets. To keep the number for the next build, set `KEEP_BUILD_NUMBER = YES`
in that file; the build after it gets a new number again. The pre-action's output is in
`/tmp/iRemote-build-number.log`, and no such file means that it did not run.

A new scheme needs the same pre-action: Edit Scheme › Build › Pre-actions, the script
`"$PROJECT_DIR/Scripts/bump_build_number.sh"`, and the app's target under "Provide build settings
from". A build through a scheme without it keeps the last number.
