# Intuos4 Driver

A menu bar driver for the Wacom Intuos4 PTK-440 (small) and PTK-840 (large) over USB, for macOS 14 or later. It runs in user space, so it needs no kernel or system extension.

It was developed with a PTK-840. PTK-440 support follows the same protocol but has not been tested on a real tablet yet.

This is an independent project, not affiliated with or endorsed by Wacom.

## Install

1. With Xcode or its command line tools installed, run `scripts/build-app.sh` from this folder.
2. Move `build/Intuos4 Driver.app` to Applications and open it. A pencil icon appears in the menu bar.
3. Allow it under System Settings › Privacy & Security, in both **Accessibility** and **Input Monitoring**. macOS may ask you to reopen the app.
4. Optionally choose **Open at Login** from the menu.

Until permission is granted, the tablet stays a plain mouse. Quitting the app also returns it to that state. If the app crashes and the pen stops responding, replug the tablet.

Do not run it alongside Wacom's own driver.

## What it supports

| | PTK-440 | PTK-840 |
| --- | --- | --- |
| Pen tip and eraser, 2,048 pressure levels, tilt | yes | yes |
| Both pen buttons | yes | yes |
| ExpressKeys | 6 | 8 |
| Touch ring, center button and mode lights | yes | yes |
| Key labels on the displays | no displays | 8 |
| Intuos4 mouse: movement, three main buttons, wheel | yes | yes |

Not supported: the PTK-540WL and other models, Bluetooth, Art Pen rotation, the airbrush wheel, the lens cursor and the mouse's side buttons.

## Settings

Choose **Settings…** from the menu bar icon. Changes apply right away, and each tablet has its own settings. The **Pen** tab has an area for testing pressure and the eraser, and the **ExpressKeys** tab can turn the PTK-840's displays all black or all white to check them for faults.

The settings are stored in `~/Library/Application Support/Intuos4Driver/config.json`. If you edit that file by hand, reopen the app afterwards.

| Setting | Meaning |
| --- | --- |
| `display` | `"main"`, `"all"`, or a display number such as `"2"` |
| `keepAspectRatio` | Use only the part of the tablet that matches the screen's shape |
| `leftHanded` | Tablet turned 180° |
| `tipThreshold` | Raw pressure (0–2047) needed to click |
| `pressureGamma` | Below 1 is softer, above 1 is firmer |
| `lowerPenButton`, `upperPenButton` | An action |
| `expressKeys` | A list of `action` and `label` |
| `ringModes` | Up to four; the ring's center button switches between them |
| `ringUnitsPerStep` | Ring travel per step; a full turn is 72 |
| `mouseSpeed` | Speed of the Intuos4 mouse |

Actions:

- `none`
- `click:left`, `click:right`, `click:middle`, `doubleclick`
- `scroll:up`, `scroll:down`
- `key:` followed by a shortcut, such as `key:cmd+shift+z`, `key:[`, `key:space` or `key:f5`
- `key:shift` (or `cmd`, `option`, `control`) holds the modifier while pressed

## Development

`swift test` checks the packet decoding, mapping and settings. To print what the tablet sends without moving the pointer, quit the app and run:

    "build/Intuos4 Driver.app/Contents/MacOS/Intuos4Driver" --probe 20

The protocol facts come from the Linux kernel's `drivers/hid/wacom_wac.c` and `wacom_sys.c`, and the display pixel order from gnome-settings-daemon.

## License

[MIT](LICENSE)
