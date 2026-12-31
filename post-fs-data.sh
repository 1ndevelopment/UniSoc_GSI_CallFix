#!/system/bin/sh
MODDIR=${0%/*}

while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 5
done

# === DISABLE FLOSS IMS ===
setprop persist.sys.phh.ims.floss false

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
case "\$ARGS" in
    *"-N"*) $REAL \$ARGS 2>/dev/null; exit 0 ;;
    *"-A"*"-j"*) exit 0 ;;
    *) $REAL \$ARGS 2>/dev/null; exit 0 ;;
esac
WEOF
    chmod 755 "$WRAP_DIR/$cmd"
done

# === START ims_bridged WITH WRAPPED PATH ===
if [ -f /system/system_ext/bin/ims_bridged ]; then
    killall ims_bridged 2>/dev/null
    sleep 1
    nohup env PATH="$WRAP_DIR:$PATH" /system/system_ext/bin/ims_bridged >/dev/null 2>&1 &
    sleep 2
fi

# === FIX: Grant IMS APK permissions ===
IMS_PKG="com.spreadtrum.ims"
for perm in \
    android.permission.READ_PHONE_STATE \
    android.permission.CALL_PHONE \
    android.permission.MODIFY_PHONE_STATE \
    android.permission.REGISTER_CALL_PROVIDER \
    android.permission.BROADCAST_PHONE_STATE; do
    pm grant "$IMS_PKG" "$perm" 2>/dev/null
done

appops set "$IMS_PKG" SEND_SMS allow 2>/dev/null
appops set "$IMS_PKG" READ_PHONE_STATE allow 2>/dev/null

# === KILL AND RESTART IMS APK ===
sleep 5
IMS_PID=$(pidof com.spreadtrum.ims 2>/dev/null)
if [ -n "$IMS_PID" ]; then
    kill "$IMS_PID" 2>/dev/null
fi

# === CLEANUP wrapper after 60s ===
(sleep 60 && rm -rf "$WRAP_DIR") &
