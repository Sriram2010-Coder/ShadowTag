import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../services/auth_service.dart';
import '../services/fitness_integration_service.dart';
import '../services/stats_service.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/micro_interactions.dart';
import '../widgets/update_sheet.dart';
import 'auth_sheet.dart';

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
  AuthAccount? _account;
  String _nickname = 'Shadow';
  String _activeLogoId = '13';
  int _secretTapCount = 0;
  static const _iconChannel = MethodChannel('com.shadowtag.app/icon');

  @override
  void initState() {
    super.initState();
    _load();
    StatsService.getLogoId().then((id) {
      if (mounted) setState(() => _activeLogoId = id);
    });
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
    final account = await AuthService.loadSession();
    final prefs = await SharedPreferences.getInstance();
    final nick = (prefs.getString('shadowtag_nickname') ?? '').trim();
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
      _account = account;
      _nickname = nick.isEmpty ? 'Shadow' : nick;
    });
  }

  Future<void> _openAuthSheet({
    bool startInReset = false,
    String? prefillEmail,
  }) async {
    HapticFeedback.selectionClick();
    final signedIn = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => AuthSheet(
        initialNickname: _nickname,
        startInReset: startInReset,
        prefillEmail: prefillEmail,
      ),
    );
    if (signedIn == true) {
      await _load();
    }
  }

  Future<void> _openChangePasswordDialog() async {
    final account = _account;
    if (account == null) return;
    final currentCtrl = TextEditingController();
    final nextCtrl = TextEditingController();
    String? dialogError;
    bool saving = false;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: ShadowTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: ShadowTheme.border),
          ),
          title: const Text('Change Password'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: currentCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  hintText: 'Current password',
                  prefixIcon: Icon(Icons.lock_outline_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nextCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  hintText: 'New password (min 6 chars)',
                  prefixIcon: Icon(Icons.lock_reset_rounded),
                ),
              ),
              if (dialogError != null) ...[
                const SizedBox(height: 8),
                Text(
                  dialogError!,
                  style: TextStyle(
                    color: ShadowTheme.hunterAccent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.of(ctx).pop('forgot_otp'),
                  child: const Text(
                    'Forgot current password? Reset with code',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      final res = await AuthService.changePassword(
                        currentPassword: currentCtrl.text,
                        newPassword: nextCtrl.text,
                      );
                      if (!ctx.mounted) return;
                      if (res.ok) {
                        Navigator.of(ctx).pop('changed');
                      } else {
                        setDialogState(() {
                          saving = false;
                          dialogError =
                              res.error ?? 'Could not update password.';
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Update'),
            ),
          ],
        ),
      ),
    );

    currentCtrl.dispose();
    nextCtrl.dispose();
    if (!mounted || action == null || action == 'cancel') return;

    if (action == 'forgot_otp') {
      await _openAuthSheet(startInReset: true, prefillEmail: account.email);
      return;
    }

    if (action == 'changed') {
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password updated!')),
      );
    }
  }

  Future<void> _editUsernameDialog() async {
    final ctrl = TextEditingController(text: _nickname);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ShadowTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: ShadowTheme.border),
        ),
        title: const Text('Username'),
        content: TextField(
          controller: ctrl,
          maxLength: 20,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'Enter your username',
            counterText: '',
            prefixIcon: Icon(Icons.person_outline_rounded),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (!mounted || result == null || result.isEmpty) return;
    final saved = await StatsService.saveNickname(result);
    if (!mounted) return;
    setState(() => _nickname = saved);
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
                Tab(text: 'Themes & Logos'),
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
                      'Account & Sync',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ShadowTheme.textSecondary,
                      ),
                    ),
                  ),
                  TacticalPanel(
                    padding: const EdgeInsets.all(16),
                    child: _account == null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 18,
                                    backgroundColor:
                                        ShadowTheme.surfaceElevated,
                                    child: Text(
                                      _nickname.isNotEmpty
                                          ? _nickname.characters.first.toUpperCase()
                                          : '?',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        color: ShadowTheme.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _nickname,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 15,
                                          ),
                                        ),
                                        Text(
                                          'Sign in to sync across devices',
                                          style: ShadowTheme.bodyFont(size: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Edit username',
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                      color: ShadowTheme.textSecondary,
                                    ),
                                    onPressed: _editUsernameDialog,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: ElevatedButton(
                                      onPressed: () => _openAuthSheet(),
                                      style: ElevatedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 11,
                                        ),
                                      ),
                                      child: const Text('Sign In / Sign Up'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    onPressed: () =>
                                        _openAuthSheet(startInReset: true),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: ShadowTheme.textPrimary,
                                      side: BorderSide(
                                        color: ShadowTheme.borderBright,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 11,
                                      ),
                                    ),
                                    child: const Text('Forgot?'),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.verified_user_outlined,
                                    color: ShadowTheme.runnerAccent,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                _nickname,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 15,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            GestureDetector(
                                              onTap: _editUsernameDialog,
                                              child: Icon(
                                                Icons.edit_outlined,
                                                size: 15,
                                                color:
                                                    ShadowTheme.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Text(
                                          'Synced · ${_account!.email}',
                                          overflow: TextOverflow.ellipsis,
                                          style: ShadowTheme.badgeFont(
                                            size: 10,
                                            color: ShadowTheme.runnerAccent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () async {
                                      await AuthService.logout();
                                      await _load();
                                    },
                                    child: Text(
                                      'Sign out',
                                      style: TextStyle(
                                        color: ShadowTheme.signalRed,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: _openChangePasswordDialog,
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 10,
                                        ),
                                        side: BorderSide(
                                          color: ShadowTheme.borderBright,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.lock_reset_rounded,
                                        size: 16,
                                      ),
                                      label: const Text(
                                        'Change Password',
                                        style: TextStyle(fontSize: 12.5),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    onPressed: () async {
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          backgroundColor: ShadowTheme.surface,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            side: BorderSide(
                                              color: ShadowTheme.border,
                                            ),
                                          ),
                                          title: const Text('Delete account?'),
                                          content: Text(
                                            'This permanently removes your account and cloud-synced stats.',
                                            style: TextStyle(
                                              color: ShadowTheme.textSecondary,
                                              height: 1.4,
                                            ),
                                          ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(ctx).pop(false),
                                            child: const Text('Cancel'),
                                          ),
                                          SizedBox(
                                            width: 150,
                                            child: HoldToConfirmButton(
                                              label: 'Hold to Delete',
                                              holdingLabel: 'Deleting…',
                                              onConfirmed: () =>
                                                  Navigator.of(ctx).pop(true),
                                            ),
                                          ),
                                        ],
                                        ),
                                      );
                                      if (confirm != true) return;
                                      final (ok, err) =
                                          await AuthService.deleteAccount();
                                      await _load();
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            ok
                                                ? 'Account and cloud data deleted.'
                                                : (err ??
                                                    'Could not delete account.'),
                                          ),
                                        ),
                                      );
                                    },
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: ShadowTheme.hunterAccent,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      side: BorderSide(
                                        color: ShadowTheme.hunterAccent
                                            .withValues(alpha: 0.45),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Delete',
                                      style: TextStyle(fontSize: 12.5),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 16),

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
                                    ? ShadowTheme.onAccent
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
                    if (!mounted) return;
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
                                  Flexible(
                                    child: Text(
                                      provider.name,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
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
              _buildThemesTab(activeTheme),
            ],
          ),
            ],
          ),
        ),
      ),
    );
  }

  static const _logoOptions = [
    ('13', 'Phantom'),
    ('9', 'Hood'),
    ('10', 'Bolt'),
    ('12', 'Chase'),
    ('3', 'Pulse'),
    ('1', 'Pin'),
    ('2', 'Eclipse S'),
    ('14', 'X-Tag'),
  ];

  Future<void> _selectLogo(String id) async {
    if (_activeLogoId == id) return;
    final prev = _activeLogoId;
    setState(() => _activeLogoId = id);
    var ok = false;
    try {
      final res =
          await _iconChannel.invokeMethod<bool>('setAppIcon', {'logoId': id});
      ok = res ?? false;
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (ok) {
      await StatsService.setLogoId(id);
    } else {
      setState(() => _activeLogoId = prev);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not switch app icon on this device.')),
      );
    }
  }

  Widget _buildThemesTab(AppThemeId activeTheme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: [
        Text(
          'App Logo (${_logoOptions.length})',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: ShadowTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Switch your ShadowTag launcher icon and splash screen logo.',
          style: TextStyle(
            fontSize: 12,
            color: ShadowTheme.textSecondary,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 98,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _logoOptions.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final (id, label) = _logoOptions[index];
              final selected = id == _activeLogoId;
              return GestureDetector(
                onTap: () => _selectLogo(id),
                child: Container(
                  width: 78,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: ShadowTheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: selected
                          ? ShadowTheme.palettes[activeTheme]!.accent
                          : ShadowTheme.borderBright,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          'assets/logos/logo_$id.png',
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? ShadowTheme.palettes[activeTheme]!.accent
                              : ShadowTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 22),
        Text(
          'Themes (${AppThemeId.values.length})',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: ShadowTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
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
                                    id.isCrystalGlass
                                        ? 'CRYSTAL GLASS'
                                        : (id.isGlass
                                            ? 'LIQUID GLASS'
                                            : (p.isLight ? 'LIGHT' : 'DARK')),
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
