#!/system/bin/sh

MODDIR=${0%/*}

while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 5
done

# === DEVICE DETECTION ===
CHIPSET=$(getprop ro.board.platform)
log -t "CallFix" "Device chipset: $CHIPSET"

# === DISABLE FLOSS IMS ===
setprop persist.sys.phh.ims.floss false

# === NETWORK MODE: LTE only (9) ===
settings put global preferred_network_mode 9
settings put global preferred_network_mode0 9
setprop gsm.radio.networkmode 9

sleep 3

# === VoLTE ENABLE ===
setprop persist.vendor.sys.volte.enable true
setprop persist.dbg.volte_avail_ovr 1
setprop persist.dbg.allow_ims_off 1
setprop persist.ims.apn ims

# === SPRD OVERLAY ===
cmd overlay enable me.phh.treble.overlay.sprdims_telephony 2>/dev/null
cmd overlay disable me.phh.treble.overlay.flossims_telephony 2>/dev/null

# === FIX: iptables wrapper for ims_bridged ===
# The daemon crashes when xt_LOG kernel module is missing.
# Create wrapper that strips -j LOG and returns success.
WRAP_DIR="/data/local/tmp/callfix_bin"
mkdir -p "$WRAP_DIR"

for cmd in iptables ip6tables; do
    REAL=$(which $cmd 2>/dev/null)
    [ -z "$REAL" ] && REAL="/system/bin/$cmd"
    cat > "$WRAP_DIR/$cmd" <<WEOF
#!/system/bin/sh
ARGS=""
SKIP_NEXT=0
for arg in "\$@"; do
    if [ "\$SKIP_NEXT" = "1" ]; then SKIP_NEXT=0; continue; fi
    case "\$arg" in
        -j) ;;
        LOG) ;;
        --log-prefix) SKIP_NEXT=1 ;;
        --log-level) SKIP_NEXT=1 ;;
        *) ARGS="\$ARGS \$arg" ;;
    esac
done
# If only -N (create chain) remains, run it; otherwise skip LOG-only rules
case "\$ARGS" in
    *"-N"*) $REAL \$ARGS 2>/dev/null; exit 0 ;;
    *"-A"*"-j"*) exit 0 ;;  # Rule with stripped target, skip
    *) $REAL \$ARGS 2>/dev/null; exit 0 ;;
esac
WEOF
    chmod 755 "$WRAP_DIR/$cmd"
done

# === START ims_bridged WITH WRAPPED PATH ===
if [ -f /system/system_ext/bin/ims_bridged ]; then
    # Kill any existing instance
    killall ims_bridged 2>/dev/null
    sleep 1

    # Start with wrapper in PATH so iptables calls go through our filter
    nohup env PATH="$WRAP_DIR:$PATH" /system/system_ext/bin/ims_bridged >/dev/null 2>&1 &
    BRIDGE_PID=$!
    sleep 2

    if kill -0 "$BRIDGE_PID" 2>/dev/null; then
        log -t "CallFix" "ims_bridged running (PID $BRIDGE_PID) with iptables wrapper"
    else
        log -t "CallFix" "ims_bridged still crashed — may not be needed on $CHIPSET"
    fi
fi

# === FIX: Grant IMS APK broadcast permissions ===
# The IMS APK needs to send IMS_SERVICE_UP and other protected broadcasts.
# On GSI, the APK runs as priv_app but lacks MODIFY_PHONE_STATE.
IMS_PKG="com.spreadtrum.ims"

# Grant runtime permissions that may be missing
for perm in \
    android.permission.READ_PHONE_STATE \
    android.permission.CALL_PHONE \
    android.permission.MODIFY_PHONE_STATE \
    android.permission.REGISTER_CALL_PROVIDER \
    android.permission.BROADCAST_PHONE_STATE \
    ; do
    pm grant "$IMS_PKG" "$perm" 2>/dev/null
done

# Allow background activity / broadcast
appops set "$IMS_PKG" SEND_SMS allow 2>/dev/null
appops set "$IMS_PKG" READ_PHONE_STATE allow 2>/dev/null

# === START RIL DAEMON IF NEEDED ===
if [ "$(getprop init.svc.vendor.ril-daemon)" != "running" ]; then
    setprop ctl.start vendor.ril-daemon 2>/dev/null
fi

# === KILL AND RESTART IMS APK to pick up new permissions ===
sleep 5
IMS_PID=$(pidof com.spreadtrum.ims 2>/dev/null)
if [ -n "$IMS_PID" ]; then
    kill "$IMS_PID" 2>/dev/null
    log -t "CallFix" "Killed IMS APK (PID $IMS_PID) to force restart with new permissions"
fi

log -t "CallFix" "Applied: Stock Unisoc IMS for $CHIPSET, VoLTE on, LTE mode 9, iptables wrapped"

# === SELinux RULES (live, for IMS service) ===
magiskpolicy --live "allow priv_app ext_radio_service service_manager find"
magiskpolicy --live "allow priv_app default_android_service service_manager find"
magiskpolicy --live "allow priv_app radio_prop property_service set"
magiskpolicy --live "allow priv_app radio binder { call transfer }"
magiskpolicy --live "allow priv_app rild binder { call transfer }"
magiskpolicy --live "allow priv_app property_socket sock_file { write }"
# Additional rules for UMS9230 / newer Unisoc
magiskpolicy --live "allow priv_app hal_extRadio_hwservice hwservice_manager { find }"
magiskpolicy --live "allow priv_app system_server binder { call transfer }"
magiskpolicy --live "allow priv_app priv_app_process process { getattr }"

# === SELinux PERMISSIVE (fallback for testing) ===
if [ "$(getenforce)" = "Enforcing" ]; then
    echo 0 > /sys/fs/selinux/enforce 2>/dev/null
    log -t "CallFix" "SELinux still enforcing after boot - set to permissive"
fi

# === CLEANUP wrapper after 60s (don't leave fake iptables permanently) ===
(sleep 60 && rm -rf "$WRAP_DIR") &
