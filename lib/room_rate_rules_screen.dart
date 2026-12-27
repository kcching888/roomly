import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_service.dart';

String _money(num cents) => NumberFormat.currency(
      locale: 'en_CA',
      symbol: 'CA\$',
    ).format(cents / 100);

String _ruleError(Object error) {
  if (error is PostgrestException) return error.message;
  return 'Unable to complete the request. Please try again.';
}

const List<({int dow, String short, String full})> _weekdays = [
  (dow: 0, short: 'Sun', full: 'Sunday'),
  (dow: 1, short: 'Mon', full: 'Monday'),
  (dow: 2, short: 'Tue', full: 'Tuesday'),
  (dow: 3, short: 'Wed', full: 'Wednesday'),
  (dow: 4, short: 'Thu', full: 'Thursday'),
  (dow: 5, short: 'Fri', full: 'Friday'),
  (dow: 6, short: 'Sat', full: 'Saturday'),
];

String _formatDays(List<dynamic> rawDays) {
  final set = rawDays.map((d) => (d as num).toInt()).toSet();
  if (set.length == 7) return 'Every day';
  if (set.length == 5 && set.containsAll([1, 2, 3, 4, 5])) {
    return 'Mon–Fri (Weekdays)';
  }
  if (set.length == 2 && set.containsAll([0, 6])) {
    return 'Sat–Sun (Weekends)';
  }
  return _weekdays
      .where((w) => set.contains(w.dow))
      .map((w) => w.short)
      .join(', ');
}

String _shortTime(String raw) {
  if (raw.length >= 5) return raw.substring(0, 5);
  return raw;
}

class RoomRateRulesScreen extends StatefulWidget {
  const RoomRateRulesScreen({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.baseHourlyRateCents,
  });

  final String roomId;
  final String roomName;
  final int baseHourlyRateCents;

  @override
  State<RoomRateRulesScreen> createState() => _RoomRateRulesScreenState();
}

