import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/player_provider.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({this.isEntryPoint = false, super.key});
  final bool isEntryPoint;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _register = false;
  bool _showPassword = false;
  String? _message;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(youtubeServiceProvider).catalog.signIn(
        _email.text.trim(),
        _password.text,
        register: _register,
      );
      if (mounted && !widget.isEntryPoint) Navigator.of(context).pop(true);
    } on DioException catch (error) {
      final data = error.response?.data;
      if (mounted) {
        setState(() => _message = data is Map && data['message'] is String
            ? data['message'] as String
            : 'Could not reach the Qube account server.');
      }
    } on StateError catch (error) {
      if (mounted) setState(() => _message = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _register ? 'Create Qube account' : 'Sign in to Qube';
    final configured = ref.watch(youtubeServiceProvider).catalog.configured;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Qube account')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      Text(title, style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      const Text('Use the same email and password in the app and on Qube Web.'),
                      if (!configured)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: SelectableText(
                            'Set QUBE_API_BASE_URL to your Qube backend when building the app.',
                          ),
                        ),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _email,
                        enabled: !_busy,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        decoration: const InputDecoration(labelText: 'Email'),
                        validator: (value) => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                .hasMatch(value?.trim() ?? '')
                            ? null
                            : 'Enter a valid email.',
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _password,
                        enabled: !_busy,
                        obscureText: !_showPassword,
                        autofillHints: [
                          _register ? AutofillHints.newPassword : AutofillHints.password,
                        ],
                        decoration: InputDecoration(
                          labelText: 'Password',
                          suffixIcon: IconButton(
                            tooltip: _showPassword ? 'Hide password' : 'Show password',
                            onPressed: _busy ? null : () => setState(
                              () => _showPassword = !_showPassword,
                            ),
                            icon: Icon(
                              _showPassword ? Icons.visibility_off : Icons.visibility,
                            ),
                          ),
                        ),
                        validator: (value) => (value?.length ?? 0) < 12
                            ? 'Use at least 12 characters.'
                            : null,
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      if (_message case final message?)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(message, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        ),
                      const SizedBox(height: 24),
                      FilledButton(onPressed: _busy || !configured ? null : _submit, child: Text(title)),
                      TextButton(
                        onPressed: _busy ? null : () => setState(() {
                          _register = !_register;
                          _message = null;
                        }),
                        child: Text(_register ? 'Already have an account? Sign in' : 'Create an account'),
                      ),
                      if (_busy) const LinearProgressIndicator(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
