# Datamosh plugin for Claude Code

> **Based on [Supermosh](https://supermosh.github.io/v3) by [Nino Filiu (@ninofiliu)](https://github.com/ninofiliu).**
> The technique here (joining H.264 packets, dropping the next clip's keyframes, repeating P-frames for bloom)
> is Nino's approach from Supermosh ([source](https://github.com/supermosh/supermosh.github.io), GPL-3.0).
> This repo is an independent macOS/AVFoundation reimplementation packaged as a Claude Code skill. Please support and credit the original.

![Datamosh: fireworks frame moshed by road footage](media/datamosh.gif)

*Fireworks keyframe + road P-frames (6 s, made with `mosh.swift`).*

Real H.264 bitstream datamoshing on macOS: I-frame removal transitions, P-frame bloom and seamless
moshed loops, with notes for TouchDesigner. Same principle as Supermosh / Avidemux moshing, done with
macOS's built-in encoder, so nothing extra to install.

## Install

From a local folder:
```
/plugin marketplace add /path/to/datamosh-td-claude-skill
/plugin install datamosh@datamosh-tools
```
or from GitHub, after pushing this folder to a repo:
```
/plugin marketplace add rinnetamine/datamosh-td-claude-skill
/plugin install datamosh@datamosh-tools
```

## Requirements

- macOS with Xcode Command Line Tools (`xcode-select --install`) for `swiftc`
- Input videos AVFoundation can read (mov, mp4, mts, …)

## Use

Ask Claude for a datamosh ("mosh the end of clip A into clip B", "bloom this shot", "make the video loop
with a datamosh"). The `datamosh` skill builds `skills/datamosh/scripts/mosh.swift` and runs it.

Direct use:
```bash
swiftc -O skills/datamosh/scripts/mosh.swift -o mosh
./mosh --a a.mov --a-time 8.16 --b b.mov --frames 360 --fps 60 --mp4 mosh.mp4 --png frames
./mosh --a a.mov --a-time 3 --b a.mov --b-start 3 --frames 120 --bloom 40:30 --mp4 bloom.mp4
```

## Credits

- Plugin, skill and `mosh.swift`: **Artjoms ([@rinnetamine](https://github.com/rinnetamine))**.
- The bitstream approach (join H.264 packets, drop the next clip's keyframes, repeat P-frames for bloom) follows
  **[Supermosh](https://supermosh.github.io/v3)** by **Nino Filiu ([@ninofiliu](https://github.com/ninofiliu))**,
  source at [supermosh/supermosh.github.io](https://github.com/supermosh/supermosh.github.io) (GPL-3.0).
  No Supermosh code is included here; `mosh.swift` is an independent implementation with AVFoundation.
- Optical-flow datamosh background: Careaga et al., "Datamoshing with Optical Flow", SIGGRAPH Asia 2023
  ([paper](https://yaksoy.github.io/papers/SIGa23p-Datamosh.pdf)).

## License

MIT
