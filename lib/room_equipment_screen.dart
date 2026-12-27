import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef EquipmentRow = Map<String, dynamic>;

String _money(num cents) => NumberFormat.currency(
      locale: 'en_CA',
      symbol: 'CA\$',
    ).format(cents / 100);

String _equipmentError(Object error) {
  if (error is PostgrestException) return error.message;
  return 'Unable to complete the request. Please try again.';
}

class RoomEquipmentScreen extends StatefulWidget {
  const RoomEquipmentScreen({
    super.key,
    required this.roomId,
    required this.roomName,
  });

  final String roomId;
  final String roomName;

  @override
  State<RoomEquipmentScreen> createState() => _RoomEquipmentScreenState();
}

class _RoomEquipmentScreenState extends State<RoomEquipmentScreen> {
  SupabaseClient get _db => Supabase.instance.client;

  List<EquipmentRow> _items = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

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
      final data = await _db.rpc(
        'rm_admin_list_room_equipment',
        params: {'p_room_id': widget.roomId},
      );

      if (!mounted) return;

      setState(() {
        _items = (data as List)
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = _equipmentError(error);
      });
    }
  }

  Future<void> _edit([EquipmentRow? item]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _EquipmentFormDialog(
        roomId: widget.roomId,
        item: item,
      ),
    );

    if (saved == true) await _load();
  }

  Future<void> _toggleActive(EquipmentRow item) async {
    final makeActive = item['active'] != true;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await _db.rpc(
        'rm_admin_upsert_room_equipment',
        params: {
          'p_room_id': widget.roomId,
          'p_equipment_id': item['id'],
          'p_name': item['name'],
          'p_description': item['description'],
          'p_hourly_rate_cents': item['hourly_rate_cents'],
          'p_active': makeActive,
          'p_mandatory_for_internal': item['mandatory_for_internal'] == true,
          'p_mandatory_for_external': item['mandatory_for_external'] == true,
        },
      );

      if (!mounted) return;

      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _busy = false;
        _error = _equipmentError(error);
      });
    }
  }

  Future<void> _delete(EquipmentRow item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete equipment?'),
        content: Text(
          'Delete "${item['name']}"? Past bookings keep their price '
          'records. To hide it from new bookings instead, use Deactivate.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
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
      await _db.rpc(
        'rm_admin_delete_room_equipment',
        params: {'p_equipment_id': item['id']},
      );

      if (!mounted) return;

      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _busy = false;
        _error = _equipmentError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Equipment · ${widget.roomName}'),
        actions: [
          IconButton(
            tooltip: 'Refresh equipment',
            onPressed: _loading || _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add equipment'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) ...[
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (_items.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No equipment yet. Add items such as a projector, '
                        'microphone, or mandatory setup package for this room.',
                      ),
                    ),
                  )
                else
                  ..._items.map(_card),
              ],
            ),
    );
  }

  Widget _card(EquipmentRow item) {
    final active = item['active'] == true;
    final description = (item['description'] as String?) ?? '';
    final mandatoryInternal = item['mandatory_for_internal'] == true;
    final mandatoryExternal = item['mandatory_for_external'] == true;

    String? mandatoryLabel;
    if (mandatoryInternal && mandatoryExternal) {
      mandatoryLabel = 'Mandatory: Internal & External';
    } else if (mandatoryExternal) {
      mandatoryLabel = 'Mandatory: External customers';
    } else if (mandatoryInternal) {
      mandatoryLabel = 'Mandatory: Internal customers';
    }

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
                    item['name'] as String,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    if (mandatoryLabel != null)
                      Chip(label: Text(mandatoryLabel)),
                    Chip(label: Text(active ? 'Active' : 'Inactive')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('${_money(item['hourly_rate_cents'] as num)} / hour'),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(description),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _edit(item),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _toggleActive(item),
                  child: Text(active ? 'Deactivate' : 'Reactivate'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _delete(item),
                  child: const Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EquipmentFormDialog extends StatefulWidget {
  const _EquipmentFormDialog({required this.roomId, this.item});

  final String roomId;
  final EquipmentRow? item;

  @override
  State<_EquipmentFormDialog> createState() => _EquipmentFormDialogState();
}

class _EquipmentFormDialogState extends State<_EquipmentFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _rate;
  late bool _active;
  late bool _mandatoryInternal;
  late bool _mandatoryExternal;

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();

    final item = widget.item;

    _name = TextEditingController(text: (item?['name'] as String?) ?? '');
    _description =
        TextEditingController(text: (item?['description'] as String?) ?? '');
    _rate = TextEditingController(
      text: item == null
          ? '10.00'
          : ((item['hourly_rate_cents'] as num) / 100).toStringAsFixed(2),
    );
    _active = item?['active'] != false;
    _mandatoryInternal = item?['mandatory_for_internal'] == true;
    _mandatoryExternal = item?['mandatory_for_external'] == true;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final rate = double.tryParse(_rate.text.trim());

    if (name.isEmpty || name.length > 100) {
      setState(() => _error = 'Enter a name of 1 to 100 characters.');
      return;
    }

    if (rate == null || rate < 0 || rate > 100000) {
      setState(() => _error = 'Enter a valid hourly price.');
      return;
    }

    if (_description.text.trim().length > 500) {
      setState(() => _error = 'Description must be 500 characters or fewer.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await Supabase.instance.client.rpc(
        'rm_admin_upsert_room_equipment',
        params: {
          'p_room_id': widget.roomId,
          'p_equipment_id': widget.item?['id'],
          'p_name': name,
          'p_description': _description.text.trim(),
          'p_hourly_rate_cents': (rate * 100).round(),
          'p_active': _active,
          'p_mandatory_for_internal': _mandatoryInternal,
          'p_mandatory_for_external': _mandatoryExternal,
        },
      );

      if (!mounted) return;

      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _saving = false;
        _error = _equipmentError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.item != null;

    return AlertDialog(
      title: Text(editing ? 'Edit equipment' : 'Add equipment'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _name,
                enabled: !_saving,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'For example: Projector or AV Supervisor Package',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _description,
                enabled: !_saving,
                maxLines: 2,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _rate,
                enabled: !_saving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Price per hour (CAD)',
                  prefixText: 'CA\$ ',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Available to rent'),
                value: _active,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _active = value),
              ),
              const Divider(height: 20),
              Text(
                'Mandatory booking requirement',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Mandatory for internal customers'),
                subtitle: const Text(
                  'Automatically included and locked when internal members book this room.',
                ),
                value: _mandatoryInternal,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _mandatoryInternal = v ?? false),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Mandatory for external customers'),
                subtitle: const Text(
                  'Automatically included and locked when external public customers book this room.',
                ),
                value: _mandatoryExternal,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _mandatoryExternal = v ?? false),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}
