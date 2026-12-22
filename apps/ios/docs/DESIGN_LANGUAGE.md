# NOCTIS for iPhone: the design language

**The idea: one place.** Behind every page is the same real-time 3D world: a lake under the Swiss Alps, with NOCTIS standing at its
edge, lit by the sun or moon of this minute where you live. Pages don't replace it, they move the camera. Last night's sleep stands
in it as a range of peaks: deep sleep is the highest.

## Rules

1. **One world.** `World` (state), `WorldRenderer` + `World.metal` (drawing), `WorldBackdrop(active:)` (one per page; the newest active
   one holds the view). Never put a second painted sky in the app.
2. **Black, white and light.** Pages are black over the world, words are white, the main button is white with black words. Colour
   means something: the four sleep stages (`SleepInk`), red for errors and deleting, green for a code that was right.
3. **The system's parts.** System tab bar, system font, SF Symbols. Big numbers are the system font, thin or light, with
   `.monospacedDigit()` and `.contentTransition(.numericText())`.
4. **One main button a page.** Few boxes, no tiles in tiles.
5. **Say it first, show it second, help third.** The Sleep page: a sentence, then the night, then what to try.
6. **Plain words.** Short and true. No exclamation marks, no emoji, never the word "AI", curly apostrophes. Sleep stages are always an
   estimate; never "never listening", never a sunrise light, no wake word.

## How it moves and feels

`Pace` holds the timings, `.rises(_:after:)` brings the parts of a page in. Things move from where they were. The water answers: a
touch, a digit of the code or a set alarm makes rings. Every touch has one haptic (`Haptics`); the button styles bring their own, so
don't add a second. Reduce Motion is honoured everywhere: no travel, only fades.

Setup is three steps (link, wake time, done) after a welcome. When the alarm is set, the night plays through to the minute it rings.

## Widgets

They stand on pictures of the same world, drawn by the app while it is in front (`WidgetPictures`: 24 hours in three sizes, and last
night), because iOS lets nobody draw 3D in a widget or from the background. Until the first ones exist a painted lake stands in. The
Lock Screen ones are plain shapes: the ring from bedtime to alarm, and the night's ridge (`WidgetNight.ridge`).

## Everyone

Every control is at least 44 pt, labelled for VoiceOver, and wraps at the largest text sizes. Anything you can drag can also be
adjusted without dragging. Text is at least 4.5 to 1 against what is behind it.
