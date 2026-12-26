#!/bin/bash
# Frame's tests. Each check is a fault that was once reported, and it fails
# on the build from before its fix.
#
#   test/run.sh                       the frame built beside this
#   FRAME=/path/frame test/run.sh
#
# Everything runs on a scratch frame that draws to plain memory and reads
# no real keyboard or touchpad. Nothing here may reach a real desktop.

here=$(cd "$(dirname "$0")" && pwd)
FRAME=${FRAME:-$here/../frame}
unset DISPLAY WAYLAND_DISPLAY

T=$(mktemp -d)
mkdir "$T/home" "$T/stub" "$T/run"
for dummy in xdg-open bare-open notify-send; do
    printf '#!/bin/sh\nexit 0\n' > "$T/stub/$dummy"
    chmod +x "$T/stub/$dummy"
done
export HOME=$T/home PATH=$T/stub:$PATH XDG_RUNTIME_DIR=$T/run
export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent
gcc -O1 -o "$T/tap" "$here/tap.c" -lX11 || exit 1
gcc -O1 -o "$T/focus-unmap" "$here/focus-unmap.c" -lX11 || exit 1
gcc -O1 -o "$T/prop-watch" "$here/prop-watch.c" -lX11 || exit 1
gcc -O1 -o "$T/see-through" "$here/see-through.c" -lX11 || exit 1
gcc -O1 -o "$T/caps-lock" "$here/caps-lock.c" -lX11 || exit 1
gcc -O1 -o "$T/image-shape" "$here/image-shape.c" -lXrender -lX11 || exit 1
gcc -O1 -o "$T/core-text" "$here/core-text.c" -lX11 || exit 1
gcc -O1 -o "$T/fill-poly" "$here/fill-poly.c" -lX11 || exit 1
gcc -O1 -o "$T/beam-in" "$here/beam-in.c" -lX11 || exit 1
gcc -O1 -o "$T/overview" "$here/overview.c" -lX11 || exit 1
gcc -O1 -o "$T/held-key" "$here/held-key.c" -lX11 || exit 1
gcc -O1 -o "$T/id-reuse" "$here/id-reuse.c" -lX11 || exit 1
gcc -O1 -o "$T/regrab" "$here/regrab.c" -lX11 || exit 1
gcc -O1 -o "$T/fill-over" "$here/fill-over.c" -lXrender -lX11 || exit 1
gcc -O1 -o "$T/print-grab" "$here/print-grab.c" -lX11 || exit 1
gcc -O1 -o "$T/dri3-copy" "$here/dri3-copy.c" -lxcb -l:libxcb-dri3.so.0 || exit 1
gcc -O1 -o "$T/close-flash" "$here/close-flash.c" -lX11 || exit 1
gcc -O1 -o "$T/xi-devices" "$here/xi-devices.c" -lXi -lX11 || exit 1
gcc -O1 -o "$T/wide-rows" "$here/wide-rows.c" -lxcb || exit 1
gcc -O1 -o "$T/borrow" "$here/borrow.c" -lxcb -l:libxcb-dri3.so.0 -l:libxcb-present.so.0 || exit 1
gcc -O1 -o "$T/layer" "$here/layer.c" -lxcb -l:libxcb-dri3.so.0 -l:libxcb-present.so.0 -l:libxcb-shm.so.0 || exit 1
mkfifo "$T/pad"
printf 'keymap = no\ndirect_scanout = 2\n' > "$T/home/.framerc"   # caps-lock types AltGr+e = euro sign

D=41; while [ -e /tmp/.X11-unix/X$D ]; do D=$((D + 1)); done
"$FRAME" $D --fbtest --noinput --testinput "$T/pad" 2> "$T/frame.log" &
FPID=$!
trap 'kill $FPID 2>/dev/null; rm -rf "$T" /tmp/.X11-unix/X$D' EXIT
for _ in {1..25}; do [ -S /tmp/.X11-unix/X$D ] && break; sleep 0.2; done
export DISPLAY=:$D

