import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../config.dart';

class AppReleaseInfo {
  final String tagName;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final int? apkSizeBytes;

  String get versionTag => tagName;

  const AppReleaseInfo({
    required this.tagName,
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
  static bool _downloading = false;

  static (List<int>, String?) _parseSemver(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final partsSplit = cleaned.split('-');
    final nums = partsSplit.first
        .split('.')
        .map((p) => int.tryParse(p.trim()) ?? 0)
        .toList();
    final pre = partsSplit.length > 1 ? partsSplit.sublist(1).join('-') : null;
    return (nums, pre);
  }

  /// Compares semantic version tags (including prerelease tags like `1.5.0-beta.1` < `1.5.0`).
  static bool isNewerVersion(String latestTag, String currentTag) {
    final (l, lPre) = _parseSemver(latestTag);
    final (c, cPre) = _parseSemver(currentTag);
    final maxLen = l.length > c.length ? l.length : c.length;
    for (var i = 0; i < maxLen; i++) {
      final lv = i < l.length ? l[i] : 0;
      final cv = i < c.length ? c[i] : 0;
      if (lv > cv) return true;
      if (lv < cv) return false;
    }
    // Equal numeric core: stable (null pre) beats prerelease.
    if (lPre == null && cPre != null) return true;
    return false;
  }

  static bool _isAllowedDownloadUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' ||
        host.endsWith('.github.com') ||
        host == 'objects.githubusercontent.com' ||
        host.endsWith('.githubusercontent.com');
  }

  static Future<AppReleaseInfo?> checkForUpdate() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/$githubRepoSlug/releases/latest',
      );
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'ShadowTag/$appVersionLabel');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;

      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      final json = jsonDecode(body) as Map<String, dynamic>;
      final tag = json['tag_name'] as String?;
      if (tag == null || !isNewerVersion(tag, appVersionLabel)) {
        return null;
      }

      String? apkUrl;
      int? apkSize;
      final assets = json['assets'];
      if (assets is List) {
        final apkAssets = assets
            .whereType<Map<String, dynamic>>()
            .where((a) => (a['name'] as String? ?? '').toLowerCase().endsWith('.apk'))
            .toList();
        Map<String, dynamic>? picked;
        for (final a in apkAssets) {
          final n = (a['name'] as String? ?? '').toLowerCase();
          if (n.contains('arm64') || n.contains('universal')) {
            picked = a;
            break;
          }
        }
        picked ??= apkAssets.isNotEmpty ? apkAssets.first : null;
        final candidateUrl = picked?['browser_download_url'] as String?;
        if (candidateUrl != null && _isAllowedDownloadUrl(candidateUrl)) {
          apkUrl = candidateUrl;
          apkSize = (picked?['size'] as num?)?.toInt();
        }
      }

      return AppReleaseInfo(
        tagName: tag,
        title: (json['name'] as String?)?.trim().isNotEmpty == true
            ? (json['name'] as String).trim()
            : 'ShadowTag $tag',
        notes: (json['body'] as String? ?? '').trim(),
        htmlUrl: (json['html_url'] as String?) ??
            'https://github.com/$githubRepoSlug/releases',
        apkDownloadUrl: apkUrl,
        apkSizeBytes: apkSize,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String? lastError;

  static Future<bool> downloadAndInstall(
    AppReleaseInfo release, {
    required void Function(double progress) onProgress,
  }) async {
    if (_downloading) {
      lastError = 'Download already in progress.';
      return false;
    }
    _downloading = true;
    lastError = null;
    final url = release.apkDownloadUrl;
    if (url == null || url.isEmpty || !_isAllowedDownloadUrl(url)) {
      _downloading = false;
      await openReleasePage(release.htmlUrl);
      return true;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    IOSink? sink;
    File? file;
    var succeeded = false;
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

      final updatesDir = Directory('$baseDir/updates');
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }
      final total = resp.contentLength > 0
          ? resp.contentLength
          : (release.apkSizeBytes ?? 0);
      final outPath = '${updatesDir.path}/shadowtag_update.apk';
      file = File(outPath);
      sink = file.openWrite();

      var received = 0;
      await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (total > 0 && received < total) {
        lastError = 'Download incomplete. Please retry.';
        return false;
      }

      final installed = await _channel.invokeMethod<bool>('installApk', {
        'path': outPath,
      });
      if (installed != true) {
        lastError = 'Allow "Install unknown apps" for ShadowTag and retry.';
      } else {
        succeeded = true;
      }
      return installed ?? false;
    } on TimeoutException {
      lastError = 'Download timed out on slow network. Please retry.';
      return false;
    } on PlatformException catch (e) {
      lastError = e.message ?? 'Installer error (${e.code}).';
      return false;
    } catch (e) {
      lastError = 'Download failed: $e';
      return false;
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (!succeeded && file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      client.close(force: true);
      _downloading = false;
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
      for (final rel in ['updates/shadowtag_update.apk', 'shadowtag_update.apk']) {
        final tempApk = File('${Directory.systemTemp.path}/$rel');
        if (await tempApk.exists()) {
          await tempApk.delete();
        }
      }
    } catch (_) {}
  }
}
