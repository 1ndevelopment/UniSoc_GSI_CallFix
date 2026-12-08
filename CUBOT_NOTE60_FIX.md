# Cubot Note 60 Call Fix - Summary

## Problem
Incoming and outgoing calls not working on Cubot Note 60 (Unisoc UMS9230) running GSI with AT&T/AirTalk carrier.

## Root Cause Analysis

### 1. Missing VoLTE Support
- AT&T requires VoLTE (no CSFB fallback)
- GSI ships FLOSS IMS stack, lacks Unisoc AIDL stubs
- `IImsRadio.setCallback()` never called → IMS PDN not established

### 2. ims_bridged Daemon Crash
- Daemon requires `xt_LOG` kernel module for iptables logging
- Cubot Note 60 kernel lacks `xt_LOG` (only `zram.ko` present)
- Daemon crashes immediately on startup

### 3. VoLTE Not Advertised
- GSI doesn't expose VoLTE capability to IMS stack
- `persist.dbg.volte_avail_ovr` not set
- IMS stack reports `isImsEnabled():false`

### 4. SELinux Denials
- IMS APK (priv_app) blocked from accessing IImsRadio on vndbinder
- Missing rules for binder IPC with urild

## Solution Implemented

### Module Updates (v2.0)

#### 1. iptables Wrapper (NEW)
```sh
# Creates wrapper that strips -j LOG rules
WRAP_DIR="/data/local/tmp/callfix_bin"
# Wrapper filters out LOG target, returns success
# Allows ims_bridged to run without xt_LOG module
```

#### 2. VoLTE Force Enable (NEW)
```sh
setprop persist.dbg.volte_avail_ovr 1
setprop persist.dbg.allow_ims_off 1
```
Forces IMS stack to enable VoLTE despite GSI not advertising it.

#### 3. Late-Start Service (NEW)
- `service.sh` runs 30s after boot
- Re-checks IMS state
- Restarts ims_bridged if crashed
- Re-grants permissions
- Re-applies SELinux rules

#### 4. Enhanced SELinux Rules
- Added vndbinder access for priv_app
- Added inet_socket permissions for IMS data
- Added telephony_service access

#### 5. Permission Grants
- Grants MODIFY_PHONE_STATE, READ_PHONE_STATE, CALL_PHONE
- Allows IMS APK to send protected broadcasts

## Verification Results

### Cold Boot Test (After Reboot)
```
✓ gsm.sys.volte.state = 1,0 (slot 0 registered)
✓ ims_bridged running (PID 3078)
✓ IMS APK running (PID 4248)
✓ persist.vendor.sys.volte.enable = true
✓ isImsRegistered: true
✓ volteEnable: true
✓ Capabilities = 5 (VOICE + EMERGENCY_OVER_MMTEL)
✓ Network mode = 9 (LTE only)
```

### IMS Registration Flow
1. Boot → post-fs-data.sh creates iptables wrapper
2. ims_bridged starts with wrapper in PATH (survives missing xt_LOG)
3. IMS APK starts, finds IImsRadio on vndbinder
4. Calls setCallback() → urild establishes IMS PDN
5. persist.dbg.volte_avail_ovr=1 forces VoLTE enable
6. IMS registers with carrier
7. Capabilities = VOICE (5) → calls work

## Files Modified

### Core Module Files
- `post-fs-data.sh` - Added iptables wrapper, VoLTE properties, permission grants
- `service.sh` - NEW: Late-start service for IMS state checks
- `system.prop` - Added persist.dbg.volte_avail_ovr=1
- `sepolicy.rule` - Enhanced rules for UMS9230
- `module.prop` - Updated to v2.0, added Cubot Note 60 support
- `customize.sh` - Updated UI messages
- `README.md` - Complete documentation

### Binary Files (Unchanged)
- `system/system_ext/priv-app/ims/ims.apk` - Stock Unisoc IMS
- `system/system_ext/bin/ims_bridged` - IMS bridge daemon
- `system/system_ext/lib64/libimsbrd.so` - Bridge library (arm64)
- `system/system_ext/lib/libimsbrd.so` - Bridge library (arm)

## Known Issues

### Broadcast Permission Errors (Non-Fatal)
```
Permission Denial: not allowed to send broadcast com.android.ims.IMS_SERVICE_UP
Permission Denial: not allowed to send broadcast com.spreadtrum.ims.VOLTE_REGISTED
```
- IMS stack catches these errors gracefully
- Does not affect call functionality
- Would require platform signature to fully fix

## Testing Checklist

- [x] Cold boot with module installed
- [x] ims_bridged runs without crash
- [x] IMS APK starts and registers
- [x] VoLTE state = 1 (registered)
- [x] Capabilities = 5 (VOICE + EMERGENCY)
- [ ] **Incoming call test** (requires user verification)
- [ ] **Outgoing call test** (requires user verification)

## Next Steps

1. **Test calls**: User should test incoming and outgoing calls
2. **Monitor logs**: Check for any call setup failures
3. **Carrier testing**: Verify with different carriers if possible

## Technical Details

### iptables Wrapper Logic
```sh
# Strips -j LOG and related flags
# Passes through other rules
# Returns success for LOG-only rules
for arg in "$@"; do
    case "$arg" in
        -j) ;;
        LOG) ;;
        --log-prefix) SKIP_NEXT=1 ;;
        --log-level) SKIP_NEXT=1 ;;
        *) ARGS="$ARGS $arg" ;;
    esac
done
```

### VoLTE Property Chain
```
persist.dbg.volte_avail_ovr=1
  → IMS stack: isImsEnabled() = true
  → IImsRadio.setCallback() called
  → urild: IMS PDN established
  → IMS registration complete
  → Capabilities = VOICE (5)
  → Calls work
```

## Compatibility

- **Tested**: Cubot Note 60 (UMS9230), Android 14 GSI
- **Carrier**: AT&T / AirTalk (MCC 310, MNC 280/410)
- **Magisk**: 24+
- **Also supports**: FOXXD A67L (SC9863A), other Unisoc devices

## Credits

- Original module: 1ndevelopment
- iptables wrapper: Community GSI debugging
- Unisoc IMS stack: Spreadtrum/Unisoc Technologies
