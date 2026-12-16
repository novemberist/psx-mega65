# Source only in a dedicated batch subprocess. The host shell stays unchanged.
if [[ -n ${VIVADO_SETTINGS:-} ]]; then
    source "$VIVADO_SETTINGS"
elif ! command -v vivado >/dev/null; then
    for settings in "$HOME"/Downloads/AMD/2026.2/Vivado/settings64.sh \
                    "$HOME"/AMD/2026.2/Vivado/settings64.sh \
                    /opt/AMD/2026.2/Vivado/settings64.sh; do
        if [[ -f $settings ]]; then
            source "$settings"
            break
        fi
    done
fi
if ! command -v vivado >/dev/null || [[ -z ${XILINX_VIVADO:-} ]]; then
    echo "Set VIVADO_SETTINGS to an installed settings64.sh." >&2
    exit 2
fi
# Use the bundled ncurses 5 ABI on Fedora if it is absent from the host.
compat="$XILINX_VIVADO/lib/lnx64.o/Rhel/10"
if grep -qsx 'ID=fedora' /etc/os-release && [[ ! -e /usr/lib64/libncurses.so.5 \
        && -f $compat/libncurses.so.5 ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
export CCACHE_DISABLE=1
