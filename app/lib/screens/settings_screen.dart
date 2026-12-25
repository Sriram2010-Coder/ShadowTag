import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../services/fitness_integration_service.dart';
import '../services/stats_service.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/update_sheet.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _displayChannel = MethodChannel('com.shadowtag.app/display');

  bool _hapticsEnabled = true;
  int _refreshRateHz = 120;
  List<int> _supportedRefreshRates = const [60, 120];
  bool _fitnessUnlocked = false;
  bool _fitnessEnabled = false;
  bool _hcPermGranted = false;
  Set<String> _connectedFitnessApps = {};
  Map<String, bool> _installedFitnessApps = {};
  AgentStats _stats = const AgentStats();
  int _secretTapCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final haptics = await StatsService.isHapticsEnabled();
    final hz = await StatsService.getRefreshRateHz();
    var supportedRates = const [60, 120];
    try {
      final rawRates =
          await _displayChannel.invokeMethod<List<dynamic>>('getSupportedRefreshRates');
      if (rawRates != null && rawRates.isNotEmpty) {
        supportedRates = rawRates.map((e) => (e as num).toInt()).toList();
      }
    } catch (_) {}
    final unlocked = await StatsService.isFitnessUnlocked();
    final enabled = await StatsService.isFitnessEnabled();
    final connected = await FitnessIntegrationService.getConnectedIds();
    final hcGranted =
        await FitnessIntegrationService.hasHealthConnectPermissions();
    final installed = <String, bool>{};
    for (final p in FitnessAppProvider.values) {
      installed[p.id] = await FitnessIntegrationService.isInstalled(p);
    }
    final stats = await StatsService.load();
    if (!mounted) return;
    setState(() {
      _hapticsEnabled = haptics;
      _refreshRateHz = hz;
      _supportedRefreshRates = supportedRates;
      _fitnessUnlocked = unlocked;
      _fitnessEnabled = enabled;
      _hcPermGranted = hcGranted;
      _connectedFitnessApps = connected;
      _installedFitnessApps = installed;
      _stats = stats;
    });
  }

  Future<void> _setRefreshRate(int hz) async {
    setState(() => _refreshRateHz = hz);
    await StatsService.setRefreshRateHz(hz);
    try {
      await _displayChannel.invokeMethod<bool>('setRefreshRate', {'hz': hz});
    } catch (_) {}
  }

  Future<void> _clearCache() async {
    var removed = 0;
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await UpdateService.cleanupDownloadedUpdate();
      final tempDir = Directory.systemTemp;
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list()) {
          final name = entity.path.split('/').last;
          if (name.startsWith('shadowtag_') &&
              !name.startsWith('shadowtag_ptt_') &&
              !name.startsWith('shadowtag_rx_') &&
              entity is File) {
            await entity.delete();
            removed++;
          }
        }
      }
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed > 0 ? 'Cache cleared ($removed temp files).' : 'Cache cleared.',
        ),
      ),
    );
  }

  Future<void> _handleSecretTap() async {
    if (_fitnessUnlocked) return;
    final next = _secretTapCount + 1;
    setState(() => _secretTapCount = next);
    if (next >= 5) {
      await StatsService.unlockFitness();
      if (!mounted) return;
      setState(() {
        _fitnessUnlocked = true;
        _fitnessEnabled = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: ShadowTheme.surfaceElevated,
          content: Text(
            'ENDURANCE PROTOCOL UNLOCKED',
            style: TextStyle(
              color: ShadowTheme.fitnessLime,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      );
    } else if (next >= 2) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 900),
            content: Text('${5 - next} more taps...'),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final km = (_stats.totalDistanceMeters / 1000).toStringAsFixed(2);
    final kcal = _stats.totalCalories.round();

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'Done',
              style: TextStyle(
                color: ShadowTheme.signalRed,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              'Alerts',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ShadowTheme.textSecondary,
              ),
            ),
          ),
          TacticalPanel(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Vibration Alerts',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              value: _hapticsEnabled,
              activeThumbColor: Colors.white,
              activeTrackColor: ShadowTheme.signalRed,
              onChanged: (v) async {
                await StatsService.setHapticsEnabled(v);
                setState(() => _hapticsEnabled = v);
              },
            ),
          ),
          const SizedBox(height: 16),

          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              'Display & Refresh Rate',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ShadowTheme.textSecondary,
              ),
            ),
          ),
          TacticalPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Frame rate',
                      style: ShadowTheme.bodyFont(
                        size: 14,
                        weight: FontWeight.w700,
                        color: ShadowTheme.textPrimary,
                      ),
                    ),
                    Text(
                      _refreshRateHz <= 0
                          ? 'Adaptive (VRR)'
                          : '$_refreshRateHz Hz',
                      style: ShadowTheme.monoFont(
                        size: 13,
                        color: ShadowTheme.signalRed,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _refreshRateHz <= 0
                      ? 'Automatically scales refresh rate for smoothness & battery'
                      : 'Locked to $_refreshRateHz Hz on supported screens',
                  style: ShadowTheme.bodyFont(
                    size: 12,
                    color: ShadowTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final option in [0, ..._supportedRefreshRates]) ...[
                      if (option != 0) const SizedBox(width: 6),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _setRefreshRate(option),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _refreshRateHz == option
                                  ? ShadowTheme.signalRed
                                  : ShadowTheme.surfaceElevated,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _refreshRateHz == option
                                    ? ShadowTheme.signalRed
                                    : ShadowTheme.border,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              option == 0 ? 'Auto' : '$option Hz',
                              style: ShadowTheme.monoFont(
                                size: 12,
                                color: _refreshRateHz == option
                                    ? Colors.white
                                    : ShadowTheme.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              'Fitness Apps · Distance & Calories',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ShadowTheme.fitnessLime,
              ),
            ),
          ),
          TacticalPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Track Km & Calories (All Players)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Shows live km run & calories burnt for every player.',
                    style: ShadowTheme.bodyFont(size: 11.5),
                  ),
                  value: _fitnessEnabled,
                  activeThumbColor: Colors.black,
                  activeTrackColor: ShadowTheme.fitnessLime,
                  onChanged: (v) async {
                    if (v) await StatsService.unlockFitness();
                    await StatsService.setFitnessEnabled(v);
                    setState(() {
                      _fitnessUnlocked = v || _fitnessUnlocked;
                      _fitnessEnabled = v;
                    });
                  },
                ),
                const Divider(color: ShadowTheme.border),
                for (final provider in FitnessAppProvider.values) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: ShadowTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            provider == FitnessAppProvider.healthConnect
                                ? Icons.favorite_rounded
                                : Icons.bolt_rounded,
                            size: 20,
                            color: _connectedFitnessApps.contains(provider.id)
                                ? ShadowTheme.fitnessLime
                                : ShadowTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    provider.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  if (provider ==
                                          FitnessAppProvider.healthConnect &&
                                      _hcPermGranted)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ShadowTheme.fitnessLime
                                            .withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'Synced',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: ShadowTheme.fitnessLime,
                                        ),
                                      ),
                                    )
                                  else if (_installedFitnessApps[provider.id] ==
                                      true)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ShadowTheme.fitnessLime
                                            .withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'Installed',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: ShadowTheme.fitnessLime,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              Text(
                                provider.subtitle,
                                style: ShadowTheme.bodyFont(size: 11.5),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              FitnessIntegrationService.openApp(provider),
                          child: Text(
                            _installedFitnessApps[provider.id] == true
                                ? 'Open'
                                : 'Get',
                            style: const TextStyle(
                              color: ShadowTheme.signalRed,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Switch(
                          value: _connectedFitnessApps.contains(provider.id),
                          activeThumbColor: Colors.black,
                          activeTrackColor: ShadowTheme.fitnessLime,
                          onChanged: (v) async {
                            await FitnessIntegrationService.setConnected(
                              provider,
                              v,
                            );
                            final next =
                                await FitnessIntegrationService.getConnectedIds();
                            final hcOk = await FitnessIntegrationService
                                .hasHealthConnectPermissions();
                            if (!mounted) return;
                            setState(() {
                              _connectedFitnessApps = next;
                              _hcPermGranted = hcOk;
                              if (v) {
                                _fitnessUnlocked = true;
                                _fitnessEnabled = true;
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                const Divider(color: ShadowTheme.border),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Column(
                      children: [
                        Text(
                          '$km km',
                          style: ShadowTheme.monoFont(
                            size: 20,
                            color: ShadowTheme.fitnessLime,
                          ),
                        ),
                        const Text(
                          'DISTANCE',
                          style: TextStyle(
                            fontSize: 10,
                            color: ShadowTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        Text(
                          '$kcal kcal',
                          style: ShadowTheme.monoFont(
                            size: 20,
                            color: ShadowTheme.warningAmber,
                          ),
                        ),
                        const Text(
                          'CALORIES',
                          style: TextStyle(
                            fontSize: 10,
                            color: ShadowTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Storage & Update Migration Policy
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              'Storage & Updates',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ShadowTheme.textSecondary,
              ),
            ),
          ),
          TacticalPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Checking for updates…')),
                    );
                    final release = await UpdateService.checkForUpdate();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    if (release != null) {
                      await showUpdateNotificationSheet(context, release);
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('You are on the latest version.'),
                        ),
                      );
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: ShadowTheme.borderBright),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.system_update_rounded, size: 18),
                  label: const Text('Check for Updates'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              backgroundColor: ShadowTheme.surface,
                              title: const Text('Reset stats?'),
                              content: const Text(
                                'This clears all local matches, wins, distance, and calories.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(false),
                                  child: const Text('Cancel'),
                                ),
                                ElevatedButton(
                                  onPressed: () => Navigator.of(ctx).pop(true),
                                  child: const Text('Reset'),
                                ),
                              ],
                            ),
                          );
                          if (confirm != true) return;
                          await StatsService.resetStats();
                          await _load();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Stats cleared.')),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: ShadowTheme.textPrimary,
                          side: const BorderSide(color: ShadowTheme.borderBright),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('Reset Stats'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _clearCache,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: ShadowTheme.textPrimary,
                          side: const BorderSide(color: ShadowTheme.borderBright),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.cleaning_services_rounded, size: 18),
                        label: const Text('Clear Cache'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 36),

          // Hidden 5-tap Endurance trigger
          GestureDetector(
            onTap: _handleSecretTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _fitnessUnlocked
                    ? 'SHADOWTAG $appVersionLabel · ENDURANCE ACTIVE'
                    : 'SHADOWTAG $appVersionLabel',
                textAlign: TextAlign.center,
                style: ShadowTheme.badgeFont(
                  size: 11,
                  letterSpacing: 1.4,
                  color: ShadowTheme.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
