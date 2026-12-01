# hardware/belt

Firmware of the belt (Arduino) and anything else of its hardware, such as
wiring, schematics and the parts list.

The app does not talk to the belt yet. What the app needs to know from this
code before anything for the belt is implemented there is listed in
`docs/PROJECT_CONTEXT.md` §7 ("The belt has no output path"): the Bluetooth
interface, the command format, the motors, who measures the distance, and
whether the belt keeps its settings. Document those answers here, next to the
code that defines them.
