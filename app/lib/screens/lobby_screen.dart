import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/game_models.dart';
import '../services/game_engine.dart';
import '../theme/shadow_theme.dart';
import 'custom_zone_editor_screen.dart';
import 'match_map_screen.dart';

class LobbyScreen extends StatefulWidget {
  final GameSessionController controller;
  final bool lockRandomMode;

  const LobbyScreen({
    super.key,
    required this.controller,
    this.lockRandomMode = false,
  });

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> {
  String _preset = 'Standard';
  bool _navigatedToMatch = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onStateChanged);
    _centerZoneOnCurrentGpsIfHost();
  }

  Future<void> _centerZoneOnCurrentGpsIfHost() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition();
      final state = widget.controller.state;
      if (state != null && state.self.isHost) {
        await widget.controller.updateConfig(
          state.config.copyWith(
            zoneCenter: GeoPoint(lat: pos.latitude, lng: pos.longitude),
          ),
        );
      }
    } catch (_) {
      // Fallback to default zone center.
    }
  }

  void _onStateChanged() {
    final state = widget.controller.state;
    if (!mounted || state == null) return;
    if (!_navigatedToMatch &&
        (state.phase == RoomPhase.headStart ||
            state.phase == RoomPhase.active)) {
      _navigatedToMatch = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => MatchMapScreen(
            controller: widget.controller,
            revealModeBanner:
                widget.lockRandomMode || state.config.isRandomMode,
          ),
        ),
      );
    }
  }

  void _applyPreset(MatchConfig cfg, String name) {
    setState(() => _preset = name);
    if (name == 'Quick') {
      widget.controller.updateConfig(
        cfg.copyWith(
          matchDurationLimitSeconds: 600,
          headStartSeconds: 30,
          pingIntervalSeconds: 30,
          initialZoneRadiusMeters: 250,
        ),
      );
    } else if (name == 'Big park') {
      widget.controller.updateConfig(
        cfg.copyWith(
          matchDurationLimitSeconds: 2700,
          headStartSeconds: 180,
          pingIntervalSeconds: 120,
          initialZoneRadiusMeters: 1200,
        ),
      );
    } else {
      widget.controller.updateConfig(
        cfg.copyWith(
          matchDurationLimitSeconds: 1800,
          headStartSeconds: 120,
          pingIntervalSeconds: 60,
          initialZoneRadiusMeters: 500,
        ),
      );
    }
  }

  static const _roundPresets = [300, 600, 900, 1200, 1800, 2700, 3600];

  String _formatDurationLabel(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final mins = seconds ~/ 60;
    final rem = seconds % 60;
    return rem == 0 ? '$mins min' : '${mins}m ${rem}s';
  }

  int _stepPreset(List<int> presets, int current, int dir) {
    if (dir > 0) {
      for (final p in presets) {
        if (p > current) return p;
      }
      return presets.last;
    } else {
      for (final p in presets.reversed) {
        if (p < current) return p;
      }
      return presets.first;
    }
  }

  String _formatAcross(double radiusMeters) {
    final diam = radiusMeters * 2;
    if (diam >= 1000) return '${(diam / 1000).toStringAsFixed(1)} km across';
    return '${diam.round()}m across';
  }

  String _autoShrinkSummary(MatchConfig cfg) {
    final activeSec =
        (cfg.matchDurationLimitSeconds - cfg.headStartSeconds).clamp(60, 3600);
    final reserveSec = (activeSec * 0.15).floor().clamp(0, 300);
    final shrinkSec = (activeSec - reserveSec).clamp(30, 3600);
    final finalAcross = _formatAcross(cfg.minZoneRadiusMeters);
    return '${_formatAcross(cfg.initialZoneRadiusMeters)} · Shrinks to $finalAcross over ${_formatDurationLabel(shrinkSec)}';
  }

  void _showTacticalItemsHelp() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tactical items',
              style: ShadowTheme.heroFont(size: 22),
            ),
            const SizedBox(height: 14),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.visibility_off_rounded,
                color: ShadowTheme.tacticalViolet,
              ),
              title: Text(
                'Ghost Cloak (Runner)',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text('Hides you from the next radar ping.'),
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.add_location_alt_rounded,
                color: ShadowTheme.warningAmber,
              ),
              title: Text(
                'Decoy Ping (Runner)',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text('Drops a fake ping at your spot to trick Hunters.'),
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.radar_rounded,
                color: ShadowTheme.signalRed,
              ),
              title: Text(
                'Pulse Scan (Hunter)',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text('Forces an instant ping of all Runners right now.'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openFullScreenZoneEditor(
    MatchConfig cfg, {
    required bool isHost,
  }) async {
    final result = await Navigator.of(context).push<ZoneEditResult>(
      MaterialPageRoute<ZoneEditResult>(
        fullscreenDialog: true,
        builder: (_) => CustomZoneEditorScreen(
          initialCenter: cfg.zoneCenter,
          initialRadiusMeters: cfg.initialZoneRadiusMeters,
          initialPolygon: cfg.customPolygon,
          readOnly: !isHost,
        ),
      ),
    );
    if (result != null && isHost) {
      await widget.controller.updateConfig(
        cfg.copyWith(
          zoneCenter: result.center,
          initialZoneRadiusMeters: result.radiusMeters,
          customPolygon: result.customPolygon,
        ),
      );
    }
  }

  Future<void> _pickModeSheet(MatchConfig cfg) async {
    final chosen = await showModalBottomSheet<GameMode>(
      context: context,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Game mode',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),
            for (final mode in GameMode.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  mode.label,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  mode.tagline,
                  style: const TextStyle(color: ShadowTheme.textSecondary),
                ),
                trailing: mode == cfg.mode
                    ? const Icon(
                        Icons.check_circle_rounded,
                        color: ShadowTheme.signalRed,
                      )
                    : null,
                onTap: () => Navigator.of(ctx).pop(mode),
              ),
          ],
        ),
      ),
    );
    if (chosen != null) {
      await widget.controller.updateConfig(cfg.copyWith(mode: chosen));
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onStateChanged);
    if (!_navigatedToMatch) {
      widget.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        if (state == null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: widget.controller.errorMessage != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.wifi_off_rounded,
                            size: 40,
                            color: ShadowTheme.warningAmber,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            widget.controller.errorMessage!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: ShadowTheme.hunterAccent,
                            ),
                          ),
                          const SizedBox(height: 18),
                          ElevatedButton.icon(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.arrow_back_rounded),
                            label: const Text('Back to Home'),
                          ),
                        ],
                      ),
                    )
                  : const CircularProgressIndicator(
                      color: ShadowTheme.signalRed,
                    ),
            ),
          );
        }

        final isHost = state.self.isHost;
        final cfg = state.config;
        final workerCtrl = widget.controller is WorkerGameController
            ? widget.controller as WorkerGameController
            : null;
        final isOfflineLan = workerCtrl?.isOfflineLan ?? false;

        return Scaffold(
          appBar: AppBar(
            leadingWidth: 108,
            leading: TextButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(
                Icons.chevron_left_rounded,
                color: ShadowTheme.signalRed,
              ),
              label: const Text(
                'Back',
                softWrap: false,
                overflow: TextOverflow.visible,
                style: TextStyle(
                  color: ShadowTheme.signalRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            title: const Text(
              'Lobby',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              child: isHost
                  ? Builder(
                      builder: (_) {
                        final count = state.players.length;
                        final canStart = count >= 3;
                        final missing = 3 - count;
                        return ElevatedButton(
                          onPressed:
                              canStart ? widget.controller.startMatch : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: ShadowTheme.signalRed,
                            disabledBackgroundColor:
                                ShadowTheme.surfaceElevated,
                            foregroundColor: Colors.white,
                            disabledForegroundColor: ShadowTheme.textSecondary,
                            padding: const EdgeInsets.symmetric(vertical: 17),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: Text(
                            canStart
                                ? 'Start game'
                                : 'Need $missing more player${missing == 1 ? '' : 's'} (min 3)',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        );
                      },
                    )
                  : const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Waiting for host...',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: ShadowTheme.textSecondary),
                      ),
                    ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            children: [
              // Scram-style Game Code Card
              TacticalPanel(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Game code',
                          style: TextStyle(
                            color: ShadowTheme.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        InkWell(
                          onTap: () {
                            Clipboard.setData(
                              ClipboardData(text: state.roomCode),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Copied ${state.roomCode}'),
                              ),
                            );
                          },
                          child: const Text(
                            'Copy',
                            style: TextStyle(
                              color: ShadowTheme.signalRed,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          state.roomCode,
                          style: ShadowTheme.monoFont(
                            size: 36,
                            letterSpacing: 3,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isOfflineLan) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: ShadowTheme.runnerAccent
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'Offline LAN',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: ShadowTheme.runnerAccent,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: ShadowTheme.signalRedSoft,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                isHost ? 'Hosting' : 'Joined',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ShadowTheme.signalRed,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (isOfflineLan) ...[
                      const SizedBox(height: 12),
                      const Divider(color: ShadowTheme.border, height: 1),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Icon(
                            Icons.wifi_tethering_rounded,
                            size: 18,
                            color: ShadowTheme.runnerAccent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  workerCtrl?.lanEndpointLabel ?? 'Local Hotspot',
                                  style: ShadowTheme.monoFont(size: 13),
                                ),
                                const Text(
                                  'Share hotspot or Wi-Fi — no internet needed',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: ShadowTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (workerCtrl?.lanJoinUri != null)
                            TextButton.icon(
                              onPressed: () {
                                showDialog<void>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    backgroundColor: ShadowTheme.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                      side: const BorderSide(
                                        color: ShadowTheme.border,
                                      ),
                                    ),
                                    title: const Text(
                                      'Scan to join offline',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(14),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(18),
                                          ),
                                          child: QrImageView(
                                            data: workerCtrl!.lanJoinUri!,
                                            size: 210,
                                            backgroundColor: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          'Code ${state.roomCode} · ${workerCtrl.lanEndpointLabel ?? ''}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: ShadowTheme.textSecondary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(),
                                        child: const Text('Close'),
                                      ),
                                    ],
                                  ),
                                );
                              },
                              icon: const Icon(
                                Icons.qr_code_2_rounded,
                                size: 18,
                              ),
                              label: const Text('Join QR'),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // GAME MODE card
              TacticalPanel(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ShadowTheme.signalRedSoft,
                        border: Border.all(
                          color: ShadowTheme.signalRed,
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        (widget.lockRandomMode || cfg.isRandomMode)
                            ? Icons.casino_outlined
                            : Icons.radar_rounded,
                        color: ShadowTheme.signalRed,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'GAME MODE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.3,
                              color: ShadowTheme.textSecondary,
                            ),
                          ),
                          Text(
                            (widget.lockRandomMode || cfg.isRandomMode)
                                ? 'Random ???'
                                : cfg.mode.label,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            (widget.lockRandomMode || cfg.isRandomMode)
                                ? 'Revealed when the game starts.'
                                : cfg.mode.tagline,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: ShadowTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isHost && !(widget.lockRandomMode || cfg.isRandomMode))
                      TextButton(
                        onPressed: () => _pickModeSheet(cfg),
                        child: const Text(
                          'Change',
                          style: TextStyle(
                            color: ShadowTheme.signalRed,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // House rules + presets
              Text(
                'House rules',
                style: ShadowTheme.heroFont(size: 22, letterSpacing: -0.4),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: ['Quick', 'Standard', 'Big park'].map((name) {
                  final sel = _preset == name;
                  return ChoiceChip(
                    label: Text(name),
                    selected: sel,
                    selectedColor: ShadowTheme.signalRed,
                    backgroundColor: ShadowTheme.surface,
                    labelStyle: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: sel ? Colors.white : ShadowTheme.textPrimary,
                    ),
                    onSelected: isHost ? (_) => _applyPreset(cfg, name) : null,
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TacticalPanel(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  children: [
                    _RuleStepperRow(
                      label: 'Round length',
                      value: _formatDurationLabel(cfg.matchDurationLimitSeconds),
                      onMinus: isHost &&
                              cfg.matchDurationLimitSeconds >
                                  _roundPresets.first
                          ? () => widget.controller.updateConfig(
                                cfg.copyWith(
                                  matchDurationLimitSeconds: _stepPreset(
                                    _roundPresets,
                                    cfg.matchDurationLimitSeconds,
                                    -1,
                                  ),
                                ),
                              )
                          : null,
                      onPlus: isHost &&
                              cfg.matchDurationLimitSeconds <
                                  _roundPresets.last
                          ? () => widget.controller.updateConfig(
                                cfg.copyWith(
                                  matchDurationLimitSeconds: _stepPreset(
                                    _roundPresets,
                                    cfg.matchDurationLimitSeconds,
                                    1,
                                  ),
                                ),
                              )
                          : null,
                    ),
                    const Divider(color: ShadowTheme.border, height: 1),
                    _RuleStepperRow(
                      label: 'Head start',
                      value: _formatDurationLabel(cfg.headStartSeconds),
                      onMinus: isHost && cfg.headStartSeconds > 15
                          ? () => widget.controller.updateConfig(
                                cfg.copyWith(
                                  headStartSeconds: cfg.headStartSeconds - 15,
                                ),
                              )
                          : null,
                      onPlus: isHost && cfg.headStartSeconds < 300
                          ? () => widget.controller.updateConfig(
                                cfg.copyWith(
                                  headStartSeconds: cfg.headStartSeconds + 15,
                                ),
                              )
                          : null,
                    ),
                    const Divider(color: ShadowTheme.border, height: 1),
                    _RuleStepperRow(
                      label: 'Pings',
                      value: 'Every ${_formatDurationLabel(cfg.pingIntervalSeconds)}',
                      onMinus: isHost && cfg.pingIntervalSeconds > 15
                          ? () => widget.controller.updateConfig(
                                cfg.copyWith(
                                  pingIntervalSeconds:
                                      cfg.pingIntervalSeconds - 15,
                                ),
                              )
                          : null,
                      onPlus: isHost && cfg.pingIntervalSeconds < 180
                          ? () => widget.controller.updateConfig(
                                cfg.copyWith(
                                  pingIntervalSeconds:
                                      cfg.pingIntervalSeconds + 15,
                                ),
                              )
                          : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Tactical items toggle + explainer
              TacticalPanel(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Tactical items',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.help_outline_rounded,
                        size: 20,
                        color: ShadowTheme.textSecondary,
                      ),
                      tooltip: 'What are tactical items?',
                      onPressed: _showTacticalItemsHelp,
                    ),
                    Switch(
                      value: cfg.itemsEnabled,
                      activeThumbColor: Colors.white,
                      activeTrackColor: ShadowTheme.signalRed,
                      onChanged: isHost
                          ? (v) => widget.controller.updateConfig(
                                cfg.copyWith(itemsEnabled: v),
                              )
                          : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Compact Play Zone row — tap to edit & finalize full-screen (prevents accidental swipe edits)
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _openFullScreenZoneEditor(cfg, isHost: isHost),
                child: TacticalPanel(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: ShadowTheme.signalRedSoft,
                          border: Border.all(
                            color: ShadowTheme.signalRed,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          cfg.customPolygon.length >= 3
                              ? Icons.polyline_rounded
                              : Icons.adjust_rounded,
                          color: ShadowTheme.signalRed,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'PLAY ZONE',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.3,
                                color: ShadowTheme.textSecondary,
                              ),
                            ),
                            Text(
                              cfg.customPolygon.length >= 3
                                  ? 'Custom shape (${cfg.customPolygon.length} pts)'
                                  : _formatAcross(cfg.initialZoneRadiusMeters),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              _autoShrinkSummary(cfg),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: ShadowTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isHost ? 'Edit' : 'View',
                            style: const TextStyle(
                              color: ShadowTheme.signalRed,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: ShadowTheme.signalRed,
                            size: 20,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Players list
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Players',
                    style: ShadowTheme.heroFont(size: 22, letterSpacing: -0.4),
                  ),
                  Text(
                    () {
                      final total = state.players.length;
                      if (total <= 1) return '1 ready · Random on start';
                      final h = (total / 5).ceil();
                      final r = total - h;
                      return '$total ready · $h ${h == 1 ? "Hunter" : "Hunters"} · $r ${r == 1 ? "Runner" : "Runners"}';
                    }(),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: ShadowTheme.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TacticalPanel(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Column(
                  children: [
                    for (var i = 0; i < state.players.length; i++) ...[
                      if (i > 0)
                        const Divider(color: ShadowTheme.border, height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: ShadowTheme.surfaceElevated,
                          child: Text(
                            state.players[i].nickname.isNotEmpty
                                ? state.players[i].nickname[0].toUpperCase()
                                : '?',
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ),
                        title: Text(
                          state.players[i].nickname,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          state.players[i].id == state.self.id
                              ? (isHost ? 'You · Host' : 'You')
                              : 'Joined',
                          style: TextStyle(
                            color: state.players[i].id == state.self.id
                                ? ShadowTheme.signalRed
                                : ShadowTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: ShadowTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: ShadowTheme.border),
                          ),
                          child: const Text(
                            'Ready',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: ShadowTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RuleStepperRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  const _RuleStepperRow({
    required this.label,
    required this.value,
    this.onMinus,
    this.onPlus,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: ShadowTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: ShadowTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  value,
                  style: ShadowTheme.monoFont(size: 13.5),
                ),
              ),
            ],
          ),
          Container(
            decoration: BoxDecoration(
              color: ShadowTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.remove_rounded, size: 18),
                  onPressed: onMinus,
                ),
                Container(width: 1, height: 18, color: ShadowTheme.border),
                IconButton(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  onPressed: onPlus,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