class _RoomRateRulesScreenState extends State<RoomRateRulesScreen> {
  late final AdminService _adminService;
  List<AdminRow> _rules = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _adminService = AdminService(Supabase.instance.client);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final data = await _adminService.listRoomRateRules(widget.roomId);
      if (!mounted) return;
      setState(() {
        _rules = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _ruleError(error);
      });
    }
  }

  Future<void> _edit([AdminRow? rule]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RateRuleFormDialog(
        roomId: widget.roomId,
        baseHourlyRateCents: widget.baseHourlyRateCents,
        rule: rule,
      ),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _toggleActive(AdminRow rule) async {
    final makeActive = rule['active'] != true;
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final days = (rule['days_of_week'] as List)
          .map((d) => (d as num).toInt())
          .toList();
      await _adminService.saveRoomRateRule(
        roomId: widget.roomId,
        ruleId: rule['id'] as String,
        label: (rule['label'] as String?) ?? '',
        daysOfWeek: days,
        startTime: rule['start_time'] as String,
        endTime: rule['end_time'] as String,
        hourlyRateCents: (rule['hourly_rate_cents'] as num).toInt(),
        priority: (rule['priority'] as num?)?.toInt() ?? 0,
        active: makeActive,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _ruleError(error);
      });
    }
  }

  Future<void> _remove(AdminRow rule) async {
    final label = ((rule['label'] as String?) ?? '').trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove rate rule?'),
        content: Text(
          'Remove "${label.isEmpty ? 'Custom rate' : label}"? '
          'Existing bookings keep their quoted totals.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await _adminService.archiveRoomRateRule(rule['id'] as String);
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _ruleError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Rate schedule · ${widget.roomName}'),
        actions: [
          IconButton(
            tooltip: 'Refresh rate rules',
            onPressed: _loading || _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add rate rule'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              children: [
                if (_busy) const LinearProgressIndicator(),
                Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Default room rate: ${_money(widget.baseHourlyRateCents)} / hour',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Applies automatically to any day or hour not covered by '
                          'an active custom rate rule below. Bookings crossing '
                          'multiple time bands are prorated automatically.',
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_error != null) ...[
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_rules.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No custom day/hour rates configured yet. Add rules for '
                        'evening, weekend, or off-peak pricing.',
                      ),
                    ),
                  )
                else
                  ..._rules.map(_ruleCard),
              ],
            ),
    );
  }

  Widget _ruleCard(AdminRow rule) {
    final active = rule['active'] == true;
    final label = ((rule['label'] as String?) ?? '').trim();
    final rate = (rule['hourly_rate_cents'] as num).toInt();
    final priority = (rule['priority'] as num?)?.toInt() ?? 0;
    final start = _shortTime(rule['start_time'] as String);
    final end = _shortTime(rule['end_time'] as String);
    final daysText = _formatDays(rule['days_of_week'] as List);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label.isEmpty ? 'Custom rate' : label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(label: Text(active ? 'Active' : 'Inactive')),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${_money(rate)} / hour · $start–$end',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 4),
            Text('Days: $daysText${priority != 0 ? ' · Priority $priority' : ''}'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _edit(rule),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _toggleActive(rule),
                  child: Text(active ? 'Deactivate' : 'Reactivate'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _remove(rule),
                  child: const Text('Remove'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RateRuleFormDialog extends StatefulWidget {
  const _RateRuleFormDialog({
    required this.roomId,
    required this.baseHourlyRateCents,
    this.rule,
  });

  final String roomId;
  final int baseHourlyRateCents;
  final AdminRow? rule;

  @override
  State<_RateRuleFormDialog> createState() => _RateRuleFormDialogState();
}

class _RateRuleFormDialogState extends State<_RateRuleFormDialog> {
  late final AdminService _adminService;
  late final TextEditingController _label;
  late final TextEditingController _rate;
  late final TextEditingController _priority;
  late Set<int> _days;
  late TimeOfDay _start;
  late TimeOfDay _end;
  late bool _active;

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _adminService = AdminService(Supabase.instance.client);
    final rule = widget.rule;

    _label = TextEditingController(text: (rule?['label'] as String?) ?? '');
    _rate = TextEditingController(
      text: (((rule?['hourly_rate_cents'] as num?) ?? widget.baseHourlyRateCents) /
              100)
          .toStringAsFixed(2),
    );
    _priority = TextEditingController(
      text: '${(rule?['priority'] as num?)?.toInt() ?? 0}',
    );
    _days = rule == null
        ? {1, 2, 3, 4, 5}
        : (rule['days_of_week'] as List)
            .map((d) => (d as num).toInt())
            .toSet();
    _start = _parseTime(rule?['start_time'], const TimeOfDay(hour: 17, minute: 0));
    _end = _parseTime(rule?['end_time'], const TimeOfDay(hour: 22, minute: 0));
    _active = rule?['active'] != false;
  }

  TimeOfDay _parseTime(dynamic raw, TimeOfDay fallback) {
    if (raw is! String || raw.length < 5) return fallback;
    final parts = raw.split(':');
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return fallback;
    return TimeOfDay(hour: h, minute: m);
  }

  String _timeSql(TimeOfDay t) {
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m:00';
  }

  @override
  void dispose() {
    _label.dispose();
    _rate.dispose();
    _priority.dispose();
    super.dispose();
  }

  Future<void> _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _start : _end,
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _start = picked;
      } else {
        _end = picked;
      }
    });
  }

  Future<void> _save() async {
    final rateVal = double.tryParse(_rate.text.trim());
    final priorityVal = int.tryParse(_priority.text.trim()) ?? 0;

    if (_days.isEmpty) {
      setState(() => _error = 'Select at least one day of the week.');
      return;
    }
    if (rateVal == null || rateVal < 0 || rateVal > 100000) {
      setState(() => _error = 'Enter a valid hourly rate.');
      return;
    }
    if (_start.hour * 60 + _start.minute >= _end.hour * 60 + _end.minute) {
      setState(() => _error = 'Start time must be earlier than end time.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final sortedDays = _days.toList()..sort();
      await _adminService.saveRoomRateRule(
        roomId: widget.roomId,
        ruleId: widget.rule?['id'] as String?,
        label: _label.text.trim(),
        daysOfWeek: sortedDays,
        startTime: _timeSql(_start),
        endTime: _timeSql(_end),
        hourlyRateCents: (rateVal * 100).round(),
        priority: priorityVal,
        active: _active,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _ruleError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.rule != null;

    return AlertDialog(
      title: Text(editing ? 'Edit rate rule' : 'Add rate rule'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _label,
                enabled: !_saving,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Rule label',
                  hintText: 'For example: Evening peak or Weekend rate',
                ),
              ),
              const SizedBox(height: 12),
              Text('Days of week', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final w in _weekdays)
                    FilterChip(
                      label: Text(w.short),
                      selected: _days.contains(w.dow),
                      onSelected: _saving
                          ? null
                          : (selected) {
                              setState(() {
                                if (selected) {
                                  _days.add(w.dow);
                                } else {
                                  _days.remove(w.dow);
                                }
                              });
                            },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _days = {1, 2, 3, 4, 5}),
                    child: const Text('Weekdays'),
                  ),
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _days = {0, 6}),
                    child: const Text('Weekends'),
                  ),
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _days = {0, 1, 2, 3, 4, 5, 6}),
                    child: const Text('All days'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: _saving ? null : () => _pickTime(true),
                    icon: const Icon(Icons.schedule),
                    label: Text('From ${_start.format(context)}'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : () => _pickTime(false),
                    icon: const Icon(Icons.schedule),
                    label: Text('To ${_end.format(context)}'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _rate,
                      enabled: !_saving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Hourly rate (CAD)',
                        prefixText: 'CA\$ ',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 130,
                    child: TextField(
                      controller: _priority,
                      enabled: !_saving,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Priority',
                        helperText: 'Higher wins',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Rule active'),
                value: _active,
                onChanged: _saving ? null : (v) => setState(() => _active = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save rule'),
        ),
      ],
    );
  }
}
