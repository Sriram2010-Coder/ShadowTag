import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config.dart';

class AppReleaseInfo {
  final String tagName;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final int? apkSizeBytes;
  final bool isPlayStoreUpdate;

  String get versionTag => tagName;

  const AppReleaseInfo({
    required this.tagName,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.apkDownloadUrl,
    this.apkSizeBytes,
    this.isPlayStoreUpdate = false,
  });
}

class UpdateDownloadState {
  final bool isDownloading;
  final double progress;
  final AppReleaseInfo? release;
  final String? error;
  final bool sheetVisible;
  final bool readyToRestart;

  const UpdateDownloadState({
    this.isDownloading = false,
    this.progress = 0,
    this.release,
    this.error,
    this.sheetVisible = false,
    this.readyToRestart = false,
  });

  UpdateDownloadState copyWith({
    bool? isDownloading,
    double? progress,
    AppReleaseInfo? release,
    String? error,
    bool clearError = false,
    bool? sheetVisible,
    bool? readyToRestart,
  }) {
    return UpdateDownloadState(
      isDownloading: isDownloading ?? this.isDownloading,
      progress: progress ?? this.progress,
      release: release ?? this.release,
      error: clearError ? null : (error ?? this.error),
      sheetVisible: sheetVisible ?? this.sheetVisible,
      readyToRestart: readyToRestart ?? this.readyToRestart,
    );
  }
}

class UpdateService {
  static const _channel = MethodChannel('com.shadowtag.app/updater');
  static const _fitnessChannel = MethodChannel('com.shadowtag.app/fitness');
  static bool _downloading = false;
  static final ValueNotifier<UpdateDownloadState> downloadState =
      ValueNotifier<UpdateDownloadState>(const UpdateDownloadState());
  static Future<bool>? _activeFuture;

  static void setSheetVisible(bool visible) {
    final cur = downloadState.value;
    if (cur.sheetVisible == visible) return;
    downloadState.value = cur.copyWith(sheetVisible: visible);
  }

  static (List<int>, String?, String) _parseSemver(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final match = RegExp(r'^([0-9]+(?:\.[0-9]+)*(?:-[0-9A-Za-z.-]+)?)(.*)$')
        .firstMatch(cleaned);
    final core = match?.group(1) ?? cleaned;
    final suffix = (match?.group(2) ?? '').trim();
    final partsSplit = core.split('-');
    final nums = partsSplit.first
        .split('.')
        .map((p) => int.tryParse(p.trim()) ?? 0)
        .toList();
    final pre = partsSplit.length > 1 ? partsSplit.sublist(1).join('-') : null;
    return (nums, pre, suffix);
  }

