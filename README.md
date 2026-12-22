# Deckle

Makes a Mac screen read like paper at night. It lives in the menu bar, turns on
at 10 pm, turns off at 7 am, and works alongside Night Shift.

Native Swift, no dependencies, no account, no network, no permissions to grant.

## What it does

- **Six papers**: Book, Washi, Laid, Cotton, Newsprint and E-ink. Each has its
  own sheet colour, ink colour and texture. E-ink also removes all colour.
- **Schedule**: eases in after the start time and out before the end time. It
  can get slightly warmer over the first three hours.
- **Texture, warmth, mute colour**: three sliders. At 0% warmth every paper is
  neutral, so Night Shift alone sets the tint. Texture strength is remembered
  for each paper.
- **No dimming slider**: the brightness keys lower the backlight, which keeps
  the contrast that a software dimmer would lose.
- **Lamp**: the edges of the screen fall into shadow.
- **Ruler**: only the lines around the pointer stay lit. Works by day too.
- **15 min off**, and **pause in chosen apps**, for when colour has to be right.

| Shortcut | Does |
| --- | --- |
| ⌃⌥P | Paper on or off |
| ⌃⌥R | Reading ruler |

A manual on or off lasts until the end of the night, then the schedule takes
over again.

## How it works

Most paper apps lay a translucent sheet over the screen. That can only add one
flat colour, so black text turns to mud. Deckle uses three separate parts:

1. **Tone** (`Tone.swift`). White becomes the sheet colour and black becomes the
   ink colour in the display's own transfer table. It costs no GPU time, covers
   full-screen apps, and macOS undoes it if Deckle quits or crashes.
2. **Grain** (`Grain.swift`, `Overlay.swift`). A click-through window holds a
   static, seamless texture with as much light speckle as dark, so it adds tooth
   without tint.
3. **Mute colour** (`Overlay.swift`). A saturation filter on what is behind that
   window. macOS has no public API for this, so it uses the private classes
   behind `NSVisualEffectView`. If they ever disappear, only this feature stops.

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
