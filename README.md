# Deckle

Makes a Mac screen read like paper at night. It lives in the menu bar, turns on
at 10 pm, turns off at 7 am, and works alongside Night Shift.

Native Swift, no dependencies, no account, no network, no permissions to grant.

## What it does

- **Six papers**: Book, Washi, Laid, Cotton, Newsprint and E-ink. Each has its
  own white, ink and texture.
- **Schedule**: eases in after the start time and out before the end time.
- **Texture and mute colour**: two sliders, remembered for each paper. At 0%
  mute, colours stay as strong as they were. E-ink starts at 100%.
- **No warmth or dimming**: Night Shift and the brightness keys already do those
  well, so every paper is neutral and leaves them alone.
- **Lamp**: the edges of the screen fall into shadow.
- **Ruler**: only the lines around the pointer stay lit. Works by day too.
- **Keys dark**: the keyboard backlight goes off with the paper and comes back
  when it ends. You can also switch it by hand at any time.
- **15 min off**, and **pause in chosen apps**, for when colour has to be right.

| Shortcut | Does |
| --- | --- |
| ⌃⌥P | Paper on or off |
| ⌃⌥R | Reading ruler |
| ⌃⌥K | Keyboard light on or off |

A manual on or off lasts until the end of the night, then the schedule takes
over again.

## How it works

Most paper apps lay a translucent sheet over the screen. That can only add one
flat colour, so black text turns to mud. Deckle uses three separate parts:

1. **Tone** (`Tone.swift`). White becomes paper and black becomes soft ink
   in the display's own transfer table. It costs no GPU time, covers
   full-screen apps, and macOS undoes it if Deckle quits or crashes.
2. **Grain** (`Grain.swift`, `Overlay.swift`). A click-through window holds a
   static, seamless texture with as much light speckle as dark, so it adds tooth
   without tint.
3. **Colour** (`Overlay.swift`). A saturation filter on what is behind that
   window. It adds back the colour that soft contrast and grain take away, then
   drains as much as you ask. macOS has no public API for this, so it uses the
   private classes behind `NSVisualEffectView`. If they ever disappear, colours
   look slightly softer and the mute slider stops working.

Screenshots never include the tone. The window asks to be left out of them too,
but some capture tools ignore that and will show the grain.

## Install

Requires macOS 26 or later and the Xcode command line tools.

```sh
git clone https://github.com/jaindivij21/deckle.git
cd deckle
./build.sh
open -a Deckle
```

Then turn on **Settings → Open at login**. Settings are stored in
`~/Library/Application Support/Deckle/config.json`.

## Development

```sh
swift build -c release
.build/release/Deckle --smoke-test      # schedule, settings, texture, display
.build/release/Deckle --snapshot <dir>  # pictures of the panel and every paper
```

## Licence

MIT.