  /// Compares semantic version tags (including prerelease tags like `1.5.0-beta.1` < `1.5.0`)
  /// and trailing release emojis (e.g. `v2.0.0⚡` > `v2.0.0🧨` when published as latest).
  static bool isNewerVersion(String latestTag, String currentTag) {
    final (l, lPre, lSuffix) = _parseSemver(latestTag);
    final (c, cPre, cSuffix) = _parseSemver(currentTag);
    final maxLen = l.length > c.length ? l.length : c.length;
    for (var i = 0; i < maxLen; i++) {
      final lv = i < l.length ? l[i] : 0;
      final cv = i < c.length ? c[i] : 0;
      if (lv > cv) return true;
      if (lv < cv) return false;
    }
    // Equal numeric core: stable (null pre) beats prerelease.
    if (lPre == null && cPre != null) return true;
    if (lPre != null && cPre == null) return false;
    // Equal numeric core & prerelease: a new trailing emoji marks a newer 2.0.0 drop.
    if (lSuffix.isNotEmpty && lSuffix != cSuffix) return true;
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

  static String? lastError;
  static String? lastCheckError;
  static bool? _playStoreCache;
  static bool? _playStoreTestOverride;
  static bool _handlerRegistered = false;
  static bool _playUpdateUserInitiated = false;

  @visibleForTesting
  static void setPlayStoreOverrideForTest(bool? value) {
    _playStoreTestOverride = value;
    _playStoreCache = null;
    _handlerRegistered = false;
    _playUpdateUserInitiated = false;
    downloadState.value = const UpdateDownloadState();
  }

  static void _ensureMethodHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPlayUpdateState') {
        final args = (call.arguments as Map?)?.cast<Object?, Object?>() ?? const {};
        final status = args['status'] as String? ?? 'unknown';
        final bytes = (args['bytesDownloaded'] as num?)?.toDouble() ?? 0.0;
        final total = (args['totalBytesToDownload'] as num?)?.toDouble() ?? 0.0;
        final progress = total > 0 ? (bytes / total).clamp(0.0, 1.0) : 0.0;

        if (status == 'pending' || status == 'downloading') {
          downloadState.value = downloadState.value.copyWith(
            isDownloading: true,
            progress: progress,
            readyToRestart: false,
            clearError: true,
          );
        } else if (status == 'downloaded') {
          downloadState.value = downloadState.value.copyWith(
            isDownloading: false,
            progress: 1.0,
            readyToRestart: true,
            clearError: true,
          );
          if (_playUpdateUserInitiated) {
            _playUpdateUserInitiated = false;
            await completePlayUpdate();
          }
        } else if (status == 'installing' || status == 'installed') {
          _playUpdateUserInitiated = false;
          downloadState.value = downloadState.value.copyWith(
            isDownloading: false,
            progress: 1.0,
            readyToRestart: false,
            clearError: true,
          );
        } else if (status == 'failed' || status == 'canceled') {
          _playUpdateUserInitiated = false;
          final msg = status == 'canceled'
              ? 'Google Play update canceled.'
              : 'Google Play update failed. Please try again.';
          lastError = msg;
          downloadState.value = downloadState.value.copyWith(
            isDownloading: false,
            readyToRestart: false,
            error: msg,
          );
        }
      } else if (call.method == 'onPlayUpdateResult') {
        final args = (call.arguments as Map?)?.cast<Object?, Object?>() ?? const {};
        final ok = args['ok'] as bool? ?? false;
        final canceled = args['canceled'] as bool? ?? false;
        if (!ok) {
          _playUpdateUserInitiated = false;
          final msg = canceled
              ? 'Update canceled.'
              : 'Google Play update could not complete.';
          lastError = msg;
          downloadState.value = downloadState.value.copyWith(
            isDownloading: false,
            error: msg,
          );
        }
      }
      return null;
    });
  }

  /// Triggers the final install & restart step after a Play Flexible update finishes downloading.
  static Future<bool> completePlayUpdate() async {
    try {
      final ok = await _channel.invokeMethod<bool>('completePlayUpdate');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<AppReleaseInfo?> _checkPlayStoreUpdate() async {
    _ensureMethodHandler();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('checkPlayUpdate');
      if (raw == null) return null;
      final available = raw['available'] == true;
      final downloaded = raw['downloaded'] == true;
      if (!available && !downloaded) return null;

      final code = raw['availableVersionCode'];
      final tagLabel = code != null ? 'Build $code' : 'Play Update';
      final release = AppReleaseInfo(
        tagName: tagLabel,
        title: downloaded ? 'Update Ready to Install' : 'Google Play Update',
        notes: downloaded
            ? 'Google Play finished downloading the latest ShadowTag update. Tap Restart & Install to apply it now.'
            : 'A new ShadowTag update is ready through Google Play. Tap Update Now to download and install inside the app.',
        htmlUrl: 'https://play.google.com/store/apps/details?id=com.shadowtag.shadowtag',
        isPlayStoreUpdate: true,
      );
      if (downloaded) {
        downloadState.value = downloadState.value.copyWith(
          isDownloading: false,
          progress: 1.0,
          release: release,
          readyToRestart: true,
          clearError: true,
        );
      }
      return release;
    } catch (_) {
      return null;
    }
  }

  /// Returns true when running the Google Play Store build flavor (`play`),
  /// where app updates use the official Google Play In-App Updates API.
  static Future<bool> isPlayStoreDistribution() async {
    if (_playStoreTestOverride != null) return _playStoreTestOverride!;
    if (kIsPlayStoreBuild) return true;
    if (_playStoreCache != null) return _playStoreCache!;
    if (!Platform.isAndroid) {
      _playStoreCache = false;
      return false;
    }
    try {
      final flavor = await _channel.invokeMethod<String>('getDistributionFlavor');
      _playStoreCache = (flavor == 'play');
    } catch (_) {
      _playStoreCache = false;
    }
    return _playStoreCache!;
  }

  /// Pure-ASCII HTTP User-Agent header value (RFC 9110 forbids emojis in headers,
  /// which previously caused FormatException crashes on `v2.0.0🧨` / `v3.0.0🚀` builds).
  static String get safeUserAgent => buildSafeUserAgent(appVersionLabel);

  static String buildSafeUserAgent(String versionLabel) {
    final ascii = versionLabel.replaceAll(RegExp(r'[^\x21-\x7E]'), '');
    return 'ShadowTag/${ascii.isEmpty ? "app" : ascii}';
  }

  /// Extracts numeric core version (e.g. `v3.0.0💎` -> `v3.0.0`) for ASCII filenames.
  static String _coreTag(String tag) {
    final cleaned = tag.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final match = RegExp(r'^([0-9]+(?:\.[0-9]+)*)').firstMatch(cleaned);
    return match != null ? 'v${match.group(1)}' : 'v3.0.0';
  }

  static Future<AppReleaseInfo?> _checkViaGitHubRedirect() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('https://github.com/$githubRepoSlug/releases/latest');
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.followRedirects = false;
      req.headers.set('User-Agent', safeUserAgent);
      final resp = await req.close().timeout(const Duration(seconds: 8));
      await resp.drain<void>();
      final location = resp.headers.value(HttpHeaders.locationHeader);
      if (location == null || !location.contains('/releases/tag/')) {
        return null;
      }
      final encodedTag = location.split('/releases/tag/').last.split('?').first;
      final tag = Uri.decodeComponent(encodedTag);
      if (tag.isEmpty || !isNewerVersion(tag, appVersionLabel)) {
        return null;
      }
      final apkName = 'ShadowTag-${_coreTag(tag)}.apk';
      final apkUrl =
          'https://github.com/$githubRepoSlug/releases/download/$encodedTag/$apkName';
      return AppReleaseInfo(
        tagName: tag,
        title: 'ShadowTag $tag',
        notes: 'New update ready to install inside ShadowTag.',
        htmlUrl: 'https://github.com/$githubRepoSlug/releases/tag/$encodedTag',
        apkDownloadUrl: _isAllowedDownloadUrl(apkUrl) ? apkUrl : null,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<AppReleaseInfo?> checkForUpdate() async {
    lastCheckError = null;
    if (await isPlayStoreDistribution()) {
      return _checkPlayStoreUpdate();
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/$githubRepoSlug/releases/latest',
      );
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', safeUserAgent);
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        // Shared mobile carrier IPs can hit GitHub's 60 req/hr API rate limit.
        // Fall back to the non-rate-limited web redirect header.
        final fallback = await _checkViaGitHubRedirect();
        if (fallback != null) return fallback;
        if (resp.statusCode == 403 || resp.statusCode == 429) {
          lastCheckError = 'Update server busy (rate limit). Try again shortly.';
        } else {
          lastCheckError = 'Update check failed (HTTP ${resp.statusCode}).';
        }
        return null;
      }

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
    } on TimeoutException {
      final fallback = await _checkViaGitHubRedirect();
      if (fallback != null) return fallback;
      lastCheckError = 'Update check timed out. Check your internet.';
      return null;
    } on SocketException {
      lastCheckError = 'No internet connection.';
      return null;
    } catch (e) {
      final fallback = await _checkViaGitHubRedirect();
      if (fallback != null) return fallback;
      lastCheckError = 'Could not check for updates: $e';
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Starts downloading [release] in the background so closing or tapping
  /// outside the update sheet never cancels or pauses the download.
  static Future<bool> startBackgroundDownload(AppReleaseInfo release) {
    if (release.isPlayStoreUpdate) {
      return _startPlayStoreUpdate(release);
    }
    if (_activeFuture != null) return _activeFuture!;
    _activeFuture = _runBackgroundDownload(release);
    return _activeFuture!;
  }

  static Future<bool> _startPlayStoreUpdate(AppReleaseInfo release) async {
    _ensureMethodHandler();
    if (downloadState.value.readyToRestart) {
      return completePlayUpdate();
    }
    lastError = null;
    _playUpdateUserInitiated = true;
    downloadState.value = downloadState.value.copyWith(
      isDownloading: true,
      progress: 0,
      release: release,
      readyToRestart: false,
      clearError: true,
    );
    try {
      final started = await _channel.invokeMethod<bool>('startPlayUpdate', {
        'immediate': false,
      });
      if (started != true) {
        _playUpdateUserInitiated = false;
        lastError = 'Google Play update flow could not start right now.';
        downloadState.value = downloadState.value.copyWith(
          isDownloading: false,
          error: lastError,
        );
        return false;
      }
      // Keep sheet open while Play Flexible progress streams in; completePlayUpdate
      // triggers automatically once Play finishes downloading.
      return false;
    } catch (e) {
      _playUpdateUserInitiated = false;
      lastError = 'Google Play update error: $e';
      downloadState.value = downloadState.value.copyWith(
        isDownloading: false,
        error: lastError,
      );
      return false;
    }
  }

  static Future<bool> _runBackgroundDownload(
    AppReleaseInfo release, {
    void Function(double progress)? onProgress,
  }) async {
    if (_downloading) {
      lastError = 'Download already in progress.';
      return false;
    }
    _downloading = true;
    lastError = null;
    downloadState.value = downloadState.value.copyWith(
      isDownloading: true,
      progress: 0,
      release: release,
      clearError: true,
    );
    final url = release.apkDownloadUrl;
    if (url == null || url.isEmpty || !_isAllowedDownloadUrl(url)) {
      _downloading = false;
      _activeFuture = null;
      downloadState.value = downloadState.value.copyWith(
        isDownloading: false,
        progress: 0,
        clearError: true,
      );
      await openReleasePage(release.htmlUrl);
      return true;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    IOSink? sink;
    File? file;
    var succeeded = false;
    var keepFile = false;
    try {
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
      final outPath = '${updatesDir.path}/shadowtag_update.apk';
      final expectedPath = '${updatesDir.path}/shadowtag_update.tag';
      file = File(outPath);
      final tagFile = File(expectedPath);

      // Reuse already-downloaded APK if the user returned after enabling
      // "Install unknown apps" permission (avoids re-downloading ~49 MB).
      final cachedMatchesTag = await tagFile.exists() &&
          (await tagFile.readAsString()).trim() == release.tagName;
      final cachedSizeOk = await file.exists() &&
          (release.apkSizeBytes == null ||
              (await file.length()) == release.apkSizeBytes);

      if (!(cachedMatchesTag && cachedSizeOk)) {
        final req = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 30));
        req.followRedirects = true;
        req.maxRedirects = 10;
        req.headers.set('User-Agent', safeUserAgent);
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          lastError = 'Download failed (HTTP ${resp.statusCode}).';
          return false;
        }

        final total = resp.contentLength > 0
            ? resp.contentLength
            : (release.apkSizeBytes ?? 0);
        sink = file.openWrite();

        var received = 0;
        var lastReported = -1.0;
        await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final p = (received / total).clamp(0.0, 1.0);
            if (p - lastReported >= 0.01 || p >= 1.0) {
              lastReported = p;
              downloadState.value = downloadState.value.copyWith(progress: p);
              onProgress?.call(p);
            }
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;

        if (total > 0 && received < total) {
          lastError = 'Download incomplete. Please retry.';
          return false;
        }
        await tagFile.writeAsString(release.tagName, flush: true);
      } else {
        downloadState.value = downloadState.value.copyWith(progress: 1.0);
        onProgress?.call(1.0);
      }

      keepFile = true;
      final installed = await _channel.invokeMethod<bool>('installApk', {
        'path': outPath,
      });
      if (installed != true) {
        lastError = 'Allow "Install unknown apps" for ShadowTag and tap Update Now again.';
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
      if (!succeeded && !keepFile && file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      client.close(force: true);
      _downloading = false;
      _activeFuture = null;
      downloadState.value = downloadState.value.copyWith(
        isDownloading: false,
        progress: succeeded ? 1.0 : 0,
        error: succeeded ? null : lastError,
        clearError: succeeded,
      );
    }
  }

  static Future<bool> downloadAndInstall(
    AppReleaseInfo release, {
    required void Function(double progress) onProgress,
  }) {
    if (_activeFuture != null) return _activeFuture!;
    _activeFuture = _runBackgroundDownload(release, onProgress: onProgress);
    return _activeFuture!;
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
      for (final rel in [
        'updates/shadowtag_update.apk',
        'updates/shadowtag_update.tag',
        'shadowtag_update.apk',
      ]) {
        final tempFile = File('${Directory.systemTemp.path}/$rel');
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    } catch (_) {}
  }

  /// Clears all cached/temporary files (old APKs, map tiles, audio temp clips)
  /// without touching saved stats, account tokens, or theme preferences.
  static Future<void> clearAllCachedFiles() async {
    try {
      await _channel.invokeMethod<bool>('clearAllCache');
    } catch (_) {}
    await cleanupDownloadedUpdate();
    try {
      final tempDir = Directory.systemTemp;
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list()) {
          final name = entity.path.split('/').last;
          if (name.startsWith('shadowtag_')) {
            await entity.delete(recursive: true);
          }
        }
      }
    } catch (_) {}
  }
}
