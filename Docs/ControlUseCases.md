# Control behavior

- Only explicit key, shortcut or menu actions send a command; connection does
  not write device settings. The EEPROM preflight is read-only.
- Volume up/down are intercepted only when the K11 is the default output;
  mute and unrelated keys pass through. Carbon's shortcut sends toggle directly.
- The HID descriptor, report size, preflight response and reply sequence are
  checked. One command may be in flight; further actions are dropped.
- A bridge response is not device confirmation. No automatic retry, state
  restoration, volume estimate, route estimate or audio forwarding.
- Failures are shown as ambiguous; reconnect on the next explicit action.
- Offline tests cannot establish device execution or analogue behavior.
