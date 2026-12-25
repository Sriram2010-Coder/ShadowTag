import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

class LockScreenService {
  static const _channel = MethodChannel('com.shadowtag.app/lockscreen');
  static int _notifGen = 0;

  static Future<void> setShowWhenLocked(bool enable) async {
    try {
      await _channel.invokeMethod<bool>('setShowWhenLocked', {
        'enable': enable,
      });
    } catch (_) {
      // Safe no-op on non-Android platforms / tests.
    }
  }

  static Future<Uint8List?> _renderQrPng(String payload) async {
    ui.Picture? picture;
    ui.Image? image;
    try {
      const size = 512.0;
      const pad = 36.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, size, size),
        Paint()..color = const Color(0xFFFFFFFF),
      );

      final painter = QrPainter(
        data: payload,
        version: QrVersions.auto,
        gapless: true,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Color(0xFF000000),
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Color(0xFF000000),
        ),
      );
      canvas.save();
      canvas.translate(pad, pad);
      painter.paint(canvas, const Size.square(size - pad * 2));
      canvas.restore();

      picture = recorder.endRecording();
      image = await picture.toImage(size.toInt(), size.toInt());
      final outBytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return outBytes?.buffer.asUint8List();
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      picture?.dispose();
    }
  }

  static Future<void> showTagCode({
    required String playerId,
    required String code,
    required String roomCode,
  }) async {
    final gen = ++_notifGen;
    try {
      final qrData = 'SHADOWTAG:$roomCode:$playerId:$code';
      final qrPng = await _renderQrPng(qrData);
      if (gen != _notifGen) return; // Cancelled while rendering QR.
      await _channel.invokeMethod<bool>('showTagNotification', {
        'title': 'ShadowTag Code · $code',
        'body': 'Show this QR/code to Hunter when caught.',
        if (qrPng != null) 'qrPng': qrPng,
      });
    } catch (_) {
      // Safe no-op on non-Android platforms / tests.
    }
  }

  static Future<void> clearTagCode() async {
    _notifGen++;
    try {
      await _channel.invokeMethod<bool>('clearTagNotification');
    } catch (_) {
      // Safe no-op.
    }
  }
}
