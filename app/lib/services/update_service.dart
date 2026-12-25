import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../config.dart';

class AppReleaseInfo {
  final String versionTag;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final int? apkSizeBytes;

  const AppReleaseInfo({
    required this.versionTag,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.apkDownloadUrl,
    this.apkSizeBytes,
  });
}

class UpdateService {
  static const _channel = MethodChannel('com.shadowtag.app/updater');
  static const _fitnessChannel = MethodChannel('com.shadowtag.app/fitness');

  static List<int> _parseSemver(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final core = cleaned.split('+').first.split('-').first;
    final parts = core.split('.');
    return [
      int.tryParse(parts.isNotEmpty ? parts[0] : '0') ?? 0,
      int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
      int.tryParse(parts.length > 2 ? parts[2] : '0') ?? 0,
    ];
  }

  static bool isNewerVersion(String remoteTag, String currentTag) {
    final r = _parseSemver(remoteTag);
    final c = _parseSemver(currentTag);
    for (var i = 0; i < 3; i++) {
      if (r[i] > c[i]) return true;
      if (r[i] < c[i]) return false;
    }
    return false;
  }

  /// Checks GitHub Releases for a newer ShadowTag build.
  static Future<AppReleaseInfo?> checkForUpdate() async {
    if (githubRepoSlug.isEmpty) return null;
    final client = HttpClient();
    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/$githubRepoSlug/releases/latest',
      );
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'ShadowTag/$appVersionLabel');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;

      final raw = await resp.transform(utf8.decoder).join();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String? ?? '').trim();
      if (tag.isEmpty || !isNewerVersion(tag, appVersionLabel)) {
        return null;
      }

      String? apkUrl;
      int? apkSize;
      final assets = json['assets'] as List<dynamic>? ?? const [];
      for (final item in assets) {
        final map = item as Map<String, dynamic>;
        final name = (map['name'] as String? ?? '').toLowerCase();
        if (name.endsWith('.apk')) {
          apkUrl = map['browser_download_url'] as String?;
          apkSize = (map['size'] as num?)?.toInt();
          break;
        }
      }

      return AppReleaseInfo(
        versionTag: tag,
        title: (json['name'] as String? ?? '').trim().isNotEmpty
            ? (json['name'] as String).trim()
            : 'ShadowTag $tag',
        notes: (json['body'] as String? ?? '').trim().isNotEmpty
            ? (json['body'] as String).trim()
            : 'Performance, smoothness, and gameplay improvements.',
        htmlUrl: json['html_url'] as String? ??
            'https://github.com/$githubRepoSlug/releases/latest',
        apkDownloadUrl: apkUrl,
        apkSizeBytes: apkSize,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static String? lastError;

  /// Downloads the APK asset with progress [0..1] and launches Android installer.
  static Future<bool> downloadAndInstall(
    AppReleaseInfo release, {
    required void Function(double progress) onProgress,
  }) async {
    lastError = null;
    final url = release.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      await openReleasePage(release.htmlUrl);
      return true;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 30));
      req.followRedirects = true;
      req.maxRedirects = 10;
      req.headers.set('User-Agent', 'ShadowTag/$appVersionLabel');
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        lastError = 'Download failed (HTTP ${resp.statusCode}).';
        return false;
      }

      String? cacheDir;
      try {
        cacheDir = await _channel.invokeMethod<String>('getCacheDir');
      } catch (_) {}
      final baseDir = (cacheDir != null && cacheDir.isNotEmpty)
          ? cacheDir
          : Directory.systemTemp.path;

      final total = resp.contentLength > 0
          ? resp.contentLength
          : (release.apkSizeBytes ?? 0);
      final outPath = '$baseDir/shadowtag_update.apk';
      final file = File(outPath);
      final sink = file.openWrite();

      var received = 0;
      await for (final chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();

      final installed = await _channel.invokeMethod<bool>('installApk', {
        'path': outPath,
      });
      if (installed != true) {
        lastError = 'Could not launch Android installer.';
      }
      return installed ?? false;
    } on PlatformException catch (e) {
      lastError = e.message ?? 'Installer error (${e.code}).';
      return false;
    } catch (e) {
      lastError = 'Download failed: $e';
      return false;
    } finally {
      client.close();
    }
  }

  static Future<void> openReleasePage(String url) async {
    try {
      await _fitnessChannel.invokeMethod<bool>('openUrl', {'url': url});
    } catch (_) {}
  }

  /// Deletes any leftover downloaded update APK after an update or restart.
  static Future<void> cleanupDownloadedUpdate() async {
    try {
      await _channel.invokeMethod<bool>('cleanupUpdateApk');
    } catch (_) {}
    try {
      final tempApk = File('${Directory.systemTemp.path}/shadowtag_update.apk');
      if (await tempApk.exists()) {
        await tempApk.delete();
      }
    } catch (_) {}
  }
}
