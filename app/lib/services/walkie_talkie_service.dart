import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';

class WalkieTalkieService {
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  bool _recording = false;
  int _recordStartMs = 0;
  String? _currentRecordPath;
  String? _lastPlayPath;

  bool get isRecording => _recording;

  Future<bool> startRecording() async {
    if (_recording) return false;
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) return false;

      final ts = DateTime.now().millisecondsSinceEpoch;
      final path = '${Directory.systemTemp.path}/shadowtag_ptt_$ts.m4a';
      _currentRecordPath = path;
      _recordStartMs = ts;
      _recording = true;

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 12000,
          sampleRate: 12000,
          numChannels: 1,
        ),
        path: path,
      );
      return true;
    } catch (_) {
      _recording = false;
      _currentRecordPath = null;
      return false;
    }
  }

  Future<({String base64, int durationMs})?> stopAndEncode() async {
    if (!_recording) return null;
    _recording = false;
    final durationMs = DateTime.now().millisecondsSinceEpoch - _recordStartMs;
    try {
      final outPath = await _recorder.stop() ?? _currentRecordPath;
      _currentRecordPath = null;
      if (outPath == null || durationMs < 250) {
        if (outPath != null) {
          final f = File(outPath);
          if (await f.exists()) await f.delete();
        }
        return null;
      }
      final file = File(outPath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      await file.delete();
      if (bytes.isEmpty) return null;
      return (base64: base64Encode(bytes), durationMs: durationMs);
    } catch (_) {
      return null;
    }
  }

  Future<void> cancelRecording() async {
    if (!_recording) return;
    _recording = false;
    try {
      final outPath = await _recorder.stop() ?? _currentRecordPath;
      _currentRecordPath = null;
      if (outPath != null) {
        final f = File(outPath);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  Future<void> playBase64(String audioBase64) async {
    try {
      final bytes = base64Decode(audioBase64);
      if (bytes.isEmpty) return;

      if (_lastPlayPath != null) {
        final prev = File(_lastPlayPath!);
        if (await prev.exists()) await prev.delete();
      }

      final ts = DateTime.now().millisecondsSinceEpoch;
      final path = '${Directory.systemTemp.path}/shadowtag_rx_$ts.m4a';
      _lastPlayPath = path;
      await File(path).writeAsBytes(bytes, flush: true);
      await _player.stop();
      await _player.play(DeviceFileSource(path));
    } catch (_) {
      // Ignore playback errors on unsupported devices.
    }
  }

  Future<void> dispose() async {
    await cancelRecording();
    try {
      if (_lastPlayPath != null) {
        final f = File(_lastPlayPath!);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    await _recorder.dispose();
    await _player.dispose();
  }
}
