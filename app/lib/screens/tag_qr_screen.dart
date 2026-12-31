import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/lock_screen_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/vfx_effects.dart';

/// Runner screen showing a scannable QR code + 6-digit fallback Tag Code.
/// Stays visible over the Android lock screen while open.
class RunnerTagQrScreen extends StatefulWidget {
  final String roomCode;
  final String playerId;
  final String nickname;
  final String tagCode;

  const RunnerTagQrScreen({
    super.key,
    required this.roomCode,
    required this.playerId,
    required this.nickname,
    required this.tagCode,
  });

  @override
  State<RunnerTagQrScreen> createState() => _RunnerTagQrScreenState();
}

class _RunnerTagQrScreenState extends State<RunnerTagQrScreen> {
  @override
  void initState() {
    super.initState();
    LockScreenService.setShowWhenLocked(true);
    LockScreenService.showTagCode(
      code: widget.tagCode,
      roomCode: widget.roomCode,
      playerId: widget.playerId,
    );
  }

  @override
  void dispose() {
    LockScreenService.setShowWhenLocked(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qrPayload =
        'SHADOWTAG:${widget.roomCode}:${widget.playerId}:${widget.tagCode}';

    return Scaffold(
      backgroundColor: ShadowTheme.bg,
      appBar: AppBar(
        title: const Text('My Tag QR'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.nickname,
                  style: ShadowTheme.heroFont(size: 26),
                ),
                const SizedBox(height: 6),
                Text(
                  'Let the Hunter scan to tag you out.',
                  style: ShadowTheme.bodyFont(size: 13.5),
                ),
                const SizedBox(height: 24),
                PopInEntrance(
                  child: ShimmerSweep(
                    borderRadius: 24,
                    period: const Duration(milliseconds: 3400),
                    intensity: 0.34,
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: ShadowTheme.signalRed.withValues(alpha: 0.28),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: QrImageView(
                        data: qrPayload,
                        size: 220,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'TAG CODE',
                  style: ShadowTheme.badgeFont(
                    size: 11,
                    letterSpacing: 2,
                    color: ShadowTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.tagCode.split('').join(' '),
                  style: ShadowTheme.monoFont(
                    size: 36,
                    color: ShadowTheme.signalRed,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: ShadowTheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: ShadowTheme.border),
                  ),
                  child: Text(
                    'Visible on lock screen notification',
                    style: ShadowTheme.bodyFont(size: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hunter camera scanner + manual 6-digit Tag Code input.
class HunterQrScannerScreen extends StatefulWidget {
  final String? roomCode;
  const HunterQrScannerScreen({super.key, this.roomCode});

  @override
  State<HunterQrScannerScreen> createState() => _HunterQrScannerScreenState();
}

class _HunterQrScannerScreenState extends State<HunterQrScannerScreen> {
  final _codeCtrl = TextEditingController();
  final MobileScannerController _scannerCtrl = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;

  Future<void> _finishWithCode(String code) async {
    if (_handled || !mounted) return;
    _handled = true;
    HapticFeedback.heavyImpact();
    try {
      await _scannerCtrl.stop();
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pop(code.trim());
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = (barcode.rawValue ?? '').trim();
      if (raw.isEmpty) continue;
      if (raw.toUpperCase().startsWith('SHADOWTAG:')) {
        final parts = raw.split(':');
        if (parts.length == 4) {
          final qrRoom = parts[1].trim().toUpperCase();
          final qrPlayerId = parts[2].trim();
          final candidate = parts[3].trim();
          final roomOk = widget.roomCode != null &&
              qrRoom == widget.roomCode!.trim().toUpperCase();
          if (roomOk &&
              qrPlayerId.isNotEmpty &&
              RegExp(r'^\d{6}$').hasMatch(candidate)) {
            _finishWithCode(candidate);
            return;
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _scannerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShadowTheme.bg,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(title: const Text('Scan Runner Tag')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(24),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    MobileScanner(
                      controller: _scannerCtrl,
                      onDetect: _onDetect,
                      errorBuilder: (context, error) {
                        final detail = error.errorDetails?.message;
                        return Container(
                          color: ShadowTheme.surface,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.videocam_off_rounded,
                                color: ShadowTheme.signalRed,
                                size: 40,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'Camera unavailable (${error.errorCode.name})',
                                textAlign: TextAlign.center,
                                style: ShadowTheme.buttonFont(
                                  size: 14,
                                  color: ShadowTheme.textPrimary,
                                ),
                              ),
                              if (detail != null && detail.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  detail,
                                  textAlign: TextAlign.center,
                                  style: ShadowTheme.bodyFont(size: 11.5),
                                ),
                              ],
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: () async {
                                  try {
                                    await _scannerCtrl.start();
                                  } catch (_) {}
                                },
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('Retry camera'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    ScannerBeamOverlay(
                      size: 224,
                      color: ShadowTheme.signalRed,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Or enter 6-digit Tag Code',
                    style: ShadowTheme.bodyFont(size: 13),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _codeCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          maxLength: 6,
                          textAlign: TextAlign.center,
                          style: ShadowTheme.monoFont(
                            size: 22,
                            letterSpacing: 4,
                          ),
                          decoration: const InputDecoration(
                            hintText: '000000',
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        height: 54,
                        child: ElevatedButton(
                          onPressed: () {
                            final code = _codeCtrl.text.trim();
                            if (RegExp(r'^\d{6}$').hasMatch(code)) {
                              _finishWithCode(code);
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Enter 6-digit Tag Code'),
                                ),
                              );
                            }
                          },
                          child: const Text('Tag'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
