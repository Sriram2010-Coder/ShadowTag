import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/shadow_theme.dart';

class AuthSheet extends StatefulWidget {
  final String initialNickname;

  const AuthSheet({super.key, required this.initialNickname});

  @override
  State<AuthSheet> createState() => _AuthSheetState();
}

class _AuthSheetState extends State<AuthSheet> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  late final TextEditingController _nameCtrl;

  bool _isSignUp = true;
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
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final result = _isSignUp
        ? await AuthService.signUp(
            email: _emailCtrl.text,
            password: _passwordCtrl.text,
            nickname: _nameCtrl.text,
          )
        : await AuthService.login(
            email: _emailCtrl.text,
            password: _passwordCtrl.text,
          );

    if (!mounted) return;
    setState(() => _loading = false);

    if (result.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = result.error ?? 'Failed. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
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
              _isSignUp ? 'Create account' : 'Sign in',
              style: ShadowTheme.heroFont(size: 24, letterSpacing: -0.5),
            ),
            const SizedBox(height: 4),
            Text(
              'Save your stats & access them on any device.',
              style: ShadowTheme.bodyFont(size: 13),
            ),
            const SizedBox(height: 16),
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
                      selected: _isSignUp,
                      onTap: () => setState(() {
                        _isSignUp = true;
                        _error = null;
                      }),
                    ),
                  ),
                  Expanded(
                    child: _ModeToggle(
                      label: 'Log in',
                      selected: !_isSignUp,
                      onTap: () => setState(() {
                        _isSignUp = false;
                        _error = null;
                      }),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (_isSignUp) ...[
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
            TextField(
              controller: _passwordCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                hintText: 'Password (min 6 chars)',
                prefixIcon: Icon(Icons.lock_outline_rounded),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(
                  color: ShadowTheme.hunterAccent,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 16),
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
                  : Text(_isSignUp ? 'Create account' : 'Sign in'),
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
