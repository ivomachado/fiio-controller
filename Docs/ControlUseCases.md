# Control behavior

- The app reads and validates the device state on demand, after commands and
  every two seconds while the K11 is the default output. A failed read clears
  state and stops periodic reads until a user action or explicit refresh.
- Volume keys send relative steps only when the K11 is the default output;
  mute and unrelated keys pass through. Carbon's shortcut sends toggle.
- The slider sends exact levels 0–99 on release, not during a drag. Output
  selection never replays a cached volume.
- HID operations are serialized. The descriptor, preflight, response sequence,
  signature, version, range and checksum are checked. A write response does
  not confirm the action; a subsequent read reflects the device state.
- No automatic command retries, audio forwarding, or volume restoration.