fails=0
is() {                                  # is NAME GOT WANT
    if [ "$2" = "$3" ]; then echo "  ok    $1"
    else echo "  FAIL  $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}

# frame --version said 0.1.52 through three releases; the README is the
# version each release bumps.
echo "== v0.1.55: frame --version is the README's version"
badge=$(< "$here/../README.md"); badge=${badge#*version-}; badge=${badge%%-blue*}
is "frame --version names the release" "$("$FRAME" --version 2>&1)" "frame $badge"

# The third field is the buttons held just before the event: 0x100 is the
# left button, 0x400 the right. A release always has its own button there.
# GTK4 keeps the mouse pinned to the clicked widget until it reads that.
echo "== v0.1.39: a tap on the touchpad is one whole click"
is "a one-finger tap lets go with the left button held" \
   "$("$T/tap" "$T/pad" tap1)" "press 1 0x000, release 1 0x100"
is "a two-finger tap lets go with the right button held" \
   "$("$T/tap" "$T/pad" tap2)" "press 3 0x000, release 3 0x400"
is "a quick press of the pad's button is one click, with no tap after it" \
   "$("$T/tap" "$T/pad" quick)" "press 1 0x000, release 1 0x100"

echo "== v0.1.61: one pointer move per input report"
is "a report that moves x and y is one motion event, not two" \
   "$("$T/tap" "$T/pad" move)" "10 motions"

# tile hides the old workspace before it moves the keyboard. The hidden
# window was never told, so glass kept a held arrow key down and a game
# went on turning after the switch back.
echo "== v0.1.40: a hidden window is told it lost the keyboard"
is "a window that has the keyboard gets FocusOut when it is hidden" \
   "$("$T/focus-unmap")" "FocusIn 1, UnmapNotify 1, FocusOut 1"

# A copy bigger than one request (256 kB) is sent in pieces. Its owner
# waits for a property event on the taker's window before the next piece.
# frame told only the window's own client, so a pasted screenshot stopped
# after the first piece and the paste hung.
echo "== v0.1.41: a client is told of property changes on another's window"
is "the owner and the watcher both hear a change and a delete" \
   "$("$T/prop-watch")" "owner 2, watcher 2, after it stopped 0, a new client in its place 0"

# frame mixes a see-through window with what is under it. It did that in
# the screen buffer, which the real panel reads back about 350 times slower
# than plain memory: a focus change beside a see-through glass took over a
# second. Plain memory here cannot show the delay, so frame counts every
# pixel it mixes in the screen buffer, and that count must stay 0.
echo "== v0.1.42: a see-through window is not mixed in the screen buffer"
is "the screen shows the window mixed with the background" \
   "$("$T/see-through")" "inside 870f17, outside 102030"
kill -USR1 $FPID; sleep 0.3
is "no pixel was mixed in the screen buffer" \
   "$(grep -a FBSTATE "$T/frame.log" | tail -1 | sed -n 's/.* readback=\([0-9]*\).*/\1/p')" 0
rm -f /tmp/frame${D}_*.raw

# ~/bin/toggle-capslock asks for the caps lock light, then locks Lock.
# frame answered neither request: the script hung, and caps lock never
# came on. Letter keys did not read Lock either.
echo "== v0.1.43: caps lock goes on and off"
out=$("$T/caps-lock" "$T/pad")
is "the light is answered, and follows caps lock" "${out%%,*}" "light 0 1 0"
is "with caps lock on, letters are capitals, AltGr and digits are not" \
   "${out#*, }" "on: A a E EuroSign 1, off: a"

# LibreOffice fills a shape with a scaled photo. frame filled the whole
# shape with the photo's first pixel, so every photo was a flat box.
echo "== v0.1.44: a shape filled with a picture shows the picture"
is "each quarter of the square has its own colour" "$("$T/image-shape")" "ff0000 00ff00 0000ff ffffff"

# Red text on blue: ImageText fills its cells blue, PolyText leaves the
# black window, and a char the font lacks draws the font's dotted box.
echo "== v0.1.45: the old text calls draw in the built-in fixed font"
is "each text call draws its A, and the missing char its box" "$("$T/core-text")" \
   "width 6: ff0000 0000ff ff0000 000000 ff0000 ff0000 0000ff"

echo "== v0.1.46: a filled polygon is filled, and nothing left of the window"
is "inside, outside and edge pixels, and none from shapes off the left" "$("$T/fill-poly")" \
   "00ff00 000000 00ff00 000000 00ff00 00ff00 000000 000000"

# beam = N fades a new window in over N ms. It is off unless asked for,
# and then a window shows whole on its first draw.
echo "== v0.1.48: beam = 600 fades a new window in"
is "with no beam line, a window shows whole at once" "$("$T/beam-in")" "at 0.3 s all, at 1.2 s all"
mkdir "$T/home2"
printf 'keymap = no\nbeam = 600\nkeycode 66 = Escape\n' > "$T/home2/.framerc"
mkfifo "$T/pad2"
D2=$((D + 1)); while [ -e /tmp/.X11-unix/X$D2 ]; do D2=$((D2 + 1)); done
HOME=$T/home2 "$FRAME" $D2 --fbtest --noinput --testinput "$T/pad2" 2> "$T/frame2.log" &
F2PID=$!
trap 'kill $FPID $F2PID 2>/dev/null; rm -rf "$T" /tmp/.X11-unix/X$D /tmp/.X11-unix/X$D2' EXIT
for _ in {1..25}; do [ -S /tmp/.X11-unix/X$D2 ] && break; sleep 0.2; done
is "with beam = 600, part shows at 0.3 s and all of it at 1.2 s" \
   "$(DISPLAY=:$D2 "$T/beam-in")" "at 0.3 s part, at 1.2 s all"

echo "== v0.1.49: SIGUSR2 re-reads ~/.framerc"
printf 'keymap = no\nbeam = 0\n' > "$T/home2/.framerc"
kill -USR2 $F2PID; sleep 0.3
is "after beam = 0 and SIGUSR2, a window shows whole at once" \
   "$(DISPLAY=:$D2 "$T/beam-in")" "at 0.3 s all, at 1.2 s all"

# Mod4+space shows every workspace as a small picture: red and green on
# workspace 1, the hidden blue one on 3, the rest empty. Two Right presses
# move the orange ring to 3, and Enter asks the WM for it (0-based: 2).
echo "== v0.1.51: Mod4+space shows the workspaces, and Enter picks one"
is "the cells, their rings, a hidden workspace and the request to the WM" \
   "$("$T/overview" "$T/pad")" \
   "open: 0b0b10 ff0000 00ff00 1a1d24 0000ff ff9900 3a3f4a, right 2: 0b0b10 ff9900, enter: ff0000 00ff00, asked for 2"

# Caps Lock remapped to Escape (home2's keycode 66 line) is the Escape key
# to its owner. The overview matched the key's place, not its meaning.
echo "== v0.1.52: a key remapped to Escape closes the overview"
is "after Mod4+space the backdrop shows, after Caps Lock the window again" \
   "$(DISPLAY=:$D2 "$T/overview" "$T/pad2" esc)" "open: 0b0b10, caps lock as escape: ff0000"

# Computer listens while Mod4+g is held. frame sent the kernel's repeats
# of a held WM hotkey to the focused window, so it read g, g, g.
echo "== v0.1.53: a held WM hotkey repeats to nobody"
is "the WM reads one press and the focused window none" "$("$T/held-key" "$T/pad")" "wm 1, window 0"

echo "== v0.1.54: an id freed by a pixmap and given to a window finds the window"
is "the window takes the id and shows its red fill" "$("$T/id-reuse")" "same id yes, ff0000"

# tile's reload drops every bind with UngrabKey(AnyKey, AnyModifier).
# frame read those as a real key and mask, so the old binds stayed and
# a bind added to ~/.tilerc worked only after a restart.
echo "== v0.1.55: a WM's ungrab of every key frees them all"
is "the dropped key reaches the window, the kept ones their owners" \
   "$("$T/regrab" "$T/pad")" "g: wm 0 window 1, h: wm 1, j: other 1"

# glass dims an idle window with a half-black RENDER fill, op Over. frame
# copied every fill as if the op were Src, so the window went black.
echo "== v0.1.56: a see-through RENDER fill is laid Over, not copied"
is "half-black halves the colour, an invisible one leaves it" "$("$T/fill-over")" "633100 c86400"

# An open GTK menu holds the whole keyboard, and frame sent it every key,
# Print too. tile's PrtSc bind never ran, so no screenshot showed a menu.
echo "== v0.1.57: Print reaches the WM while a popup holds the keyboard"
is "Print goes to the WM's bind, other keys to the popup" \
   "$("$T/print-grab" "$T/pad")" "print: wm 1 popup 0, a: wm 0 popup 1"

# gaze in a tile made frame copy, compare and flush every frame, 7 ms each.
# With direct_scanout = 2 the panel shows the GL buffer on a spare layer.
echo "== v0.1.64: a GL window in a tile goes on a spare layer of the panel"
is "a screenshot sees the layer, then the newest frame under a popup" \
   "$("$T/layer")" "layer 00ff00 shm 00ff00, left ffff00 under ff0000"
kill -USR1 $FPID; sleep 0.3
is "the layer showed the window, then went dark for the popup" \
   "$(grep -a FBSTATE "$T/frame.log" | tail -1 | sed -n 's/.* ovl=\([0-9]*\).*/\1/p')" 2

# nsxiv destroys its window and hangs up; tile then shows the terminal
# under it. frame painted between the two, so the wallpaper flashed.
echo "== v0.1.66: closing an app goes straight to the next tab"
is "one paint, and it shows the terminal" \
   "$("$T/close-flash" $FPID "$T/frame.log")" "paints 1, then 00ff00"
rm -f /tmp/frame${D}_*.raw

# The device list had only the two main devices. GTK counts a seat's mice
# from the ones under them, found none, and WebKit told every page "no
# mouse": YouTube stopped sending video after a minute (2026-12-20).
echo "== v0.1.67: the device list has a mouse and a keyboard"
is "one of each under the two main devices" "$("$T/xi-devices")" "devices 4, mice 1, keyboards 1"

# Mesa copies a GL window into a buffer it handed frame through DRI3 (a
# front buffer). frame had mapped that buffer read-only, so the copy crashed
# frame and the whole session (Blender, 2026-11-06). Kept last: a crash here
# would fail every check after it.
echo "== v0.1.59: a copy into a GL client's buffer lands there"
is "CopyArea into a DRI3 pixmap fills the client's buffer" "$("$T/dri3-copy")" "copy: ff8000"

# Rows of 256 pixels and more go to the screen buffer with streaming stores.
echo "== v0.1.75: wide rows reach the screen as sent, at any start and width"
is "540 windows of 250 to 327 pixels at x 0 to 19" "$("$T/wide-rows")" "rows: 540 cases, 0 wrong"

# borrow = 1 shows a GL window from the program's own buffer. It needs
# direct_scanout = 0, so it gets a frame of its own.
echo "== v0.1.74: borrow = 1 shows a GL window from the program's buffer"
mkdir "$T/home3"
printf 'keymap = no\nborrow = 1\nflush = 0\n' > "$T/home3/.framerc"
D3=$((D + 1)); while [ -e /tmp/.X11-unix/X$D3 ]; do D3=$((D3 + 1)); done
HOME=$T/home3 "$FRAME" $D3 --fbtest --noinput 2> "$T/frame3.log" &
F3PID=$!
for _ in {1..25}; do [ -S /tmp/.X11-unix/X$D3 ] && break; sleep 0.2; done
is "a buffer comes back when the next one is shown, and each way out leaves the picture" \
   "$(DISPLAY=:$D3 "$T/borrow")" \
   "first 00ff00 back 0, next ffff00 back 1 0, resized ffff00 back 1, plain 0000ff back 1, freed ff0000 back 0, new window ffff00 back 2"
# flush = 0 on this frame: what a program reads back is still what it drew.
is "flush = 0: wide and narrow rows read back right" "$(DISPLAY=:$D3 "$T/wide-rows")" "rows: 540 cases, 0 wrong"
is "that frame is still up" "$(kill -0 $F3PID 2>/dev/null && echo up)" "up"
kill $F3PID 2>/dev/null; rm -f /tmp/.X11-unix/X$D3

echo
if [ $fails -eq 0 ]; then echo "frame tests: all good"; else echo "frame tests: $fails failed"; fi
exit $((fails > 0))
