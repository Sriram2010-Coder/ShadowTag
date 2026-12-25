/// Central configuration for the ShadowTag Cloudflare Worker backend.
///
/// After deploying `/worker` with `npx wrangler deploy`, paste your
/// `wss://<your-worker-name>.<your-subdomain>.workers.dev` URL below.
const String defaultWorkerWsUrl =
    'wss://shadowtag-worker.sriramlekha378.workers.dev';

/// Bump this number whenever an app update should migrate, reset, or wipe stored data.
const int appStorageVersion = 1;

/// Display version label.
const String appVersionLabel = 'v1.0.10';

/// GitHub repository slug used for in-app release update checks.
const String githubRepoSlug = 'Sriram2010-Coder/ShadowTag';

/// HTTP base URL derived from the WebSocket URL for account & stats sync.
String get workerHttpBaseUrl {
  final trimmed = defaultWorkerWsUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.startsWith('wss://')) {
    return trimmed.replaceFirst('wss://', 'https://');
  }
  if (trimmed.startsWith('ws://')) {
    return trimmed.replaceFirst('ws://', 'http://');
  }
  return trimmed;
}

/// Builds the WebSocket URI for a 6-letter room code.
Uri buildRoomWebSocketUri(String baseUrl, String roomCode) {
  final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final normalized = trimmed.startsWith('http://')
      ? trimmed.replaceFirst('http://', 'ws://')
      : trimmed.startsWith('https://')
          ? trimmed.replaceFirst('https://', 'wss://')
          : trimmed;
  return Uri.parse('$normalized/room/${roomCode.toUpperCase()}/ws');
}
