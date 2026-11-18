#!/bin/bash
set -euo pipefail

if [[ ${1:-} == --help ]]; then
    echo "Usage: set_vnc.sh [vncserver options]"
    exit 0
fi
if ! command -v vncserver >/dev/null; then
    echo "Install tightvncserver first" >&2
    exit 1
fi

xstartup=$HOME/.vnc/xstartup
if [[ ! -e $xstartup && ! -L $xstartup ]]; then
    install -d -m 0700 "$HOME/.vnc"
    (
        umask 077
        set -o noclobber
        cat >"$xstartup" <<'XSTARTUP'
#!/bin/sh
[ ! -r "$HOME/.Xresources" ] || xrdb "$HOME/.Xresources"
exec startxfce4
XSTARTUP
    )
    chmod 0700 "$xstartup"
fi
exec vncserver "$@"
