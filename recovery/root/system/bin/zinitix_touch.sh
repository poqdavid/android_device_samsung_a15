#!/system/bin/sh
#
#	This file is part of the OrangeFox Recovery Project
# 	Copyright (C) 2026 The OrangeFox Recovery Project
#
#	OrangeFox is free software: you can redistribute it and/or modify
#	it under the terms of the GNU General Public License as published by
#	the Free Software Foundation, either version 3 of the License, or
#	any later version.
#
#	OrangeFox is distributed in the hope that it will be useful,
#	but WITHOUT ANY WARRANTY; without even the implied warranty of
#	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#	GNU General Public License for more details.
#
# 	This software is released under GPL version 3 or any later version.
#	See <http://www.gnu.org/licenses/>.
#
# 	Please maintain this if you use this script or any part of it
#
# Zinitix touch
#
# The touch controller comes with the panel: FocalTech FT3418 or Zinitix
# ZT7650M. A Zinitix controller only reports touches once the panel sends
# it a sync signal, and the panel only does that after the kernel has run
# the panel's start-up commands (TSP VSYNC ON is one of them). The panel
# the bootloader starts does not send it. Android runs those commands the
# first time the screen goes off and on. OrangeFox never powers the panel
# down (it only dims it, see TW_NO_SCREEN_BLANK), so this turns the display
# off and on with display_cycle, once the touch driver and Samsung's panel
# driver are both up and before OrangeFox takes the display.
#
# Powering the panel down also cuts the controller's I/O supply (lcd_vddi),
# so the controller only answers again once the touch driver's watchdog
# resets it, at most 5.6 seconds after the panel is back.
#
# The driver is loaded here rather than by OrangeFox so that it does not
# find zt7650m_a15.bin. It flashes that file whenever it is newer than the
# controller's firmware, and on these panels it always is (the controller
# keeps reporting register data version 0x15, the file has 0x21), so it
# flashes at every boot, in Android too, for about 18 seconds. Touch works
# without it. The ramdisk has no copy, and this runs before OrangeFox
# mounts the installed vendor, whose /vendor/firmware has one. The driver
# then logs "Firmware image zt7650m_a15.bin not available" and keeps the
# firmware the controller has, and OrangeFox later skips the module as
# already loaded. On FocalTech panels the driver does not bind, and the
# display is left alone.
#

PATH=/system/bin:/sbin:$PATH
MODDIR=/lib/modules
MODULE=zt7650m_ts.ko
DRIVER=/sys/bus/i2c/drivers/zt_ts_device
LCD_TYPE=/sys/class/lcd/panel/lcd_type
TAG=zinitix_touch

# The kernel log rotates within seconds of boot here, so the lines also go
# to the log OrangeFox appends to when it starts
LOG=/tmp/recovery.log

log() {
	echo "$TAG: $*" > /dev/kmsg
	echo "$TAG: $*" >> $LOG
}

# The panel driver (mcd-panel) sets itself up from a timer 5 seconds after
# its module loads, about 2 seconds after this script starts. Before that,
# an off and on never reaches the panel: the off goes to a panel driver
# that is not set up and does nothing, and the on sets it up there and
# then, finds the panel running from the bootloader and skips the start-up
# commands. lcd_type starts with the panel vendor once the driver has read
# its panel data, about 0.2 seconds before it is done.
panel_ready() {
	grep -q '^[A-Za-z]' $LCD_TYPE 2>/dev/null
}

wait_for_panel() {
	i=0
	while ! panel_ready; do
		[ -e $LCD_TYPE ] && [ $i -lt 100 ] || return 1
		sleep 0.1
		i=$((i + 1))
	done
	sleep 0.5
	log "panel driver set up after $((i * 100)) ms"
}

if [ -e /vendor/firmware/zt7650m_a15.bin ]; then
	log "/vendor/firmware/zt7650m_a15.bin is in the ramdisk and the driver would spend 18 seconds flashing it; leaving touch to OrangeFox, where it will not work"
	exit 0
fi
if [ ! -f "$MODDIR/$MODULE" ]; then
	log "$MODULE is not in the ramdisk"
	exit 0
fi

# modules.dep lists the module first, then everything it needs, in an
# order that loads from the end. Most are loaded already and fail with
# "File exists"; that is fine.
list=""
for d in $(grep "^$MODDIR/$MODULE:" "$MODDIR/modules.dep" 2>/dev/null | cut -d: -f2); do
	list="$d $list"
done
for d in $list; do
	[ -f "$d" ] && insmod "$d" 2>/dev/null
done
insmod "$MODDIR/$MODULE" 2>/dev/null

for dev in "$DRIVER"/*-*; do
	[ -e "$dev" ] || continue
	log "Zinitix touch is up, without flashing its firmware"
	cycles=1
	if ! wait_for_panel; then
		# The first on sets the panel driver up, so the second off and
		# on reaches the panel
		log "lcd_type never named the panel vendor, so the panel driver may not be set up; turning the display off and on twice"
		cycles=2
	fi
	n=0
	while [ $n -lt $cycles ]; do
		if ! display_cycle 2>> $LOG; then
			log "display_cycle failed, touch stays dead until the screen has really been off"
			exit 0
		fi
		n=$((n + 1))
	done
	log "display turned off and on, touch should answer within 6 seconds"
	exit 0
done
log "no Zinitix touch controller (a FocalTech panel, or the probe failed)"
exit 0
