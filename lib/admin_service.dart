import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef AdminRow = Map<String, dynamic>;

class AdminService {
  AdminService(this._db);

  final SupabaseClient _db;

  List<AdminRow> _rows(dynamic value) {
    return (value as List)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<List<AdminRow>> listRooms(String organizationId) async {
    final result = await _db.rpc(
      'rm_admin_list_rooms',
      params: {
        'p_organization_id': organizationId,
      },
    );

    return _rows(result);
  }

  Future<AdminRow> saveRoom({
    required String organizationId,
    String? roomId,
    required String name,
    required String description,
    required String location,
    required int capacity,
    required int hourlyRateCents,
    required List<String> amenities,
    required bool requiresApproval,
    required bool allowExternalBookings,
    required int setupMinutes,
    required int cleanupMinutes,
    required String opensAt,
    required String closesAt,
  }) async {
    final result = await _db.rpc(
      'rm_admin_save_room',
      params: {
        'p_organization_id': organizationId,
        'p_room_id': roomId,
        'p_name': name,
        'p_description': description,
        'p_location': location,
        'p_capacity': capacity,
        'p_hourly_rate_cents': hourlyRateCents,
        'p_amenities': amenities,
        'p_requires_approval': requiresApproval,
        'p_allow_external_bookings': allowExternalBookings,
        'p_setup_minutes': setupMinutes,
        'p_cleanup_minutes': cleanupMinutes,
        'p_opens_at': opensAt,
        'p_closes_at': closesAt,
      },
    );

    return Map<String, dynamic>.from(result as Map);
  }

  Future<AdminRow> setRoomActive({
    required String roomId,
    required bool active,
  }) async {
    final result = await _db.rpc(
      'rm_admin_set_room_active',
      params: {
        'p_room_id': roomId,
        'p_active': active,
      },
    );

    return Map<String, dynamic>.from(result as Map);
  }

  Future<List<AdminRow>> listRoomRateRules(String roomId) async {
    final result = await _db.rpc(
      'rm_admin_list_room_rate_rules',
      params: {'p_room_id': roomId},
    );
    return _rows(result);
  }

  Future<AdminRow> saveRoomRateRule({
    required String roomId,
    String? ruleId,
    required String label,
    required List<int> daysOfWeek,
    required String startTime,
    required String endTime,
    required int hourlyRateCents,
    int priority = 0,
    bool active = true,
  }) async {
    final result = await _db.rpc(
      'rm_admin_save_room_rate_rule',
      params: {
        'p_room_id': roomId,
        'p_rule_id': ruleId,
        'p_label': label,
        'p_days_of_week': daysOfWeek,
        'p_start_time': startTime,
        'p_end_time': endTime,
        'p_hourly_rate_cents': hourlyRateCents,
        'p_priority': priority,
        'p_active': active,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<void> archiveRoomRateRule(String ruleId) async {
    await _db.rpc(
      'rm_admin_archive_room_rate_rule',
      params: {'p_rule_id': ruleId},
    );
  }

  Future<int> expireStalePendingBookings() async {
    final result = await _db.rpc(
      'rm_expire_stale_pending_bookings',
    );

    return (result as num).toInt();
  }

  Future<List<AdminRow>> daySchedule({
    required String organizationId,
    required DateTime day,
  }) async {
    final result = await _db.rpc(
      'rm_admin_day_schedule_v2',
      params: {
        'p_organization_id': organizationId,
        'p_day': DateFormat('yyyy-MM-dd').format(day),
      },
    );

    return _rows(result);
  }

  Future<List<AdminRow>> monthSchedule({
    required String organizationId,
    required DateTime month,
  }) async {
    final result = await _db.rpc(
      'rm_admin_month_schedule_v2',
      params: {
        'p_organization_id': organizationId,
        'p_month': DateFormat('yyyy-MM-dd').format(month),
      },
    );

    return _rows(result);
  }

  Future<List<AdminRow>> myMonthSchedule({
    required String organizationId,
    required DateTime month,
  }) async {
    final result = await _db.rpc(
      'rm_my_month_schedule',
      params: {
        'p_organization_id': organizationId,
        'p_month': DateFormat('yyyy-MM-dd').format(month),
      },
    );

    return _rows(result);
  }

  Future<AdminRow> getBookingPartyDetails(String bookingId) async {
    final result = await _db.rpc(
      'rm_get_booking_party_details',
      params: {'p_booking_id': bookingId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<String> adminCreateBooking({
    required String organizationId,
    required String roomId,
    required String userId,
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    required int attendees,
    String status = 'confirmed',
    List<String> equipmentIds = const [],
  }) async {
    final result = await _db.rpc(
      'rm_admin_create_booking',
      params: {
        'p_organization_id': organizationId,
        'p_room_id': roomId,
        'p_user_id': userId,
        'p_title': title,
        'p_starts_at': startsAt.toUtc().toIso8601String(),
        'p_ends_at': endsAt.toUtc().toIso8601String(),
        'p_attendees': attendees,
        'p_status': status,
        if (equipmentIds.isNotEmpty) 'p_equipment_ids': equipmentIds,
      },
    );

    return result as String;
  }

  Future<void> adminUpdateBooking({
    required String organizationId,
    required String bookingId,
    required String roomId,
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    required int attendees,
    required String status,
  }) async {
    await _db.rpc(
      'rm_admin_update_booking',
      params: {
        'p_organization_id': organizationId,
        'p_booking_id': bookingId,
        'p_room_id': roomId,
        'p_title': title,
        'p_starts_at': startsAt.toUtc().toIso8601String(),
        'p_ends_at': endsAt.toUtc().toIso8601String(),
        'p_attendees': attendees,
        'p_status': status,
      },
    );
  }

  Future<AdminRow> overrideBookingCharge({
    required String bookingId,
    int? overrideSubtotalCents,
    String priceNote = '',
    bool clearOverride = false,
    bool approve = false,
  }) async {
    final result = await _db.rpc(
      'rm_admin_override_booking_charge',
      params: {
        'p_booking_id': bookingId,
        'p_override_subtotal_cents': overrideSubtotalCents,
        'p_price_note': priceNote,
        'p_clear_override': clearOverride,
        'p_approve': approve,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<AdminRow> recalculateBookingDynamicTotals(String bookingId) async {
    final result = await _db.rpc(
      'rm_admin_recalculate_booking_dynamic_totals',
      params: {'p_booking_id': bookingId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<List<Map<String, dynamic>>> searchCustomers({
    required String organizationId,
    required String search,
  }) async {
    final term = search.trim();

    if (term.length < 2) {
      return [];
    }

    final result = await _db.rpc(
      'rm_admin_search_all_customers',
      params: {
        'p_organization_id': organizationId,
        'p_search': term,
      },
    );

    return (result as List)
        .map(
          (item) => Map<String, dynamic>.from(item as Map),
        )
        .toList();
  }
}
