import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_service.dart';
import 'roomly_customization.dart';

String _money(num cents) => NumberFormat.currency(
      locale: 'en_CA',
      symbol: 'CA\$',
    ).format(cents / 100);

class AdminBookingDetailsScreen extends StatefulWidget {
  const AdminBookingDetailsScreen({
    super.key,
    required this.organizationId,
    required this.booking,
    required this.rooms,
  });

  final String organizationId;
  final Map<String, dynamic> booking;
  final List<Map<String, dynamic>> rooms;

  @override
  State<AdminBookingDetailsScreen> createState() =>
      _AdminBookingDetailsScreenState();
}

class _AdminBookingDetailsScreenState
    extends State<AdminBookingDetailsScreen> {
  late final AdminService _adminService;
  late final TextEditingController _titleController;
  late final TextEditingController _attendeesController;
  final _overrideSubtotalController = TextEditingController();
  final _discountPercentController = TextEditingController();
  final _priceNoteController = TextEditingController();
  String? _lastAutoPriceNote;

  late String _selectedRoomId;
  late String _selectedStatus;
  late DateTime _startsAt;
  late DateTime _endsAt;
  bool _isPaid = false;

  Map<String, dynamic>? _liveBooking;
  Map<String, dynamic>? _partyDetails;
  List<Map<String, dynamic>> _equipmentOptions = [];
  Set<String> _selectedEquipment = {};
  Set<String> _originalEquipment = {};
  late final String _originalRoomId;
  bool _loadingEquipment = true;

  SupabaseClient get _db => Supabase.instance.client;

  bool _saving = false;
  bool _overridingCharge = false;
  bool _refunding = false;
  String? _error;

  @override
  void initState() {
    super.initState();

    _adminService = AdminService(_db);
    final booking = widget.booking;
    _isPaid = booking['payment_status'] == 'paid';

    _titleController =
        TextEditingController(text: booking['booking_title'] as String);

    _attendeesController = TextEditingController(
      text: (booking['attendees'] as num).toString(),
    );

    _selectedRoomId = booking['room_id'] as String;
    _selectedStatus = booking['booking_status'] as String;

    _startsAt =
        DateTime.parse(booking['booking_starts_at'] as String).toLocal();

    _endsAt =
        DateTime.parse(booking['booking_ends_at'] as String).toLocal();

    _originalRoomId = _selectedRoomId;
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    await Future.wait([
      _loadBookingRecord(),
      _loadPartyDetails(),
      _loadEquipment(initial: true),
    ]);
  }

  Future<void> _loadPartyDetails() async {
    try {
      final details = await _adminService.getBookingPartyDetails(
        widget.booking['booking_id'] as String,
      );
      if (!mounted) return;
      setState(() => _partyDetails = details);
    } catch (_) {
      // Non-fatal fallback.
    }
  }

  Future<void> _loadBookingRecord() async {
    try {
      final data = await _db
          .from('rm_bookings')
          .select()
          .eq('id', widget.booking['booking_id'] as String)
          .single();

      if (!mounted) return;
      final row = Map<String, dynamic>.from(data);
      final overrideCents = row['admin_override_subtotal_cents'] as num?;
      final currentSubtotal =
          (overrideCents ?? (row['subtotal_cents'] as num?) ?? 0).toInt();

      setState(() {
        _liveBooking = row;
        _isPaid = row['payment_status'] == 'paid';
        _selectedStatus = (row['status'] as String?) ?? _selectedStatus;
        _overrideSubtotalController.text =
            (currentSubtotal / 100).toStringAsFixed(2);
        _priceNoteController.text =
            (row['admin_price_note'] as String?) ?? '';
      });
    } catch (_) {
      // Non-fatal: falls back to widget.booking fields.
    }
  }

  Future<void> _loadEquipment({bool initial = false}) async {
    setState(() => _loadingEquipment = true);

    try {
      if (initial) {
        final current = await _db
            .from('rm_booking_equipment')
            .select('equipment_id')
            .eq('booking_id', widget.booking['booking_id'] as String);

        _originalEquipment = (current as List)
            .map((row) => row['equipment_id'])
            .whereType<String>()
            .toSet();
        _selectedEquipment = {..._originalEquipment};
      }

      final data = await _db.rpc(
        'rm_admin_list_room_equipment',
        params: {'p_room_id': _selectedRoomId},
      );

      final options = (data as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .where(
            (item) =>
                item['active'] == true ||
                _selectedEquipment.contains(item['id']),
          )
          .toList();

      if (!mounted) return;

      setState(() {
        _equipmentOptions = options;
        _loadingEquipment = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _loadingEquipment = false;
        _error = error is PostgrestException
            ? error.message
            : 'Equipment could not be loaded.';
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _attendeesController.dispose();
    _overrideSubtotalController.dispose();
    _discountPercentController.dispose();
    _priceNoteController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _startsAt,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (date == null) return;

    setState(() {
      _startsAt = DateTime(
        date.year,
        date.month,
        date.day,
        _startsAt.hour,
        _startsAt.minute,
      );

      _endsAt = DateTime(
        date.year,
        date.month,
        date.day,
        _endsAt.hour,
        _endsAt.minute,
      );
    });
  }

  Future<void> _pickTime({required bool isStart}) async {
    final initial = isStart ? _startsAt : _endsAt;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );

    if (time == null) return;

    final newValue = DateTime(
      initial.year,
      initial.month,
      initial.day,
      time.hour,
      time.minute,
    );

    setState(() {
      if (isStart) {
        _startsAt = newValue;

        if (!_endsAt.isAfter(_startsAt)) {
          _endsAt = _startsAt.add(const Duration(hours: 1));
        }
      } else {
        _endsAt = newValue;
      }
    });
  }

  void _setAutoPriceNote(String note) {
    final current = _priceNoteController.text.trim();
    if (current.isEmpty || current == _lastAutoPriceNote) {
      _priceNoteController.text = note;
      _lastAutoPriceNote = note;
    }
  }

  String _formatPercent(double pct) {
    final rounded = pct.roundToDouble();
    return (pct - rounded).abs() < 0.001
        ? rounded.toInt().toString()
        : pct.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  void _applyDiscountPercent([double? presetPct]) {
    if (_overridingCharge || _saving || _refunding || _isPaid) return;

    final row = _liveBooking;
    if (row == null) return;

    final pct = presetPct ??
        double.tryParse(_discountPercentController.text.trim());
    if (pct == null || pct < 0 || pct > 100) {
      setState(() {
        _error = 'Enter a valid discount percentage between 0 and 100.';
      });
      return;
    }

    final baseSubtotalCents = ((row['original_subtotal_cents'] as num?) ??
            (row['subtotal_cents'] as num?) ??
            0)
        .toInt();
    final discountedCents =
        (baseSubtotalCents * (100.0 - pct) / 100.0).round().clamp(
              0,
              baseSubtotalCents,
            );
    final pctLabel = _formatPercent(pct);

    _discountPercentController.text = pctLabel;
    _overrideSubtotalController.text =
        (discountedCents / 100).toStringAsFixed(2);
    _setAutoPriceNote(
      pct >= 100
          ? 'Fee waived by admin (all items including equipment)'
          : '$pctLabel% discount applied (room & equipment)',
    );
    _applyChargeOverride(explicitCents: discountedCents);
  }

  Future<void> _applyChargeOverride({
    bool clearOverride = false,
    bool approve = false,
    int? explicitCents,
  }) async {
    if (_overridingCharge || _saving || _refunding || _isPaid) return;

    int? targetCents = explicitCents;
    if (!clearOverride && targetCents == null) {
      final parsed = double.tryParse(_overrideSubtotalController.text.trim());
      if (parsed == null || parsed < 0 || parsed > 1000000) {
        setState(() {
          _error = 'Enter a valid pre-tax charge of CA\$0.00 or more.';
        });
        return;
      }
      targetCents = (parsed * 100).round();
    }

    setState(() {
      _overridingCharge = true;
      _error = null;
    });

    try {
      final bookingId = widget.booking['booking_id'] as String;
      final updated = await _adminService.overrideBookingCharge(
        bookingId: bookingId,
        overrideSubtotalCents: targetCents,
        priceNote: _priceNoteController.text.trim(),
        clearOverride: clearOverride,
        approve: approve,
      );

      if (!mounted) return;

      final newTotal = (updated['quoted_total_cents'] as num?) ?? 0;

      if (approve) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Booking approved with final total ${_money(newTotal)}.',
            ),
          ),
        );
        Navigator.pop(context, true);
        return;
      }

      setState(() {
        _overridingCharge = false;
      });
      await _loadBookingRecord();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            clearOverride
                ? 'Charge reset to calculated total (${_money(newTotal)}).'
                : 'Final charge updated to ${_money(newTotal)} (including applicable taxes).',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _overridingCharge = false;
        _error = error is PostgrestException ? error.message : error.toString();
      });
    }
  }

  Future<void> _refundBooking() async {
    if (_refunding || _saving) return;

    final totalCents =
        (_liveBooking?['quoted_total_cents'] as num?) ??
        (widget.booking['quoted_total_cents'] as num?) ??
        0;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Refund & cancel booking?'),
        content: Text(
          'Issue a full Stripe refund of ${_money(totalCents)} '
          'and cancel this booking?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep booking'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Refund & cancel'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _refunding = true;
      _error = null;
    });

    try {
      await _db.functions.invoke(
        'refund-booking',
        body: {
          'booking_id': widget.booking['booking_id'],
          'cancel_booking': true,
        },
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Booking refunded and cancelled.'),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final message = error is FunctionException &&
              error.details is Map &&
              (error.details as Map)['error'] != null
          ? (error.details as Map)['error'].toString()
          : error.toString();
      setState(() {
        _refunding = false;
        _error = message;
      });
    }
  }

  Future<void> _saveChanges() async {
    final title = _titleController.text.trim();
    final attendees = int.tryParse(_attendeesController.text.trim());

    if (title.isEmpty) {
      setState(() => _error = 'Enter a booking title.');
      return;
    }

    if (attendees == null || attendees < 1) {
      setState(() => _error = 'Enter a valid attendee count.');
      return;
    }

    if (!_endsAt.isAfter(_startsAt)) {
      setState(() => _error = 'End time must be after start time.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final bookingId = widget.booking['booking_id'] as String;

      await _db.rpc(
        'rm_admin_update_booking',
        params: {
          'p_organization_id': widget.organizationId,
          'p_booking_id': bookingId,
          'p_room_id': _selectedRoomId,
          'p_title': title,
          'p_starts_at': _startsAt.toUtc().toIso8601String(),
          'p_ends_at': _endsAt.toUtc().toIso8601String(),
          'p_attendees': attendees,
          'p_status': _selectedStatus,
          'p_equipment_ids': _selectedEquipment.toList(),
        },
      );

      final saved =
          await _adminService.recalculateBookingDynamicTotals(bookingId);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Booking updated. Final total '
            '${_money(saved['quoted_total_cents'] as num)}.',
          ),
        ),
      );

      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _saving = false;
        _error = error is PostgrestException ? error.message : error.toString();
      });
    }
  }

  Widget _chargeOverrideCard() {
    final row = _liveBooking;
    if (row == null) return const SizedBox.shrink();

    final origSubtotal =
        (row['original_subtotal_cents'] as num?) ??
        (row['subtotal_cents'] as num?) ??
        0;
    final subtotal = (row['subtotal_cents'] as num?) ?? 0;
    final tax = (row['tax_cents'] as num?) ?? 0;
    final pst = (row['pst_cents'] as num?) ?? 0;
    final total = (row['quoted_total_cents'] as num?) ?? 0;
    final hasOverride = row['admin_override_subtotal_cents'] != null;
    final customerType = (row['booking_customer_type'] as String?) ?? 'internal';
    final feeWaived = row['fee_waived'] == true;
    final termsAccepted = row['terms_accepted_at'] as String?;
    final isPending = row['status'] == 'pending';

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Final Charge & Approval',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    Chip(
                      label: Text(
                        customerType == 'external'
                            ? 'External customer'
                            : 'Internal customer',
                      ),
                    ),
                    if (feeWaived) const Chip(label: Text('Member fee waived')),
                    if (hasOverride) const Chip(label: Text('Admin adjusted')),
                  ],
                ),
              ],
            ),
            if (termsAccepted != null) ...[
              const SizedBox(height: 4),
              Text(
                'Terms & Conditions agreed: '
                '${DateFormat.yMMMd().add_jm().format(DateTime.parse(termsAccepted).toLocal())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_partyDetails != null ||
                widget.booking['booked_by_email'] != null) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final name = ((_partyDetails?['booked_by_name'] ??
                              widget.booking['booked_by_name'])
                          as String? ??
                      '')
                      .trim();
                  final email = ((_partyDetails?['booked_by_email'] ??
                              widget.booking['booked_by_email'])
                          as String? ??
                      '')
                      .trim();
                  final approverEmail = ((_partyDetails?['approver_email'] ??
                              widget.booking['approver_email'])
                          as String? ??
                      '')
                      .trim();
                  final approvedAtRaw = (_partyDetails?['approved_at'] ??
                      widget.booking['approved_at']) as String?;
                  final partyText = name.isNotEmpty && email.isNotEmpty
                      ? '$name ($email)'
                      : (email.isNotEmpty ? email : name);

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (partyText.isNotEmpty)
                        SelectableText('Booked by: $partyText'),
                      if (approverEmail.isNotEmpty)
                        SelectableText(
                          'Approved by: $approverEmail'
                          '${approvedAtRaw != null ? ' · ${DateFormat.yMMMd().add_jm().format(DateTime.parse(approvedAtRaw).toLocal())}' : ''}',
                        )
                      else if (row['status'] == 'pending')
                        Text(
                          'Approver: Pending approval',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'System-calculated pre-tax subtotal (room & equipment): ${_money(origSubtotal)}',
            ),
            Text('Current pre-tax subtotal: ${_money(subtotal)}'),
            if (tax > 0 || pst > 0)
              Text('Taxes: ${_money(tax + pst)}'),
            Text(
              'Final total: ${_money(total)}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (!_isPaid) ...[
              const Divider(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _overrideSubtotalController,
                      enabled: !_overridingCharge && !_saving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Override pre-tax charge (CAD)',
                        prefixText: 'CA\$ ',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: TextField(
                      controller: _discountPercentController,
                      enabled: !_overridingCharge && !_saving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Discount %',
                        suffixText: '%',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: (_overridingCharge || _saving)
                        ? null
                        : () => _applyDiscountPercent(),
                    child: const Text('Apply %'),
                  ),
                  OutlinedButton(
                    onPressed: (_overridingCharge || _saving)
                        ? null
                        : () {
                            _discountPercentController.text = '100';
                            _overrideSubtotalController.text = '0.00';
                            _setAutoPriceNote(
                              'Fee waived by admin (all items including equipment)',
                            );
                            _applyChargeOverride(explicitCents: 0);
                          },
                    child: const Text('Waive (CA\$0)'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Quick discount (all items):',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  for (final preset in const [10.0, 15.0, 20.0, 25.0, 50.0])
                    ActionChip(
                      label: Text('${preset.toInt()}%'),
                      onPressed: (_overridingCharge || _saving)
                          ? null
                          : () => _applyDiscountPercent(preset),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _priceNoteController,
                enabled: !_overridingCharge && !_saving,
                maxLength: 160,
                decoration: const InputDecoration(
                  labelText: 'Charge adjustment note (optional)',
                  hintText:
                      'Shown on customer invoice/email (e.g. Community partner 50% discount)',
                  counterText: '',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: (_overridingCharge || _saving)
                        ? null
                        : () => _applyChargeOverride(),
                    icon: const Icon(Icons.price_change_outlined),
                    label: Text(
                      _overridingCharge ? 'Updating…' : 'Update final charge',
                    ),
                  ),
                  if (isPending)
                    FilledButton.icon(
                      onPressed: (_overridingCharge || _saving)
                          ? null
                          : () => _applyChargeOverride(approve: true),
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Apply charge & Approve booking'),
                    ),
                  if (hasOverride)
                    TextButton(
                      onPressed: (_overridingCharge || _saving)
                          ? null
                          : () {
                              _discountPercentController.clear();
                              _lastAutoPriceNote = null;
                              _applyChargeOverride(clearOverride: true);
                            },
                      child: const Text('Reset to calculated rate'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: RmBrandTitle(
          organizationId: widget.organizationId,
          title: 'Booking details',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_isPaid) ...[
            Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Paid booking (${_money((_liveBooking?['quoted_total_cents'] as num?) ?? (widget.booking['quoted_total_cents'] as num?) ?? 0)})',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Room, time, equipment, and final charge cannot be modified on a paid '
                      'booking. Issue a refund to cancel and rebook.',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          _chargeOverrideCard(),
          DropdownButtonFormField<String>(
            initialValue: _selectedRoomId,
            decoration: const InputDecoration(
              labelText: 'Room',
              border: OutlineInputBorder(),
            ),
            items: widget.rooms
                .map(
                  (room) => DropdownMenuItem(
                    value: room['room_id'] as String,
                    child: Text(room['room_name'] as String),
                  ),
                )
                .toList(),
            onChanged: _isPaid
                ? null
                : (value) {
                    if (value == null || value == _selectedRoomId) return;

                    setState(() {
                      _selectedRoomId = value;
                      _selectedEquipment = value == _originalRoomId
                          ? {..._originalEquipment}
                          : <String>{};
                    });

                    _loadEquipment();
                  },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _titleController,
            decoration: const InputDecoration(
              labelText: 'Booking title',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _attendeesController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Attendees',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPaid ? null : _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                    DateFormat('EEE, MMM d').format(_startsAt),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPaid ? null : () => _pickTime(isStart: true),
                  icon: const Icon(Icons.schedule),
                  label: Text(
                    'Start: ${DateFormat.jm().format(_startsAt)}',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPaid ? null : () => _pickTime(isStart: false),
                  icon: const Icon(Icons.schedule),
                  label: Text(
                    'End: ${DateFormat.jm().format(_endsAt)}',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Equipment', style: Theme.of(context).textTheme.titleMedium),
          if (_loadingEquipment)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(),
            )
          else if (_equipmentOptions.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('No equipment is set up for this room.'),
            )
          else
            for (final item in _equipmentOptions)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _selectedEquipment.contains(item['id']),
                onChanged: (_saving || _isPaid)
                    ? null
                    : (value) {
                        setState(() {
                          if (value == true) {
                            _selectedEquipment.add(item['id'] as String);
                          } else {
                            _selectedEquipment.remove(item['id']);
                          }
                        });
                      },
                title: Text(item['name'] as String),
                subtitle: Text(
                  '${_money(item['hourly_rate_cents'] as num)}/hour'
                  '${item['active'] == true ? '' : ' · inactive, kept on this booking'}',
                ),
              ),
          const SizedBox(height: 4),
          const Text(
            'Totals are recalculated using the room\'s day/hour rate schedule '
            'and any active admin charge override when you save.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _selectedStatus,
            decoration: const InputDecoration(
              labelText: 'Status',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(
                value: 'pending',
                child: Text('Pending'),
              ),
              DropdownMenuItem(
                value: 'confirmed',
                child: Text('Confirmed'),
              ),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() => _selectedStatus = value);
              }
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed:
                (_saving || _refunding || _overridingCharge) ? null : _saveChanges,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: const Text('Save schedule & booking changes'),
          ),
          if (_isPaid) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: (_saving || _refunding) ? null : _refundBooking,
              icon: _refunding
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.currency_exchange_outlined),
              label: Text(
                _refunding ? 'Refunding…' : 'Refund & cancel booking',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
