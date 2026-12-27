import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'roomly_customization.dart';
import 'canadian_time_zone_field.dart';

class OrganizationProfileScreen extends StatefulWidget {
  const OrganizationProfileScreen({
    super.key,
    required this.organizationId,
  });

  final String organizationId;

  @override
  State<OrganizationProfileScreen> createState() =>
      _OrganizationProfileScreenState();
}

class _OrganizationProfileScreenState
    extends State<OrganizationProfileScreen> {
  final _db = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();

  final _name = TextEditingController();
  final _description = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _website = TextEditingController();
  final _address = TextEditingController();
  final _bookingHorizonDays = TextEditingController(text: '30');
  final _termsAndConditions = TextEditingController();
  final _termsContactEmail = TextEditingController();

  final _taxLabel = TextEditingController();
  final _taxRate = TextEditingController();
  final _taxNumber = TextEditingController();
  final _pstLabel = TextEditingController();
  final _pstRate = TextEditingController();
  final _pstNumber = TextEditingController();

  static const List<({
    String code,
    String name,
    String label,
    int bps,
    bool pstEnabled,
    String pstLabel,
    int pstBps,
    bool pstOnRooms,
    bool pstOnEquipment,
  })> _provinces = [
    (code: 'AB', name: 'Alberta', label: 'GST', bps: 500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'BC', name: 'British Columbia', label: 'GST', bps: 500, pstEnabled: true, pstLabel: 'PST', pstBps: 700, pstOnRooms: false, pstOnEquipment: true),
    (code: 'MB', name: 'Manitoba', label: 'GST', bps: 500, pstEnabled: true, pstLabel: 'RST', pstBps: 700, pstOnRooms: false, pstOnEquipment: true),
    (code: 'NB', name: 'New Brunswick', label: 'HST', bps: 1500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'NL', name: 'Newfoundland and Labrador', label: 'HST', bps: 1500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'NS', name: 'Nova Scotia', label: 'HST', bps: 1400, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'NT', name: 'Northwest Territories', label: 'GST', bps: 500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'NU', name: 'Nunavut', label: 'GST', bps: 500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'ON', name: 'Ontario', label: 'HST', bps: 1300, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'PE', name: 'Prince Edward Island', label: 'HST', bps: 1500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
    (code: 'QC', name: 'Quebec', label: 'GST', bps: 500, pstEnabled: true, pstLabel: 'QST', pstBps: 998, pstOnRooms: true, pstOnEquipment: true),
    (code: 'SK', name: 'Saskatchewan', label: 'GST', bps: 500, pstEnabled: true, pstLabel: 'PST', pstBps: 600, pstOnRooms: true, pstOnEquipment: true),
    (code: 'YT', name: 'Yukon', label: 'GST', bps: 500, pstEnabled: false, pstLabel: 'PST', pstBps: 0, pstOnRooms: false, pstOnEquipment: true),
  ];

  String _timezone = '';
  bool _allowExternalBookings = false;
  bool _requireTermsForInternal = false;

  String _province = 'AB';
  bool _taxEnabled = false;
  bool _pstEnabled = false;
  bool _pstOnRooms = false;
  bool _pstOnEquipment = true;
  String? _stripeAccountId;
  bool _stripeChargesEnabled = false;
  bool _stripeTaxEnabled = false;
  bool _stripeBusy = false;
  String? _stripeError;

  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _email.dispose();
    _phone.dispose();
    _website.dispose();
    _address.dispose();
    _bookingHorizonDays.dispose();
    _termsAndConditions.dispose();
    _termsContactEmail.dispose();
    _taxLabel.dispose();
    _taxRate.dispose();
    _taxNumber.dispose();
    _pstLabel.dispose();
    _pstRate.dispose();
    _pstNumber.dispose();
    super.dispose();
  }

  String _errorMessage(Object error) {
    if (error is PostgrestException) return error.message;
    if (error is AuthException) return error.message;

    return 'Unable to complete the request. Please try again.';
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await _db.rpc(
        'rm_admin_get_organization_profile',
        params: {
          'p_organization_id': widget.organizationId,
        },
      );

      final profile = Map<String, dynamic>.from(
        result as Map,
      );

      if (!mounted) return;

      _name.text = profile['name'] as String;
      _description.text = profile['description'] as String;
      _email.text = profile['contact_email'] as String;
      _phone.text = profile['phone'] as String;
      _website.text = profile['website'] as String;
      _address.text = profile['address'] as String;

      final horizon = (profile['booking_horizon_days'] as num?)?.toInt() ?? 30;
      _bookingHorizonDays.text = '$horizon';
      _termsAndConditions.text =
          (profile['terms_and_conditions'] as String?) ?? '';
      _termsContactEmail.text =
          (profile['terms_contact_email'] as String?) ?? '';

      _taxLabel.text = (profile['tax_label'] as String?) ?? 'GST';
      final rateBps = (profile['tax_rate_bps'] as num?)?.toInt() ?? 500;
      _taxRate.text = (rateBps / 100).toString();
      _taxNumber.text = (profile['tax_number'] as String?) ?? '';

      _pstLabel.text = (profile['pst_label'] as String?) ?? 'PST';
      final pstBps = (profile['pst_rate_bps'] as num?)?.toInt() ?? 0;
      _pstRate.text = (pstBps / 100).toString();
      _pstNumber.text = (profile['pst_number'] as String?) ?? '';

      setState(() {
        _timezone = profile['timezone'] as String;
        _allowExternalBookings = profile['allow_external_bookings'] == true;
        _requireTermsForInternal = profile['require_terms_for_internal'] == true;
        _province = (profile['province'] as String?) ?? 'AB';
        _taxEnabled = profile['tax_enabled'] == true;
        _pstEnabled = profile['pst_enabled'] == true;
        _pstOnRooms = profile['pst_on_rooms'] == true;
        _pstOnEquipment = profile['pst_on_equipment'] != false;
        _stripeAccountId = profile['stripe_account_id'] as String?;
        _stripeChargesEnabled = profile['stripe_charges_enabled'] == true;
        _stripeTaxEnabled = profile['stripe_tax_enabled'] == true;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = _errorMessage(error);
      });
    }
  }

  Future<void> _saveProfile() async {
    if (_saving || !_formKey.currentState!.validate()) return;

    final horizon = int.tryParse(_bookingHorizonDays.text.trim());
    if (horizon == null || horizon < 1 || horizon > 365) {
      setState(() {
        _error = 'Advance booking window must be between 1 and 365 days.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final savedName = _name.text.trim();

      await _db.rpc(
        'rm_admin_save_organization_profile',
        params: {
          'p_organization_id': widget.organizationId,
          'p_name': savedName,
          'p_description': _description.text.trim(),
          'p_contact_email': _email.text.trim(),
          'p_phone': _phone.text.trim(),
          'p_website': _website.text.trim(),
          'p_address': _address.text.trim(),
          'p_allow_external_bookings': _allowExternalBookings,
          'p_booking_horizon_days': horizon,
          'p_require_terms_for_internal': _requireTermsForInternal,
          'p_terms_and_conditions': _termsAndConditions.text.trim(),
          'p_terms_contact_email': _termsContactEmail.text.trim(),
        },
      );

      if (!mounted) return;

      Navigator.pop<String>(context, savedName);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _saving = false;
        _error = _errorMessage(error);
      });
    }
  }

  String _functionError(Object error) {
    if (error is FunctionException) {
      final details = error.details;
      if (details is Map && details['error'] != null) {
        return details['error'].toString();
      }
      return error.reasonPhrase ?? 'Stripe request failed.';
    }
    return _errorMessage(error);
  }

  Future<void> _startStripeOnboarding() async {
    if (_stripeBusy) return;

    setState(() {
      _stripeBusy = true;
      _stripeError = null;
    });

    try {
      final response = await _db.functions.invoke(
        'stripe-connect-onboarding',
        body: {
          'organization_id': widget.organizationId,
          'action': 'onboarding',
          if (kIsWeb) 'return_base_url': Uri.base.origin,
        },
      );

      final data = Map<String, dynamic>.from(response.data as Map);
      final url = data['url'] as String?;
      final accountId = data['stripe_account_id'] as String?;

      if (!mounted) return;

      setState(() {
        if (accountId != null) _stripeAccountId = accountId;
        _stripeBusy = false;
      });

      if (url != null && url.isNotEmpty) {
        await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stripeBusy = false;
        _stripeError = _functionError(error);
      });
    }
  }

  Future<void> _refreshStripeStatus() async {
    if (_stripeBusy) return;

    setState(() {
      _stripeBusy = true;
      _stripeError = null;
    });

    try {
      final response = await _db.functions.invoke(
        'stripe-connect-onboarding',
        body: {
          'organization_id': widget.organizationId,
          'action': 'status',
        },
      );

      final data = Map<String, dynamic>.from(response.data as Map);

      if (!mounted) return;

      setState(() {
        _stripeAccountId = data['stripe_account_id'] as String?;
        _stripeChargesEnabled = data['stripe_charges_enabled'] == true;
        _stripeBusy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stripeBusy = false;
        _stripeError = _functionError(error);
      });
    }
  }

  Future<void> _toggleStripeTax(bool enabled) async {
    if (_stripeBusy) return;

    setState(() {
      _stripeBusy = true;
      _stripeError = null;
    });

    try {
      await _db.rpc(
        'rm_admin_set_stripe_tax_enabled',
        params: {
          'p_organization_id': widget.organizationId,
          'p_enabled': enabled,
        },
      );

      if (!mounted) return;

      setState(() {
        _stripeTaxEnabled = enabled;
        _stripeBusy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stripeBusy = false;
        _stripeError = _errorMessage(error);
      });
    }
  }

  Future<void> _saveTaxSettings() async {
    if (_stripeBusy) return;

    final ratePercent = double.tryParse(_taxRate.text.trim());
    final label = _taxLabel.text.trim();
    final pstPercent = double.tryParse(_pstRate.text.trim()) ?? 0;
    final pstLabel = _pstLabel.text.trim().isEmpty ? 'PST' : _pstLabel.text.trim();

    if (label.isEmpty || label.length > 30) {
      setState(() => _stripeError = 'Enter a tax label (1 to 30 characters).');
      return;
    }

    if (ratePercent == null || ratePercent < 0 || ratePercent > 30) {
      setState(() => _stripeError = 'Enter a tax rate between 0% and 30%.');
      return;
    }

    if (pstPercent < 0 || pstPercent > 20) {
      setState(() => _stripeError = 'Enter a PST rate between 0% and 20%.');
      return;
    }

    setState(() {
      _stripeBusy = true;
      _stripeError = null;
    });

    try {
      await _db.rpc(
        'rm_admin_update_tax_settings',
        params: {
          'p_organization_id': widget.organizationId,
          'p_province': _province,
          'p_tax_enabled': _taxEnabled,
          'p_tax_rate_bps': (ratePercent * 100).round(),
          'p_tax_label': label,
          'p_tax_number': _taxNumber.text.trim(),
          'p_pst_enabled': _pstEnabled,
          'p_pst_rate_bps': (pstPercent * 100).round(),
          'p_pst_label': pstLabel,
          'p_pst_on_rooms': _pstOnRooms,
          'p_pst_on_equipment': _pstOnEquipment,
          'p_pst_number': _pstNumber.text.trim(),
        },
      );

      if (!mounted) return;

      setState(() => _stripeBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tax settings saved.')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stripeBusy = false;
        _stripeError = _errorMessage(error);
      });
    }
  }

  Widget _bookingRulesAndTermsSection() {
    return Card(
      margin: const EdgeInsets.only(bottom: 20),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'External Marketplace, Booking Window & Terms',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Control external customer access, how many days ahead customers '
              'can discover and book slots, and your organization Terms & Conditions.',
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Accept bookings from external (public) customers'),
              subtitle: const Text(
                'Lists this organization in the Roomly Marketplace. Individual rooms '
                'still control their own external eligibility in Manage rooms.',
              ),
              value: _allowExternalBookings,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _allowExternalBookings = value),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _bookingHorizonDays,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Advance booking window (days)',
                helperText:
                    'Default is 30 days. Customers can explore open slots and place '
                    'bookings up to this many days ahead (1 to 365).',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final parsed = int.tryParse((value ?? '').trim());
                if (parsed == null || parsed < 1 || parsed > 365) {
                  return 'Enter a number between 1 and 365.';
                }
                return null;
              },
            ),
            const Divider(height: 28),
            Text(
              'Terms & Conditions (T&C)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'When provided, external customers must agree to these Terms & '
              'Conditions before booking, and a copy with your T&C contact email '
              'is included in booking confirmation and receipt emails.',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _termsAndConditions,
              enabled: !_saving,
              maxLength: 20000,
              minLines: 5,
              maxLines: 10,
              decoration: const InputDecoration(
                labelText: 'Organization Terms & Conditions',
                hintText:
                    'Enter cancellation rules, facility usage policies, damage liability, etc.',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _termsContactEmail,
              enabled: !_saving,
              maxLength: 254,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'T&C contact email (optional)',
                helperText:
                    'Shown with Terms & Conditions in confirmation emails. '
                    'Defaults to your organization Contact email if left blank.',
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Also require internal members to agree to T&C'),
              value: _requireTermsForInternal,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _requireTermsForInternal = value),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stripeSection() {
    final statusLabel = _stripeChargesEnabled
        ? 'Connected · Ready for payments'
        : _stripeAccountId != null
            ? 'Onboarding incomplete'
            : 'Not connected';

    return Card(
      margin: const EdgeInsets.only(top: 28),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Payments & Stripe Tax',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Chip(label: Text(statusLabel)),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Connect this organization\'s Stripe account to collect room and '
              'equipment rental payments directly into its own bank account.',
            ),
            if (_stripeAccountId != null) ...[
              const SizedBox(height: 8),
              SelectableText(
                'Stripe account: $_stripeAccountId',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _stripeBusy ? null : _startStripeOnboarding,
                  icon: const Icon(Icons.account_balance_outlined),
                  label: Text(
                    _stripeAccountId == null
                        ? 'Connect Stripe account'
                        : _stripeChargesEnabled
                            ? 'Update Stripe onboarding'
                            : 'Continue Stripe onboarding',
                  ),
                ),
                if (_stripeAccountId != null)
                  OutlinedButton.icon(
                    onPressed: _stripeBusy ? null : _refreshStripeStatus,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh status'),
                  ),
              ],
            ),
            const Divider(height: 28),
            Text(
              'Provincial GST / HST',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Roomly calculates tax automatically from your province and passes '
              'it as a line item to Stripe Checkout (no Stripe Tax setup required).',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _province,
              decoration: const InputDecoration(
                labelText: 'Province / Territory',
                border: OutlineInputBorder(),
              ),
              items: _provinces
                  .map(
                    (p) => DropdownMenuItem(
                      value: p.code,
                      child: Text('${p.name} (${p.code})'),
                    ),
                  )
                  .toList(),
              onChanged: _stripeBusy
                  ? null
                  : (code) {
                      if (code == null) return;
                      final match = _provinces.firstWhere(
                        (p) => p.code == code,
                      );
                      setState(() {
                        _province = code;
                        _taxLabel.text = match.label;
                        _taxRate.text = (match.bps / 100).toString();
                        _pstEnabled = _taxEnabled && match.pstEnabled;
                        _pstLabel.text = match.pstLabel;
                        _pstRate.text = (match.pstBps / 100).toString();
                        _pstOnRooms = match.pstOnRooms;
                        _pstOnEquipment = match.pstOnEquipment;
                      });
                    },
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Charge GST / HST on bookings'),
              value: _taxEnabled,
              onChanged: _stripeBusy
                  ? null
                  : (value) => setState(() => _taxEnabled = value),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _taxLabel,
                    enabled: !_stripeBusy,
                    maxLength: 30,
                    decoration: const InputDecoration(
                      labelText: 'Tax label',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _taxRate,
                    enabled: !_stripeBusy,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Rate (%)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _taxNumber,
              enabled: !_stripeBusy,
              maxLength: 64,
              decoration: const InputDecoration(
                labelText: 'GST / HST registration number (optional)',
                hintText: 'For example: 123456789RT0001',
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Charge Provincial Sales Tax (PST / RST / QST)'),
              subtitle: const Text(
                'Enable for provinces with separate PST (e.g. BC 7%, SK 6%, MB 7%, QC QST 9.98%).',
              ),
              value: _pstEnabled,
              onChanged: _stripeBusy
                  ? null
                  : (value) => setState(() => _pstEnabled = value),
            ),
            if (_pstEnabled) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pstLabel,
                      enabled: !_stripeBusy,
                      maxLength: 30,
                      decoration: const InputDecoration(
                        labelText: 'PST label',
                        counterText: '',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _pstRate,
                      enabled: !_stripeBusy,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'PST Rate (%)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Apply PST to room rentals'),
                value: _pstOnRooms,
                onChanged: _stripeBusy
                    ? null
                    : (v) => setState(() => _pstOnRooms = v ?? false),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Apply PST to equipment rentals'),
                value: _pstOnEquipment,
                onChanged: _stripeBusy
                    ? null
                    : (v) => setState(() => _pstOnEquipment = v ?? true),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _pstNumber,
                enabled: !_stripeBusy,
                maxLength: 64,
                decoration: const InputDecoration(
                  labelText: 'PST / QST registration number (optional)',
                  counterText: '',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _stripeBusy ? null : _saveTaxSettings,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save tax settings'),
            ),
            const Divider(height: 28),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Advanced: Use Stripe Tax instead'),
              subtitle: const Text(
                'Used only when built-in GST / HST above is turned off.',
              ),
              value: _stripeTaxEnabled,
              onChanged: _stripeBusy ? null : _toggleStripeTax,
            ),
            if (_stripeBusy) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (_stripeError != null) ...[
              const SizedBox(height: 8),
              Text(
                _stripeError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required int limit,
    int lines = 1,
    TextInputType? keyboardType,
    bool requiredField = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: controller,
        enabled: !_saving,
        maxLength: limit,
        minLines: lines,
        maxLines: lines,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          counterText: '',
          alignLabelWithHint: lines > 1,
        ),
        validator: (value) {
          final text = value?.trim() ?? '';

          if (requiredField && text.isEmpty) {
            return 'Enter $label.';
          }

          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: RmBrandTitle(
            organizationId: widget.organizationId,
            title: 'Organization profile',
          ),
        ),
        body: _loading
            ? const Center(
                child: CircularProgressIndicator(),
              )
            : _timezone.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error ?? 'Unable to load organization.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: _loadProfile,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 720,
                        ),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Organization details',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Update the name, contact details, booking rules, '
                                'and Terms & Conditions for this organization.',
                              ),
                              const SizedBox(height: 24),

                              _field(
                                controller: _name,
                                label: 'Organization name',
                                limit: 200,
                                requiredField: true,
                              ),
                              _field(
                                controller: _description,
                                label: 'Description',
                                limit: 2000,
                                lines: 3,
                              ),
                              _field(
                                controller: _email,
                                label: 'Contact email',
                                limit: 254,
                                keyboardType:
                                    TextInputType.emailAddress,
                              ),
                              _field(
                                controller: _phone,
                                label: 'Phone',
                                limit: 100,
                                keyboardType: TextInputType.phone,
                              ),
                              _field(
                                controller: _website,
                                label: 'Website',
                                limit: 500,
                                keyboardType: TextInputType.url,
                              ),
                              _field(
                                controller: _address,
                                label: 'Address',
                                limit: 2000,
                                lines: 3,
                              ),

                              CanadianTimeZoneField(
                                value: _timezone,
                                enabled: false,
                                onChanged: (_) {},
                                helperText:
                                    'Managed by the platform administrator. '
                                    'Existing bookings keep their stored timestamps.',
                              ),
                              const SizedBox(height: 24),

                              _bookingRulesAndTermsSection(),

                              if (_error != null) ...[
                                Text(
                                  _error!,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .error,
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],

                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _saving
                                        ? null
                                        : () {
                                            Navigator.of(context).push<void>(
                                              MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    RmOrganizationMediaScreen(
                                                  organizationId:
                                                      widget.organizationId,
                                                ),
                                              ),
                                            );
                                          },
                                    icon: const Icon(
                                      Icons.photo_library_outlined,
                                    ),
                                    label: const Text('Photos and branding'),
                                  ),
                                  FilledButton.icon(
                                    onPressed:
                                        _saving ? null : _saveProfile,
                                    icon: _saving
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child:
                                                CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.save_outlined,
                                          ),
                                    label: Text(
                                      _saving
                                          ? 'Saving…'
                                          : 'Save profile & booking rules',
                                    ),
                                  ),
                                ],
                              ),
                              _stripeSection(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }
}
