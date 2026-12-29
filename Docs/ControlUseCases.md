# Control behavior

**Experimental:** Compatible modified GD32 firmware is required and is not
verified by the app. Device freezes have been reported; reads and writes are
suspended pending investigation. Even with automatic polling disabled, every
operation performs an EEPROM read preflight. See the [README](../README.md)
and the [firmware investigation](https://github.com/ivomachado/fiio-k11-r2r-investigation).

- Automatic state reading is opt-in and persisted. When enabled, reads occur on
  menu open, after commands and every two seconds while the K11 is the default
  output. When disabled, only explicit refresh reads state; a successful command
  clears the last reading. Each operation still performs the EEPROM preflight.
  A failed read clears state and stops periodic reads until a user action or
  explicit refresh.
- Volume keys send relative steps only when the K11 is the default output;
  mute and unrelated keys pass through. Carbon's shortcut sends toggle.
- The slider sends exact levels 0–99 on release, not during a drag. Output
  selection never replays a cached volume.
- HID operations are serialized. The descriptor, preflight, response sequence,
  signature, version, range and checksum are checked. A write response does
  not confirm the action; a subsequent read reflects the device state.
- No automatic command retries, audio forwarding, or volume restoration.
