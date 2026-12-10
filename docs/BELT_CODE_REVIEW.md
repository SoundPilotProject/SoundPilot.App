# Belt code review

A snapshot review of `hardware/belt/` as of 2026-12-10 (main `67a3d4e`): the
two sketches in `firmware/` and the Dart draft in `app_draft/uwb/`. Done by
reading the code only — nothing was compiled, run or tried on the hardware.
Line numbers refer to that commit.

What holds up: the trilateration (linear least squares plus Gauss-Newton),
the sign conventions of the heading (compass clockwise, field
counter-clockwise, and the walking-direction correction pulls the right
way), the BLE handshake with the 1.5 s failsafe and the 500 ms keep-alive,
and the slot assignment.

Items 1 and 3 are plain bugs and can be fixed without the hardware; item 2
goes away with the Firebase session (see there). Items 4 and 7
need measurements in the hall.

## Bugs

### 1. Pulses are overwritten by the steering — the collision warning is barely felt

`app_draft/uwb/lineup_guide.dart:182`, `:278`

`update()` first calls `_collisionWarning()`, which starts
`belt.pulse(m, 1.0, …)` without awaiting it. In the same call `_steer()` then
sets all three motors, so the "hard double pulse" is replaced at once; 80 ms
later the pulse's own `vibrate(m, 0)` switches off what the steering set.

The same happens to "Platz erreicht" (`:197`): about 100 ms later the next
reading puts the guide into `rotating`, and the arrival pulse and the turn
signal cut into each other.

Fix: a pulse needs priority over the steering while it runs, e.g. a "pulse
active until t" in `HapticBelt` that makes `vibrate()` hold back until then.

### 2. Phone clocks decide who is visible

`app_draft/uwb/session_sync.dart:65`

Every phone writes its own `now` as `t`; a reader drops anyone whose `t` is
more than 3 s behind *its own* clock. Two phones whose clocks differ by a few
seconds never see each other — no collision warning and no slot assignment
for that person.

Fix: write `ServerValue.timestamp` and compare against the server time
(`.info/serverTimeOffset`).

The line-up session goes belt to belt instead (`docs/PROJECT_CONTEXT.md` §7,
"Settled decisions"), so this goes away with `session_sync.dart`. For its
replacement: judge a position's age by when the phone *received* it, never by
a time another device wrote into it.

### 3. A lost belt connection is not noticed

`app_draft/uwb/belt.dart`

- Nobody listens to `connectionState`. After a disconnect `_vib` stays set,
  `isConnected` stays `true`, and nothing reconnects.
- `vibrate()` calls `_flush()` without awaiting it, so every failed write is
  an unhandled async error. `_sent[m]` is set *before* the write, so a value
  that failed counts as sent.
- A second `connect()` starts a second keep-alive timer.

## Risks

### 4. Height is ignored

`app_draft/uwb/positioning.dart:80`

`UWB.md` mounts the anchors at 1.5–2 m; the belt sits at about 1 m. UWB
measures the slant range, `trilaterate` treats it as the distance on the
floor. At 2 m from an anchor with 1 m height difference the floor distance is
1.73 m — about 27 cm off, more than `arriveRadius` (0.25 m). The simulated
test (±10 cm noise in 2D) cannot show this.

Fix: give each anchor its height and use `sqrt(d² − Δh²)`.

### 5. The UWB notification does not fit the default BLE MTU

`firmware/soundpilot_belt/soundpilot_belt.ino:262`

`0;152,310,287,0,0,0,0,0` is 23+ bytes; the default MTU carries 20. It works
on Android only because `flutter_blue_plus` asks for MTU 512 on connect. Any
other client (e.g. a BLE test app) gets truncated messages, and
`UwbReading.parse` reads wrong distances without an error.

Fix: document the MTU requirement, or send the distances in binary.

### 6. No security rules for the Realtime Database

`app_draft/uwb/session_sync.dart`

Live positions of people with disabilities would be under
`lineups/<sessionId>` with nothing in the repository protecting them, unlike
Firestore with its rules and their tests (`docs/PROJECT_CONTEXT.md` §6).
Decided since: the session goes belt to belt over ESP-NOW without a database
(`docs/PROJECT_CONTEXT.md` §7, "Settled decisions"), so there is nothing to
secure in Firebase. The same question moves to the radio: ESP-NOW broadcasts
are unencrypted unless the belts share a key.

### 7. Motor pins and weak strengths

Pins 8/10/12 come from the ClearVision thesis; which is left, middle and
right is unconfirmed (`UWB.md` says so). Turning starts at 35 % (PWM ≈ 89);
cheap vibration motors often do not start below 30–40 %. Measure both on the
belt.

## Minor

- `formation.dart:50`: whether a formation is a circle is decided by its name
  string `'Kreis'`.
- `positioning.dart:47`: `_thirdPoint` divides by zero for `d01 = 0`.
- The median filter (window 5) adds about 250 ms of lag — about 25 cm at
  walking pace, the size of `arriveRadius`, so people will tend to overshoot
  their slot.
- `startFormation` only assigns people who are already tracked; anyone who
  joins later gets no slot.
- Both sketches run `AT+RESTORE` and `AT+SAVE` on every boot, so a start takes
  about 10 s.
- `UWB.md` describes a cycle with 15 ms slots; the sketches use
  `UWB_SLOT_MS 10`.
- For `lib/`: English comments, file headers and tests
  (`docs/PROJECT_CONTEXT.md` §8). `positioning.dart` and `formation.dart` are
  pure Dart and easy to test.
