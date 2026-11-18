#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

case ${1:-} in
    main) input='onboard microphone'; left=1; right=0 ;;
    headset) input='headset microphone'; left=0; right=1 ;;
    *) echo "Usage: ${0##*/} main|headset" >&2; exit 2 ;;
esac

card=ES8390
analog="hw:CARD=$card,DEV=0"
pcm=(-t raw -f S16_LE -r 48000 -c 2 -F 10000 -B 80000)

for command in amixer arecord aplay; do
    command -v "$command" >/dev/null || { echo "Install alsa-utils to run this test." >&2; exit 1; }
done

card_path=$(readlink "/proc/asound/$card") || { echo "ES8390 sound card not found." >&2; exit 1; }
exec {card_lock}<"/dev/snd/controlC${card_path#card}"
if ! flock -n "$card_lock"; then
    echo "Another recording test is using the ES8390 sound card." >&2
    exit 1
fi

controls=('ADC MUX' 'PGAL Select' 'PGAR Select' 'INPUTL MUX' 'INPUTR MUX')
settings=(0 0 0 "$left" "$right")
original=()
scratch=$(mktemp -d)

cleanup() {
    local i
    for i in "${!original[@]}"; do
        amixer -q -c "$card" cset "name=${controls[i]}" "${original[i]}" ||
            echo "Could not restore ${controls[i]}." >&2
    done
    rm -f -- "$scratch/asound.conf"
    rmdir -- "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for control in "${controls[@]}"; do
    value=$(amixer -c "$card" cget "name=$control" | sed -n 's/^ *: values=\([0-9][0-9]*\)$/\1/p')
    if [[ -z $value ]]; then
        echo "Could not read the ES8390 control $control." >&2
        exit 1
    fi
    original+=("$value")
done
for i in "${!controls[@]}"; do
    amixer -q -c "$card" cset "name=${controls[i]}" "${settings[i]}"
done

echo "Monitoring the $input on headphones and HDMI. Press Ctrl+C to stop."
echo "Keep the HDMI display speaker volume low to avoid feedback."
cat > "$scratch/asound.conf" <<ALSA
</usr/share/alsa/alsa.conf>
pcm.monitor_outputs {
    type multi
    slaves.headphones { pcm "${analog}" channels 2 }
    slaves.hdmi { pcm "hw:CARD=HDMI,DEV=0" channels 2 }
    bindings.0 { slave headphones channel 0 }
    bindings.1 { slave headphones channel 1 }
    bindings.2 { slave hdmi channel 0 }
    bindings.3 { slave hdmi channel 1 }
}
pcm.monitor_stereo {
    type route
    slave.pcm "monitor_outputs"
    slave.channels 4
    ttable.0.0 1
    ttable.1.1 1
    ttable.0.2 1
    ttable.1.3 1
}
ALSA

arecord -q -N -D "$analog" "${pcm[@]}" - |
    ALSA_CONFIG_PATH="$scratch/asound.conf" aplay -q -N -D monitor_stereo "${pcm[@]}"
