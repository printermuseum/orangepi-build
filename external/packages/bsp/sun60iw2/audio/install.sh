#!/usr/bin/env bash
set -eu

root=${1:?target rootfs required}
desktop=${2:?desktop flag required}
audio=$(cd "$(dirname "$0")" && pwd)

install -Dm755 "$audio/alsa/a733-mic-gain" "$root/usr/libexec/a733-mic-gain"
install -Dm644 "$audio/udev/91-a733-audio.rules" "$root/etc/udev/rules.d/91-a733-audio.rules"

if [[ $desktop == yes ]]; then
	install -Dm644 "$audio/wireplumber/85-a733-audio.conf" "$root/etc/wireplumber/wireplumber.conf.d/85-a733-audio.conf"
	for dir in paths profile-sets; do
		install -Dm644 -t "$root/usr/share/alsa-card-profile/mixer/$dir" "$audio/alsa-card-profile/$dir/"*.conf
	done
fi
