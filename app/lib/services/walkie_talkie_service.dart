import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'rust_core.dart';

class WalkieTalkieService {
  static const int _maxBase64Chars = 500000;
  static const String _kVoiceEffectKey = 'shadowtag_voice_effect';
  static final ValueNotifier<VoiceEffect> voiceEffectNotifier =
      ValueNotifier<VoiceEffect>(VoiceEffect.clear);

  static Future<void> loadSavedVoiceEffect() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_kVoiceEffectKey);
      voiceEffectNotifier.value = VoiceEffect.fromId(saved);
    } catch (_) {}
  }

  static Future<void> setVoiceEffect(VoiceEffect effect) async {
    voiceEffectNotifier.value = effect;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kVoiceEffectKey, effect.id);
    } catch (_) {}
  }

  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  bool _recording = false;
  bool _starting = false;
  bool _disposed = false;
  int _recordGen = 0;
  int _playGen = 0;
  int _playCounter = 0;
  int _recordStartMs = 0;
  Future<bool>? _startFuture;
  String? _currentRecordPath;
  String? _lastPlayPath;

  bool get isRecording => _recording;
  String? get activeRecordPath => _currentRecordPath;
  String? get activePlayPath => _lastPlayPath;

  Future<bool> startRecording() {
    if (_disposed || _recording || _starting) return Future.value(false);
    final future = _startRecordingInternal();
    _startFuture = future;
    future.whenComplete(() {
      if (identical(_startFuture, future)) _startFuture = null;
    });
    return future;
  }

  Future<bool> _startRecordingInternal() async {
    _starting = true;
    final gen = ++_recordGen;
    String? path;
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm || _disposed || gen != _recordGen) {
        return false;
      }

      final ts = DateTime.now().millisecondsSinceEpoch;
      path = '${Directory.systemTemp.path}/shadowtag_ptt_${ts}_${++_playCounter}.wav';
      _currentRecordPath = path;

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );
      _recordStartMs = DateTime.now().millisecondsSinceEpoch;
      if (_disposed || gen != _recordGen) {
        try {
          await _recorder.stop();
        } catch (_) {}
        await _deleteQuietly(path);
        _currentRecordPath = null;
        return false;
      }
      _recording = true;
      return true;
    } catch (_) {
      await _deleteQuietly(path);
      _currentRecordPath = null;
      _recording = false;
      return false;
    } finally {
      _starting = false;
    }
  }

  Future<({String base64, int durationMs})?> stopAndEncode() async {
    _recordGen++;
    if (!_recording) return null;
    _recording = false;
    final durationMs = DateTime.now().millisecondsSinceEpoch - _recordStartMs;
    String? outPath = _currentRecordPath;
    _currentRecordPath = null;
    try {
      outPath = await _recorder.stop() ?? outPath;
      if (outPath == null || durationMs < 250) {
        return null;
      }
      final file = File(outPath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      final processed = RustCore.processVoiceWav(
        bytes,
        voiceEffectNotifier.value,
      );
      final encoded = base64Encode(processed);
      if (encoded.length > _maxBase64Chars) {
        return null;
      }
      return (base64: encoded, durationMs: durationMs);
    } catch (_) {
      return null;
    } finally {
      await _deleteQuietly(outPath);
    }
  }

  Future<void> cancelRecording() async {
    _recordGen++;
    if (!_recording && !_starting) return;
    _recording = false;
    final outPath = _currentRecordPath;
    _currentRecordPath = null;
    try {
      final stopped = await _recorder.stop();
      await _deleteQuietly(stopped ?? outPath);
    } catch (_) {
      await _deleteQuietly(outPath);
    }
  }

  Future<void> playBase64(String audioBase64) async {
    if (_disposed) return;
    final gen = ++_playGen;
    String? nextPath;
    try {
      final bytes = base64Decode(audioBase64);
      if (bytes.isEmpty || _disposed || gen != _playGen) return;

      final isWav = bytes.length >= 4 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46;
      final ext = isWav ? 'wav' : 'm4a';
      final ts = DateTime.now().millisecondsSinceEpoch;
      nextPath = '${Directory.systemTemp.path}/shadowtag_rx_${ts}_${++_playCounter}.$ext';
      await File(nextPath).writeAsBytes(bytes, flush: true);
      if (_disposed || gen != _playGen) {
        await _deleteQuietly(nextPath);
        return;
      }

      // Stop current player before deleting previous temp file.
      final prev = _lastPlayPath;
      await _player.stop();
      if (_disposed || gen != _playGen) {
        await _deleteQuietly(nextPath);
        return;
      }
      await _deleteQuietly(prev);
      if (_disposed || gen != _playGen) {
        await _deleteQuietly(nextPath);
        return;
      }
      _lastPlayPath = nextPath;
      await _player.play(DeviceFileSource(nextPath));
    } catch (_) {
      if (nextPath != null && nextPath != _lastPlayPath) {
        await _deleteQuietly(nextPath);
      }
    }
  }

  Future<void> _deleteQuietly(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _playGen++;
    await cancelRecording();
    final pendingStart = _startFuture;
    if (pendingStart != null) {
      try {
        await pendingStart;
      } catch (_) {}
    }
    try {
      await _player.stop();
    } catch (_) {}
    await _player.dispose();
    await _deleteQuietly(_lastPlayPath);
    _lastPlayPath = null;
    await _recorder.dispose();
  }
}
