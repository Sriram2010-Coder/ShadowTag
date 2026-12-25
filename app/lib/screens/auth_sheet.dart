import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/auth_service.dart';
import '../theme/shadow_theme.dart';

Future<void> showRecoveryCodeDialog(
  BuildContext context, {
  required String code,
  String title = 'Save your recovery key',
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: ShadowTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        title,
        style: ShadowTheme.heroFont(size: 20, letterSpacing: -0.3),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'If you ever forget your password, use this one-time key to reset it.',
            style: ShadowTheme.bodyFont(size: 13),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            decoration: BoxDecoration(
              color: ShadowTheme.bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: ShadowTheme.signalRed.withValues(alpha: 0.45),
              ),
            ),
            child: SelectableText(
              code,
              textAlign: TextAlign.center,
              style: ShadowTheme.monoFont(
                size: 22,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('Recovery key copied.')),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy key'),
          ),
        ],
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('I saved it'),
        ),
      ],
    ),
  );
}

enum _AuthMode { signUp, login, reset }

class AuthSheet extends StatefulWidget {
  final String initialNickname;

  const AuthSheet({super.key, required this.initialNickname});

  @override
  State<AuthSheet> createState() => _AuthSheetState();
}

class _AuthSheetState extends State<AuthSheet> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _recoveryCtrl = TextEditingController();
  late final TextEditingController _nameCtrl;

  _AuthMode _mode = _AuthMode.signUp;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialNickname);
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _recoveryCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final result = switch (_mode) {
      _AuthMode.signUp => await AuthService.signUp(
          email: _emailCtrl.text,
          password: _passwordCtrl.text,
          nickname: _nameCtrl.text,
        ),
      _AuthMode.login => await AuthService.login(
          email: _emailCtrl.text,
          password: _passwordCtrl.text,
        ),
      _AuthMode.reset => await AuthService.resetPassword(
          email: _emailCtrl.text,
          recoveryCode: _recoveryCtrl.text,
          newPassword: _passwordCtrl.text,
        ),
    };

    if (!mounted) return;
    setState(() => _loading = false);

    if (result.ok) {
      if (result.recoveryCode != null && result.recoveryCode!.isNotEmpty) {
        await showRecoveryCodeDialog(
          context,
          code: result.recoveryCode!,
          title: _mode == _AuthMode.reset
              ? 'Password reset · New key'
              : 'Save your recovery key',
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = result.error ?? 'Failed. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      _AuthMode.signUp => 'Create account',
      _AuthMode.login => 'Sign in',
      _AuthMode.reset => 'Reset password',
    };
    final cta = switch (_mode) {
      _AuthMode.signUp => 'Create account',
      _AuthMode.login => 'Sign in',
      _AuthMode.reset => 'Update password',
    };

    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        22,
        22,
        22 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: ShadowTheme.heroFont(size: 24, letterSpacing: -0.5),
            ),
            const SizedBox(height: 4),
            Text(
              _mode == _AuthMode.reset
                  ? 'Enter your email and 8-character recovery key.'
                  : 'Save your stats & access them on any device.',
              style: ShadowTheme.bodyFont(size: 13),
            ),
            const SizedBox(height: 16),
            if (_mode != _AuthMode.reset)
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: ShadowTheme.bg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ShadowTheme.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _ModeToggle(
                        label: 'Sign up',
                        selected: _mode == _AuthMode.signUp,
                        onTap: () => setState(() {
                          _mode = _AuthMode.signUp;
                          _error = null;
                        }),
                      ),
                    ),
                    Expanded(
                      child: _ModeToggle(
                        label: 'Log in',
                        selected: _mode == _AuthMode.login,
                        onTap: () => setState(() {
                          _mode = _AuthMode.login;
                          _error = null;
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            if (_mode == _AuthMode.signUp) ...[
              TextField(
                controller: _nameCtrl,
                maxLength: 20,
                decoration: const InputDecoration(
                  hintText: 'Nickname',
                  counterText: '',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(
                hintText: 'Email',
                prefixIcon: Icon(Icons.mail_outline_rounded),
              ),
            ),
            const SizedBox(height: 10),
            if (_mode == _AuthMode.reset) ...[
              TextField(
                controller: _recoveryCtrl,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                decoration: const InputDecoration(
                  hintText: 'Recovery key (XXXX-XXXX)',
                  prefixIcon: Icon(Icons.key_rounded),
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _passwordCtrl,
              obscureText: true,
              decoration: InputDecoration(
                hintText: _mode == _AuthMode.reset
                    ? 'New password (min 6 chars)'
                    : 'Password (min 6 chars)',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
              ),
            ),
            if (_mode == _AuthMode.login)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() {
                    _mode = _AuthMode.reset;
                    _error = null;
                  }),
                  child: const Text(
                    'Forgot password?',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              )
            else if (_mode == _AuthMode.reset)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() {
                    _mode = _AuthMode.login;
                    _error = null;
                  }),
                  child: const Text(
                    '← Back to Sign in',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: const TextStyle(
                  color: ShadowTheme.hunterAccent,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: _loading ? null : _submit,
              child: _loading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Text(cta),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeToggle extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModeToggle({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? ShadowTheme.signalRed : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: ShadowTheme.buttonFont(
            size: 13.5,
            color: selected ? Colors.white : ShadowTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
