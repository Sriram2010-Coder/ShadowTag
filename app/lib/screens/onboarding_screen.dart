import 'package:flutter/material.dart';

import '../config.dart';
import '../services/stats_service.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';
import 'auth_sheet.dart';
import 'home_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _nameCtrl = TextEditingController();
  DateTime? _birthDate;
  int _step = 0; // 0 = Name & Calendar Age, 1 = Sign Up / Log In + Skip
  String? _error;

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  int _computeAge(DateTime dob) {
    final now = DateTime.now();
    var age = now.year - dob.year;
    if (now.month < dob.month ||
        (now.month == dob.month && now.day < dob.day)) {
      age--;
    }
    return age.clamp(1, 120);
  }

  Future<void> _pickCalendarBirthDate() async {
    final now = DateTime.now();
    final safeLast = DateTime(now.year, now.month, now.day);
    final rawInitial = _birthDate ?? DateTime(now.year - 18, now.month, now.day);
    final initial = rawInitial.isAfter(safeLast) ? safeLast : rawInitial;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1935, 1, 1),
      lastDate: safeLast,
      helpText: 'SELECT YOUR BIRTHDAY',
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      builder: (ctx, child) {
        return Theme(
          data: Theme.of(ctx).copyWith(
            colorScheme: (ShadowTheme.isLight
                    ? const ColorScheme.light()
                    : const ColorScheme.dark())
                .copyWith(
              primary: ShadowTheme.signalRed,
              onPrimary: ShadowTheme.onAccent,
              surface: ShadowTheme.surface,
              onSurface: ShadowTheme.textPrimary,
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: ShadowTheme.surface,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && mounted) {
      setState(() {
        _birthDate = picked;
        _error = null;
      });
    }
  }

  Future<void> _continueFromProfile() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter your player name.');
      return;
    }
    if (_birthDate == null) {
      setState(() => _error = 'Pick your birthday on the calendar.');
      return;
    }
    final age = _computeAge(_birthDate!);
    if (age < 13) {
      setState(
        () => _error = 'ShadowTag requires players to be at least 13 years old.',
      );
      return;
    }
    await StatsService.saveOnboardingProfile(
      nickname: name,
      birthDate: _birthDate!,
      age: age,
    );
    if (!mounted) return;
    setState(() {
      _error = null;
      _step = 1;
    });
  }

  Future<void> _finishToHome() async {
    await StatsService.setOnboardingComplete(true);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
          child: child,
        ),
      ),
    );
  }

  Future<void> _openAuthModal() async {
    final nick =
        _nameCtrl.text.trim().isEmpty ? 'Shadow' : _nameCtrl.text.trim();
    final signedIn = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => AuthSheet(initialNickname: nick),
    );
    if (signedIn == true && mounted) {
      await _finishToHome();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dob = _birthDate;
    final age = dob != null ? _computeAge(dob) : null;
    final formattedDob = dob == null
        ? 'Tap calendar to pick birthday'
        : '${_months[dob.month - 1]} ${dob.day}, ${dob.year}';

    return Scaffold(
      backgroundColor: ShadowTheme.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Progress + Skip
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: _step == 0 ? 0.5 : 1.0,
                        minHeight: 5,
                        backgroundColor: ShadowTheme.surfaceElevated,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          ShadowTheme.signalRed,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (_step == 1)
                    TextButton(
                      onPressed: _finishToHome,
                      child: Text(
                        'Skip',
                        style: ShadowTheme.buttonFont(
                          size: 14,
                          color: ShadowTheme.textSecondary,
                        ),
                      ),
                    )
                  else
                    Text(
                      '1 / 2',
                      style: ShadowTheme.monoFont(
                        size: 12,
                        color: ShadowTheme.textSecondary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),

              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _step == 0
                      ? _buildProfileStep(formattedDob, age)
                      : _buildAccountStep(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileStep(String formattedDob, int? age) {
    return SingleChildScrollView(
      key: const ValueKey('step-profile'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'WHO ARE\nYOU?',
            style: ShadowTheme.heroFont(size: 38, letterSpacing: -1.2),
          ),
          const SizedBox(height: 8),
          Text(
            'Set your player name and age before hitting the streets.',
            style: ShadowTheme.bodyFont(size: 14.5),
          ),
          const SizedBox(height: 26),

          Text(
            'PLAYER NAME',
            style: ShadowTheme.badgeFont(
              size: 10.5,
              color: ShadowTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nameCtrl,
            maxLength: 20,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              hintText: 'Enter your nickname',
              counterText: '',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 22),

          Text(
            'BIRTHDAY (CALENDAR)',
            style: ShadowTheme.badgeFont(
              size: 10.5,
              color: ShadowTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: _pickCalendarBirthDate,
            borderRadius: BorderRadius.circular(18),
            child: TacticalPanel(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: ShadowTheme.signalRedSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.calendar_month_rounded,
                      color: ShadowTheme.signalRed,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formattedDob,
                          style: ShadowTheme.bodyFont(
                            size: 15,
                            weight: FontWeight.w700,
                            color: _birthDate == null
                                ? ShadowTheme.textSecondary
                                : ShadowTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Opens calendar picker',
                          style: ShadowTheme.bodyFont(size: 12),
                        ),
                      ],
                    ),
                  ),
                  if (age != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: ShadowTheme.signalRed,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$age YRS',
                        style: ShadowTheme.monoFont(
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      color: ShadowTheme.textSecondary,
                    ),
                ],
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: TextStyle(
                color: ShadowTheme.hunterAccent,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 28),
          ElevatedButton(
            onPressed: _continueFromProfile,
            child: const Text('Continue'),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => UpdateService.openReleasePage(privacyPolicyUrl),
            child: Text(
              'Players must be 13+ · Read Privacy Policy',
              textAlign: TextAlign.center,
              style: ShadowTheme.bodyFont(
                size: 12,
                color: ShadowTheme.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountStep() {
    final name =
        _nameCtrl.text.trim().isEmpty ? 'Shadow' : _nameCtrl.text.trim();
    return Column(
      key: const ValueKey('step-account'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'READY,\n${name.toUpperCase()}.',
          style: ShadowTheme.heroFont(size: 36, letterSpacing: -1.1),
        ),
        const SizedBox(height: 10),
        Text(
          'Sign up or log in to sync your wins across devices — or skip and play immediately.',
          style: ShadowTheme.bodyFont(size: 14.5),
        ),
        const SizedBox(height: 28),
        TacticalPanel(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.shield_outlined,
                color: ShadowTheme.signalRed,
                size: 36,
              ),
              const SizedBox(height: 12),
              Text(
                'Save Stats & Recovery Key',
                textAlign: TextAlign.center,
                style: ShadowTheme.bodyFont(
                  size: 16,
                  weight: FontWeight.w800,
                  color: ShadowTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Optional account with a backup recovery key so you never lose progress.',
                textAlign: TextAlign.center,
                style: ShadowTheme.bodyFont(size: 13),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: _openAuthModal,
                child: const Text('Sign Up / Log In'),
              ),
            ],
          ),
        ),
        const Spacer(),
        OutlinedButton(
          onPressed: _finishToHome,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 16),
            side: BorderSide(color: ShadowTheme.borderBright),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: Text(
            'Skip for now',
            style: ShadowTheme.buttonFont(
              size: 15,
              color: ShadowTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
