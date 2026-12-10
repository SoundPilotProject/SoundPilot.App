# hardware/belt

Firmware of the belt (Arduino) and anything else of its hardware, such as
wiring, schematics and the parts list.

The app does not talk to the belt yet. What the app needs to know before
anything for the belt is implemented there is listed in
`docs/PROJECT_CONTEXT.md` §7 ("The belt has no output path"). The answers the
firmware in this folder gives are below, next to the code that defines them.

## Contents

```
UWB.md                         the UWB line-up concept: anchors in the hall,
                               setup, flashing, the belt's vibration language
                               (German, written for whoever sets it up)
firmware/
  soundpilot_belt/             the belt: UWB tag, BLE server, 3 motors
  uwb_anchor/                  a base station (UWB anchor A0…A3)
  tests/makerfabs/             Makerfabs' AT demo sketches for the
                               MaUWB_ESP32S3 (anchor A0, tag T0), to check
                               the modules before flashing our firmware
app_draft/uwb/                 Dart draft of the app side (BLE, positioning,
                               heading, formations, guidance, session sync)
```

**`app_draft/` is not part of the app.** It is not built, analysed or tested
by CI, and it is reference code for the integration, not something to copy
into `lib/` as it is: it needs `flutter_blue_plus`, `flutter_compass` and
`firebase_database` (a Realtime Database next to Firestore, without security
rules — the session is to go from belt to belt over ESP-NOW instead, see
`docs/PROJECT_CONTEXT.md` §7, "Settled decisions"; the Firebase part of the
diagram in `UWB.md` is therefore outdated), it has its own belt model next to `BeltCalib` / `BeltSectors` /
`HapticEngine`, and its comments are German. Integrating it is its own task.

Nothing here has been tested on the real hardware yet (see `UWB.md`).

## The belt's interface (`firmware/soundpilot_belt/soundpilot_belt.ino`)

Hardware: Makerfabs MaUWB_ESP32S3 (ESP32-S3 with a DW3000 UWB module) and
three vibration motors.

### Bluetooth: BLE

| | UUID | |
|---|---|---|
| Service | `4fafc201-1fb5-459e-8fcc-c5c9c331914b` | advertised |
| Vibration | `beb5483e-36e1-4688-b7f5-ea07361b26a8` | write / write without response |
| UWB ranges | `beb54840-36e3-468a-b7f7-ea07361b26aa` | read / notify |

The service and vibration UUIDs are the ones of the ClearVision belt. A belt
is recognised in a scan by the advertised service UUID; its name is
`SoundPilot Gurt T<TAG_ID>`, where `TAG_ID` is set per belt before flashing.

### Commands

ASCII strings written to the vibration characteristic:
`<L|M|R|A><0|1><000-255>`.

- `L`, `M`, `R`: the left, middle or right motor; `A`: all three.
- `0`: off (`L0`); `1` followed by three digits: on at that PWM strength
  (`L1180`).
- There is no command for warning distance, strength or side: the app drives
  each motor directly, which also covers 'Vibration testen' and a reference
  pulse.
- **Failsafe:** without a command for 1.5 s (`FAILSAFE_MS`) all motors stop,
  and they stop on disconnect. A vibration that should last has to be sent
  again; the draft does this every 500 ms.

### Motors

Three: left, middle, right, on pins 8, 10 and 12 (from the ClearVision thesis;
which pin is which side is not confirmed and has to be checked after
flashing).

### Sensors

The belt measures no obstacles. It measures its UWB distance to up to eight
anchors and notifies it as `<tagId>;<d0>,…,<d7>` (centimetres, `0` = anchor
not reachable), once per UWB cycle (`UWB_TAG_CAPACITY` × `UWB_SLOT_MS`,
which must be the same on all belts and anchors). The app computes the position from that
(trilateration) and decides what the motors do.

### Settings

The belt keeps none. Everything comes from the app, command by command.
