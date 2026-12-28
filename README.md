# MomentumScroll

macOS/iOS-style smooth, inertial mouse-wheel scrolling for Windows, written in [AutoHotkey v2](https://www.autohotkey.com/).

Each wheel notch adds velocity that glides to a stop with natural friction. Slow, leisurely scrolling gives small controlled steps; fast spinning builds momentum for long glides.

## Features

- Speed-sensitive scrolling: the faster you spin, the farther each notch travels
- Adjustable friction, momentum, distance per notch and maximum speed
- Settings GUI (tray icon > **Settings...**), saved to `MomentumScroll.ini`
- Per-application exclusions (by executable, window title or window class), so games and other apps get untouched wheel input
- Natural-scrolling (inverted) option
- Any mouse click stops the glide, like touching a trackpad
- `Ctrl`/`Alt`/`Shift`/`Win` + wheel pass through untouched (zoom, horizontal scroll, etc.)

## Requirements

- Windows 10 or 11
- [AutoHotkey v2.0](https://www.autohotkey.com/)

## Usage

1. Install AutoHotkey v2.
2. Download `MomentumScroll.ahk` (and the `.ico` file, if included) into the same folder.
3. Double-click `MomentumScroll.ahk` to run it. To start it with Windows, put a shortcut in your Startup folder (`Win+R`, then `shell:startup`).

| Action | How |
| --- | --- |
| Toggle on/off | `Ctrl+Alt+S` |
| Open settings | Tray icon > **Settings...** (or double-click the tray icon) |
| Exclude an app | Settings > Exclusions > **Pick from window...**, then hover over the app |

## Configuration

Defaults are the constants at the top of the script. Anything changed in the Settings window is saved to `MomentumScroll.ini` next to the script and overrides those defaults. Delete the INI file to return to defaults.

## Troubleshooting

- **Scrolling feels doubled or laggy in some apps:** disable the app's own smooth scrolling, or add the app to Exclusions.
- **A game or full-screen app behaves oddly:** add it to Exclusions.
- **Script doesn't affect an elevated (admin) window:** run the script as administrator.

## AI Usage

Script assisted by Claude Sonnet 5.5.
Icon is AI generated slop.

## License

[MIT](LICENSE)
