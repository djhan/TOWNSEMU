# Embedded Nuked SC-55

Upstream: https://github.com/nukeykt/Nuked-SC55
Pinned commit: 9c98ab97b8d7b1af841845bbd65c4d2371f33ad0
License: GPL-2.0-or-later; see LICENSE. Copyright headers are retained.

Only source/header files needed by the emulation core are vendored. No ROMs,
SDL/RtMidi, LCD artwork, or upstream executable are included.

Imported from the MPX68K project (https://github.com/YosAwed/MPX68K) by way of
NP2kai-MacOS. Local changes dated 2026-09-07:

- `core/mcu.cpp`: replace standalone SDL audio/thread/main/ROM file loader with
  the serialized `SC55_*` API; retain wave unscrambling and MCU peripheral
  behavior; stub write-only LCD display functions; reset RAM, UART, analog and
  timer state; bound UART writes and render work; silence repeated error traps;
  provide an explicit analog-pin fallback required by the host compiler.
- `core/mcu.cpp` (2026-12-06): `SC55_Render` passes its output through a one-pole
  high-pass at about 5 Hz, reset with the module. The emulated DAC idles at a constant
  1/64 full-scale offset, which the real module's coupling capacitors remove; left in,
  every host buffer gap made it a steady low buzz.
- `core/mcu.h`: replace SDL atomic button type with a worker-owned integer.
- `core/submcu.cpp`: remove an unused SDL audio include.
- `core/mcu_timer.h`: expose the existing timer reset function.
- `SC55Bridge.h`, `core/mcu.cpp` (2026-12-25): renamed the host API prefix to `SC55_`.
- Other upstream files are unchanged.

The bridge is single-instance and not thread-safe: SC55Synthesizer calls it only from
its serial queue. It renders stereo float audio at 64 kHz.

Only SC-55 mk1 ROM sets are supported. Never add firmware to this directory.

An application that includes this code is distributed under the GPL as a whole.
