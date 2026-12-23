<p align="center">
  <img src="icon_192.png" width="96" height="96" alt="Pachinkette icon" />
</p>

<h1 align="center">Pachinkette</h1>

<p align="center">
  A cozy warm-brass tabletop pachinko-over-coin-pusher toy built with Godot 4.8 and Jolt Physics, designed for portrait Android one-thumb play and desktop.
</p>

Coins launch up a glass-enclosed semicircular brass arch using an external
side-mounted spring plunger, bounce through clockwork mechanisms and brass pins,
and drop gently onto a two-tier cam-driven coin pusher below. Coins pushed into
the escalating payout tray score higher the closer you feed toward the risky
left `OUT` pocket.

## Screenshots

<p align="center">
  <table>
    <tr>
      <td align="center">
        <img src="docs/screenshots/gameplay.png" width="230" alt="Clockwork Parlor gameplay" /><br />
        <sub><b>Clockwork Parlor</b></sub>
      </td>
      <td align="center">
        <img src="docs/screenshots/windmills.png" width="230" alt="Brass Windmills table" /><br />
        <sub><b>Brass Windmills</b></sub>
      </td>
      <td align="center">
        <img src="docs/screenshots/table-picker.png" width="230" alt="12-table gallery picker" /><br />
        <sub><b>12-Table Gallery</b></sub>
      </td>
    </tr>
  </table>
</p>

## Features

- **12 curated parlor tables**, each with its own felt color, pin layout, moving
  brass mechanisms (windmills, pendulums, gliding bars, seesaws), and saved
  per-table coin state (`user://save.json`).
- **Escalating `×5 | ×3 | ×2 | ×1` payout tray** (left → right) plus a glowing
  **`×2` Edge Bonus strip** beside `OUT` that gilds coins for up to **`+10`**
  per standard coin.
- **Board-only table picker gallery** with touch-friendly inertial scrolling and
  large one-thumb HUD controls.
- **Brass Bell Bumper** that rings through 3 amber bulbs to trigger a 5-coin
  shower onto the upper pusher shelf.
- **Bonus Gate** (static or gliding) that drops a Heavy Brass Medallion onto the
  shelf.
- **Bottom-left `OUT` drain pocket** that keeps max-power launches risky instead
  of cheesable.
- **External side-mounted brass plunger** with a flush launch-lane backstop,
  unoccluded camera sightline, and spam-proof one-way gate.
- **Mobile performance pass**: instanced `MultiMeshInstance3D` coin rendering,
  60 Hz physics, dynamic CCD, and single-pass orthogonal shadows.

## Controls

- **Hold** (touch or mouse) anywhere on the playfield to pull the plunger and
  charge your shot, **release** to fire a coin.
- **◀ / ▶** (or **`[` / `]`** / Left & Right arrow keys) switch tables; tap the
  **table name** to open the 12-table gallery.
- **↻** (or **R**) resets the active table to a fresh coin pile.
- **L** shuffles the pins on the active table's upper board.

## Run

```sh
./launch.sh
```

or directly with Godot:

```sh
godot --path .
```

## Rebuild Procedural Assets

All audio effects, launcher icons, and screenshots are generated from source in
this repo:

```sh
python3 tools/generate_sounds.py
godot --headless --path . --script res://tools/export_icon.gd
godot --display-driver wayland --rendering-driver opengl3 --audio-driver Dummy \
  --windowed --resolution 720x1280 --path . --fixed-fps 60 \
  --script res://tools/capture_screenshots.gd
```

## Android Build

`export_presets.cfg` contains an Android preset configured for package ID
`io.github.dtg01100.pachinkette`:

```sh
godot --headless --path . --export-debug "Android" build/pachinkette.apk
adb install build/pachinkette.apk
```

Requires Godot 4.8 export templates, an Android SDK, and a JDK configured in
the editor settings. Debug builds use the standard Android debug keystore; use a
release keystore for distribution.

## Tests

Run the headless physics, framing, UI, save-state, and stress-test suite:

```sh
godot --headless --path . --fixed-fps 60 --script res://tests/sim_test.gd
godot --headless --path . --fixed-fps 60 --script res://tests/launch_probe.gd
godot --headless --path . --fixed-fps 60 --script res://tests/stress_test.gd
```

## Layout

- `scenes/main.tscn` — cabinet, two-tier pusher, 4-chute tray, camera, and HUD
- `scenes/coin.tscn` — brass/copper/silver coin (`RigidBody3D`, rendered via `CoinMultiMesh`)
- `scenes/heavy_token.tscn` — Heavy Brass Medallion (`RigidBody3D`)
- `scripts/main.gd` — input, plunger cadence, payouts, table picker, saves, `CoinMultiMesh`
- `scripts/pachinko.gd` — procedural 12-table board, external plunger, Edge Bonus, movers, thumbnails
- `scripts/pusher.gd` — cam-driven two-tier pusher motion
- `scripts/coin.gd` — coin colors, gilded upgrade, and velocity-gated clink audio
- `tests/sim_test.gd` — headless framing, sightline, physics, persistence, multipliers, and touch-UI checks
- `tests/launch_probe.gd` — launch trajectory, exit speed, and drain probe
- `tests/stress_test.gd` — rapid-fire coin spam stress benchmark (supports optional cooldown CLI arg)
- `tools/generate_sounds.py` — procedural WAV sound effect generator
- `tools/export_icon.gd` — renders standalone & adaptive Android launcher PNGs from SVGs
- `tools/capture_screenshots.gd` — captures portrait README screenshots
- `icon.svg` / `icon_fg.svg` / `icon_bg.svg` — pure-vector parlor emblem and Android adaptive layers
- `docs/screenshots/` — portrait screenshots embedded in this README
- `launch.sh` — desktop launcher script

## License

Copyright (C) 2026 dtg01100.

This program is free software under the **GNU General Public License v3.0**. See
[LICENSE](LICENSE) for the full text.
