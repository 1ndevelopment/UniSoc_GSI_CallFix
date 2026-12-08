# UniSoc GSI Call Fix

Magisk module that restores incoming/outgoing calls on Unisoc devices running GSI (Generic System Image).

## Supported Devices

- **FOXXD A67L** (Unisoc SC9863A)
- **Cubot Note 60** (Unisoc UMS9230)
- Other Unisoc devices with `urild` RIL daemon

## Root Cause

1. **VoLTE required**: AT&T and most carriers require VoLTE (no CSFB fallback)
2. **GSI ships FLOSS IMS**: Lacks Unisoc AIDL stubs needed to call `IImsRadio.setCallback()`
3. **Missing kernel modules**: `xt_LOG` kernel module not present, causing `ims_bridged` to crash
4. **IMS PDN not established**: Without `setCallback()`, urild never establishes IMS bearer
5. **VoLTE not advertised**: GSI doesn't expose VoLTE capability to IMS stack

## Solution

This module deploys the stock Unisoc IMS stack with workarounds for GSI incompatibilities:

### 1. Stock IMS APK
- Installs `com.spreadtrum.ims` from stock firmware
- Removes `android:sharedUserId` to avoid platform key conflicts
- Smali-level crash fixes for permission denials and SELinux blocks

### 2. ims_bridged Daemon
- Provides IMS PDN bridge between kernel driver and userspace
- **iptables wrapper**: Strips `-j LOG` rules that crash due to missing `xt_LOG` module
- Starts via `post-fs-data.sh` (GSI init doesn't recognize the service)

### 3. VoLTE Enablement
- Sets `persist.vendor.sys.volte.enable=true`
- **Sets `persist.dbg.volte_avail_ovr=1`** — forces VoLTE availability (critical for GSI)
- Sets `persist.dbg.allow_ims_off=1`
- Enables SPRD IMS overlay, disables FLOSS IMS
- Sets LTE-only network mode (9)

### 4. SELinux Rules
- `priv_app → ext_radio_service:service_manager { find }` — find IImsRadio on vndbinder
- `priv_app → radio:binder { call transfer }` — IPC with urild
- `priv_app → radio_prop:property_service { set }` — set system properties
- `priv_app → inet_socket` — create IMS data sockets
- Plus additional rules for UMS9230 compatibility

### 5. Permission Grants
- Grants `MODIFY_PHONE_STATE`, `READ_PHONE_STATE`, `CALL_PHONE` to IMS APK
- Allows IMS APK to send protected broadcasts (`IMS_SERVICE_UP`, `VOLTE_REGISTED`)

### 6. Late-Start Service
- `service.sh` re-checks IMS state 30s after boot
- Restarts `ims_bridged` if crashed
- Re-grants permissions if lost
- Re-applies SELinux rules

## Installation

1. Install module ZIP in Magisk Manager or via `magisk --install-module`
2. Reboot
3. Verify:
   ```sh
   getprop gsm.sys.volte.state  # Should be "1" or "1,0"
   dumpsys phone | grep "state=READY"
   ps -A | grep ims_bridge
   ```
4. Test incoming and outgoing calls

## Verification

```sh
# IMS service bound?
dumpsys phone | grep -A5 'Active controllers:'
# Should show isBound=true

# MMTEL feature ready with VOICE capability?
dumpsys phone | grep 'Capabilities = 5'
# 5 = VOICE (1) + EMERGENCY_OVER_MMTEL (4)

# IMS registered?
logcat -d | grep "isImsRegistered: true"

# ims_bridged running?
ps -A | grep ims_bridge

# VoLTE state
getprop gsm.sys.volte.state
```

## Files

| Path | Purpose |
|------|---------|
| `module.prop` | Magisk module metadata |
| `customize.sh` | Installer UI and diagnostics |
| `post-fs-data.sh` | Post-boot setup: iptables wrapper, ims_bridged, permissions, SELinux |
| `service.sh` | Late-start service: re-checks IMS state, restarts components |
| `sepolicy.rule` | SELinux rules merged at boot |
| `system.prop` | Persistent system properties (VoLTE enable) |
| `system/system_ext/priv-app/ims/ims.apk` | Patched stock Unisoc IMS APK |
| `system/system_ext/bin/ims_bridged` | IMS bridge daemon |
| `system/system_ext/lib64/libimsbrd.so` | IMS bridge library (arm64) |
| `system/system_ext/lib/libimsbrd.so` | IMS bridge library (arm) |
| `system/system_ext/etc/init/ims_bridged.rc` | Init service declaration |
| `system/system_ext/etc/permissions/com.spreadtrum.ims.xml` | Priv-app permissions |

## How It Works

1. **Boot**: `post-fs-data.sh` creates iptables wrapper that strips `-j LOG` rules
2. **ims_bridged**: Starts with wrapper in PATH, survives missing `xt_LOG` module
3. **IMS APK**: Starts, finds `IImsRadio` on vndbinder, calls `setCallback()`
4. **urild**: Receives callback, establishes IMS PDN bearer
5. **VoLTE**: `persist.dbg.volte_avail_ovr=1` forces IMS stack to enable VoLTE
6. **Registration**: IMS registers with carrier, capabilities = `VOICE | EMERGENCY`
7. **Calls**: Telecom framework routes calls through IMS → VoLTE → carrier

## Troubleshooting

### ims_bridged crashes
```sh
# Check if iptables wrapper is working
/data/local/tmp/callfix_bin/iptables -j LOG --log-prefix test
echo $?  # Should be 0

# Manual start with wrapper
nohup env PATH="/data/local/tmp/callfix_bin:$PATH" /system/system_ext/bin/ims_bridged &
```

### IMS not registered
```sh
# Check VoLTE properties
getprop persist.dbg.volte_avail_ovr  # Should be 1
getprop persist.vendor.sys.volte.enable  # Should be true

# Restart IMS APK
kill $(pidof com.spreadtrum.ims)
```

### Calls still failing
```sh
# Check IMS capabilities
dumpsys phone | grep -A2 "addConnection.*MMTEL"
# Should show "Capabilities = 5" (VOICE + EMERGENCY)

# Check network mode
getprop gsm.radio.networkmode  # Should be 9 (LTE only)
```

## Compatibility

- **Devices**: FOXXD A67L (SC9863A), Cubot Note 60 (UMS9230), POCO C71, Redmi A5
- **Modem**: Spreadtrum/Unisoc with `urild` implementing `vendor.unisoc.hardware.radio.ims.IImsRadio`
- **Carrier**: AT&T, AT&T MVNOs (AirTalk, etc.), or any carrier requiring VoLTE
- **GSI**: Android 14 PHH-based GSIs (LineageOS, crDroid, etc.)
- **Magisk**: 24+

## Changelog

### v2.0 (2026-12-07)
- Added support for Cubot Note 60 (UMS9230)
- **iptables wrapper** for `ims_bridged` (fixes crash on missing `xt_LOG`)
- Added `persist.dbg.volte_avail_ovr=1` (forces VoLTE availability)
- Added `service.sh` for late-boot IMS state checks
- Enhanced SELinux rules for UMS9230
- Permission grants for IMS APK broadcasts

### v1.0 (2024-12-03)
- Initial release for FOXXD A67L (SC9863A)

## Credits

- Original module: 1ndevelopment
- iptables wrapper concept: Community GSI debugging
- Unisoc IMS stack: Spreadtrum/Unisoc Technologies
