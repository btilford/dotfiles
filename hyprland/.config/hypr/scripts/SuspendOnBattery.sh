#!/bin/sh
# hypridle's idle-suspend action. Suspends only when no AC adapter is online, so a
# laptop on mains power stays up (reachable over ssh/netbird) and still sleeps on
# battery.
#
# Adapter names vary by vendor (AC, ACAD, ADP1), so match on type, not name. A
# machine with no Mains supply at all (a desktop) suspends as before; desktops
# that must never sleep use hypridle.nosuspend.conf instead.
#
# Lid close is logind's job, not this script's: see power/ and setup:power.
for ps in /sys/class/power_supply/*; do
  [ "$(cat "$ps/type" 2> /dev/null)" = Mains ] || continue
  [ "$(cat "$ps/online" 2> /dev/null)" = 1 ] && exit 0
done
exec systemctl suspend
