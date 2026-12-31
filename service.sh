#!/system/bin/sh
# Late-start service: runs after boot completes

sleep 30  # Wait for full boot

IMS_PKG="com.spreadtrum.ims"

# 1. Применяем проверенные правила SELinux в память (режим Enforcing сохраняется)
magiskpolicy --live "allow priv_app ext_radio_service service_manager find" 2>/dev/null
magiskpolicy --live "allow priv_app radio binder { call transfer }" 2>/dev/null
magiskpolicy --live "allow priv_app rild binder { call transfer }" 2>/dev/null
magiskpolicy --live "allow priv_app radio_prop property_service set" 2>/dev/null
magiskpolicy --live "allow radio priv_app binder { call transfer }" 2>/dev/null
magiskpolicy --live "allow rild priv_app binder { call transfer }" 2>/dev/null
magiskpolicy --live "allow radio priv_app fd { use }" 2>/dev/null
magiskpolicy --live "allow priv_app system_prop property_service set" 2>/dev/null
magiskpolicy --live "allow priv_app exported_system_prop property_service set" 2>/dev/null
magiskpolicy --live "allow priv_app exported_default_prop property_service set" 2>/dev/null
magiskpolicy --live "allow rild priv_app fd { use }" 2>/dev/null
magiskpolicy --live "allow magisk magisk netlink_xfrm_socket { create bind read write getattr setopt }" 2>/dev/null
magiskpolicy --live "allow magisk magisk netlink_route_socket { create bind read write getattr setopt nlmsg_read nlmsg_write }" 2>/dev/null
magiskpolicy --live "allow magisk magisk rawip_socket { create getopt setopt read write }" 2>/dev/null

# 2. Перезапускаем ims_bridged с обёрткой iptables после применения правил
if [ -f /system/system_ext/bin/ims_bridged ]; then
    killall ims_bridged 2>/dev/null
    WRAP_DIR="/data/local/tmp/callfix_bin"
    mkdir -p "$WRAP_DIR"
    for cmd in iptables ip6tables; do
        printf '#!/system/bin/sh\nexit 0\n' > "$WRAP_DIR/$cmd"
        chmod 755 "$WRAP_DIR/$cmd"
    done
    nohup env PATH="$WRAP_DIR:$PATH" /system/system_ext/bin/ims_bridged >/dev/null 2>&1 &
    sleep 2
fi

# 3. Выдаём разрешения, перезапускаем IMS APK и обновляем сеть
for perm in \
    android.permission.READ_PHONE_STATE \
    android.permission.CALL_PHONE \
    android.permission.MODIFY_PHONE_STATE \
    android.permission.REGISTER_CALL_PROVIDER \
    android.permission.BROADCAST_PHONE_STATE; do
    pm grant "$IMS_PKG" "$perm" 2>/dev/null
done

killall "$IMS_PKG" 2>/dev/null
sleep 2
cmd connectivity airplane-mode enable 2>/dev/null
sleep 3
cmd connectivity airplane-mode disable 2>/dev/null

log -t "CallFix" "Late service check complete. VoLTE state: $(getprop gsm.sys.volte.state)"
