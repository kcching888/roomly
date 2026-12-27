import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import 'roomly_customization.dart';

typedef SlotRow = Map<String, dynamic>;

String _slotMoney(num cents) => NumberFormat.currency(
      locale: 'en_CA',
      symbol: 'CA\$',
    ).format(cents / 100);

class AvailabilitySlotExplorer extends StatefulWidget {
  const AvailabilitySlotExplorer({
    super.key,
    required this.organizationId,
    required this.timezone,
    required this.horizonDays,
    required this.guestsController,
    required this.onChooseSlot,
    this.organizationAddress = '',
  });

  final String organizationId;
  final String timezone;
  final int horizonDays;
  final TextEditingController guestsController;
  final String organizationAddress;
  final Future<void> Function(
    SlotRow room,
    DateTime startUtc,
    DateTime endUtc,
    int attendees,
  ) onChooseSlot;

  @override
  State<AvailabilitySlotExplorer> createState() =>
      _AvailabilitySlotExplorerState();
}

class _AvailabilitySlotExplorerState extends State<AvailabilitySlotExplorer> {
  SupabaseClient get _db => Supabase.instance.client;

  bool _loading = true;
  String? _error;
  List<SlotRow> _roomEntries = [];
  List<String> _dates = [];
  String? _selectedDate;
  String? _selectedRoomFilter;
  bool _showSevenDayOverview = false;
  int _effectiveHorizon = 30;

  @override
  void initState() {
    super.initState();
    _effectiveHorizon = widget.horizonDays;
    _loadAvailability();
  }

