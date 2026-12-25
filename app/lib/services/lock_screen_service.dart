import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

class LockScreenService {
  static const _channel = MethodChannel('com.shadowtag.app/lockscreen');

  /// Renders a crisp black-on-white PNG QR image for the Android lock screen.
  static Future<Uint8List?> _renderQrPng(String payload) async {
    try {
      final painter = QrPainter(
        data: payload,
        version: QrVersions.auto,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Colors.black,
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Colors.black,
        ),
        gapless: true,
      );
      final pic = await painter.toImageData(
        512,
        format: ui.ImageByteFormat.png,
      );
      if (pic == null) return null;

      // Composite onto a solid white background with quiet zone so dark lock screens scan cleanly.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const size = 600.0;
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, size, size),
        Paint()..color = Colors.white,
      );
      final codec = await ui.instantiateImageCodec(pic.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      canvas.drawImageRect(
        frame.image,
        Rect.fromLTWH(
          0,
          0,
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        ),
        const Rect.fromLTWH(44, 44, size - 88, size - 88),
        Paint(),
      );
      final finalImg =
          await recorder.endRecording().toImage(size.toInt(), size.toInt());
      final outBytes =
          await finalImg.toByteData(format: ui.ImageByteFormat.png);
      return outBytes?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  /// Displays the Runner's 6-digit Tag Code AND scannable QR on the Android lock screen.
  static Future<void> showTagCode({
    required String code,
    required String roomCode,
    String? playerId,
  }) async {
    try {
      final qrPayload = 'SHADOWTAG:$roomCode:${playerId ?? ''}:$code';
      final qrBytes = await _renderQrPng(qrPayload);
      await _channel.invokeMethod<void>('showTagNotification', {
        'title': 'Tag Code: $code',
        'body': 'Expand or tap to let the Hunter scan your QR · Room $roomCode',
        if (qrBytes != null) 'qrPng': qrBytes,
      });
    } catch (_) {
      // Unsupported platform or headless test.
    }
  }

  /// Removes the lock-screen Tag Code notification when match ends or player is out.
  static Future<void> clearTagCode() async {
    try {
      await _channel.invokeMethod<void>('clearTagNotification');
    } catch (_) {
      // Unsupported platform or headless test.
    }
  }

  /// Allows the Tag QR screen to remain visible over the Android lock screen.
  static Future<void> setShowWhenLocked(bool enable) async {
    try {
      await _channel.invokeMethod<void>('setShowWhenLocked', {
        'enable': enable,
      });
    } catch (_) {
      // Unsupported platform or headless test.
    }
  }
}
