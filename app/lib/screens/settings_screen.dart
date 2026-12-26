import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../services/auth_service.dart';
import '../services/fitness_integration_service.dart';
import '../services/stats_service.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/update_sheet.dart';

class SettingsScreen extends StatefulWidget {
  final int initialTab;

  const SettingsScreen({super.key, this.initialTab = 0});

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
  bool _isPlayStore = false;
  bool _isSignedIn = false;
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
    final isPlay = await UpdateService.isPlayStoreDistribution();
    final session = await AuthService.loadSession();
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
      _isPlayStore = isPlay;
      _isSignedIn = session != null;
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
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await UpdateService.clearAllCachedFiles();
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Cache cleared.')),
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
        SnackBar(
          backgroundColor: ShadowTheme.surfaceElevated,
          content: const Text(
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

    return ValueListenableBuilder<AppThemeId>(
      valueListenable: ShadowTheme.themeNotifier,
      builder: (_, activeTheme, __) => DefaultTabController(
        length: 2,
        initialIndex: widget.initialTab.clamp(0, 1),
        child: Scaffold(
          appBar: AppBar(
            title: const Text(
              'Settings',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'Done',
                  style: TextStyle(
                    color: ShadowTheme.signalRed,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
            bottom: TabBar(
              indicatorColor: ShadowTheme.signalRed,
              indicatorWeight: 2.5,
              labelColor: ShadowTheme.signalRed,
              unselectedLabelColor: ShadowTheme.textSecondary,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
              tabs: [
                const Tab(text: 'General'),
                Tab(text: 'Themes (${AppThemeId.values.length})'),
              ],
            ),
          ),
          body: Stack(
            children: [
              if (activeTheme.isGlass)
                const Positioned.fill(
                  child: IgnorePointer(child: LivingGlassBackdrop()),
                ),
              TabBarView(
            children: [
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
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
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 4),
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Vibration Alerts',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      value: _hapticsEnabled,
                      activeThumbColor: ShadowTheme.onAccent,
                      activeTrackColor: ShadowTheme.signalRed,
                      onChanged: (v) async {
                        await StatsService.setHapticsEnabled(v);
                        if (!mounted) return;
                        setState(() => _hapticsEnabled = v);
                      },
                    ),
                  ),
                  const SizedBox(height: 16),

                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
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
                Divider(color: ShadowTheme.border),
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
                            style: TextStyle(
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
                Divider(color: ShadowTheme.border),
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
                        Text(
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
                        Text(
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
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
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
                if (_isPlayStore)
                  OutlinedButton.icon(
                    onPressed: () => UpdateService.openReleasePage(
                      'https://play.google.com/store/apps/details?id=com.shadowtag.shadowtag',
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ShadowTheme.textPrimary,
                      side: BorderSide(color: ShadowTheme.borderBright),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.shop_rounded, size: 18),
                    label: const Text('Updates via Google Play'),
                  )
                else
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
                        final err = UpdateService.lastCheckError;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              err ?? 'You are on the latest version.',
                            ),
                          ),
                        );
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ShadowTheme.textPrimary,
                      side: BorderSide(color: ShadowTheme.borderBright),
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
                          side: BorderSide(color: ShadowTheme.borderBright),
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
                          side: BorderSide(color: ShadowTheme.borderBright),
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
          const SizedBox(height: 16),

          // Privacy & Account Policy
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              'Privacy & Account',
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
                  onPressed: () =>
                      UpdateService.openReleasePage(privacyPolicyUrl),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ShadowTheme.textPrimary,
                    side: BorderSide(color: ShadowTheme.borderBright),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.privacy_tip_outlined, size: 18),
                  label: const Text('Privacy Policy & Permissions'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    if (!_isSignedIn) {
                      await UpdateService.openReleasePage(accountDeletionUrl);
                      return;
                    }
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: ShadowTheme.surface,
                        title: const Text('Delete account?'),
                        content: const Text(
                          'This permanently deletes your ShadowTag account, email, recovery key, and cloud stats.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: const Text('Cancel'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ShadowTheme.hunterAccent,
                            ),
                            onPressed: () => Navigator.of(ctx).pop(true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (confirm != true) return;
                    final (ok, err) = await AuthService.deleteAccount();
                    await _load();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? 'Account and cloud data deleted.'
                              : (err ?? 'Could not delete account.'),
                        ),
                      ),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _isSignedIn
                        ? ShadowTheme.hunterAccent
                        : ShadowTheme.textPrimary,
                    side: BorderSide(
                      color: _isSignedIn
                          ? ShadowTheme.hunterAccent
                          : ShadowTheme.borderBright,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(
                    _isSignedIn
                        ? 'Delete Account & Cloud Data'
                        : 'Account Deletion Info',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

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
              _buildThemesTab(activeTheme),
            ],
          ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThemesTab(AppThemeId activeTheme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            'Choose how ShadowTag looks across maps, lobbies, and play screens. Changes apply immediately.',
            style: TextStyle(
              fontSize: 13,
              color: ShadowTheme.textSecondary,
              height: 1.35,
            ),
          ),
        ),
        ...AppThemeId.values.map((id) {
          final p = ShadowTheme.palettes[id]!;
          final selected = id == activeTheme;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: p.surface,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () async {
                  if (ShadowTheme.themeNotifier.value == id) return;
                  ShadowTheme.themeNotifier.value = id;
                  await StatsService.setThemeId(id.wire);
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: selected ? p.accent : p.borderBright,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      // Mini palette swatch preview
                      Container(
                        width: 58,
                        height: 58,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: p.playCanvasBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.border),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _swatchDot(p.bg),
                                _swatchDot(p.surface),
                              ],
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _swatchDot(p.accent),
                                _swatchDot(p.runnerAccent),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    id.name,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.accent.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    id.isGlass
                                        ? 'LIQUID GLASS'
                                        : (p.isLight ? 'LIGHT' : 'DARK'),
                                    style: ShadowTheme.badgeFont(
                                      size: 9,
                                      letterSpacing: 0.8,
                                      color: p.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              id.tagline,
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textSecondary,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: selected ? p.accent : p.textSecondary,
                        size: 24,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _swatchDot(Color color) {
    return Container(
      width: 19,
      height: 19,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.8,
        ),
      ),
    );
  }
}
