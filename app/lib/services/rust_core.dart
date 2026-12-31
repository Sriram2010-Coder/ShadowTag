import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

enum VoiceEffect {
  clear(0, 'Clear', 'HD voice'),
  deep(1, 'Deep', 'Tactical bass'),
  chipmunk(2, 'Chipmunk', 'High pitch'),
  robot(3, 'Robot', 'Vocoder'),
  anon(4, 'Anon', 'Masked agent');

  final int id;
  final String label;
  final String hint;
  const VoiceEffect(this.id, this.label, this.hint);

  static VoiceEffect fromId(int? id) {
    for (final v in VoiceEffect.values) {
      if (v.id == id) return v;
    }
    return VoiceEffect.clear;
  }
}

typedef _AllocNative = ffi.Pointer<ffi.Uint8> Function(ffi.Size size);
typedef _AllocDart = ffi.Pointer<ffi.Uint8> Function(int size);

typedef _FreeNative = ffi.Void Function(ffi.Pointer<ffi.Uint8> ptr, ffi.Size size);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Uint8> ptr, int size);

typedef _FilterGpsNative = ffi.Int32 Function(
  ffi.Double prevLat,
  ffi.Double prevLng,
  ffi.Double dtSeconds,
  ffi.Double nextLat,
  ffi.Double nextLng,
  ffi.Pointer<ffi.Double> outLat,
  ffi.Pointer<ffi.Double> outLng,
);
typedef _FilterGpsDart = int Function(
  double prevLat,
  double prevLng,
  double dtSeconds,
  double nextLat,
  double nextLng,
  ffi.Pointer<ffi.Double> outLat,
  ffi.Pointer<ffi.Double> outLng,
);

typedef _ProcessVoiceNative = ffi.Size Function(
  ffi.Pointer<ffi.Uint8> wavPtr,
  ffi.Size wavLen,
  ffi.Int32 effectId,
);
typedef _ProcessVoiceDart = int Function(
  ffi.Pointer<ffi.Uint8> wavPtr,
  int wavLen,
  int effectId,
);

class RustCore {
  static ffi.DynamicLibrary? _lib;
  static bool _loadAttempted = false;

  static _AllocDart? _alloc;
  static _FreeDart? _free;
  static _FilterGpsDart? _filterGps;
  static _ProcessVoiceDart? _processVoice;

  static void _ensureLoaded() {
    if (_loadAttempted) return;
    _loadAttempted = true;
    if (!Platform.isAndroid) return;
    try {
      final lib = ffi.DynamicLibrary.open('libshadowtag_core.so');
      _lib = lib;
      _alloc = lib.lookupFunction<_AllocNative, _AllocDart>('shadowtag_alloc');
      _free = lib.lookupFunction<_FreeNative, _FreeDart>('shadowtag_free');
      _filterGps = lib.lookupFunction<_FilterGpsNative, _FilterGpsDart>(
        'shadowtag_filter_gps',
      );
      _processVoice =
          lib.lookupFunction<_ProcessVoiceNative, _ProcessVoiceDart>(
        'shadowtag_process_voice_wav',
      );
    } catch (_) {
      _lib = null;
      _alloc = null;
      _free = null;
      _filterGps = null;
      _processVoice = null;
    }
  }

  static bool get isNativeLoaded {
    _ensureLoaded();
    return _lib != null;
  }

  /// Filters impossible outdoor GPS teleport spikes via Rust FFI.
  static ({bool accepted, double lat, double lng}) filterGps({
    required double? prevLat,
    required double? prevLng,
    required double dtSeconds,
    required double nextLat,
    required double nextLng,
  }) {
    _ensureLoaded();
    final fn = _filterGps;
    final alloc = _alloc;
    final free = _free;
    if (fn != null && alloc != null && free != null) {
      final buf = alloc(16);
      if (buf != ffi.nullptr) {
        try {
          final outLat = buf.cast<ffi.Double>();
          final outLng = (buf + 8).cast<ffi.Double>();
          final ok = fn(
            prevLat ?? double.nan,
            prevLng ?? double.nan,
            dtSeconds,
            nextLat,
            nextLng,
            outLat,
            outLng,
          );
          if (ok == 1) {
            return (accepted: true, lat: outLat.value, lng: outLng.value);
          }
          return (accepted: false, lat: nextLat, lng: nextLng);
        } finally {
          free(buf, 16);
        }
      }
    }

    // Pure Dart fallback for unit tests / non-Android hosts
    if (!nextLat.isFinite ||
        !nextLng.isFinite ||
        nextLat < -90 ||
        nextLat > 90 ||
        nextLng < -180 ||
        nextLng > 180) {
      return (accepted: false, lat: nextLat, lng: nextLng);
    }
    if (prevLat == null || prevLng == null || dtSeconds <= 0) {
      return (accepted: true, lat: nextLat, lng: nextLng);
    }
    final dist = _haversine(prevLat, prevLng, nextLat, nextLng);
    final safeDt = math.max(0.25, dtSeconds);
    if (safeDt < 12.0 && dist > 40.0 && (dist / safeDt) > 28.0) {
      return (accepted: false, lat: nextLat, lng: nextLng);
    }
    return (accepted: true, lat: nextLat, lng: nextLng);
  }

  /// Cleans & applies the selected [VoiceEffect] to a 16-bit PCM WAV buffer in Rust.
  static Uint8List processVoiceWav(Uint8List wavBytes, VoiceEffect effect) {
    _ensureLoaded();
    final fn = _processVoice;
    final alloc = _alloc;
    final free = _free;
    if (fn == null || alloc == null || free == null || wavBytes.length < 44) {
      return wavBytes;
    }

    final len = wavBytes.length;
    final ptr = alloc(len);
    if (ptr == ffi.nullptr) return wavBytes;
    try {
      ptr.asTypedList(len).setAll(0, wavBytes);
      final outLen = fn(ptr, len, effect.id);
      if (outLen > 0 && outLen <= len) {
        return Uint8List.fromList(ptr.asTypedList(outLen));
      }
      return wavBytes;
    } finally {
      free(ptr, len);
    }
  }

  static double _haversine(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final rLat1 = lat1 * math.pi / 180.0;
    final rLat2 = lat2 * math.pi / 180.0;
    final s1 = math.sin(dLat / 2);
    final s2 = math.sin(dLng / 2);
    final h = (s1 * s1 + math.cos(rLat1) * math.cos(rLat2) * s2 * s2)
        .clamp(0.0, 1.0);
    return 2.0 * r * math.asin(math.sqrt(h));
  }
}
