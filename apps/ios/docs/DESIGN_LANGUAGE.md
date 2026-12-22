# NOCTIS for iPhone: the design language

**The idea: one continuous night.** The app is a window onto the real sky, with NOCTIS standing on its sill. The sky is never a
wallpaper: it tells the time. Everything else is lamplight on that night: one warm accent, big thin numbers, two round eyes.

## Rules

1. **One sky.** Pages and sheets sit on `WeatherCanvas(quiet: true)` or `Ink.page`, never on a new invented background.
2. **One accent.** `Brand.dawn`/`Brand.amber` marks what acts, what is chosen and what NOCTIS has confirmed. Blue belongs to calm
   room readings, green only to "better than usual", red only to errors and deleting.
3. **One main button a page**: `StageButton`. Everything else is a `PillButton`/`SmallPill`/row.
4. **Numbers are the pictures.** `Font.sora(size, .light)` for the one number a card is about; the system font for all words.
   Never thinner than `.light` under 60 pt. Digits that change are `.monospacedDigit()` with `.contentTransition(.numericText())`.
5. **Few boxes.** A `Tile` holds something you can act on or one complete thought. No tiles in tiles, no box round a heading.
6. **Eyes, not spinners.** Waiting is `EyesLoader`. An empty page shows NOCTIS (`DeviceView`) and one thing to do.
7. **Plain words.** Short, calm, true. No exclamation marks, no emoji, never the word "AI", curly apostrophes (’). Never claim more
   than is known: sleep is an estimate from room sound; never "never listening", never a sunrise light, no wake word.

## How it moves (`Pace`, `Arrive.swift`)

| | Use |
| --- | --- |
| `Pace.instant` | going down under the finger |
| `Pace.touch` | springing back up |
| `Pace.state` | a switch, a choice |
| `Pace.settle` | something that travelled comes to rest |
| `Pace.page` | a page or a step |
| `.arrives(i)` | each part of a page as it first shows, top to bottom, `i` = 0, 1, 2 |
| `RollingNumber` | the one big number of a card |
| `LampRings(trigger:)` | something was confirmed |

Things move from where they were. Choices glide (`matchedGeometryEffect`), never blink on and off. Charts draw themselves once.
**Reduce Motion** is honoured in every custom animation: no travel, only fades. Nothing loops except eyes, sky and a wait.

## How it feels (`Haptics`)

Every touch answers. `PressStyle`, `RowPressStyle`, `StageButton` and `EyeBar` bring their own tap: do not add a second one.

| | |
| --- | --- |
| `tap` | a button gives |
| `selection` | a choice or switch moves |
| `tick` / `hour` | a dial or chart passes a mark / a big mark |
| `bloom` | a sheet or a panel opens |
| `land` | something comes to rest |
| `success` | NOCTIS has confirmed it, never before |
| `warning` / `error` | look again / that wasn't right |
| `room(level)` | one reading of the night, felt |

## Everyone

Every control is at least 44 pt, labelled for VoiceOver, and wraps at the largest text sizes instead of cutting off. Anything you can
drag can also be adjusted without dragging. Text is at least 4.5 to 1 against what is behind it.
