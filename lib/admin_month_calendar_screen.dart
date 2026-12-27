import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/timezone.dart' as tz;

import 'admin_service.dart';
import 'canadian_holidays.dart';
import 'roomly_customization.dart';

String _formatPartyLabel(Map<String, dynamic> booking) {
  final name = ((booking['booked_by_name'] as String?) ?? '').trim();
  final email = ((booking['booked_by_email'] as String?) ?? '').trim();
  if (name.isNotEmpty && email.isNotEmpty) return '$name ($email)';
  if (email.isNotEmpty) return email;
  if (name.isNotEmpty) return name;
  return 'Unknown';
}

class AdminMonthCalendarScreen extends StatefulWidget {
  const AdminMonthCalendarScreen({
    super.key,
    required this.organizationId,
    required this.organizationName,
    required this.timezone,
    required this.initialDay,
    this.onBookingSelected,
    this.myBookingsOnly = false,
    this.province,
  });

  final String organizationId;
  final String organizationName;
  final String timezone;
  final DateTime initialDay;
  final ValueChanged<Map<String, dynamic>>? onBookingSelected;
  final bool myBookingsOnly;
  final String? province;

  @override
  State<AdminMonthCalendarScreen> createState() =>
      _AdminMonthCalendarScreenState();
}

class _AdminMonthCalendarScreenState extends State<AdminMonthCalendarScreen> {
  final _db = Supabase.instance.client;

  late DateTime _month;

  Map<String, Map<String, dynamic>> _days = {};

  bool _loading = true;
  bool _sundayFirst = true;
  String? _error;
  int _requestId = 0;

  static const _weekdaysSundayFirst = [
    'Sun',
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
  ];

  static const _weekdaysMondayFirst = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  @override
  void initState() {
    super.initState();

    _month = DateTime(
      widget.initialDay.year,
      widget.initialDay.month,
      1,
    );

    _loadMonth();
  }

  String _dateKey(DateTime day) {
    return DateFormat('yyyy-MM-dd').format(day);
  }

  DateTime _facilityToday() {
    final now = tz.TZDateTime.now(
      tz.getLocation(widget.timezone),
    );

    return DateTime(now.year, now.month, now.day);
  }

  tz.TZDateTime _toFacilityTime(String iso) {
    return tz.TZDateTime.from(
      DateTime.parse(iso),
      tz.getLocation(widget.timezone),
    );
  }

  String _compactTime(tz.TZDateTime dt) {
    final minute = dt.minute;
    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final suffix = dt.hour < 12 ? 'a' : 'p';
    return minute == 0
        ? '$hour12$suffix'
        : '$hour12:${minute.toString().padLeft(2, '0')}$suffix';
  }

  String _slotRange(Map<String, dynamic> booking, {bool compact = false}) {
    final start = _toFacilityTime(booking['booking_starts_at'] as String);
    final end = _toFacilityTime(booking['booking_ends_at'] as String);
    if (compact) {
      return '${_compactTime(start)}–${_compactTime(end)}';
    }
    return '${DateFormat.jm().format(start)}–${DateFormat.jm().format(end)}';
  }

