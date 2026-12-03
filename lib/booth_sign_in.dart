import 'package:amplify_auth_cognito/amplify_auth_cognito.dart'
    show InvalidPasswordException;
import 'package:amplify_flutter/amplify_flutter.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'sync.dart';

class BoothSignInPage extends StatefulWidget {
  const BoothSignInPage({super.key, required this.sync});

  final BadgeSync sync;

  @override
  State<BoothSignInPage> createState() => _BoothSignInPageState();
}

class _BoothSignInPageState extends State<BoothSignInPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _newPassword = false;
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = _newPassword
          ? await widget.sync.setNewPassword(_password.text)
          : await widget.sync.signIn(_email.text.trim(), _password.text);
      if (!mounted) return;
      if (result.isSignedIn) {
        Navigator.pop(context, true);
      } else if (result.nextStep.signInStep ==
          AuthSignInStep.confirmSignInWithNewPassword) {
        _password.clear();
        setState(() {
          _newPassword = true;
          _showPassword = false;
        });
      } else {
        setState(() => _error = 'Ask your booth owner to check your invite.');
      }
    } on InvalidPasswordException {
      if (mounted) {
        setState(
          () => _error = 'Choose a password that meets the rules below.',
        );
      }
    } on AuthNotAuthorizedException {
      if (mounted) {
        setState(
          () => _error = _newPassword
              ? 'Your sign-in session expired. Go back and start again.'
              : 'Check your email and booth password. Ask for a fresh invite if needed.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Sign-in failed. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _validatePassword(String? value) {
    final password = value ?? '';
    if (password.isEmpty) return 'Enter your password';
    if (_newPassword &&
        (password.length < 12 ||
            !RegExp(r'[A-Z]').hasMatch(password) ||
            !RegExp(r'[a-z]').hasMatch(password) ||
            !RegExp(r'[0-9]').hasMatch(password) ||
            !RegExp(r'[^a-zA-Z0-9\s]').hasMatch(password))) {
      return 'Use 12 characters or more with mixed case, a number and a symbol';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Booth sign-in')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _newPassword
                            ? 'Set a new password'
                            : 'Organizer sign-in',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _newPassword
                            ? 'Use at least 12 characters, uppercase and lowercase letters, a number, and a symbol.'
                            : 'Use the email address and password from your Booth Scan invite.',
                      ),
                      const SizedBox(height: 20),
                      if (!_newPassword) ...[
                        TextFormField(
                          controller: _email,
                          enabled: !_busy,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(labelText: 'Email'),
                          validator: (value) =>
                              (value ?? '').trim().contains('@')
                              ? null
                              : 'Enter your booth email',
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        key: ValueKey(_newPassword),
                        controller: _password,
                        enabled: !_busy,
                        obscureText: !_showPassword,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        autofillHints: [
                          _newPassword
                              ? AutofillHints.newPassword
                              : AutofillHints.password,
                        ],
                        decoration: InputDecoration(
                          labelText: _newPassword ? 'New password' : 'Password',
                          suffixIcon: IconButton(
                            tooltip: _showPassword
                                ? 'Hide password'
                                : 'Show password',
                            icon: Icon(
                              _showPassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                            onPressed: () =>
                                setState(() => _showPassword = !_showPassword),
                          ),
                        ),
                        validator: _validatePassword,
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      if (_error case final error?) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: Text(
                          _busy
                              ? 'Signing in…'
                              : _newPassword
                              ? 'Save password and sign in'
                              : 'Sign in',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
