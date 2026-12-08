#!/system/bin/sh
# Late-start service: runs after boot completes
# Re-checks IMS state and restarts components if needed

sleep 30  # Wait for full boot

IMS_PKG="com.spreadtrum.ims"

# Check if ims_bridged is still running; restart if not
if [ -f /system/system_ext/bin/ims_bridged ]; then
    if ! pidof ims_bridged >/dev/null 2>&1; then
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
        nohup env PATH="$WRAP_DIR:$PATH" /system/system_ext/bin/ims_bridged >/dev/null 2>&1 &
        log -t "CallFix" "Late restart: ims_bridged (PID $!)"
    fi
fi

# Check IMS registration state
VOLTE=$(getprop gsm.sys.volte.state)
if [ -z "$VOLTE" ] || [ "$VOLTE" = "0" ]; then
    log -t "CallFix" "VoLTE not registered. Restarting IMS APK..."
    kill "$(pidof $IMS_PKG)" 2>/dev/null
    # Re-grant permissions
    for perm in \
        android.permission.READ_PHONE_STATE \
        android.permission.CALL_PHONE \
        android.permission.MODIFY_PHONE_STATE \
        ; do
        pm grant "$IMS_PKG" "$perm" 2>/dev/null
    done
fi

# Re-apply SELinux live rules (in case they were lost)
magiskpolicy --live "allow priv_app ext_radio_service service_manager find" 2>/dev/null
magiskpolicy --live "allow priv_app radio binder { call transfer }" 2>/dev/null
magiskpolicy --live "allow priv_app rild binder { call transfer }" 2>/dev/null
magiskpolicy --live "allow priv_app radio_prop property_service set" 2>/dev/null

log -t "CallFix" "Late service check complete. VoLTE state: $(getprop gsm.sys.volte.state)"
