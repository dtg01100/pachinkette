# Pachinkette

A cozy warm-brass tabletop pachinko-over-coin-pusher toy built with Godot 4.8 and
Jolt Physics, designed for portrait Android one-thumb play and desktop.

Coins launch up a glass-enclosed semicircular brass arch using an external
side-mounted spring plunger, bounce through clockwork mechanisms and brass pins,
and drop gently onto a two-tier cam-driven coin pusher below. Coins pushed into
the payout tray score normally, while the center `×5` slot pays a jackpot.

## Features

- **12 curated parlor tables**, each with its own felt color, pin layout, moving
  brass mechanisms (windmills, pendulums, gliding bars, seesaws), and saved
  per-table coin state (`user://save.json`).
- **Board-only table picker gallery** with touch-friendly inertial scrolling.
- **Brass Bell Bumper** that rings through 3 amber bulbs to trigger a 5-coin
  shower onto the upper pusher shelf.
- **Bonus Gate** (static or gliding) that drops a Heavy Brass Medallion onto the
  shelf.
- **Bottom-left `OUT` drain pocket** that keeps max-power launches risky instead
  of cheesable.
- **External side-mounted brass plunger** with a flush launch-lane stop and
  spam-proof one-way gate.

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

All audio effects and launcher icons are generated from source in this repo:

```sh
python3 tools/generate_sounds.py
godot --headless --path . --script res://tools/export_icon.gd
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

Run the headless physics, framing, UI, and save-state test suite:

```sh
godot --headless --path . --fixed-fps 60 --script res://tests/sim_test.gd
godot --headless --path . --fixed-fps 60 --script res://tests/launch_probe.gd
```

## Layout

- `scenes/main.tscn` — cabinet, two-tier pusher, payout tray, camera, and HUD
- `scenes/coin.tscn` — brass/copper/silver coin (`RigidBody3D`)
- `scenes/heavy_token.tscn` — Heavy Brass Medallion (`RigidBody3D`)
- `scripts/main.gd` — input, plunger launch cadence, payouts, table picker, saves
- `scripts/pachinko.gd` — procedural 12-table board, external plunger, movers, thumbnails
- `scripts/pusher.gd` — cam-driven two-tier pusher motion
- `scripts/coin.gd` — coin materials and velocity-gated clink audio
- `tests/sim_test.gd` — headless framing, sightline, physics, persistence, and touch-UI checks
- `tests/launch_probe.gd` — launch trajectory, exit speed, and drain probe
- `tools/generate_sounds.py` — procedural WAV sound effect generator
- `tools/export_icon.gd` — renders Android launcher PNGs from `icon.svg`
- `launch.sh` — desktop launcher script

## License

Copyright (C) 2026 dtg01100.

This program is free software under the **GNU General Public License v3.0**. See
[LICENSE](LICENSE) for the full text.
