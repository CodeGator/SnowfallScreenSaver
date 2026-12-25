# SnowfallScreenSaver

A screen saver for Windows, written in Rust: snow settling on a little village, then thawing and starting again with the houses in
new places. Monitors side by side each have a village of their own, while a monitor above another
shows only sky and snow. A friendly snowman stands in front of the village on the main monitor, or
on the one below it. About once a minute he gets up to something: he
waves, sneezes his nose off, loses his hat over his eyes, juggles snowballs, gets a visit from a
cardinal, puts on sunglasses, has his head hop right off, shivers and wraps up in a blanket, opens his bible and prays, enjoys a mug of hot tea, catches a snowflake on his tongue, has a snowball
fight, reads the newspaper, dozes off, or sings carols. On New Year’s Eve and New Year’s Day he puts on
a party hat and watches the fireworks. From two
weeks before Christmas to the day after it, he also holds up a little Christmas tree, and there are wreaths in some of the windows. He stands in a different spot each time the screen saver starts.

<p align="center">
  <a href="https://github.com/CodeGator/SnowfallScreenSaver/actions/workflows/check.yml?query=branch%3Amain"><img alt="Check status" src="https://img.shields.io/github/actions/workflow/status/CodeGator/SnowfallScreenSaver/check.yml?branch=main&style=flat-square&label=check&labelColor=16222c&logo=github&logoColor=white"></a>
  <a href="https://github.com/CodeGator/SnowfallScreenSaver/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/CodeGator/SnowfallScreenSaver?style=flat-square&label=release&labelColor=16222c&color=fad21e"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-fad21e?style=flat-square&labelColor=16222c"></a>
  <br>
  <img alt="Runs on Windows x64" src="https://img.shields.io/badge/runs%20on-Windows%20x64-fad21e?style=flat-square&labelColor=16222c">
  <img alt="Written in Rust" src="https://img.shields.io/badge/written%20in-Rust-fad21e?style=flat-square&labelColor=16222c&logo=rust&logoColor=white">
</p>

<p align="center">
  <a href="https://github.com/CodeGator/SnowfallScreenSaver/releases/latest"><img alt="Download SnowfallScreenSaver for Windows" height="40" src="https://img.shields.io/badge/Download%20for%20Windows-16222c?style=for-the-badge"></a>
</p>

![A snowman and a village under falling snow](docs/images/snowfall.png)

## Install

Download the `.msi` from the
[latest release](https://github.com/CodeGator/SnowfallScreenSaver/releases/latest) and run it,
then choose **SnowfallScreenSaver** in Windows' screen saver settings. The
installer is not code-signed, so Windows may warn before running it.

## Build

```powershell
cargo build --release
Copy-Item target\release\SnowfallScreenSaver.exe target\release\SnowfallScreenSaver.scr
```

Copy `SnowfallScreenSaver.scr` somewhere permanent, then right click it and choose
**Install**. Windows runs the file from where it is.

To build the installer (`.msi`), run `tools\build-installer.ps1`. It needs the WiX Toolset v5.
The installer is not code-signed, so Windows may warn before running it.

## Switches

| Switch | Does |
| --- | --- |
| `/s` | Run full screen on every monitor |
| `/p <handle>` | Draw in the preview box |
| `/c` or none | Show the settings |
| `/w` | Watch the hot corner |
| `/x` | Remove the Run key entry, for the uninstaller |

## Where things are

| Path | Holds |
| --- | --- |
| `src/model.rs` | What moves from one frame to the next |
| `src/scene.rs`, `src/snowfall.wgsl` | Drawing |
| `src/gpu.rs` | The graphics device |
| `src/saver.rs` | Windows, timer and input |
| `src/solo.rs` | Keeps CodeGator screen savers from running on top of one another |
| `src/hotspot.rs` | The hot corner watcher |
| `src/host.rs` | Whether the computer is on its battery |
| `src/settings.rs` | The Settings dialog |
| `src/options.rs` | Settings stored in the registry |
| `src/about.rs` | The About window |
| `src/picture.rs` | Saves a picture at each setting: `cargo test --release -- --ignored` |
| `assets/` | The About icon |

## Settings

| Setting | Does |
| --- | --- |
| Quality | Low, Medium or High. Choose a lower one if it stutters or the computer runs hot |
| Snow | Light, steady or heavy |
| Thaw After | 4, 8 or 16 minutes |
| Activity | From 1, calm, to 5, lively |
| Go Dark After | 15 minutes, 30 minutes, 1 hour, or never, to protect the display |
| Hot Corner | Resting the mouse here starts the screen saver |
| Cold Corner | Resting the mouse here keeps Windows from starting it |
| Corner Wait | How long the mouse rests before the hot corner acts |
| Not while something is full screen | The hot corner waits during full screen programs and presentations |
| Dim and slow down on battery | Dimmer, and half as much work, while unplugged |

<img alt="The Settings window" src="docs/images/settings.png" width="304">

## Hot corner

Choose a corner in Settings and press OK. A small background process (`/w`) then watches the mouse,
and is added to your Run key so that it starts when you sign in. Choosing "Off" for both corners
removes it, and so does uninstalling, for the person who uninstalls. Starting the screen saver this
way does not lock the computer.

Only one CodeGator screen saver runs at a time, so two hot corners on the same spot start just one.
If Windows then starts its own screen saver, the one from the hot corner makes way for it.

- **Cold Corner** is a second corner. While the mouse rests there, Windows does not start the
  screen saver, which is handy during a film or a presentation. It must differ from the hot corner.
- **Not while something is full screen** keeps the hot corner from starting the screen saver
  while a program is full screen, a presentation is on, or Windows is holding notifications back.

## Battery

With **Dim and slow down on battery**, the screen saver is dimmer, coarser and draws half as often
while the computer is unplugged.

## License

MIT; see [LICENSE](LICENSE).

Copyright (c) 2026 CodeGator
