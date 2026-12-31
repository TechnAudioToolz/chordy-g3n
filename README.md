<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

# Chordy G3n

A Mac app for finding chords on guitar and piano, building progressions, and dragging them into your DAW as MIDI. It has a tuner too.

**[Download the latest version](../../releases/latest)** (macOS 14 or later, Apple silicon and Intel)

![Guitar tab](docs/guitar.png)

## Install

1. Open the DMG and drag **Chordy G3n** to **Applications**.
2. Open it. The app isn't notarized by Apple, so macOS blocks it the first time.
3. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.

## Features

**Chords**
- 16 chord types on all 12 roots, for guitar and piano
- Playable guitar shapes along the whole neck, with finger numbers and barres
- Piano hand positions with suggested fingering
- Click frets or keys to build your own chord, and the app names it
- Plays recordings of a real Yamaha C5 grand and modelled guitar strings

**Keys and inversions**
- Pick a key and one of 8 scales to get the seven chords that fit, numbered I to vii°. Anything outside the key is dimmed but still usable.
- Sharps and flats are written to suit the key: G♯m in E major, A♭m in E♭ minor
- Step through inversions on every instrument
- **Smooth** picks the position closest to the last chord

**Ways to play**
- Block, Strum, Arpeggio (up, down or random), Pulse, and Bass + Chord
- Humanize, for slightly loose timing and loudness
- Loop any style at ½×, 1×, 2× or 4×

**Sequencer**
- Drag chords into 4, 8, 12 or 16 squares, one beat each. Guitar and piano can share a loop.
- Every square keeps its own instrument, style and inversion
- 40 to 220 BPM, with reverb, room size and slapback

**Songs**
- Your squares, key, tempo and effects are still there when you reopen the app
- Save songs as files and open them again, also by double-clicking them in Finder

**MIDI**
- Drag any chord, or the whole sequence, out of the app as a MIDI file, or save it with **Export MIDI**
- Styles are written out note by note, as you hear them

**Play from the computer keyboard**
- Caps Lock turns it on and off
- Notes: A to ; are the white keys, W E T Y U O P the black keys, Z and X change octave
- Chords: one key per chord. In a key, A to J play its seven chords.

**Tuner**
- Listens through any input and shows how far off each string is
- Plays reference notes for tuning by ear

![Piano tab with keyboard playing on](docs/piano.png)

![Tuner](docs/tuner.png)

## Shortcuts

| Key | Does |
|---|---|
| Space | Play the current chord |
| Return | Play the squares |
| Escape | Stop all sound |
| Caps Lock | Keyboard playing on or off |
| Left / Right | Previous or next way to play |
| ⌘1 to ⌘3 | Switch tabs |
| ⌘N, ⌘O, ⌘S | New, open or save a song |
| ⌘, | Sound card settings |

## Build it yourself

You need Xcode.

```sh
./scripts/build-app.sh   # makes "build/Chordy G3n.app"
swift test
```

The code also supports an Organ tab, which only appears when organ recordings are present. The ones it was made for, [Real Rotor Organ](https://www.indiginus.com/real-rotor-organ), can't be redistributed, so neither this repository nor the download includes them.

## Credits

Piano: [Salamander Grand Piano](https://github.com/sfzinstruments/SalamanderGrandPiano) by Alexander Holm, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). See [the changes](Resources/Piano/CREDITS.txt).
