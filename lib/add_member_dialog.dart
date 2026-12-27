import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool?> showAddMemberDialog({
  required BuildContext context,
  required String organizationId,
  required String organizationName,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AddMemberDialog(
      organizationId: organizationId,
      organizationName: organizationName,
    ),
  );
}

class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog({
    required this.organizationId,
    required this.organizationName,
  });

  final String organizationId;
  final String organizationName;

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final _email = TextEditingController();
  final _fullName = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();

  String _mode = 'password'; // 'password' | 'invite'
  bool _feeWaived = false;
  bool _obscurePassword = true;
  bool _saving = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _email.dispose();
    _fullName.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  String _extractError(Object error) {
    if (error is FunctionException) {
      final details = error.details;
      if (details is Map && details['error'] != null) {
        return details['error'].toString();
      }
      return error.reasonPhrase ?? 'Could not create internal customer.';
    }
    if (error is PostgrestException) return error.message;
    if (error is AuthException) return error.message;
    return 'Could not complete the request. Please try again.';
  }

  Future<void> _submit() async {
    if (_saving || _notice != null) return;

    final email = _email.text.trim();
    final fullName = _fullName.text.trim();
    final phone = _phone.text.trim();
    final password = _password.text;

    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }

    if (_mode == 'password' && password.isNotEmpty && password.length < 6) {
      setState(() {
        _error = 'Initial password must be at least 6 characters.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final response = await Supabase.instance.client.functions.invoke(
        'admin-create-internal-customer',
        body: {
          'organization_id': widget.organizationId,
          'email': email,
          'full_name': fullName,
          'contact_phone': phone,
          'mode': _mode,
          'password': password,
          'fee_waived': _feeWaived,
          if (kIsWeb) 'return_base_url': Uri.base.origin,
        },
      );

      final data = Map<String, dynamic>.from(response.data as Map);

      if (!mounted) return;

      setState(() {
        _saving = false;
        _notice = (data['message'] as String?) ??
            'Internal customer saved successfully.';
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _saving = false;
        _error = _extractError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final completed = _notice != null;

    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text('Create / add internal customer · ${widget.organizationName}'),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Create a new internal customer account for this organization '
                  '(or link an existing Roomly account if this email is already registered) '
                  'and configure whether booking fees are waived.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _email,
                  enabled: !_saving && !completed,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Customer email',
                    hintText: 'member@example.com',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _fullName,
                  enabled: !_saving && !completed,
                  textCapitalization: TextCapitalization.words,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'Full name (optional)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phone,
                  enabled: !_saving && !completed,
                  keyboardType: TextInputType.phone,
                  maxLength: 50,
                  decoration: const InputDecoration(
                    labelText: 'Contact phone (optional)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'New account sign-in setup',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'password',
                      icon: Icon(Icons.key_outlined),
                      label: Text('Set initial password'),
                    ),
                    ButtonSegment(
                      value: 'invite',
                      icon: Icon(Icons.mail_outline),
                      label: Text('Send email invite'),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (_saving || completed)
                      ? null
                      : (selection) {
                          setState(() => _mode = selection.first);
                        },
                ),
                if (_mode == 'password') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    enabled: !_saving && !completed,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Initial password (min 6 characters)',
                      helperText:
                          'Required for new accounts. Ignored if the email already has a Roomly account.',
                      suffixIcon: IconButton(
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                ],
                const Divider(height: 24),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Waive booking fees for this customer'),
                  subtitle: Text(
                    _feeWaived
                        ? 'Fees waived — bookings default to CA\$0.00.'
                        : 'Charge per booking — standard room and equipment rates apply.',
                  ),
                  value: _feeWaived,
                  onChanged: (_saving || completed)
                      ? null
                      : (value) => setState(() => _feeWaived = value),
                ),
                if (_saving) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(_notice!),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    Navigator.pop(context, completed);
                  },
            child: Text(completed ? 'Done' : 'Cancel'),
          ),
          if (!completed)
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(
                _saving ? 'Saving…' : 'Save internal customer',
              ),
            ),
        ],
      ),
    );
  }
}
