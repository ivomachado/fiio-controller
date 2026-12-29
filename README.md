# FiioController

Experimental macOS menu-bar controller for the FiiO K11 R2R. It uses a
custom HID protocol to read device state, select an output and set local
volume. It does not install or verify firmware and does not modify the audio
stream.

> **Safety and compatibility:** This app requires a compatible, modified GD32
> application firmware; the stock firmware does not implement these custom
> commands. The app cannot identify or verify the installed firmware. The
> firmware and readback protocol are experimental: repeated device freezes
> have been reported, recovery from a failed boot has not been established,
> and further device reads and writes are suspended pending investigation.
> Do not use this app on the device until those issues have been investigated.
> Every operation, including a command, performs an EEPROM read preflight,
> even when automatic state reading is disabled. See the
> [firmware investigation](https://github.com/ivomachado/fiio-k11-r2r-investigation)
> for evidence and current limitations.

On December 29, 2026, the owner reported daily use of the most recently
generated firmware image and no freezes in the preceding few days. The latest
image added and sent is
`M79-HID-ONLY-LATE-IRQ-OFFLINE-UNVERIFIED.hex`; flash contents were not
independently read back. This does not prove recovery or rule out freezes.

The experimental firmware may disable USB volume attenuation. A command may
set the active output to **99**; zero is not confirmed to be silent and mute
has not been validated end to end. Disconnect or mute headphones and
amplifiers during initial testing; use an independent amplifier power switch
or mute, not device or macOS mute.

## Build

Requires macOS and a Swift toolchain. From the repository root:

```sh
swift test
sh Scripts/make-app.sh
open .build/release/FiioController.app
```

## Intended behavior

The menu displays the output and volume read from the device and offers a
0–99 slider and PO/LO SE selection. Volume keys send knob steps when the K11
is the default output; mute passes through to macOS. Control-Option-Command-O
sends a toggle even when the K11 is not the default output. Grant Accessibility
and, when prompted, Input Monitoring permissions. Secure Input may block
volume keys; the Carbon shortcut may conflict with another app.

Automatic state reading is disabled by default. **Atualizar** (Refresh)
requests a manual read; enabling **Leitura automática** (Automatic reading)
polls every two seconds while the K11 is
the default output, on menu opening and after commands. The preference is
saved. With polling disabled, commands clear the state and the slider and
selector require a fresh manual read. Failures stop polling and clear state.
These settings do not eliminate the EEPROM preflight mentioned above.

HID operations are serialized. A write response confirms a response from the
bridge, not execution by the device; commands are not retried automatically
after a timeout. The slider sends its value on release, and output switching
does not replay the previous volume.

The OSD uses BetterDisplay when available, otherwise an internal HUD. Enable
notifications and CLI integration in BetterDisplay. Analog audio behavior,
mute and silence at level zero are not guaranteed.
