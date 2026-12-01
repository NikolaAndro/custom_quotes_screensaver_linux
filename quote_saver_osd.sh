#!/usr/bin/env bash

# Make sure we’re talking to the right X server:
export DISPLAY=${DISPLAY:-:0}

exec 2> ~/quote_saver_debug.log
set -x

STATEFILE="$HOME/.cache/quote_saver_index"
mkdir -p "$(dirname "$STATEFILE")"

# 0) If we're under the xscreensaver-demo (the preview), exit immediately
PPID=$(ps -o ppid= -p $$ | tr -d ' ')
GRANDPARENT=$(ps -o comm= -p "$PPID" | tr -d ' ')
if [[ "$GRANDPARENT" == "xscreensaver-demo" ]]; then
  exit 0
fi

# 1) Load quotes
quotes=()
while IFS= read -r line; do
  [[ -n "$line" ]] && quotes+=("$line")
done < /home/the-squid/quotes.txt

# 2) Read & increment index
if [[ -f "$STATEFILE" ]]; then
  last=$(<"$STATEFILE")
else
  last=-1
fi
idx=$(( (last + 1) % ${#quotes[@]} ))
echo "$idx" > "$STATEFILE"

# 3) Pick the quote
quote="${quotes[$idx]}"


# Stop the display, timer, and activity watch when XScreenSaver exits.
cleanup() {
  for pid in "${OSD_PID:-}" "${SLEEP_PID:-}" "${ACTIVITY_PID:-}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
  done
  exit 0
}
trap cleanup SIGTERM SIGINT

# On GNOME Wayland, keyboard activity may never reach XScreenSaver via Xwayland.
# Ask Mutter to notify us once when the user becomes active.
if [[ ${XDG_SESSION_TYPE:-} == wayland && ${XDG_CURRENT_DESKTOP:-} == *GNOME* ]] &&
   command -v gjs >/dev/null; then
  gjs -c '
    const { Gio, GLib } = imports.gi;
    const monitor = Gio.DBusProxy.new_for_bus_sync(
        Gio.BusType.SESSION, Gio.DBusProxyFlags.DO_NOT_LOAD_PROPERTIES,
        null, "org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core",
        "org.gnome.Mutter.IdleMonitor", null);
    const loop = new GLib.MainLoop(null, false);
    monitor.connect("g-signal", (_proxy, _sender, signal, parameters) => {
        if (signal === "WatchFired" && parameters.deepUnpack()[0] === watchId) {
            GLib.spawn_sync(null, ["xscreensaver-command", "-deactivate"],
                null, GLib.SpawnFlags.SEARCH_PATH, null);
            loop.quit();
        }
    });
    const [watchId] = monitor.call_sync("AddUserActiveWatch", null,
        Gio.DBusCallFlags.NO_AUTO_START, 3000, null).deepUnpack();
    loop.run();
  ' &
  ACTIVITY_PID=$!
fi

# 4) Cycle forever
idx=0
num=${#quotes[@]}
while true; do
  full="${quotes[$idx]}"

  # if there’s an author (marked by “ - ”), split out the two parts
  if [[ "$full" == *" - "* ]]; then
    text="${full% - *}"
    author="${full##* - }"
    # prepare a two-line display with a blank line in between
    display="$text"$'\n\n'"— $author"
  else
    display="$full"
  fi

  # show it for 300s (5 minutes)
  printf "%s\n" "$display" | osd_cat \
    --pos=middle \
    --align=center \
    --delay=300 \
    --font="-*-*-medium-r-normal--64-*-*-*-*-*-iso8859-1" \
    --shadow=1 \
    --outline=1 &
  OSD_PID=$!

  # wait 300s (5 minutes) or until TERM
  sleep 300 & 
  SLEEP_PID=$!
  wait $SLEEP_PID 2>/dev/null

  # clear it
  kill "$OSD_PID" 2>/dev/null

  # advance index
  idx=$(( (idx+1) % num ))
done

# 5) Wait for osd_cat to exit (or for TERM to arrive)
wait "$OSD_PID"
