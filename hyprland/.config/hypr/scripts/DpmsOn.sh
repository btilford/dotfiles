#!/bin/sh
# Turn every output back on, except an internal panel under a closed lid.
#
# hypridle calls this on resume and after sleep. A plain DPMS-on relights the
# laptop panel even when the lid is closed, undoing the lid binding in
# lua/monitors.lua.
hyprctl dispatch 'hl.dsp.dpms({ action = "on" })' > /dev/null
grep -qs closed /proc/acpi/button/lid/*/state || exit 0
hyprctl monitors -j | jq -r '.[].name | select(test("^(eDP|LVDS)"))' |
  while read -r name; do
    hyprctl dispatch "hl.dsp.dpms({ action = \"off\", monitor = \"$name\" })" > /dev/null
  done
