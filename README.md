# swipespace

![A goldfish leaps from one water-filled monitor into the next](https://raw.githubusercontent.com/trieloff/swipespace/main/docs/hero.webp)

Move the focused window — including native-fullscreen windows — to the
neighbouring display in a given direction. Designed to be bound to gestures
in BetterTouchTool.

## How it works

Display adjacency is discovered at runtime from `NSScreen.screens`. From the
focused window's screen, going `up`/`down`/`left`/`right` picks the closest
screen on the perpendicular axis whose extent contains the window's centre,
falling back to any screen that overlaps the source.

For native-fullscreen windows it does: exit fullscreen → move to target
screen → re-enter fullscreen. Brief animation, no SIP changes, no private
APIs.

## Build & install

```sh
cd ~/Developer/swipespace
swift build -c release
cp .build/release/swipespace ~/.local/bin/swipespace
```

First run will be blocked until the binary is granted Accessibility:
**System Settings → Privacy & Security → Accessibility → +** and add
`~/.local/bin/swipespace`.

## Usage

```sh
swipespace --direction up      # or down | left | right
swipespace --direction up --dry-run
swipespace --info              # print discovered screens + neighbours
```

## BTT setup

For each direction, create a Trackpad gesture in BetterTouchTool:

| Gesture | Modifier | Action: Execute Shell Script |
| --- | --- | --- |
| TipTap Left / 4-Finger Swipe Up    | ⌃ ctrl | `~/.local/bin/swipespace --direction up` |
| 4-Finger Swipe Down  | ⌃ ctrl | `~/.local/bin/swipespace --direction down` |
| 4-Finger Swipe Left  | ⌃ ctrl | `~/.local/bin/swipespace --direction left` |
| 4-Finger Swipe Right | ⌃ ctrl | `~/.local/bin/swipespace --direction right` |

Set the script's launch path to `/bin/zsh` and the parameter to `-c`. Disable
"wait for script to finish" so the gesture returns immediately.

If macOS prompts BTT to grant Accessibility to the spawned binary, accept
once — subsequent runs are silent.
