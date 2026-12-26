/// Central configuration for the ShadowTag Cloudflare Worker backend.
///
/// After deploying `/worker` with `npx wrangler deploy`, paste your
/// `wss://<your-worker-name>.<your-subdomain>.workers.dev` URL below.
const String defaultWorkerWsUrl =
    'wss://shadowtag-worker.sriramlekha378.workers.dev';

/// Bump this number whenever an app update should migrate, reset, or wipe stored data.
const int appStorageVersion = 2;

/// Display version label.
const String appVersionLabel = 'v3.0.0⚙️';

/// GitHub repository slug used for in-app release update checks.
const String githubRepoSlug = 'Sriram2010-Coder/ShadowTag';

/// HTTP base URL derived from the WebSocket URL for account & stats sync.
String get workerHttpBaseUrl {
  final trimmed = defaultWorkerWsUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('wss://')) {
    return 'https://${trimmed.substring(6)}';
  }
  if (lower.startsWith('ws://')) {
    return 'http://${trimmed.substring(5)}';
  }
  return trimmed;
}

/// Builds the WebSocket URI for a 6-digit room code.
Uri buildRoomWebSocketUri(String baseUrl, String roomCode) {
  final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final lower = trimmed.toLowerCase();
  final String normalized;
  if (lower.startsWith('http://')) {
    normalized = 'ws://${trimmed.substring(7)}';
  } else if (lower.startsWith('https://')) {
    normalized = 'wss://${trimmed.substring(8)}';
  } else {
    normalized = trimmed;
  }
  final safeCode = Uri.encodeComponent(roomCode.trim().toUpperCase());
  return Uri.parse('$normalized/room/$safeCode/ws');
}
