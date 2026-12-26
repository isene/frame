# frame - Pure Assembly X11 Display Server

<img src="img/frame.svg" align="left" width="150" height="150">

![Version](https://img.shields.io/badge/version-0.1.76-blue)
![Phase](https://img.shields.io/badge/phase-4%2F14-yellow)
![Assembly](https://img.shields.io/badge/language-x86__64%20Assembly-purple)
![License](https://img.shields.io/badge/license-Unlicense-green)
![Platform](https://img.shields.io/badge/platform-Linux%20x86__64-blue)
![Dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)
[![Energy class A](https://raw.githubusercontent.com/isene/grade/HEAD/badges/A.svg "Energy class A")](https://github.com/isene/grade#grades-measured)

X11 display server written in x86_64 Linux assembly. No libc, no
toolkits, no FreeType, no Mesa, no Xlib. Just NASM source, direct
syscalls, the X11 wire protocol on a Unix socket, and the kernel's
DRM/KMS + evdev interfaces.

Long-range goal: serve enough of the X11 wire protocol (core + SHAPE +
RENDER + XKB + COMPOSITE + DAMAGE + RANDR + MIT-SHM + XInput2 + XVideo) to host
the whole [CHasm](https://github.com/isene/chasm) desktop plus
arbitrary X clients — Firefox, VS Code, GIMP, Inkscape — all
software-rendered, all on a stack written end-to-end in asm.

<br clear="left"/>

![pointer (the Fe2O3 file manager) running in glass on frame](img/pointer-on-frame.jpg)

*The whole stack, end to end in assembly: [pointer](https://github.com/isene/pointer)
(a Rust TUI file manager) running inside [glass](https://github.com/isene/glass)
(the asm terminal) on **frame** (the asm X server), shown on the laptop's
panel via DRM/KMS — two-pane layout, syntax-highlighted preview, colour,
keyboard-driven. No libc, no Xlib, no Mesa anywhere in the path.*

## Status: phase 4 of 14 (core protocol + compositor + drawing)

| # | Phase | Status |
|---|-------|--------|
| 1 | Connection setup + Unix socket bind | ✓ shipped |
| 2 | DRM/KMS probe (read-only ioctls, no master) | ✓ shipped |
| 2b | DRM/KMS modeset (CreateDumb + AddFB + SetCRTC) | ✓ shipped |
| 3 | evdev input + KeyPress / Motion routing | ✓ shipped |
| 4a | Multi-client serve loop + dispatch + 16 opcode handlers | ✓ shipped |
| 4b | Window tree + CreateWindow / MapWindow / ConfigureWindow | ✓ shipped |
| 4c | Properties — ChangeProperty / GetProperty / GetAtomName | ✓ shipped |
| 4d.1 | Input API — GrabKey / GrabKeyboard / real US keysym table | ✓ shipped |
| 4d.2 | evdev → KeyPress event delivery | ✓ shipped |
| 4e | SubstructureRedirect routing + ReparentWindow | ✓ shipped |
| 4f | Software compositor — solid-colour rects on the panel via `--display` | ✓ shipped |
| 4g | GCs + window backing store + PolyFillRectangle / PutImage | ✓ shipped |
| 4h | Pixmaps + CopyArea / ClearArea / PolyRectangle | ✓ shipped |
| 4i | Core text: PolyText and ImageText, every font drawn as the built-in 6x13 fixed | ✓ shipped (v0.1.45, for xterm-era apps like ssh-askpass) |
| 4j | FillPoly, the same pixels Xorg fills | ✓ shipped (v0.1.46) |
| 5 | Atoms + GetProperty / ChangeProperty / selections | ✓ shipped |
| 6 | SHAPE extension | ✓ shipped (bounding + input regions — spot runs) |
| 7 | GCs + drawing primitives | |
| 8 | DRM/KMS atomic modeset upgrade | |
| 9 | RENDER subset for glass emoji + ARGB. v0.1.6: scale-only Composite fast path, framebuffer flush with clwb. v0.1.7: no wallpaper fill under an opaque window. A 640x400 game frame over the window at 60 fps is affordable. v0.1.8: GLX + DRI3 + Present + SYNC, so Mesa renders on the GPU and frame copies the frames in (see below). v0.1.9: the card probe skips a card with no connectors, and DRI3 hands out that card's own render node | |
| 10 | Cursor sprite + keyboard layout + clipboard | |
| 11 | XKB (Firefox-compatible) | |
| 12 | DAMAGE + COMPOSITE + FIXES | |
| 13 | RANDR + XInput2 + MIT-SHM | RANDR + XI2 + MIT-SHM ✓ shipped |
| 14 | First Firefox launch | |

Phase 4 is the "tile runs on frame" milestone: self-hosting CHasm.
Phase 14 is the "Firefox runs on a 50k-line asm X server" milestone.

### GPU clients (v0.1.8)

Clients render on the GPU through Mesa; frame never touches the GPU
itself. What it serves, and what each part does:

- **GLX 1.4**: version, server strings, the visual and fbconfig lists
  (rgb 8/8/8, alpha 0 or 8, depth 24 + stencil 8 or none, double
  buffered, plain and sRGB twins), GLXWindow bookkeeping. Contexts are
  client-side; the requests that announce them are accepted and ignored.
  `GLX_EXT_libglvnd` names `mesa`, so libglvnd picks the right library.
- **DRI3 1.2**: `Open` hands the client `/dev/dri/renderD128` over the
  socket (sendmsg with SCM_RIGHTS). `GetSupportedModifiers` answers
  LINEAR only, so Mesa allocates buffers the CPU can read.
  `PixmapFromBuffers` maps the dma-buf as a pixmap; `FenceFromFD` maps
  the client's shm fence. Requests from a DRI3 client are read with
  recvmsg so the fds ride along; other clients keep the plain read.
- **Present 1.2**: `PresentPixmap` copies the pixmap into the window
  at its target frame (a page-flip completion, or a 16 ms timer when
  nothing else flips), bracketed by `DMA_BUF_IOCTL_SYNC`, then sends
  CompleteNotify and IdleNotify and trips the fence. A resize sends
  ConfigureNotify, which is how a DRI3 drawable follows the window.
  Every subscription on the window gets its events (v0.1.10): Mesa's
  EGL path registers twice, and answering only the first left mpv's
  window black after one frame.
- **SYNC**: only the fence minors (trigger, reset, destroy, query).
  Mesa destroys its fences through SYNC, and an absent extension there
  makes xcb close the whole connection.
- **XI2 RawMotion** on the root: the unclamped mouse deltas GLFW uses
  for mouse look in games.

Cost: one window-sized copy per presented frame, then the normal
composite. Nothing runs when no GL client exists; every table is
gated by a count. Verified with Mesa 26.0.8 on Intel: `glxinfo` says
accelerated, `eglinfo` initialises the X11 platform, `glxgears` runs
at 60 fps paced by the server.

Needs: when frame runs as a user, that user in the `render` group
(`sudo usermod -aG render $USER`, then log in again). As root from a
VT it just works. On a laptop with a second GPU, pin Vulkan to the one
driving the panel (`VK_DRIVER_FILES=/usr/share/vulkan/icd.d/intel_icd.json`
or the like): a Vulkan app that picks the other card renders there,
and frame then reads every frame back over PCIe at about one a second.

Still open: a display plane for a fullscreen window (phase 8), which
would drop the copy. Needs a fullscreen mode in tile first.

## Phase 1: what works

```bash
make
./frame                 # listens on display :7 (configurable: ./frame N)
DISPLAY=:7 xdpyinfo     # connects, gets setup reply, sends QueryExtension
./frame --help          # the flags; any unknown --flag prints this and exits
./frame --version
```

`kill -USR1 <pid>` dumps the compositor state: both framebuffers to
`/tmp/frame<N>_fbA.raw` and `_fbB.raw`, and every window's backing to
`/tmp/frame<N>_win_<xid>.raw`, all BGRX at the buffer's own width. `<N>`
is the display number (v0.1.12), so a scratch server and a live one
never overwrite each other's dumps.

`frame` accepts an X11 client, validates its 12-byte connection-setup
request (byte-order `l`, protocol 11.0, drains any auth tail), and
emits a structurally valid setup reply describing:

- One screen, 1920×1080, root window XID `0x80`
- Two depths: 24 (TrueColor RGB) and 32 (TrueColor ARGB for glass
  transparency)
- One pixmap format (depth 24 in 32 bpp)

Subsequent requests are logged to stderr (`req opcode=N len=M`) and
silently dropped. Real dispatch lands in phase 4 once the wire is
proven and the DRM backend is in.

## Phase 2: DRM/KMS probe

```bash
./frame --probe
```

Opens `/dev/dri/cardN`, enumerates resources, lists connectors. A card
with no connectors is skipped (v0.1.9): a discrete GPU wired to nothing
can take card0 when its module loads first, as the NVIDIA card did on
kernel 7.0.0-31. Known limit: a discrete card whose outputs exist but
have nothing plugged in still wins when it is card0. Open an issue if
your laptop routes HDMI through the discrete card and frame picks it.

```
frame: opened /dev/dri/card1, driver i915 v1.6.0
frame: resources: 4 CRTCs, 5 connectors, 21 encoders
frame: framebuffer range 0x0 to 16384x16384
  connector 507: eDP-1 → connected, 1 modes, preferred 1920x1200 @ 120 Hz
  connector 516: DisplayPort-1 → disconnected, 0 modes
  ...
```

Uses three read-only ioctls — `DRM_IOCTL_VERSION`,
`DRM_IOCTL_MODE_GETRESOURCES`, `DRM_IOCTL_MODE_GETCONNECTOR`. None
require DRM master, so this runs safely alongside an active Xorg.

## Phase 2b: DRM/KMS modeset

```bash
sudo ./frame --modeset
```

Pure-asm path: takes DRM master, picks the first connected
connector, queries its preferred mode, allocates a dumb buffer
(`DRM_IOCTL_MODE_CREATE_DUMB`), mmap's it (`DRM_IOCTL_MODE_MAP_DUMB`
+ `mmap`), fills it solid purple, binds it as a framebuffer
(`DRM_IOCTL_MODE_ADDFB`), and points the CRTC at it
(`DRM_IOCTL_MODE_SETCRTC`). Holds the picture for 5 seconds, then
restores the CRTC's prior state and frees everything in reverse.

### Test recipe

Needs DRM master, which Xorg holds while it's running. From a TTY,
after stopping the display manager:

```bash
# 1. Switch to a TTY
Ctrl+Alt+F2

# 2. Login as geir, navigate to the repo
cd ~/Main/G/GIT-isene/frame

# 3. Stop X (whichever applies — pick one)
sudo systemctl stop sddm           # if KDE plasma
sudo systemctl stop gdm            # if GNOME
sudo systemctl stop lightdm        # if XFCE/MATE
# or, if X was started manually from this TTY, just kill it

# 4. Run the modeset
sudo ./frame --modeset

# 5. Wait ~5 seconds, screen turns solid purple, then restores

# 6. Restart your session
sudo systemctl start sddm      # or however you start
```

Expected stderr:

```
frame: opened /dev/dri/card1
frame: SET_MASTER OK
frame: resources: 4 CRTCs, 5 connectors, 21 encoders
frame: framebuffer range 0x0 to 16384x16384
frame: using connector 507 on CRTC 79, mode 1920x1200
frame: created dumb buffer, 9216000 bytes
frame: filled with purple
frame: added framebuffer 84
frame: SETCRTC OK — displaying for 5 seconds
frame: restored original CRTC, cleanup done
```

The seconds in between are the proof: a CHasm asm binary putting
pixels on the physical panel through nothing but raw DRM ioctls. No
libdrm, no Mesa, no display server — just frame talking directly to
the kernel through the same ABI Xorg uses.

### Safety

The full cleanup path always runs (RMFB → munmap → DESTROY_DUMB →
DROP_MASTER → close), and the CRTC is restored to its prior state.
Worst case if something goes wrong: the screen stays purple until
the kernel reprograms it (the next X start does this).

## Phase 3: evdev input

```bash
./frame --probe-input                       # enumerate /dev/input/event*
./frame --watch-input /dev/input/event3     # live decode events
```

`--probe-input` scans `/dev/input/event0..31`, opens each one read-only,
calls `EVIOCGNAME` (=`_IOC(_IOC_READ, 'E', 0x06, 64)`), and lists what
came back:

```
frame: input devices:
  event0: Power Button
  event1: Lid Switch
  event3: AT Translated Set 2 keyboard
  event5: SynPS/2 Synaptics TouchPad
  event7: SHK Bluetooth (Touch)
  ...
```

`--watch-input PATH` opens the named device and decodes each
`input_event` record (24 bytes: `tv_sec`, `tv_usec`, `type`, `code`,
`value`). Output line format is one of:

```
KEY 30 press        # keyboard: 'A' down
KEY 30 release      # 'A' up
BTN 272 press       # mouse: BTN_LEFT down
REL 0 value=-3      # mouse moved 3 left
REL 1 value=2       # mouse moved 2 down
ABS 0 value=512     # touchpad position
SW  0 value=1       # switch (lid open/close, etc.)
```

Keycodes match `/usr/include/linux/input-event-codes.h`. Phase 4
layers the evdev→XKB→keysym translation on top so X clients see
real keysyms.

### Access

`/dev/input/event*` is `crw-rw---- root:input` on most distros. Either
`sudo`, or `sudo usermod -aG input geir && reboot`. From a VT (where
phase 2b runs anyway) this is automatic if you use `sudo`.

### Config (`~/.framerc`)

frame reads an optional `~/.framerc` (line-based `key = value`, the CHasm
rc convention). `kill -USR2` makes frame read it again, with the
wallpaper; only the keymap stays as it was at start:

```
keymap = no                # keyboard layout: us (default), no (Norwegian), be (Belgian)
sensitivity = 75           # pointer speed, percent of raw (default 100)
dwt = 400                  # ms the touchpad ignores motion+taps after a keystroke (0 = off)
nightlight = 60            # Mod4+n warmth strength 0..100 (default 60)
sunlight = 40              # Mod4+b contrast strength 0..100 (default 40)
shake_find = 1             # wiggle the pointer to briefly enlarge it (0 = off)
beam = 600                 # ms a new window takes to beam in, in sparkles (0 = off, the default)
refresh = 120              # the rate programs are told the screen has (30 to 240; 60 is the default)
beam_style = rain          # the beam as falling green code instead of sparkles
magnify = 2               # Mod4+z magnifier lens zoom factor 2..8 (default 2)
cursor_color = ffffff      # cursor fill colour, RRGGBB hex (default ffffff)
cursor_transparency = 50   # cursor % transparent: 0 solid .. 100 invisible (default 50)
cursor_accent = 00c800     # arrow fill over pressable items, RRGGBB (default green)
background = ~/.framebg    # desktop wallpaper: a raw BGRX file at panel res
blank_timeout = 600        # idle seconds before the panel powers off (0 = never)
blank_key = Mod4+Escape    # hotkey that powers the panel off NOW (none = off)
direct_scanout = 1         # GL windows go to the panel uncopied: 1 full panel, 2 tiles too (default 0)
frame_sync = 1             # GTK programs draw at the screen's rate, not at 60 (default 0)
borrow = 1                 # a GL window is shown from the program's buffer, one copy less (default 0)
flush = 0                  # the screen buffer is not written back to memory after a paint (default 1)
```

`keymap`: `us` (the default, or no file) is the standard US layout. `no`
is Norwegian: `Shift+6` = `&`, the `ø æ å` keys, `< >` on the ISO key left
of `Z`, Norwegian punctuation, and **AltGr** (right Alt = ISO_Level3_Shift
= Mod5) for `@ £ $ { } [ ] \ € ~`. `be` is Belgian AZERTY: the
`a z q w m` letter moves, `é è ç à ù µ` , `² ³` left of 1, and AltGr for
`| @ # { [ } \ € ~`. Delivered to clients via
`GetKeyboardMapping` (6 keysyms/keycode, AltGr at level 3), so any X
client (glass, xterm, …) picks it up. Note: `setxkbmap` does not work on
frame — the layout comes from this key instead.

`sensitivity`: scales pointer motion (touchpad + mouse) by this percent.
`100` is raw 1:1; lower values slow the cursor for finer control.

`dwt` (disable-while-typing / palm rejection): after any non-modifier
keystroke the touchpad ignores motion and taps for this many ms, and a
touch that *begins* inside that window stays ignored until the finger
lifts — a palm resting on the pad can't steer or click, even after you
stop typing. Modifier-only presses (Ctrl+click, Mod4+drag) don't mute,
and physical clickpad button presses always work. `0` disables.

`nightlight` / `sunlight`: colour-temperature presets applied through the
CRTC gamma LUT — one ioctl at scanout, zero per-pixel CPU. **`Mod4+n`**
toggles night-light (warms the screen: blue and green pulled down by the
`nightlight` strength); **`Mod4+b`** toggles sunlight mode (steepens
contrast by the `sunlight` strength for reading in bright light). Press the
same combo again to return to normal. Both strengths are `0..100`.

`shake_find`: wiggle the pointer quickly left-right and the arrow briefly
grows (3x), so a lost cursor is easy to spot, then shrinks back on its own.
Pure gesture, no key. Detection is a few compares per motion event and
nothing at all when idle. `0` disables.

`beam`: a new window arrives like a transporter beam-in. Its first picture
shows cell by cell over this many ms, with sparkles at the edge of what has
arrived. A window beams in once, and menus and windows under 64x64 never do.
`beam_style = rain` makes it falling code instead: each column of the window
is written top down behind a strand of green letters, as in The Matrix.

While it runs, frame redraws that window about 60 times a second; a
full-screen window costs about 0.3 s of one core. Off (the default) costs
one compare at a window's first draw.

`magnify` / **`Mod4+z`**: a magnifier lens that follows the cursor,
showing the area under it enlarged by the `magnify` factor (2..8). Toggle
again to hide. It's drawn as a compositor overlay — moving it just damages
the old and new rects, so the desktop under it restores for free with no
backing store. Runs only while the lens is up; off costs one compare.

**`Mod4+space`**: the workspace overview. Every workspace shows as a small
live picture of its windows on the wallpaper, two rows of five, numbered 1
to 10. The arrows move the orange ring, Enter or a click goes there, a digit
goes straight to that workspace, and Escape (also a key remapped to it) or
`Mod4+space` again closes it.
frame asks the window manager for the switch the way a pager does
(`_NET_CURRENT_DESKTOP`), so it works with tile or any EWMH window manager
that sets `_NET_WM_DESKTOP` on its windows. A repaint costs about 8 ms at
1920x1080, only while it is up; closed, it costs a byte compare per key.

`cursor_color` / `cursor_transparency`: the arrow's interior fill and how
see-through it is. The black outline is always kept for contrast. Colour
is `RRGGBB` hex; transparency `0` is solid, `100` fully invisible. Free
alpha — the DRM cursor plane blends it in hardware.

`cursor_accent`: apps set a "hand" cursor over links and buttons; frame
shows the same arrow with this fill instead of swapping shapes. Text
fields get a real I-beam, `scrot -s` a crosshair, and the pointer hides
while you type (the blank cursor). All sprite swaps happen only on
crossings — zero idle cost. Sessions should export `XCURSOR_CORE=1` so
toolkits ask for classic cursor-font glyphs frame can classify.

`blank_timeout`: screen auto-off, like `xset dpms` on Xorg. After this many
seconds without keyboard/mouse/touchpad input the compositor disables the
CRTC — the display engine and eDP panel power down completely. Any input
wakes it back up with a full repaint. Battery-tight by design: frame wakes
exactly once at the deadline (the idle poll timeout IS the deadline), and
while dark it sleeps indefinitely, swallowing client redraws. Default 600
(10 minutes); `0` disables.

`blank_key`: blank the panel immediately, without waiting for the timeout.
Modifiers (`Shift`, `Ctrl`, `Alt`/`Mod1`, `Super`/`Mod4`, `Mod5`) joined
with `+`, ending in a keysym name (same names as the `keycode` remap
lines). Handled server-side like the Ctrl+Alt+Fn VT switch, so it works
regardless of focus or grabs and the combo never reaches clients. Any
key press or pointer motion re-lights the panel. Default `Mod4+Escape`;
`none` disables.

`direct_scanout`: a GL or Vulkan window that fills the panel is shown
straight from its own buffers with a page flip. That means mpv, Minecraft
or a browser at 0,0 with nothing over it (tile's `Mod4+f`). frame then
copies, composites and flushes nothing for it.

On the scratch display a 60 fps video took frame from 22-27% of a core to
under 1%. A popup, a resize or the panel going dark puts the newest frame
into the window once, and compositing takes over again.

`frame_sync = 1`: a GTK program draws 60 times a second on a timer of its
own unless it is told when each picture reached the screen. With this key
frame tells it (the `_NET_WM_FRAME_DRAWN` messages), so GTK programs and
the pages in a WebKit browser follow the `refresh` rate. A GTK 4 test
window went from 60 to 120 pictures a second. It costs nothing at rest.

`borrow = 1`: frame copies each picture of a GL window into the window's
own memory, and from there to the screen. With this key the window is
shown from the program's buffer and the first copy is gone. frame keeps
that buffer until the next picture has come, as a panel flip would. It is
for a panel where `direct_scanout` cannot work, and it needs
`direct_scanout = 0`. One window at a time borrows; the rest are copied
as before. Under a 1600 x 1000 GL window at 120 pictures a second frame
used 35% less CPU.

`flush = 0`: after a paint frame writes the changed lines of the screen
buffer from the CPU's cache back to memory, since a display chip reads
memory and would show old pixels. A system that shows the buffer by
copying it with the CPU (Brix OS) needs no such step, and a full picture
took 1.43 ms there against 1.71. Leave it at 1 on Linux.

`direct_scanout = 2` does the same for a GL window that does not fill the
panel, such as a browser in a tile. Its buffers go on a spare layer of the
panel (a DRM overlay plane) at the window's place. That needs the window
fully on screen, opaque, and with nothing over it. A popup over it puts it
back into compositing until the popup goes. If the panel refuses the layer,
frame logs it once and composites as before until it restarts.

Limits: one active output only. Default `0` while it is new. A GTK 4
program shown this way can keep an old band in its window, since GTK
redraws only what it thinks changed: start it with `GSK_DEBUG=full-redraw`
(gaze does that itself).

`background`: a desktop wallpaper, drawn natively by the compositor (no feh,
no root-pixmap). frame carries no image decoder, so the value points at a
**raw BGRX buffer at panel resolution** (`screen_w * screen_h * 4` bytes),
not a PNG/JPEG. The `chasm-bg <image>` helper (ships with
[bolt](https://github.com/isene/bolt)) pre-renders any image to `~/.framebg`
at the panel size — plus the bolt locker's `~/.lockbg.rgb` — and adds this
line for you. Decode happens once, offline; frame just mmaps the buffer and
blits it. A wrong-sized file is ignored (falls back to the solid colour).

## External displays

frame drives a second connected output natively: one wide framebuffer
spans both screens side by side (panel left, external right), each CRTC
scans its own slice via the SETCRTC pan offset, and page flips go to
both. RandR reports two monitors ("default" + "ext"), so tile pins
WS 10 to the external out of the box and `xrandr --listmonitors` shows
both. Hotplug is event-driven: a netlink uevent socket sits in the
serve loop's poll set (zero idle cost); plugging or unplugging a
display rebuilds the framebuffers at the new combined size, reprograms
the CRTCs and sends RRScreenChangeNotify so tile rediscovers and
retiles. `./frame N --fbtest2` fakes a second 1920x1080 output for
headless dual-head testing.

Note: with two outputs the `background` file no longer matches the
framebuffer size and is ignored (solid colour fallback) — re-render it
at the combined resolution if wallpaper-on-dual matters.

## A red band across the top

frame serves 128 clients at once. If they are all taken, everything
already on screen keeps working while nothing new can open — which
reads as a broken desktop, not a full table. So while the table is
full frame paints a red band along the top of the screen, above every
window, and clears it the moment a slot frees.

The log line beside it lists the peer pid of all 128 holders, because
the answer is always "who owns a hundred of these":

```bash
L=$(ls -dt /tmp/frame-logs/desktop-*/frame.log | head -1)
ps -p $(grep -a 'slot holder pids' "$L" | cut -d: -f3 | xargs -n1 | sort -u |
        paste -sd,) -o pid,args
```

## How it's built

Pure NASM, no libc, single static ELF. Following CHasm conventions:

```bash
nasm -f elf64 frame.asm -o frame.o && ld frame.o -o frame
```

State is BSS-allocated (no malloc). Per-client connection state lives
in fixed slots; multi-client work in phase 4.

## Packages

**Debian/Ubuntu**: every release ships a dependency-free static amd64
`.deb` — grab it from the
[latest release](https://github.com/isene/frame/releases/latest) and:

```bash
sudo apt install ./frame_*_amd64.deb
```

**Arch**: a `PKGBUILD` is included in the repo root:

```bash
git clone https://github.com/isene/frame.git && cd frame && makepkg -si
```


## Energy

The energy badge at the top works like the label on a fridge.
[grade](https://github.com/isene/grade#grades-measured) measured frame while nobody used the laptop. It used 0.6 mW, which is class A.
The classes run from A, under 1 mW, to G, over 300 mW.

## License

[Unlicense](https://unlicense.org/) - public domain.

## Credits

Created by Geir Isene (https://isene.org) with pair-programming via
Claude Code.
