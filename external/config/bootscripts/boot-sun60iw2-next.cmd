# A733 Linux boot, selected by the board image configuration.
# Edit /boot/orangepiEnv.txt to override defaults.
setenv load_addr 0x43100000
setenv verbosity 4
setenv console both
setenv rootfstype ext4
setenv earlycon off
setenv bootlogo false
setenv bootdebug off
setenv serialdev ttyS0
setenv overlay_prefix sun60i-a733
setenv kernel_image uImage
setenv bootpart ${devnum}:${distro_bootpart}
if test -z "${distro_bootpart}"; then setenv bootpart ${devnum}:1; fi
if test -e ${devtype} ${bootpart} ${prefix}orangepiEnv.txt; then
    load ${devtype} ${bootpart} ${load_addr} ${prefix}orangepiEnv.txt
    env import -t ${load_addr} ${filesize}
fi
setenv consoleargs
if test "${console}" = "display" || test "${console}" = "both"; then
    setenv consoleargs "console=tty1 consoleblank=0"
fi
if test "${console}" = "serial" || test "${console}" = "both"; then
    setenv consoleargs "${consoleargs} console=${serialdev},115200n8"
fi
if test "${earlycon}" = "on"; then
    # PB0/PB1 mux 3 selects UART0. Keep the UART settings left by U-Boot.
    setenv consoleargs "${consoleargs} earlycon=uart8250,mmio32,0x02500000"
fi
setenv splashargs
if test "${bootlogo}" = "true" && test "${bootdebug}" != "on"; then
    setenv splashargs "splash plymouth.ignore-serial-consoles"
fi
setenv debugargs
if test "${bootdebug}" = "on"; then
    setenv debugargs "keep_bootcon ignore_loglevel memblock=debug"
fi
part uuid ${devtype} ${bootpart} partuuid
if test -z "${rootdev}"; then setenv rootdev PARTUUID=${partuuid}; fi
setenv bootargs "root=${rootdev} rootwait rootfstype=${rootfstype} ${consoleargs} loglevel=${verbosity} clk_ignore_unused ${splashargs} ${debugargs} ${extraargs}"
echo "Mainline bootargs: ${bootargs}"
setenv fdt_addr_r 0x4fa00000
if test "${kernel_image}" = "Image"; then
    setenv kernel_addr_r 0x42000000
    setenv load_addr 0x4e000000
    setenv ramdisk_addr_r 0x50000000
    # Keep the initrd at its load address outside the BL31 no-map region.
    setenv initrd_high 0xffffffffffffffff
    setenv ramdisk_image initrd.img
    setenv boot_kernel 'booti ${kernel_addr_r} ${ramdisk_addr_r}:${ramdisk_size} ${fdt_addr_r}'
else
    setenv kernel_addr_r 0x50000000
    setenv ramdisk_addr_r 0x58000000
    setenv fdt_high 0xffffffff
    setenv initrd_high 0xffffffff
    setenv ramdisk_image uInitrd
    setenv boot_kernel 'bootm ${kernel_addr_r} ${ramdisk_addr_r} ${fdt_addr_r}'
fi
if load ${devtype} ${bootpart} ${kernel_addr_r} ${prefix}${kernel_image}; then
    if load ${devtype} ${bootpart} ${ramdisk_addr_r} ${prefix}${ramdisk_image}; then
        setenv ramdisk_size ${filesize}
        if load ${devtype} ${bootpart} ${fdt_addr_r} ${prefix}dtb/${fdtfile}; then
            fdt addr ${fdt_addr_r}
            fdt resize 65536
            setenv overlay_error false
            setenv pwm0_pins
            # MIPI is opt-in: overlays=lcd in orangepiEnv.txt.
            for overlay_file in ${overlays}; do
                setenv overlay_name ${overlay_file}
                if test "${overlay_file}" = "mipi-enable"; then setenv overlay_name lcd; fi
                if test "${overlay_file}" = "cam1-imx219"; then setenv overlay_name cam1; fi
                if test "${overlay_file}" = "cam2-ov13850"; then setenv overlay_name cam2; fi
                # ISP is always enabled in the base DT.
                if test "${overlay_file}" != "camera-isp" && test "${overlay_file}" != "cam1-isp"; then
                    # Keep each command on one line for U-Boot's old Hush parser.
                    setenv overlay_loaded false
                    for overlay_path in overlay/${overlay_prefix}-${overlay_name} ${overlay_prefix}-${overlay_file} ${overlay_prefix}-${overlay_name}; do
                        if test "${overlay_loaded}" = "false"; then
                            if load ${devtype} ${bootpart} ${load_addr} ${prefix}dtb/allwinner/${overlay_path}.dtbo; then
                                setenv overlay_loaded true
                            fi
                        fi
                    done
                    if test "${overlay_loaded}" = "true"; then
                        echo "Applying DT overlay ${overlay_prefix}-${overlay_name}.dtbo"
                        if fdt apply ${load_addr}; then
                            # Keep the selected pins of all PWM0 channels.
                            for pwm_channel in 0 1 2 3 4 5 6 7 8 9; do
                                if test "${overlay_name}" = "pwm${pwm_channel}"; then
                                    if fdt get value pwm_node /__symbols__ pwm0_${pwm_channel}_board_pins && fdt get value pwm_pin ${pwm_node} phandle; then
                                        setenv pwm0_pins "${pwm0_pins} ${pwm_pin}"
                                    else
                                        setenv overlay_error true
                                    fi
                                fi
                            done
                        else
                            setenv overlay_error true
                        fi
                    else
                        setenv overlay_error true
                    fi
                fi
            done
            if test -n "${pwm0_pins}"; then
                fdt set /soc/pwm@2527000 pinctrl-0 "<" ${pwm0_pins} ">" || setenv overlay_error true
            fi
            for overlay_file in ${user_overlays}; do
                if load ${devtype} ${bootpart} ${load_addr} ${prefix}overlay-user/${overlay_file}.dtbo; then
                    echo "Applying user DT overlay ${overlay_file}.dtbo"
                    fdt apply ${load_addr} || setenv overlay_error true
                else
                    setenv overlay_error true
                fi
            done
            if test "${overlay_error}" = "true"; then
                echo "Overlay failed; restoring the base DT"
                if load ${devtype} ${bootpart} ${fdt_addr_r} ${prefix}dtb/${fdtfile}; then
                    fdt addr ${fdt_addr_r}
                    fdt resize 65536
                    run boot_kernel
                fi
            else
                run boot_kernel
            fi
        fi
    fi
fi
echo "Mainline Linux boot failed: check ${kernel_image}, ${ramdisk_image} and ${fdtfile}"
