#!/bin/sh
color=$(hyprpicker --format hex) || exit 0
[ -n "$color" ] || exit 0   # Esc: nothing picked, keep the clipboard
printf %s "$color" | wl-copy
img=/tmp/hyprpicker-color.png
magick -size 100x100 "xc:$color" "$img"
notify-send -h boolean:suppress-sound:true -i "$img" "Copied to your clipboard!" "$color"