  Future<void> _loadMonth() async {
    final requestId = ++_requestId;
    final requestedMonth = _month;

    setState(() {
      _loading = true;
      _error = null;
      _days = {};
    });

    try {
      final service = AdminService(_db);
      final result = widget.myBookingsOnly
          ? await service.myMonthSchedule(
              organizationId: widget.organizationId,
              month: requestedMonth,
            )
          : await service.monthSchedule(
              organizationId: widget.organizationId,
              month: requestedMonth,
            );

      final days = <String, Map<String, dynamic>>{};

      for (final row in result) {
        final day = DateTime.parse(row['booking_day'] as String);
        days[_dateKey(day)] = row;
      }

      if (!mounted || requestId != _requestId) return;

      setState(() {
        _days = days;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;

      setState(() {
        _loading = false;
        _error = error is PostgrestException ? error.message : error.toString();
      });
    }
  }

  void _changeMonth(int offset) {
    setState(() {
      _month = DateTime(
        _month.year,
        _month.month + offset,
        1,
      );
    });

    _loadMonth();
  }

  void _showThisMonth() {
    final today = _facilityToday();

    setState(() {
      _month = DateTime(today.year, today.month, 1);
    });

    _loadMonth();
  }

  bool _openingDay = false;

  Future<void> _selectDay(DateTime day) async {
    if (_openingDay) return;
    if (widget.myBookingsOnly) {
      final data = _days[_dateKey(day)];
      final bookings = (data?['bookings'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (bookings.isEmpty) return;

      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'My bookings · ${DateFormat.MMMd().format(day)}',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    itemCount: bookings.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final booking = bookings[index];
                      final status =
                          (booking['booking_status'] as String?) ?? '';
                      final approverEmail =
                          ((booking['approver_email'] as String?) ?? '').trim();
                      final details = <String>[
                        '${booking['room_name']} · ${_slotRange(booking)} (${status.toUpperCase()})',
                        'Booked by: ${_formatPartyLabel(booking)}',
                        if (approverEmail.isNotEmpty)
                          'Approved by: $approverEmail',
                      ];
                      return ListTile(
                        title: Text('${booking['booking_title']}'),
                        subtitle: Text(details.join('\n')),
                        isThreeLine: true,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    if (widget.onBookingSelected == null) {
      Navigator.pop<DateTime>(context, day);
      return;
    }
    _openingDay = true;
    try {
      final schedule = await AdminService(_db).daySchedule(
        organizationId: widget.organizationId,
        day: day,
      );
      final bookings = schedule
          .where((row) => row['booking_id'] != null)
          .toList()
        ..sort(
          (a, b) => DateTime.parse(a['booking_starts_at'] as String).compareTo(
            DateTime.parse(b['booking_starts_at'] as String),
          ),
        );
      if (!mounted) return;
      if (bookings.isEmpty) {
        Navigator.pop<DateTime>(context, day);
        return;
      }
      final selected = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.65,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Choose a booking · ${DateFormat.MMMd().format(day)}',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    itemCount: bookings.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final booking = bookings[index];
                      final status =
                          (booking['booking_status'] as String?) ?? '';
                      final approverEmail =
                          ((booking['approver_email'] as String?) ?? '').trim();
                      final details = <String>[
                        '${booking['room_name']} · ${_slotRange(booking)} (${status.toUpperCase()})',
                        'Booked by: ${_formatPartyLabel(booking)}',
                        if (approverEmail.isNotEmpty)
                          'Approved by: $approverEmail',
                      ];
                      return ListTile(
                        title: Text('${booking['booking_title']}'),
                        subtitle: Text(details.join('\n')),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.pop(sheetContext, booking),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || selected == null) return;
      widget.onBookingSelected?.call(selected);
      Navigator.pop<DateTime>(context, day);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load bookings: $error')),
        );
      }
    } finally {
      _openingDay = false;
    }
  }

  Widget _dayCell(DateTime day, {required bool compact}) {
    final scheme = Theme.of(context).colorScheme;
    final data = _days[_dateKey(day)];

    final pending = (data?['pending_count'] as num?)?.toInt() ?? 0;
    final confirmed = (data?['confirmed_count'] as num?)?.toInt() ?? 0;
    final total = pending + confirmed;
    final dayBookings = (data?['bookings'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final isToday = _dateKey(day) == _dateKey(_facilityToday());
    final isSunday = day.weekday == DateTime.sunday;
    final holidayName = canadianHolidayName(day, provinceCode: widget.province);
    final isRedDate = isSunday || holidayName != null;
    final redColor = Colors.red.shade700;

    final tooltipLines = <String>[
      DateFormat('EEEE, MMMM d').format(day),
      if (holidayName != null) 'Canadian Holiday: $holidayName',
      '$confirmed confirmed · $pending pending',
      for (final b in dayBookings) ...[
        '• ${b['room_name']} · ${_slotRange(b)} (${b['booking_status']}) — ${_formatPartyLabel(b)}'
            '${((b['approver_email'] as String?) ?? '').trim().isNotEmpty ? ' · Approved by ${b['approver_email']}' : ''}',
      ],
      'Click to open day schedule',
    ];

    final maxVisible = compact ? 2 : 3;
    final visibleBookings = dayBookings.take(maxVisible).toList();
    final remainingCount = dayBookings.length - visibleBookings.length;

    return Tooltip(
      message: tooltipLines.join('\n'),
      child: Material(
        color: total > 0
            ? scheme.primaryContainer.withValues(alpha: 0.25)
            : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: isToday ? scheme.primary : scheme.outlineVariant,
            width: isToday ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _selectDay(day),
          child: Padding(
            padding: EdgeInsets.all(compact ? 4 : 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: compact ? 12 : 14,
                        fontWeight: (isToday || isRedDate)
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: isRedDate
                            ? redColor
                            : (isToday ? scheme.primary : scheme.onSurface),
                      ),
                    ),
                    const Spacer(),
                    if (total > 0)
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 4 : 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: pending > 0
                              ? scheme.tertiaryContainer
                              : scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$total',
                          style: TextStyle(
                            fontSize: compact ? 10 : 11,
                            fontWeight: FontWeight.w700,
                            color: pending > 0
                                ? scheme.onTertiaryContainer
                                : scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
                if (holidayName != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    holidayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 8.5 : 10,
                      fontWeight: FontWeight.w600,
                      color: redColor,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final b in visibleBookings)
                        Container(
                          margin: const EdgeInsets.only(bottom: 3),
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 3 : 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: b['booking_status'] == 'pending'
                                ? scheme.tertiaryContainer
                                : scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            compact
                                ? '${_slotRange(b, compact: true)} ${b['room_name']}'
                                : '${b['room_name']} · ${_slotRange(b, compact: true)}',
                            maxLines: compact ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 9.5 : 11,
                              height: 1.15,
                              fontWeight: FontWeight.w600,
                              color: b['booking_status'] == 'pending'
                                  ? scheme.onTertiaryContainer
                                  : scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      if (remainingCount > 0)
                        Text(
                          '+$remainingCount more',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 9.5 : 10.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _monthGrid() {
    final daysInMonth = DateTime(
      _month.year,
      _month.month + 1,
      0,
    ).day;

    final leadingDays = _sundayFirst
        ? _month.weekday % 7
        : _month.weekday - 1;
    final weekdays = _sundayFirst
        ? _weekdaysSundayFirst
        : _weekdaysMondayFirst;

    final occupiedCells = leadingDays + daysInMonth;
    final cellCount = ((occupiedCells + 6) ~/ 7) * 7;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 760;

        return Column(
          children: [
            Row(
              children: weekdays.map((name) {
                final isSun = name == 'Sun';
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                    ),
                    child: Text(
                      name,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isSun ? Colors.red.shade700 : null,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.only(bottom: 16),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisExtent: compact ? 112 : 162,
                  crossAxisSpacing: compact ? 3 : 6,
                  mainAxisSpacing: compact ? 3 : 6,
                ),
                itemCount: cellCount,
                itemBuilder: (context, index) {
                  final dayNumber = index - leadingDays + 1;

                  if (dayNumber < 1 || dayNumber > daysInMonth) {
                    return const SizedBox.shrink();
                  }

                  final day = DateTime(
                    _month.year,
                    _month.month,
                    dayNumber,
                  );

                  return _dayCell(day, compact: compact);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: RmBrandTitle(
          organizationId: widget.organizationId,
          title: widget.myBookingsOnly
              ? 'My bookings calendar'
              : 'Monthly bookings',
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh month',
            onPressed: _loading ? null : _loadMonth,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.organizationName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  onPressed: () => _changeMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  DateFormat('MMMM yyyy').format(_month),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                IconButton(
                  tooltip: 'Next month',
                  onPressed: () => _changeMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
                TextButton(
                  onPressed: _showThisMonth,
                  child: const Text('This month'),
                ),
                const SizedBox(width: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('Sun first'),
                    ),
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('Mon first'),
                    ),
                  ],
                  selected: {_sundayFirst},
                  onSelectionChanged: (selection) {
                    setState(() => _sundayFirst = selection.first);
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              widget.myBookingsOnly
                  ? 'Your booked rooms and timeslots · ${widget.timezone}\n'
                    'Hover or tap a highlighted date to view booking details.'
                  : 'Booked rooms and timeslots · ${widget.timezone}\n'
                    'Hover or tap any date to view booking party and approver details.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(),
                    )
                  : _error != null
                      ? Center(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  onPressed: _loadMonth,
                                  child: const Text('Try again'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _monthGrid(),
            ),
          ],
        ),
      ),
    );
  }
}
