# HP Desk Input: macOS monitor input autoswitcher

**v0.1.0 supports one HP pairing: the E27m G4 and E273q.** HP Desk Input
switches the E273q between USB-C for your Mac and DisplayPort for the next
person at a shared desk. It runs at login and can be paused from the menu bar
or Control Center.

You still need **two video cables to the Mac**. This is a workaround for
manual input selection, not a driver for DisplayPort Multi-Stream Transport
(MST). It does not enable independent desktops over a single USB-C daisy chain.

## Screenshots

| Dashboard | Control Center | Menu bar |
| :---: | :---: | :---: |
| <img src="docs/screenshots/dashboard.png" width="328" alt="HP Desk Input dashboard with Auto Switch on, both USB hubs not detected and USB-C as the last request"> | <img src="docs/screenshots/control-center.png" width="140" alt="HP Desk Input tile showing blue monitors and Automatic"> | [<img src="docs/screenshots/menu-bar.png" width="28" alt="Two-monitor status icon">](docs/screenshots/menu-popover.png) |

**Automatic** means the app is watching for connections. Here, both monitors
are unplugged. Click the menu bar icon to [see the popover](docs/screenshots/menu-popover.png)
with hub status and the last input request.

## Why I built it

At a shared desk, a Windows laptop could use both monitors through one USB-C
cable. My Mac only saw the first one. A second USB-C cable gave the Mac a
direct connection to the older HP, but the monitor stayed on DisplayPort
even with Auto-Switch Input enabled. I had to use its buttons every morning
and remember to switch it back before leaving.

The useful discovery was that the Mac could identify the E273q and send it
an input command even while the monitor was showing another input.

## Desk setup

```text
Mac USB-C port 1 ---- USB-C ----> HP E27m G4
                                      | DP out
                                      | DisplayPort cable
                                      v DP in
Mac USB-C port 2 ---- USB-C ----> HP E273q
```

Leave the desk's DisplayPort cable connected from the E27m G4 to the E273q.
Use two USB-C cables that carry video and USB data. The agent uses the USB
hubs to detect connections, not just the video signal. Enable DDC/CI on the
E273q. Without the app, select USB-C manually on arrival and DisplayPort
before leaving.

**Tested:** MacBook Pro with M4 Pro, macOS 27.2.1, HP E27m G4 at
2560 x 1440 / 75 Hz and HP E273q at 2560 x 1440 / 60 Hz. Both external
displays worked independently alongside the built-in display. Other HP models
and other brands are not supported in this version.

## Build and install

