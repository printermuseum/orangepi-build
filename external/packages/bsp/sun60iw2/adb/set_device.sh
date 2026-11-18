#!/bin/bash
set -eu

role=${1:-device}
if [[ $# -gt 1 || ( $role != device && $role != host ) ]]; then
	printf 'Usage: %s [device|host]\n' "$0" >&2
	exit 2
fi
if (( EUID != 0 )); then
	exec sudo -- "$0" "$@"
fi

exec 9>/run/orangepi-usb-role.lock
flock -n 9 || { echo 'USB role change already in progress.' >&2; exit 1; }

# The stacked USB-A sockets share a VBUS regulator. Only USB0 can run
# MUSB, but all three host controllers must release power first.
set_4pro_role()
{
	local switch=/sys/class/usb_role/4100400.phy-role-switch/role
	local bus=/sys/bus/platform service=orangepi-adbd.service
	local -a hosts=(6a00000.usb 4101000.usb 4101400.usb)
	local -a drivers=(dwc3-generic-plat ehci-platform ohci-platform)
	local i node driver udc device

	if [[ ! -w $switch ]]; then
		echo 'USB0 role switching requires the updated 4 Pro kernel and DTB.' >&2
		return 1
	fi
	if [[ $role == host ]]; then
		for udc in /sys/class/udc/musb-hdrc.*; do
			if [[ -e $udc/state && $(<"$udc/state") != "not attached" ]]; then
				echo 'Disconnect the USB host before restoring VBUS.' >&2
				return 1
			fi
		done
		systemctl stop "$service"
		printf 'host\n' > "$switch"
		for ((i = ${#hosts[@]} - 1; i >= 0; i--)); do
			node=${hosts[i]}
			driver=$bus/drivers/${drivers[i]}
			if [[ ! -L $bus/devices/$node/driver ]]; then
				printf '%s\n' "$node" > "$driver/bind"
			fi
		done
		return 0
	fi

	if [[ $(<"$switch") == device ]]; then
		systemctl start "$service"
		return 0
	fi
	if ! compgen -G '/sys/class/udc/musb-hdrc.*' >/dev/null; then
		modprobe sunxi
		if ! compgen -G '/sys/class/udc/musb-hdrc.*' >/dev/null; then
			echo 'MUSB device controller is unavailable.' >&2
			return 1
		fi
	fi

	for i in "${!hosts[@]}"; do
		node=${hosts[i]}
		driver=$bus/drivers/${drivers[i]}
		if [[ ! -L $driver/$node || ! -w $driver/bind || ! -w $driver/unbind ]]; then
			echo "Expected host driver unavailable for $node." >&2
			return 1
		fi
		for device in "$bus/devices/$node"/usb*/*/devnum \
			"$bus/devices/$node"/xhci-hcd.*/usb*/*/devnum; do
			if [[ -e $device ]]; then
				echo 'Disconnect USB devices on the stacked sockets first.' >&2
				return 1
			fi
		done
	done

	# Restore the original host configuration if any step fails.
	trap 'role=host; set_4pro_role' EXIT
	for i in "${!hosts[@]}"; do
		printf '%s\n' "${hosts[i]}" > "$bus/drivers/${drivers[i]}/unbind"
	done
	printf 'device\n' > "$switch"
	systemctl start "$service"
	trap - EXIT
}

if grep -qsx 'BOARD=orangepi4pro' /etc/orangepi-release; then
	set_4pro_role
	exit 0
fi

# On the Zero boards the Type-C port manager owns role negotiation and VBUS.
port=/sys/class/typec/port0
if [[ ! -w $port/data_role ]]; then
	echo 'No configurable USB Type-C port found.' >&2
	exit 1
fi
if [[ $role == host ]]; then
	systemctl stop orangepi-adbd.service
fi
if [[ ! -e $port-partner ]]; then
	[[ $role == host ]] && exit 0
	echo 'Connect the Type-C data port to a USB host first.' >&2
	exit 1
fi
if ! grep -qF "[$role]" "$port/data_role"; then
	printf '%s\n' "$role" > "$port/data_role"
fi
if [[ $role == device ]]; then
	exec systemctl start orangepi-adbd.service
fi
