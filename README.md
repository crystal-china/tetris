# Tetris (Crystal + SDL3)

A simple Tetris game written in **Crystal**, built on **SDL3**.

## Requirements

- Crystal and Shards.
- The SDL3 shared library and development files, plus `pkg-config`.

Tested with Crystal 1.22.2, Shards 0.20.0 and SDL 3.4.22.

Install SDL3 separately from the Crystal dependencies. Check that it is discoverable:

```bash
pkg-config --modversion sdl3
```

## Run

From the repository root:

```bash
shards install
crystal run src/main.cr
```

To build and run an optimized executable:

```bash
shards build --release
./bin/tetris
```

## Controls

| Action | Keys |
| --- | --- |
| Move left | A / Left arrow |
| Move right | D / Right arrow |
| Soft drop | Hold S / Down arrow |
| Rotate clockwise | W / Up arrow / X |
| Rotate counterclockwise | Z |
| Hard drop and lock immediately | Space |
| Restart immediately, including after Game Over | Esc |
| Quit | Close the window |

Hold a horizontal movement key to repeat movement. Soft drop accelerates while held.

## Gameplay

- Fill horizontal rows in the 10-column, 20-row playfield to clear them. The sidebar shows the next three pieces and the total lines cleared.
- Gravity increases every 10 cleared lines.
- Pieces have a brief lock delay on landing, allowing time to move or rotate. Hard drop locks immediately.
- A gray outline previews the hard-drop landing position and follows your movement and rotation.
- Completed rows flash before clearing. Play resumes with the next piece after the animation.
- Game Over occurs when a new piece cannot spawn, or part of a locked piece remains above the playfield after any line clears.

## Tests

```bash
crystal spec
```

Tests use SDL's dummy video and audio drivers, so they run without opening a window. The system SDL3 library is still required.

## Temporary dependency fork

`shard.yml` pins [zw963/pixelfaucet](https://github.com/zw963/pixelfaucet) at commit `257d937` for the keyboard alias fix in [upstream PR #6](https://github.com/SleepingInsomniac/pixelfaucet/pull/6). Keep `shard.lock` committed so installs use the same dependency revisions.
