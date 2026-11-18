SUN60IW2_NEXT_PACKAGES="${SUN60IW2_NEXT_PACKAGES:-${EXTER}/cache/sources/sun60iw2_packages_next}"
if [[ $BOARD == orangepizero4 ]]; then
	PACKAGE_LIST_BOARD+=" ir-keytable"
fi
if [[ $RELEASE == resolute || $RELEASE == trixie ]]; then
	PACKAGE_LIST_FAMILY+=" vainfo"
fi
if [[ $RELEASE == resolute ]]; then
	PACKAGE_LIST_FAMILY+=" gstreamer1.0-tools gstreamer1.0-libcamera"
fi

if [[ $RELEASE =~ ^(jammy|noble|resolute|sid)$ ]]; then
	PACKAGE_LIST_DESKTOP_FAMILY="fcitx5 fcitx5-config-qt fonts-wqy-zenhei"
	if [[ $RELEASE == jammy ]]; then
		PACKAGE_LIST_DESKTOP_FAMILY+=" xfce4-volumed"
	fi
else
	PACKAGE_LIST_DESKTOP_FAMILY="fcitx fonts-wqy-zenhei"
fi

extension_prepare_config__sun60iw2_desktop()
{
	if [[ $BUILD_DESKTOP == yes && $DESKTOP_ENVIRONMENT == gnome && $RELEASE == trixie ]]; then
		# Let GDM pass the login password to pam_gnome_keyring, as on Resolute.
		DESKTOP_AUTOLOGIN=${DESKTOP_AUTOLOGIN:-no}
	fi
}

sun60iw2_install_next_packages()
(
	local profile=server dir staging package_prefix checksum deb boot=no camera_deb=
	local mesa_version mesa_packages=()
	local camera_packages=(libcamera-tools gstreamer1.0-tools gstreamer1.0-libcamera)
	case $RELEASE in
		resolute|trixie) ;;
		*) return 1 ;;
	esac
	if [[ $BOARD == orangepizero4 ]]; then
		# The ir-keytable udev rule reads this file when sunxi-cir registers.
		local maps="$SDCARD/etc/rc_maps.cfg" entry="sunxi-ir rc-empty orangepi.toml"
		install -Dm644 "$EXTER/packages/bsp/sun60iw2/ir/orangepi.toml" \
			"$SDCARD/etc/rc_keymaps/orangepi.toml" || return 1
		grep -Fxq "$entry" "$maps" || printf '\n%s\n' "$entry" >> "$maps" || return 1
	fi
	if [[ $BUILD_DESKTOP == yes ]]; then
		profile=gnome
		[[ $DESKTOP_ENVIRONMENT != xfce ]] || profile=xfce
		if [[ $PLYMOUTH == yes ]] && grep -qx 'bootlogo=true' "$SDCARD/boot/orangepiEnv.txt"; then
			boot=yes
		fi
	fi
	dir=$(realpath -e -- "$SUN60IW2_NEXT_PACKAGES/$RELEASE") || return 1
	(cd "$dir" && sha256sum --strict --quiet --check gnome.SHA256SUMS) ||
		return 1
	staging=$(mktemp -d "$SDCARD/tmp/a733-packages.XXXXXXXX") || return 1
	package_prefix="${staging##*/}-"
	trap 'rm -f -- "$SDCARD/root/$package_prefix"*.deb; rm -rf -- "$staging"' EXIT
	chmod 755 "$staging" || return 1
	while read -r checksum deb; do
		[[ $deb =~ ^[a-z0-9-]+/[[:alnum:]][[:alnum:].+_~-]*$ ]] || return 1
		case $deb in
			audio/*|firefox/*|gnome-performance/*) continue ;;
			powervr/a733-desktop-boot_*) [[ $boot == yes ]] || continue ;;
			mesa/mesa-opencl-icd_*)
				[[ $RELEASE == resolute || $profile == xfce ]] || continue ;;
			powervr/a733-powervr-xfce_*|powervr/a733-powervr-x11_*)
				[[ $profile == xfce ]] || continue ;;
			chromium/a733-chromium-vaapi_*)
				[[ $profile == xfce ]] || is_resolute_gnome_desktop || continue ;;
			chromium/*) [[ $profile == gnome ]] || continue ;;
			mpv/mpv_*) [[ $profile == gnome ]] || continue ;;
			mpv/*|libva-v4l2-request/*) [[ $profile != server ]] || continue ;;
			camera/a733-imx219-trixie_*_arm64.deb)
				[[ $RELEASE == trixie ]] || continue
				[[ -z $camera_deb ]] || return 1
				camera_deb=$deb
				continue ;;
			showtime/*|mutter/*) [[ $profile == gnome ]] || continue ;;
			camera/*|bluetooth/*|npu/*|powervr/*|mesa/*) ;;
			*) return 1 ;;
		esac
		[[ $deb == *.deb ]] || return 1
		ln -s -- "$dir/$deb" "$staging/$package_prefix${deb##*/}" || return 1
	done < "$dir/gnome.SHA256SUMS"
	if [[ $RELEASE == trixie && -z $camera_deb ]]; then
		exit_with_error "Missing A733 IMX219 package" "$dir/gnome.SHA256SUMS"
		return 1
	fi
	if [[ $RELEASE == trixie ]]; then
		# These Debian libraries require the exact version of our Gallium build.
		mesa_version=$(dpkg-deb -f "$dir"/mesa/mesa-libgallium_*.deb Version) || return 1
		[[ $mesa_version == *~bpo13+* ]] || return 1
		mesa_packages=(libegl-mesa0 libgbm1 libgl1-mesa-dri libglx-mesa0)
		[[ $profile != xfce ]] || mesa_packages+=(mesa-opencl-icd)
		mesa_packages=("${mesa_packages[@]/%/=$mesa_version}")
	fi
	dpkg_install_debs_chroot "$staging" "A733 $RELEASE packages" "${mesa_packages[@]}" || return 1

	if [[ $RELEASE == trixie && $profile == gnome ]]; then
		# Allow Debian security upgrades to replace the local Chromium build.
		chroot "$SDCARD" apt-mark unhold chromium >> "$DEST/$LOG_SUBPATH/install.log" 2>&1 || return 1
	elif is_resolute_gnome_desktop; then
		# Keep the Ubuntu browser and its matching resources upgradeable together.
		chroot "$SDCARD" apt-mark unhold chromium chromium-common chromium-sandbox \
			>> "$DEST/$LOG_SUBPATH/install.log" 2>&1 || return 1
	fi

	if [[ -n $camera_deb ]]; then
		if [[ $BUILD_DESKTOP == yes && $DESKTOP_ENVIRONMENT == gnome ]]; then
			camera_packages+=(pipewire-audio gstreamer1.0-pipewire)
		fi
		install -m644 "$dir/$camera_deb" "$staging/" || return 1
		display_alert "Installing" "A733 IMX219 and matching Debian backports"
		# Resolve the local plugin and the matching libcamera and PipeWire libraries together.
		chroot "$SDCARD" /usr/bin/env DEBIAN_FRONTEND=noninteractive \
			apt-get -o Acquire::Retries=3 -t trixie-backports -y --no-install-recommends --no-remove \
			-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
			install "${staging#"$SDCARD"}/${camera_deb##*/}" \
			"${camera_packages[@]}" \
			>> "$DEST/$LOG_SUBPATH/install.log" 2>&1 || return 1
	fi
)

