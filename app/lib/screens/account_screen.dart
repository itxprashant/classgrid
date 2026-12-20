import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/account_api.dart';
import '../api/api_client.dart';
import '../config.dart';
import '../state/auth_provider.dart';
import '../theme/app_palette_scope.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';

/// Account details plus permanent account deletion.
///
/// Store policy requires in-app deletion for any app with sign-in, so this
/// screen is the canonical path — the privacy policy links here too.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _confirmController = TextEditingController();
  bool _busy = false;
  bool _deleted = false;
  String? _error;

  @override
  void dispose() {
    _confirmController.dispose();
    super.dispose();
  }

  bool get _canDelete =>
      !_busy && _confirmController.text.trim().toUpperCase() == 'DELETE';

  Future<void> _confirmAndDelete() async {
    if (!_canDelete) return;

    final ok = await confirmDestructive(
      context,
      title: 'Delete your account?',
      message:
          'Your plan, personal events, attendance marks, reminders and push '
          'tokens will be erased. This cannot be undone.',
      confirmLabel: 'Delete account',
    );
    if (!ok || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    final auth = context.read<AuthProvider>();
    try {
      await AccountApi(auth.client).deleteAccount();
      // The server clears its cookie; drop the local session and all synced
      // per-user state so a fresh login cannot resurrect anything.
      await auth.logout();
      if (!mounted) return;
      setState(() {
        _deleted = true;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountDeleteErrorMessage(e);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not delete your account. Check your connection.';
      });
    }
  }

  Future<void> _openPrivacyPolicy() async {
    final uri = Uri.parse('${AppConfig.apiBase}/privacy');
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the privacy policy.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    AppPaletteScope.watch(context);
    final auth = context.watch<AuthProvider>();

    return ScreenShell(
      eyebrow: 'Account',
      title: _deleted ? 'Account deleted' : 'Your account',
      subtitle: Text(
        _deleted
            ? 'Your ClassGrid data has been removed.'
            : 'Manage the IITD account linked to ClassGrid.',
        style: AppText.sans(size: T.fs14, color: T.ink2, height: 1.45),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: T.space32),
        children: [
          if (_deleted) _deletedBody(context) else _accountBody(context, auth),
        ],
      ),
    );
  }

  Widget _deletedBody(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: T.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: T.space8),
          Text(
            'Your plan, calendar events, attendance, and reminders are gone. '
            'Shared content you posted stays for other students, without your '
            'name on it.',
            style: AppText.sans(size: T.fs14, color: T.ink2, height: 1.5),
          ),
          const SizedBox(height: T.space24),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _accountBody(BuildContext context, AuthProvider auth) {
    final user = auth.user;

    if (user == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: T.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: T.space8),
            Text(
              'Sign in with your IITD account to manage or delete it.',
              style: AppText.sans(size: T.fs14, color: T.ink2, height: 1.5),
            ),
            const SizedBox(height: T.space16),
            FilledButton(
              onPressed: () => auth.startBrowserLogin(),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: const Text('Login with IITD'),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: T.space8),
        SettingsSection(
          label: 'Profile',
          children: [
            _FactRow(label: 'Name', value: user.displayName),
            if (user.kerberos != null)
              _FactRow(label: 'Kerberos', value: user.kerberos!, mono: true),
            if (user.email != null)
              _FactRow(label: 'Email', value: user.email!, mono: true),
            if (user.hostel != null) _FactRow(label: 'Hostel', value: user.hostel!),
          ],
        ),
        const SizedBox(height: T.space24),
        SettingsSection(
          label: 'Privacy',
          children: [
            SettingsRow(
              icon: Icons.privacy_tip_outlined,
              title: 'Privacy policy',
              subtitle: 'What we store and who can see it',
              onTap: _openPrivacyPolicy,
            ),
          ],
        ),
        const SizedBox(height: T.space24),
        _dangerSection(context),
      ],
    );
  }

  Widget _dangerSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Danger zone'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: T.space16),
          child: Container(
            padding: const EdgeInsets.all(T.space16),
            decoration: BoxDecoration(
              color: T.dangerTint,
              border: Border.all(color: T.dangerEdge),
              borderRadius: BorderRadius.circular(T.rLg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Delete account',
                  style: AppText.sans(size: T.fs16, weight: FontWeight.w600, color: T.danger),
                ),
                const SizedBox(height: T.space8),
                Text(
                  'This erases your plan, personal calendar events, attendance '
                  'marks, reminder preferences, and push tokens. It cannot be undone.',
                  style: AppText.sans(size: T.fs13, color: T.ink2, height: 1.5),
                ),
                const SizedBox(height: T.space8),
                Text(
                  'Content you shared with other students — course events, room '
                  'markings, course policies — stays, but your name and kerberos '
                  'are removed from it.',
                  style: AppText.sans(size: T.fs12, color: T.ink3, height: 1.5),
                ),
                const SizedBox(height: T.space16),
                Text(
                  'TYPE DELETE TO CONFIRM',
                  style: AppText.mono(
                    size: T.fs11,
                    color: T.ink3,
                    letterSpacing: 0.12,
                    weight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: T.space8),
                TextField(
                  controller: _confirmController,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) => setState(() {}),
                  style: AppText.mono(size: T.fs14, color: T.ink),
                  decoration: const InputDecoration(
                    hintText: 'DELETE',
                    isDense: true,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: T.space12),
                  Text(
                    _error!,
                    style: AppText.sans(size: T.fs13, color: T.danger, weight: FontWeight.w500),
                  ),
                ],
                const SizedBox(height: T.space16),
                OutlinedButton(
                  onPressed: _canDelete ? _confirmAndDelete : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: T.danger,
                    side: BorderSide(color: T.dangerEdge),
                    minimumSize: const Size.fromHeight(46),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Delete my account'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    AppPaletteScope.watch(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: T.space12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: AppText.mono(size: T.fs11, color: T.ink3, letterSpacing: 0.08),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: mono
                  ? AppText.mono(size: T.fs13, color: T.ink2)
                  : AppText.sans(size: T.fs14, color: T.ink2),
            ),
          ),
        ],
      ),
    );
  }
}
