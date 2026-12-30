import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'canadian_time_zone_field.dart';
import 'roomly_customization.dart';

const _verifBucket = 'organization-verification-docs';
const _maxDocBytes = 10 * 1024 * 1024; // 10 MB

const _orgTypes = <String>[
  'Community centre',
  'Non-profit / Charity',
  'Church / Faith group',
  'Business / Corporation',
  'School / University',
  'Municipality / Public agency',
  'Individual / Sole proprietorship',
  'Other',
];

const _provinces = <String>[
  'AB',
  'BC',
  'MB',
  'NB',
  'NL',
  'NS',
  'NT',
  'NU',
  'ON',
  'PE',
  'QC',
  'SK',
  'YT',
];

String _errText(Object e) {
  if (e is PostgrestException) return e.message;
  if (e is StorageException) return e.message;
  if (e is FormatException) return e.message;
  return e.toString();
}

String _mimeForExtension(String ext) {
  switch (ext.toLowerCase()) {
    case 'pdf':
      return 'application/pdf';
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    default:
      return 'image/jpeg';
  }
}

Color _statusColor(ColorScheme scheme, String status) {
  switch (status) {
    case 'approved':
      return Colors.green.shade700;
    case 'needs_info':
      return Colors.orange.shade800;
    case 'rejected':
      return scheme.error;
    default:
      return scheme.primary;
  }
}

String _statusLabel(String status) {
  switch (status) {
    case 'approved':
      return 'APPROVED';
    case 'needs_info':
      return 'NEEDS INFO';
    case 'rejected':
      return 'REJECTED';
    default:
      return 'PENDING REVIEW';
  }
}

String _domainOf(String raw) {
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return '';
  if (trimmed.contains('@')) {
    return trimmed.split('@').last.trim();
  }
  try {
    final normalized = trimmed.startsWith('http') ? trimmed : 'https://$trimmed';
    return Uri.parse(normalized).host.replaceFirst(RegExp(r'^www\.'), '');
  } catch (_) {
    return '';
  }
}

/// Public-facing application form (for signed-in users) to request listing a
/// room/venue as a participating organization on Roomly.
class OrganizationApplicationScreen extends StatefulWidget {
  const OrganizationApplicationScreen({super.key});

  @override
  State<OrganizationApplicationScreen> createState() =>
      _OrganizationApplicationScreenState();
}