  @override
  void didUpdateWidget(covariant AvailabilitySlotExplorer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.organizationId != widget.organizationId ||
        oldWidget.horizonDays != widget.horizonDays) {
      _effectiveHorizon = widget.horizonDays;
      _loadAvailability();
    }
  }

  int get _parsedGuests {
    final g = int.tryParse(widget.guestsController.text.trim());
    if (g == null || g < 1) return 1;
    if (g > 10000) return 10000;
    return g;
  }

  Future<void> _loadAvailability() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final response = await _db.rpc(
        'rm_room_availability_window',
        params: {
          'p_organization_id': widget.organizationId,
          'p_days': widget.horizonDays,
          'p_attendees': _parsedGuests,
        },
      );

      if (!mounted) return;

      final payload = Map<String, dynamic>.from(response as Map);
      final rooms = (payload['rooms'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final horizon =
          (payload['booking_horizon_days'] as num?)?.toInt() ??
          widget.horizonDays;

      final dateSet = <String>{};
      for (final entry in rooms) {
        final days = entry['days'] as List? ?? [];
        for (final d in days) {
          final dateStr = (d as Map)['date'] as String?;
          if (dateStr != null) dateSet.add(dateStr);
        }
      }
      final sortedDates = dateSet.toList()..sort();

      if (sortedDates.isEmpty) {
        final startStr = payload['start_date'] as String?;
        final endStr = payload['end_date'] as String?;
        if (startStr != null && endStr != null) {
          var cursor = DateTime.parse(startStr);
          final end = DateTime.parse(endStr);
          while (!cursor.isAfter(end)) {
            sortedDates.add(DateFormat('yyyy-MM-dd').format(cursor));
            cursor = cursor.add(const Duration(days: 1));
          }
        }
      }

      String? nextSelected = _selectedDate;
      if (nextSelected == null || !sortedDates.contains(nextSelected)) {
        nextSelected = sortedDates.isNotEmpty ? sortedDates.first : null;
        // Prefer the first date that actually has at least one open slot.
        for (final dateStr in sortedDates) {
          if (_openRoomCountForDate(rooms, dateStr, _selectedRoomFilter) > 0) {
            nextSelected = dateStr;
            break;
          }
        }
      }

      if (_selectedRoomFilter != null &&
          !rooms.any(
            (r) => (r['room'] as Map)['id'] == _selectedRoomFilter,
          )) {
        _selectedRoomFilter = null;
      }

      setState(() {
        _roomEntries = rooms;
        _dates = sortedDates;
        _selectedDate = nextSelected;
        _effectiveHorizon = horizon;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is PostgrestException
            ? error.message
            : 'Unable to load available slots. Please try again.';
      });
    }
  }

  int _openRoomCountForDate(
    List<SlotRow> entries,
    String dateStr,
    String? roomFilter,
  ) {
    var count = 0;
    for (final entry in entries) {
      final room = Map<String, dynamic>.from(entry['room'] as Map);
      if (roomFilter != null && room['id'] != roomFilter) continue;
      final days = entry['days'] as List? ?? [];
      for (final d in days) {
        final dayMap = d as Map;
        if (dayMap['date'] == dateStr) {
          final slots = dayMap['free_slots'] as List? ?? [];
          if (slots.isNotEmpty) count++;
          break;
        }
      }
    }
    return count;
  }

  List<SlotRow> _slotsForRoomOnDate(SlotRow entry, String dateStr) {
    final days = entry['days'] as List? ?? [];
    for (final d in days) {
      final dayMap = d as Map;
      if (dayMap['date'] == dateStr) {
        return (dayMap['free_slots'] as List? ?? [])
            .map((s) => Map<String, dynamic>.from(s as Map))
            .toList();
      }
    }
    return const [];
  }

  String _formatLocalTime(DateTime utc) {
    final loc = tz.getLocation(widget.timezone);
    final local = tz.TZDateTime.from(utc, loc);
    return DateFormat('h:mm a').format(local);
  }

  Future<void> _pickSlotRange(SlotRow room, SlotRow slot) async {
    final slotStart = DateTime.parse(slot['starts_at'] as String).toUtc();
    final slotEnd = DateTime.parse(slot['ends_at'] as String).toUtc();

    final picked = await showDialog<(DateTime, DateTime)>(
      context: context,
      builder: (_) => _SlotDurationPickerDialog(
        roomName: room['name'] as String,
        timezone: widget.timezone,
        slotStartUtc: slotStart,
        slotEndUtc: slotEnd,
      ),
    );

    if (picked == null || !mounted) return;
    await widget.onChooseSlot(room, picked.$1, picked.$2, _parsedGuests);
    if (mounted) {
      await _loadAvailability();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visibleEntries = _selectedRoomFilter == null
        ? _roomEntries
        : _roomEntries
            .where((e) => (e['room'] as Map)['id'] == _selectedRoomFilter)
            .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 140,
                      child: TextField(
                        controller: widget.guestsController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Guests',
                        ),
                        onSubmitted: (_) => _loadAvailability(),
                      ),
                    ),
                    if (_roomEntries.length > 1)
                      SizedBox(
                        width: 240,
                        child: DropdownButtonFormField<String?>(
                          initialValue: _selectedRoomFilter,
                          decoration: const InputDecoration(
                            labelText: 'Filter by room',
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All eligible rooms'),
                            ),
                            ..._roomEntries.map((entry) {
                              final r = entry['room'] as Map;
                              return DropdownMenuItem<String?>(
                                value: r['id'] as String,
                                child: Text(
                                  r['name'] as String,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }),
                          ],
                          onChanged: (value) {
                            setState(() => _selectedRoomFilter = value);
                          },
                        ),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: _loading ? null : _loadAvailability,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Update slots'),
                    ),
                    FilterChip(
                      label: const Text('7-day matrix view'),
                      selected: _showSevenDayOverview,
                      onSelected: (v) =>
                          setState(() => _showSevenDayOverview = v),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Showing available time slots across the next $_effectiveHorizon days '
                  '(${widget.timezone}). Tap any open slot to choose your booking duration.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: LinearProgressIndicator(),
          )
        else if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _error!,
                    style: TextStyle(color: scheme.error),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: _loadAvailability,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          )
        else if (_roomEntries.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No eligible rooms match this guest count.',
              ),
            ),
          )
        else ...[
          SizedBox(
            height: 88,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _dates.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final dateStr = _dates[index];
                final parsed = DateTime.parse(dateStr);
                final selected = dateStr == _selectedDate;
                final openCount = _openRoomCountForDate(
                  _roomEntries,
                  dateStr,
                  _selectedRoomFilter,
                );

                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _selectedDate = dateStr),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 96,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.primary
                          : openCount > 0
                              ? scheme.surface
                              : scheme.surfaceContainerHighest.withValues(
                                  alpha: 0.5,
                                ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? scheme.primary
                            : openCount > 0
                                ? scheme.outlineVariant
                                : Colors.transparent,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          DateFormat('EEE').format(parsed),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? scheme.onPrimary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          DateFormat('MMM d').format(parsed),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? scheme.onPrimary
                                : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          openCount > 0
                              ? '$openCount open'
                              : 'Full',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? scheme.onPrimary
                                : openCount > 0
                                    ? scheme.primary
                                    : scheme.outline,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 20),
          if (_selectedDate != null) ...[
            Text(
              _showSevenDayOverview
                  ? '7-day availability starting ${DateFormat('EEE, MMM d, yyyy').format(DateTime.parse(_selectedDate!))}'
                  : 'Available slots on ${DateFormat('EEEE, MMMM d, yyyy').format(DateTime.parse(_selectedDate!))}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            for (final entry in visibleEntries) _buildRoomSlotCard(entry),
          ],
        ],
      ],
    );
  }

  Widget _buildRoomSlotCard(SlotRow entry) {
    final scheme = Theme.of(context).colorScheme;
    final room = Map<String, dynamic>.from(entry['room'] as Map);
    final rateRules = (entry['rate_rules'] as List? ?? [])
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
    final mandatoryEq = (entry['mandatory_equipment'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final startIdx = _selectedDate == null ? 0 : _dates.indexOf(_selectedDate!);
    final displayDates = _showSevenDayOverview
        ? _dates.skip(startIdx < 0 ? 0 : startIdx).take(7).toList()
        : [?_selectedDate];

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RmMediaImage(
            organizationId: widget.organizationId,
            kind: 'room',
            roomId: room['id'] as String,
            height: 150,
            width: double.infinity,
            fit: BoxFit.cover,
            fallback: Container(
              height: 120,
              color: scheme.surfaceContainerHighest,
              alignment: Alignment.center,
              child: const Icon(Icons.meeting_room_outlined, size: 42),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        room['name'] as String,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    Text(
                      'Base ${_slotMoney(room['hourly_rate_cents'] as num)}/hr',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (((room['location'] as String?) ?? '').isNotEmpty)
                      room['location'] as String,
                    'Up to ${room['capacity']} guests',
                    room['requires_approval'] == true
                        ? 'Approval required'
                        : 'Instant confirmation',
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (widget.organizationAddress.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        size: 16,
                        color: scheme.primary,
                      ),
                      Text(
                        widget.organizationAddress.trim(),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () {
                          final query = Uri.encodeComponent(
                            widget.organizationAddress.trim(),
                          );
                          launchUrl(
                            Uri.parse(
                              'https://www.google.com/maps/search/?api=1&query=$query',
                            ),
                            mode: LaunchMode.externalApplication,
                          );
                        },
                        icon: const Icon(Icons.map_outlined, size: 16),
                        label: const Text('Google Maps'),
                      ),
                    ],
                  ),
                ],
                if (rateRules.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: rateRules.map((rule) {
                      final lbl = ((rule['label'] as String?) ?? '').trim();
                      return Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.schedule, size: 15),
                        label: Text(
                          '${lbl.isEmpty ? 'Custom' : lbl}: '
                          '${rule['start_time']}–${rule['end_time']} '
                          '(${_slotMoney(rule['hourly_rate_cents'] as num)}/hr)',
                        ),
                      );
                    }).toList(),
                  ),
                ],
                if (mandatoryEq.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Mandatory equipment: '
                    '${mandatoryEq.map((e) => '${e['name']} (${_slotMoney(e['hourly_rate_cents'] as num)}/hr)').join(', ')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const Divider(height: 24),
                for (final dStr in displayDates) ...[
                  if (_showSevenDayOverview)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6, top: 4),
                      child: Text(
                        DateFormat('EEE, MMM d').format(DateTime.parse(dStr)),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  Builder(
                    builder: (context) {
                      final slots = _slotsForRoomOnDate(entry, dStr);
                      if (slots.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'No open slots remaining on this day.',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: slots.map((slot) {
                            final sUtc = DateTime.parse(
                              slot['starts_at'] as String,
                            ).toUtc();
                            final eUtc = DateTime.parse(
                              slot['ends_at'] as String,
                            ).toUtc();
                            final mins =
                                (slot['duration_minutes'] as num).toInt();
                            final hrsText = mins % 60 == 0
                                ? '${mins ~/ 60}h'
                                : '${(mins / 60).toStringAsFixed(1)}h';

                            return ActionChip(
                              avatar: Icon(
                                Icons.event_available_outlined,
                                size: 18,
                                color: scheme.primary,
                              ),
                              label: Text(
                                '${_formatLocalTime(sUtc)} – ${_formatLocalTime(eUtc)} ($hrsText open)',
                              ),
                              onPressed: () => _pickSlotRange(room, slot),
                            );
                          }).toList(),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SlotDurationPickerDialog extends StatefulWidget {
  const _SlotDurationPickerDialog({
    required this.roomName,
    required this.timezone,
    required this.slotStartUtc,
    required this.slotEndUtc,
  });

  final String roomName;
  final String timezone;
  final DateTime slotStartUtc;
  final DateTime slotEndUtc;

  @override
  State<_SlotDurationPickerDialog> createState() =>
      _SlotDurationPickerDialogState();
}

class _SlotDurationPickerDialogState extends State<_SlotDurationPickerDialog> {
  late final List<DateTime> _startChoices;
  late DateTime _selectedStart;
  late DateTime _selectedEnd;

  @override
  void initState() {
    super.initState();
    _startChoices = [];
    var cursor = widget.slotStartUtc;
    final latestStart =
        widget.slotEndUtc.subtract(const Duration(minutes: 30));
    while (!cursor.isAfter(latestStart)) {
      _startChoices.add(cursor);
      cursor = cursor.add(const Duration(minutes: 30));
    }
    if (_startChoices.isEmpty) {
      _startChoices.add(widget.slotStartUtc);
    }
    _selectedStart = _startChoices.first;

    final preferredEnd = _selectedStart.add(const Duration(hours: 2));
    _selectedEnd = preferredEnd.isAfter(widget.slotEndUtc)
        ? widget.slotEndUtc
        : preferredEnd;
  }

  List<DateTime> get _endChoices {
    final list = <DateTime>[];
    var cursor = _selectedStart.add(const Duration(minutes: 30));
    final maxAllowed = _selectedStart.add(const Duration(hours: 12));
    final cap = maxAllowed.isBefore(widget.slotEndUtc)
        ? maxAllowed
        : widget.slotEndUtc;
    while (!cursor.isAfter(cap)) {
      list.add(cursor);
      cursor = cursor.add(const Duration(minutes: 30));
    }
    if (list.isEmpty && cap.isAfter(_selectedStart)) {
      list.add(cap);
    }
    return list;
  }

  String _fmt(DateTime utc) {
    final local = tz.TZDateTime.from(utc, tz.getLocation(widget.timezone));
    return DateFormat('h:mm a').format(local);
  }

  String _fmtDate(DateTime utc) {
    final local = tz.TZDateTime.from(utc, tz.getLocation(widget.timezone));
    return DateFormat('EEEE, MMM d, yyyy').format(local);
  }

  @override
  Widget build(BuildContext context) {
    final ends = _endChoices;
    if (!ends.contains(_selectedEnd) && ends.isNotEmpty) {
      _selectedEnd = ends.first;
    }
    final durationMins = _selectedEnd.difference(_selectedStart).inMinutes;
    final hrsLabel = durationMins % 60 == 0
        ? '${durationMins ~/ 60} hour${durationMins == 60 ? '' : 's'}'
        : '${(durationMins / 60).toStringAsFixed(1)} hours';

    return AlertDialog(
      title: Text('Choose booking time · ${widget.roomName}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_fmtDate(widget.slotStartUtc)),
            const SizedBox(height: 4),
            Text(
              'Available window: ${_fmt(widget.slotStartUtc)} – ${_fmt(widget.slotEndUtc)} '
              '(${widget.timezone})',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<DateTime>(
              initialValue: _selectedStart,
              decoration: const InputDecoration(
                labelText: 'Start time',
                border: OutlineInputBorder(),
              ),
              items: _startChoices
                  .map(
                    (dt) => DropdownMenuItem(
                      value: dt,
                      child: Text(_fmt(dt)),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val == null) return;
                setState(() {
                  _selectedStart = val;
                  final candidate = val.add(const Duration(hours: 1));
                  final maxCap = val.add(const Duration(hours: 12));
                  final effectiveCap = maxCap.isBefore(widget.slotEndUtc)
                      ? maxCap
                      : widget.slotEndUtc;
                  _selectedEnd = candidate.isAfter(effectiveCap)
                      ? effectiveCap
                      : candidate;
                });
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<DateTime>(
              initialValue: ends.contains(_selectedEnd)
                  ? _selectedEnd
                  : (ends.isNotEmpty ? ends.first : null),
              decoration: const InputDecoration(
                labelText: 'End time (up to 12 hours)',
                border: OutlineInputBorder(),
              ),
              items: ends
                  .map(
                    (dt) => DropdownMenuItem(
                      value: dt,
                      child: Text(_fmt(dt)),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() => _selectedEnd = val);
                }
              },
            ),
            const SizedBox(height: 12),
            Text(
              'Selected duration: $hrsLabel',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: ends.isEmpty
              ? null
              : () => Navigator.pop(context, (_selectedStart, _selectedEnd)),
          icon: const Icon(Icons.arrow_forward),
          label: const Text('Continue to booking'),
        ),
      ],
    );
  }
}