Build from source on an Apple silicon Mac that supports two external displays.
The agent expects [m1ddc](https://github.com/waydabber/m1ddc) at
`/opt/homebrew/bin/m1ddc`. Run these commands from the repository root:

```sh
brew install m1ddc
bash agent.sh test
```

Choose **one** installation method. Installing starts a per-user login agent
and can switch the E273q immediately if both cables are connected.

### Menu bar only

With Apple's Swift command-line tools installed:

```sh
bash agent.sh install
```

### Menu bar and native Control Center toggle

The native target requires macOS 26 or later and full Xcode with the macOS
SDK. Open Xcode once to finish setup. Use your own Apple Development signing
identity and team ID for both the app and extension. A free Personal Team
worked on the test Mac with Xcode 27.3. No iOS simulator is needed.

```sh
export DEVELOPMENT_TEAM=YOUR_TEAM_ID
bash agent.sh test-native
bash agent.sh install-native
```

In **Control Center > Edit Controls**, search for **HP Auto Switch** and add
it. Choose **Medium** to show the state label. The tile and the menu bar
switch share the same preference. Use `install-native` again for upgrades;
plain `install` replaces the native build with the menu bar version.

## Using the desk

| When | What to do | What the agent requests |
| --- | --- | --- |
| Arriving | Connect the desk cable, then the E273q USB-C cable. | USB-C once both HP hubs are present. |
| Leaving | Disconnect the E27m G4 cable first. Leave the E273q connected for a few seconds, then unplug it. | DisplayPort while the E273q is still reachable. |
| Paused | Select inputs manually. | No automatic switching. Pausing does not change the current input. |

The **Automatic** and **Paused** labels describe the automation, not the
monitor's selected input. Resuming with both cables attached can send another
USB-C request. Unplugging the E273q first prevents the return command.

The E273q accepted USB-C input code `19` in testing. The agent sent code `15`
for DisplayPort, but the monitor did not provide reliable input readback.
Its own auto-switch feature may reselect USB-C while that signal remains live.
Check the display before leaving if the next user needs DisplayPort.

## Diagnostics and removal

```sh
bash agent.sh status
"$HOME/Applications/HP Desk Input.app/Contents/MacOS/HPDeskInput" --check
bash agent.sh uninstall
```

`status` shows the login job and recent logs. `--check` lists hub detection
and checks whether the E273q is uniquely addressable without changing inputs.
If detection fails, check DDC/CI, USB data support and `m1ddc display list all`.
That command can print monitor serial numbers; redact them before sharing logs.
Uninstall removes the agent and app, leaving m1ddc and the log in place.

## Research: why a second cable helped

With only the E27m G4 connected to the Mac, the downstream E273q did not
appear as an independent display. Connecting each monitor directly worked.
That observation is consistent with the macOS MST limitation. It does not
prove what the M4 Pro transmitter is physically capable of.

[display-probe.swift](display-probe.swift) reads CoreGraphics display modes,
mirroring state and the DisplayPort link properties published by IOKit.
[mst-simulator.swift](mst-simulator.swift) models bandwidth allocation offline
using the monitors' QHD timings, HBR2 and uncompressed 8-bit RGB.

```sh
swift display-probe.swift
swift mst-simulator.swift
```

| Simulated link | 75 + 60 Hz | 60 + 60 Hz |
| --- | ---: | ---: |
| Four lanes | 49/63 slots | 44/63 slots |
| Two lanes | 97/63 slots, rejected | 88/63 slots, rejected |

The measured four-lane link had enough theoretical capacity in this model.
Allocating slots in software does not generate MST streams or give macOS a
second desktop. Two independent DisplayPort tunnels through a compatible
Thunderbolt dock are a different arrangement from this HP daisy chain.

[test-refresh.swift](test-refresh.swift) checks whether the directly connected
E27m G4 can switch from 75 to 60 Hz. Without arguments it only checks the
preconditions. **`--apply` changes the live display mode** for three seconds
and can briefly blank the screen. The original mode returned on process exit
in testing. This experiment does not exercise MST.

Further reading: [Apple's MacBook Pro display support](https://support.apple.com/en-us/149474),
[Asahi Linux's display controller research](https://asahilinux.org/docs/hw/soc/display-controllers/)
and [Linux DRM DisplayPort helpers](https://docs.kernel.org/gpu/drm-kms-helpers.html).

## Next experiment: LG input switching on an M2 MacBook

**Not yet tested.** The [LG 38UC99-W specifications](https://www.lg.com/uk/monitors/ultrawide/38uc99-w/)
list USB-C video, DisplayPort 1.2, a USB hub and DDC/CI. They do not list a
DisplayPort output or guarantee software input selection. The second candidate
is a 27-inch LG with USB-C and DisplayPort. Record its exact model before testing.
The question is whether a Mac can select USB-C while the LG is showing another
source, not whether the LG can daisy-chain two displays.

### Start with one LG at a time

1. Check the chip in **About This Mac**. A base M2 MacBook supports one native
    external display; that is enough for this test. Keep the lid open and the
    built-in screen available. Start with the 38UC99-W, then repeat on the 27-inch LG.
2. Connect the LG directly to the Mac with a video-and-data USB-C cable. Select
    USB-C using the monitor controls and enable DDC/CI if the menu offers it.
    Use Swift command-line tools and `m1ddc` as described above. No signing or
    agent installation is needed. The v0.1.0 agent and `--check` are HP-specific.
3. From the repository root, run these read-only checks:

    ```sh
    sw_vers -productVersion
    swift display-probe.swift
    m1ddc display list
    m1ddc display list all
    ```

4. If the LG is display `1` in the **regular** list, try both reads below.
    Otherwise substitute its actual number. Never use the numbering from
    `list all` for `display N`. Some LG models use the alternate input control.

    ```sh
    m1ddc display 1 get input
    m1ddc display 1 get input-alt
    ```

5. With USB-C still attached, manually select DisplayPort from a second source
    if available. Repeat both lists. If the LG disappears from the regular list
    but remains in `list all` with a unique serial, repeat the reads using
    `display serial=YOUR_SERIAL` instead of `display 1`. Switch back manually.
    A failed read does not prove that writing is unsupported.

### What to record before adding support

For each model, note the chip and macOS version, selected input, visibility in
both lists, and the result or error from each read. In **System Information > USB**,
compare hub vendor and product IDs before and after unplugging USB-C, and check
whether the hub remains visible with DisplayPort selected. Keep serial numbers,
UUIDs and raw system reports out of public issues and commits.

Only try a write after confirming the target, model-specific input codes and
a manual way back. Do not assume the HP codes apply. Verify each direction on
the monitor itself, including the return to USB-C from an inactive input.
For a possible v0.2.0, use those results to add a model-specific profile in
[HPDeskInput.swift](HPDeskInput.swift) and tests for ambiguous devices and
disconnect order. Keep unknown monitors untouched.