class _OrganizationApplicationScreenState
    extends State<OrganizationApplicationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _orgName = TextEditingController();
  final _legalName = TextEditingController();
  final _address = TextEditingController();
  final _website = TextEditingController();
  final _applicantName = TextEditingController();
  final _applicantRole = TextEditingController();
  final _applicantEmail = TextEditingController();
  final _applicantPhone = TextEditingController();

  String _orgType = _orgTypes.first;
  String _province = 'AB';
  String _timezone = 'America/Edmonton';
  bool _attested = false;

  PlatformFile? _pickedFile;
  bool _submitting = false;
  bool _loadingMine = true;
  String? _error;
  List<Map<String, dynamic>> _myApps = [];

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    final user = _db.auth.currentUser;
    if (user != null) {
      _applicantEmail.text = user.email ?? '';
      final metaName = user.userMetadata?['full_name'];
      if (metaName is String && metaName.trim().isNotEmpty) {
        _applicantName.text = metaName.trim();
      }
      _loadMyApplications();
    } else {
      _loadingMine = false;
    }
  }

  @override
  void dispose() {
    _orgName.dispose();
    _legalName.dispose();
    _address.dispose();
    _website.dispose();
    _applicantName.dispose();
    _applicantRole.dispose();
    _applicantEmail.dispose();
    _applicantPhone.dispose();
    super.dispose();
  }

  Future<void> _loadMyApplications() async {
    setState(() => _loadingMine = true);
    try {
      final data = await _db.rpc('rm_my_organization_applications');
      final list = (data as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        _myApps = list;
        _loadingMine = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMine = false);
    }
  }

  Future<void> _pickDocument() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
    );
    if (file == null) return;
    final length = file.lengthSync() ?? await file.length();
    if (length != null && length > _maxDocBytes) {
      setState(() => _error = 'Please choose a file under 10 MB.');
      return;
    }
    setState(() {
      _pickedFile = file;
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!_formKey.currentState!.validate()) return;
    if (!_attested) {
      setState(() {
        _error = 'Please confirm that you are authorized to list this room/venue.';
      });
      return;
    }

    final user = _db.auth.currentUser;
    if (user == null) {
      setState(() => _error = 'Please sign in before submitting an application.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      String docPath = '';
      String docName = '';

      final file = _pickedFile;
      if (file != null) {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || bytes.length > _maxDocBytes) {
          throw const FormatException('Please choose a non-empty file under 10 MB.');
        }
        final ext = (file.extension ?? 'pdf').toLowerCase();
        docName = file.name;
        docPath = '${user.id}/${const Uuid().v4()}.$ext';
        await _db.storage.from(_verifBucket).uploadBinary(
          docPath,
          bytes,
          fileOptions: FileOptions(
            contentType: _mimeForExtension(ext),
            upsert: false,
          ),
        );
      }

      await _db.rpc(
        'rm_submit_organization_application',
        params: {
          'p_organization_name': _orgName.text.trim(),
          'p_legal_name': _legalName.text.trim(),
          'p_organization_type': _orgType,
          'p_province': _province,
          'p_timezone': _timezone,
          'p_venue_address': _address.text.trim(),
          'p_website': _website.text.trim(),
          'p_applicant_name': _applicantName.text.trim(),
          'p_applicant_role': _applicantRole.text.trim(),
          'p_applicant_email': _applicantEmail.text.trim(),
          'p_applicant_phone': _applicantPhone.text.trim(),
          'p_verification_doc_path': docPath,
          'p_verification_doc_name': docName,
          'p_authority_attested': _attested,
        },
      );

      if (!mounted) return;
      _formKey.currentState!.reset();
      _orgName.clear();
      _legalName.clear();
      _address.clear();
      _website.clear();
      _applicantRole.clear();
      _applicantPhone.clear();
      setState(() {
        _pickedFile = null;
        _attested = false;
        _submitting = false;
      });
      await _loadMyApplications();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Application submitted! We will review your venue details and email you.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = _errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const RmBrandTitle(title: 'List your room/venue'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Apply to list your room/venue on Roomly',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 6),
                Text(
                  'Submit your organization details and optional proof of '
                  'authority. Our team reviews every application before '
                  'publishing venues. Identity and bank account verification '
                  'are handled securely later through Stripe Connect.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                if (_loadingMine)
                  const LinearProgressIndicator()
                else if (_myApps.isNotEmpty) ...[
                  Text(
                    'Your submitted applications',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (final app in _myApps)
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  app['organization_name'] as String? ?? '',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    _statusLabel(app['status'] as String? ?? ''),
                                    style: TextStyle(
                                      color: _statusColor(
                                        scheme,
                                        app['status'] as String? ?? '',
                                      ),
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if ((app['review_note'] as String? ?? '')
                                .trim()
                                .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Note: ${app['review_note']}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Organization & venue details',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 14),
                          TextFormField(
                            controller: _orgName,
                            decoration: const InputDecoration(
                              labelText: 'Venue / organization name *',
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Required'
                                : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _legalName,
                            decoration: const InputDecoration(
                              labelText: 'Legal entity name (optional)',
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              SizedBox(
                                width: 280,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _orgType,
                                  decoration: const InputDecoration(
                                    labelText: 'Organization type *',
                                  ),
                                  items: _orgTypes
                                      .map(
                                        (t) => DropdownMenuItem(
                                          value: t,
                                          child: Text(t),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => _orgType = v);
                                  },
                                ),
                              ),
                              SizedBox(
                                width: 120,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _province,
                                  decoration: const InputDecoration(
                                    labelText: 'Province *',
                                  ),
                                  items: _provinces
                                      .map(
                                        (p) => DropdownMenuItem(
                                          value: p,
                                          child: Text(p),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => _province = v);
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          CanadianTimeZoneField(
                            value: _timezone,
                            onChanged: (v) => setState(() => _timezone = v),
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _address,
                            decoration: const InputDecoration(
                              labelText: 'Physical venue address *',
                              hintText: 'Street, city, province, postal code',
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Required'
                                : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _website,
                            decoration: const InputDecoration(
                              labelText: 'Official website or Google Maps link',
                              hintText: 'https://...',
                            ),
                          ),
                          const Divider(height: 32),
                          Text(
                            'Authorized applicant details',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 14),
                          TextFormField(
                            controller: _applicantName,
                            decoration: const InputDecoration(
                              labelText: 'Full name *',
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Required'
                                : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _applicantRole,
                            decoration: const InputDecoration(
                              labelText: 'Role / title *',
                              hintText: 'e.g. Facility Manager, Director, Owner',
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Required'
                                : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _applicantEmail,
                            keyboardType: TextInputType.emailAddress,
                            decoration: const InputDecoration(
                              labelText: 'Work / organization email *',
                              helperText:
                                  'Using an email matching your website domain speeds up verification.',
                            ),
                            validator: (v) {
                              final t = (v ?? '').trim();
                              if (t.isEmpty || !t.contains('@')) {
                                return 'Enter a valid email address';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _applicantPhone,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(
                              labelText: 'Phone number (optional)',
                            ),
                          ),
                          const Divider(height: 32),
                          Text(
                            'Proof of authority (optional)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Upload a letter of authorization, business license, '
                            'CRA charity registration, or lease clause allowing '
                            'rentals (PDF/JPG/PNG/WebP, max 10 MB). Stored '
                            'privately for platform admin review only.',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _submitting ? null : _pickDocument,
                                icon: const Icon(Icons.upload_file_outlined),
                                label: Text(
                                  _pickedFile == null
                                      ? 'Choose document'
                                      : 'Change document',
                                ),
                              ),
                              if (_pickedFile != null)
                                Chip(
                                  label: Text(_pickedFile!.name),
                                  onDeleted: _submitting
                                      ? null
                                      : () => setState(() => _pickedFile = null),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _attested,
                            onChanged: _submitting
                                ? null
                                : (v) => setState(() => _attested = v == true),
                            title: const Text(
                              'I confirm that I am authorized to list, manage '
                              'bookings, and receive payouts for this room/venue '
                              'on behalf of the organization.',
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              style: TextStyle(color: scheme.error),
                            ),
                          ],
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _submitting ? null : _submit,
                            icon: const Icon(Icons.send_outlined),
                            label: Text(
                              _submitting ? 'Submitting…' : 'Submit application',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Platform admin review queue for organization venue listing applications.
class PlatformApplicationsScreen extends StatefulWidget {
  const PlatformApplicationsScreen({super.key});

  @override
  State<PlatformApplicationsScreen> createState() =>
      _PlatformApplicationsScreenState();
}

class _PlatformApplicationsScreenState
    extends State<PlatformApplicationsScreen> {
  final _db = Supabase.instance.client;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _apps = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _db.rpc('rm_system_list_organization_applications');
      final list = (data as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        _apps = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _errText(e);
        _loading = false;
      });
    }
  }

  Future<void> _openWebsite(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return;
    final normalized =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
            ? trimmed
            : 'https://$trimmed';
    final uri = Uri.tryParse(normalized);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid website URL.')),
      );
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openDocument(String path) async {
    try {
      final url = await _db.storage
          .from(_verifBucket)
          .createSignedUrl(path, 300);
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open document: ${_errText(e)}')),
      );
    }
  }

  Future<void> _review(Map<String, dynamic> app, String action) async {
    final noteController = TextEditingController(
      text: (app['review_note'] as String? ?? '').trim(),
    );
    final label = action == 'approve'
        ? 'Approve & create organization'
        : (action == 'needs_info' ? 'Request more info' : 'Reject application');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                action == 'approve'
                    ? 'This will create "${app['organization_name']}" (unlisted '
                      'until configured) and assign ${app['applicant_email']} '
                      'as its administrator.'
                    : 'Send a decision update to ${app['applicant_email']}.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Reviewer note (optional, included in email)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(action == 'approve' ? 'Approve' : 'Confirm'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      noteController.dispose();
      return;
    }

    setState(() => _busy = true);
    try {
      await _db.rpc(
        'rm_system_review_organization_application',
        params: {
          'p_application_id': app['id'],
          'p_action': action,
          'p_review_note': noteController.text.trim(),
        },
      );
      noteController.dispose();
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Application updated ($action).')),
      );
    } catch (e) {
      noteController.dispose();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const RmBrandTitle(title: 'Venue applications'),
        actions: [
          IconButton(
            tooltip: 'Reload',
            onPressed: _loading || _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null) ...[
                  Text(_error!, style: TextStyle(color: scheme.error)),
                  const SizedBox(height: 12),
                ],
                if (_apps.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No venue applications submitted yet.'),
                    ),
                  ),
                for (final app in _apps) _applicationCard(app, scheme),
              ],
            ),
    );
  }

  Widget _applicationCard(Map<String, dynamic> app, ColorScheme scheme) {
    final status = (app['status'] as String?) ?? 'pending';
    final docPath = ((app['verification_doc_path'] as String?) ?? '').trim();
    final email = ((app['applicant_email'] as String?) ?? '').trim();
    final website = ((app['website'] as String?) ?? '').trim();
    final emailDomain = _domainOf(email);
    final webDomain = _domainOf(website);
    final domainMatch =
        emailDomain.isNotEmpty && webDomain.isNotEmpty && emailDomain == webDomain;
    final createdAtRaw = app['created_at'] as String?;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  app['organization_name'] as String? ?? '',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    _statusLabel(status),
                    style: TextStyle(
                      color: _statusColor(scheme, status),
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
                ),
                if (domainMatch)
                  const Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(Icons.verified_outlined, size: 16),
                    label: Text('Domain match'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text('${app['organization_type']} · ${app['province']} · ${app['timezone']}'),
            Text('Address: ${app['venue_address']}'),
            if (website.isNotEmpty)
              Wrap(
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Website:'),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => _openWebsite(website),
                      child: Text(
                        website,
                        style: TextStyle(
                          color: scheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            SelectableText(
              'Applicant: ${app['applicant_name']} (${app['applicant_role']}) · $email',
            ),
            if (((app['applicant_phone'] as String?) ?? '').trim().isNotEmpty)
              SelectableText('Phone: ${app['applicant_phone']}'),
            if (createdAtRaw != null)
              Text(
                'Submitted: ${DateFormat.yMMMd().add_jm().format(DateTime.parse(createdAtRaw).toLocal())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (docPath.isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _openDocument(docPath),
                icon: const Icon(Icons.description_outlined),
                label: Text(
                  'View proof document (${app['verification_doc_name'] ?? 'file'})',
                ),
              ),
            ],
            if (((app['review_note'] as String?) ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Reviewer note: ${app['review_note']}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (status != 'approved') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _review(app, 'approve'),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Approve & create org'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _review(app, 'needs_info'),
                    child: const Text('Request info'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _review(app, 'reject'),
                    child: const Text('Reject'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