sun60iw2_install_next_desktop_packages()
{
	local desktop_packages=(gstreamer1.0-tools gstreamer1.0-plugins-base-apps
		gstreamer1.0-plugins-base gstreamer1.0-x gstreamer1.0-plugins-good
		gstreamer1.0-plugins-bad gstreamer1.0-libav gstreamer1.0-gtk4
		python3-gi gir1.2-gtk-4.0 gir1.2-gstreamer-1.0 libmtp-runtime)
	if [[ $DESKTOP_ENVIRONMENT == gnome ]]; then
		desktop_packages+=(kodi)
		install -Dm755 "$EXTER/packages/bsp/sun60iw2/kodi/kodi" "$SDCARD/usr/local/bin/kodi" || return 1
	elif [[ $DESKTOP_ENVIRONMENT == xfce ]]; then
		# GNOME already has the bundled mpv on hold. Only XFCE needs the repository package.
		desktop_packages+=(mpv)
	fi
	if [[ $RELEASE == trixie ]]; then
		desktop_packages+=(firefox-esr- ffmpeg util-linux-extra)
		[[ $DESKTOP_ENVIRONMENT != xfce ]] || desktop_packages+=(chromium chromium-sandbox)
	elif is_resolute_gnome_desktop; then
		desktop_packages+=(ffmpeg gnome-snapshot gstreamer1.0-pipewire)
	elif [[ $DESKTOP_ENVIRONMENT == xfce ]]; then
		# XFCE gets Chromium from the repository installed by the VA-API package.
		run_on_sdcard "DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update" ||
			exit_with_error "Cannot update A733 Chromium package index"
		desktop_packages+=(chromium chromium-sandbox mesa-opencl-icd clinfo tightvncserver)
	fi
	chroot "$SDCARD" /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 \
		-y --no-install-recommends install "${desktop_packages[@]}" >> "$DEST/$LOG_SUBPATH/install.log" 2>&1 || return 1

	if [[ $RELEASE == resolute ]]; then
		sun60iw2_replace_firefox chromium || return 1
	fi
}
