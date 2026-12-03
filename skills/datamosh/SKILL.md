---
name: datamosh
description: Make real datamosh effects (I-frame removal transitions, P-frame bloom, seamless moshed loops) from video files on macOS by editing the H.264 bitstream, and bring the result into TouchDesigner or an edit. Use when the user asks for a datamosh, moshed transition, bloom/melt glitch, Supermosh/Avidemux-style effect, or a loop that moshes from the last clip into the first.
---

# Datamosh

Technique credit: **Supermosh by Nino Filiu** (https://supermosh.github.io). This skill reimplements its
bitstream approach on macOS; credit Supermosh whenever results or code from this skill are shared.

A real datamosh is a **codec** effect, not a shader. Compressed video stores a full picture only on
keyframes (I-frames). Every other frame (P-frame) is just "move these blocks by these motion vectors and
add this small residual" relative to the previous picture. Remove the keyframe of the next clip and its
P-frames get applied to the **old** picture: the old image smears, drags and melts along the new clip's
motion while the new clip's colours slowly bleed in. Repeat one P-frame many times and the same motion
compounds: that's **bloom**.

This skill does exactly that with macOS's own H.264 encoder (AVFoundation / VideoToolbox) via
`scripts/mosh.swift`. Nothing to install beyond Xcode Command Line Tools (`swiftc`).

## Do this first

1. Ask which clip is the **old picture** (A) and which supplies the **motion** (B), the time in A to freeze,
   where B starts, how long the mosh lasts, output fps and size. Defaults: A = last frame of the outgoing
   clip, B = incoming clip from its start, 6 s, 30 fps, 1280x720.
2. Build the tool once (keep the binary next to the script or in a temp dir):
   ```bash
   swiftc -O "${CLAUDE_PLUGIN_ROOT}/skills/datamosh/scripts/mosh.swift" -o /tmp/mosh
   ```
3. Run it. It takes seconds, not minutes. Do a short run first (`--frames 60`) and look at 3–6 PNG stills
   before doing the full length.

## Commands

Transition (A's frozen frame moshed by B's motion), clean shareable mp4 + PNG frames:
```bash
/tmp/mosh --a outgoing.mov --a-time 8.16 --b incoming.mov --b-start 0 \
          --frames 360 --fps 60 --size 1280x720 --mp4 out/mosh.mp4 --png out/frames
```

Bloom (repeat P-frame 40 of B 30 extra times, image melts and the colours blow out):
```bash
/tmp/mosh --a clip.mov --a-time 3.0 --b clip.mov --b-start 3.0 --frames 120 --bloom 40:30 --mp4 out/bloom.mp4
```

Keep the joined broken stream too (it moshes again on every playback): add `--raw out/broken.mov`.

Options: `--a-start/--a-frames` play some of A before the cut, `--bitrate` (default 12 Mbps; lower =
chunkier blocks, higher = finer smear).

## Seamless loop (end moshes into the start)

1. Run one transition: A = the video's last shot (frozen at the frame where the mosh should begin),
   B = the first shot from its start, length = 2 × the half-length you want (e.g. 360 frames at 60 fps = 6 s).
2. Split the frames: the first half plays over the **end** of the video, the second half over the
   **start**. The last frame of the video and the first frame are then consecutive mosh frames.
3. After the start half, the first shot must continue from **B's time at the end of the transition**
   (here 6 s), and blend into the live clip over ~0.5 s, since the mosh never fully resolves.
4. Fade audio out over the end half and in over the start half.

## TouchDesigner

- Bring frames in with a Movie File In TOP whose `file` is an expression picking `f%04d.png` from the
  timeline (precomputed frames are frame-exact and cost nothing in real time).
- Switch to it with a Switch TOP (`blend` on, fractional index) only during the mosh windows.
- Turn off overlays (tracking boxes, text) during the mosh windows so nothing pops at the loop point.

## Pitfalls (learned the hard way)

- **Don't fake it with blocks.** Optical flow → quantise to 8/16 px blocks → displace feedback gives a
  pixel-glitch, not a mosh. A shader approach is only acceptable with **dense, smooth** flow (e.g. OpenCV
  Farneback), and still lacks the codec's residual colour bleed.
- **Optical Flow TOP is not supported on macOS** (TouchDesigner says "This node is not supported on this
  operating system").
- **Encode A and B separately.** Encoding them in one stream lets the encoder predict B correctly from A
  (or insert a keyframe at the cut), so nothing moshes.
- **No B-frames, huge keyframe interval** (`AllowFrameReordering = false`, max keyframe interval very
  large) or the drop/reorder breaks badly. The tool sets both; it warns if B still has extra keyframes.
- **TouchDesigner feedback loops only advance on frames something pulls them.** When baking frames
  offline from a Feedback TOP network, save or force-cook every frame, or the result skips the I-frame.
- A Level TOP decay of 0.99 per frame fades a feedback mosh to black in ~3 s at 60 fps. Use 1.0.
- 8-bit sources inside a 32-bit feedback chain can shift brightness; set the input to 32-bit float too.
- Long offline passes cost time. Test 60 frames and look at stills before the full run.

## Credits

Made by Artjoms (@rinnetamine). The bitstream technique follows Supermosh by Nino Filiu
(https://supermosh.github.io, https://github.com/supermosh/supermosh.github.io). When sharing results
or code built with this skill, credit both.
