import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter/widgets.dart' as widgets show Row;

import 'package:go_router/go_router.dart';

import 'admin_rooms_screen.dart';
import 'admin_calendar_screen.dart';
import 'admin_month_calendar_screen.dart';
import 'admin_booking_details_screen.dart';
import 'organization_profile_screen.dart';
import 'admin_members_screen.dart';

import 'organization_welcome.dart';
import 'membership_status.dart';
import 'add_member_dialog.dart';
import 'stripe_checkout_screen.dart';
import 'roomly_customization.dart';
import 'platform_access_gate.dart';
import 'responsive.dart';
import 'availability_slot_explorer.dart';
import 'marketplace_screen.dart';

typedef Row = Map<String, dynamic>;

SupabaseClient get db => Supabase.instance.client;

SupabaseClient? get maybeDb {
  try {
    return Supabase.instance.client;
  } catch (_) {
    return null;
  }
}

List<Row> rows(dynamic value) {
  return (value as List)
      .map((item) => Map<String, dynamic>.from(item as Map))
      .toList();
}

String money(num cents) {
  return NumberFormat.currency(
    locale: 'en_CA',
    symbol: 'CA\$',
  ).format(cents / 100);
}

String readableError(Object error) {
  if (error is AuthException) {
    return error.message;
  }

  if (error is PostgrestException) {
    if (error.code == '23P01') {
      return 'This room was just booked. Please search again.';
    }
    return error.message;
  }

  if (error is FunctionException) {
    final details = error.details;
    if (details is Map && details['error'] != null) {
      return details['error'].toString();
    }
    return error.reasonPhrase ?? 'Unable to complete the payment request.';
  }

  if (error is FormatException) {
    return error.message;
  }

  return 'Unable to complete the request. Check your connection and retry.';
}

Future<bool> launchStripeCheckout(BuildContext context, String bookingId) async {
  final response = await db.functions.invoke(
    'create-checkout-session',
    body: {
      'booking_id': bookingId,
      'embedded': kIsWeb,
      if (kIsWeb) 'return_base_url': Uri.base.origin,
    },
  );

  final data = Map<String, dynamic>.from(response.data as Map);

  if (data['mode'] == 'embedded') {
    final clientSecret = data['client_secret'] as String?;
    final publishableKey = data['publishable_key'] as String?;
    final stripeAccountId = data['stripe_account_id'] as String?;

    if (clientSecret == null ||
        publishableKey == null ||
        stripeAccountId == null) {
      throw const FormatException('Incomplete Stripe Embedded Checkout data.');
    }

    if (!context.mounted) return false;

    final completed = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => StripeCheckoutScreen(
          publishableKey: publishableKey,
          stripeAccountId: stripeAccountId,
          clientSecret: clientSecret,
        ),
      ),
    );

    return completed == true;
  }

  final url = data['url'] as String?;
  if (url == null || url.isEmpty) {
    throw const FormatException('Stripe Checkout URL was not returned.');
  }

  final launched = await launchUrl(
    Uri.parse(url),
    mode: LaunchMode.externalApplication,
  );
  if (!launched) {
    throw const FormatException('Could not open Stripe Checkout.');
  }
  return false;
}

String bookingTime(DateTime value, String zone) {
  final local = tz.TZDateTime.from(value, tz.getLocation(zone));
  return DateFormat('EEE, MMM d · h:mm a').format(local);
}

String endTime(DateTime value, String zone) {
  final local = tz.TZDateTime.from(value, tz.getLocation(zone));
  return DateFormat('h:mm a').format(local);
}

// Interpret the selected time in the facility's timezone,
// not in the timezone of the customer's phone or browser.
DateTime facilityUtc(DateTime day, TimeOfDay time, String zone) {
  final location = tz.getLocation(zone);

  final selected = tz.TZDateTime(
    location,
    day.year,
    day.month,
    day.day,
    time.hour,
    time.minute,
  );

  bool matches(tz.TZDateTime candidate) {
    return candidate.year == day.year &&
        candidate.month == day.month &&
        candidate.day == day.day &&
        candidate.hour == time.hour &&
        candidate.minute == time.minute;
  }

  if (!matches(selected)) {
    throw const FormatException(
      'This time does not exist because of daylight saving time.',
    );
  }

  // Reject ambiguous local times rather than silently picking an offset.
  for (final offset in [-120, -90, -60, -30, 30, 60, 90, 120]) {
    final alternative = tz.TZDateTime.from(
      selected.toUtc().add(Duration(minutes: offset)),
      location,
    );

    if (matches(alternative)) {
      throw const FormatException(
        'This time occurs twice because of daylight saving time. '
        'Choose another time.',
      );
    }
  }

  return selected.toUtc();
}

class RoomSearch {
  const RoomSearch({
    required this.organizationId,
    required this.zone,
    required this.start,
    required this.end,
    required this.attendees,
  });

  final String organizationId;
  final String zone;
  final DateTime start;
  final DateTime end;
  final int attendees;

  Map<String, dynamic> get parameters => {
    'p_organization_id': organizationId,
    'p_start': start.toIso8601String(),
    'p_end': end.toIso8601String(),
    'p_attendees': attendees,
  };

  String get label {
    return '${bookingTime(start, zone)} – ${endTime(end, zone)}';
  }

  int estimateRate(num hourlyRateCents) {
    return (hourlyRateCents * end.difference(start).inSeconds / 3600).ceil();
  }

  int estimate(Row room) {
    return estimateRate(room['hourly_rate_cents'] as num);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();

  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_ANON_KEY');

  if (url.isEmpty || key.isEmpty) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Missing Supabase configuration.\n\n'
                'Run with --dart-define-from-file=config.json',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }

  await Supabase.initialize(url: url, publishableKey: key);

  runApp(const RoomlyApp());
}

class RoomlyApp extends StatefulWidget {
  const RoomlyApp({super.key});

  @override
  State<RoomlyApp> createState() => _RoomlyAppState();
}

class _RoomlyAppState extends State<RoomlyApp> {
  ThemeMode _mode = ThemeMode.system;

  ThemeData _theme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF01696F),
    brightness: brightness,
  );

  final baseTheme = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
  );

  return baseTheme.copyWith(
    scaffoldBackgroundColor: brightness == Brightness.light
        ? const Color(0xFFF7F6F2)
        : const Color(0xFF171614),

    // Keep the base theme's light/dark text colors.
    textTheme: baseTheme.textTheme.copyWith(
      headlineSmall: baseTheme.textTheme.headlineSmall?.copyWith(
        fontSize: 26,
        height: 1.25,
        fontWeight: FontWeight.w600,
      ),
      titleLarge: baseTheme.textTheme.titleLarge?.copyWith(
        fontSize: 22,
        height: 1.3,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: baseTheme.textTheme.titleMedium?.copyWith(
        fontSize: 18,
        height: 1.4,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: baseTheme.textTheme.titleSmall?.copyWith(
        fontSize: 16,
        height: 1.4,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: baseTheme.textTheme.bodyLarge?.copyWith(
        fontSize: 18,
        height: 1.5,
      ),
      bodyMedium: baseTheme.textTheme.bodyMedium?.copyWith(
        fontSize: 16,
        height: 1.5,
      ),
      bodySmall: baseTheme.textTheme.bodySmall?.copyWith(
        fontSize: 14,
        height: 1.45,
      ),
      labelLarge: baseTheme.textTheme.labelLarge?.copyWith(
        fontSize: 16,
        height: 1.25,
        fontWeight: FontWeight.w600,
      ),
      labelMedium: baseTheme.textTheme.labelMedium?.copyWith(
        fontSize: 14,
        height: 1.3,
      ),
      labelSmall: baseTheme.textTheme.labelSmall?.copyWith(
        fontSize: 12,
        height: 1.3,
      ),
    ),

    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      contentPadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 18,
      ),
      labelStyle: TextStyle(fontSize: 16),
      floatingLabelStyle: TextStyle(fontSize: 16),
      hintStyle: TextStyle(fontSize: 16),
      helperStyle: TextStyle(
        fontSize: 14,
        height: 1.4,
      ),
      errorStyle: TextStyle(
        fontSize: 14,
        height: 1.4,
      ),
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 14,
        ),
        textStyle: const TextStyle(
          fontSize: 16,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),

    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 14,
        ),
        textStyle: const TextStyle(
          fontSize: 16,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),

    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        textStyle: const TextStyle(
          fontSize: 16,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Roomly',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: _mode,
      routerConfig: _router,
      builder: (context, child) => RoomlyResponsive.applyGlobalScaling(
        context,
        RmPageShell(
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }

  late final GoRouter _router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) {
          final client = maybeDb;
          if (client == null) {
            return MarketplaceScreen(
              key: const ValueKey('marketplace:uninitialized'),
              toggleTheme: _toggleTheme,
            );
          }
          return StreamBuilder<AuthState>(
            stream: client.auth.onAuthStateChange,
            builder: (context, snapshot) {
              final userId = client.auth.currentUser?.id ?? 'guest';
              return MarketplaceScreen(
                key: ValueKey('marketplace:$userId'),
                toggleTheme: _toggleTheme,
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/o/:slug',
        builder: (context, state) {
          final slug = state.pathParameters['slug']!;
          final paymentParam = state.uri.queryParameters['payment'];
          final stripeConnectParam = state.uri.queryParameters['stripe_connect'];

          return StreamBuilder<AuthState>(
            stream: db.auth.onAuthStateChange,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Scaffold(
                  body: Center(
                    child: Text(
                      'Authentication could not be refreshed. '
                      'Check your connection and reload.',
                    ),
                  ),
                );
              }

              final userId = db.auth.currentUser?.id ?? 'guest';

              return BookingHome(
                key: ValueKey('$slug:$userId'),
                organizationSlug: slug,
                toggleTheme: _toggleTheme,
                initialPaymentStatus: paymentParam,
                initialStripeConnect: stripeConnectParam,
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/platform',
        builder: (context, state) {
          return const PlatformAccessGate();
        },
      ),
    ],
    errorBuilder: (context, state) {
      return Scaffold(
        appBar: AppBar(title: const Text('Page not found')),
        body: Center(
          child: TextButton(
            onPressed: () => context.go('/'),
            child: const Text('Go to Roomly home'),
          ),
        ),
      );
    },
  );

  void _toggleTheme() {
    setState(() {
      final currentlyDark =
          _mode == ThemeMode.dark ||
          (_mode == ThemeMode.system &&
              WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                  Brightness.dark);

      _mode = currentlyDark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }
}

class BookingHome extends StatefulWidget {
  const BookingHome({
    super.key,
    required this.organizationSlug,
    required this.toggleTheme,
    this.initialPaymentStatus,
    this.initialStripeConnect,
  });

  final String organizationSlug;
  final VoidCallback toggleTheme;
  final String? initialPaymentStatus;
  final String? initialStripeConnect;

  @override
  State<BookingHome> createState() => _BookingHomeState();
}

class _BookingHomeState extends State<BookingHome> {
  final _guests = TextEditingController(text: '10');

  List<Row> _organizations = [];
  Row? _organization;
  Row? _signupContext;
  Map<String, dynamic>? _bookingContext;
  Map<String, dynamic>? _publicBranding;
  String? _membershipNotice;
  int _loadRequest = 0;
  bool _requestingMembership = false;
  String? _requestStatus;
  bool _useSlotExplorer = true;

  DateTime _day = DateTime.now().add(const Duration(days: 1));
  TimeOfDay _start = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 11, minute: 0);

  RoomSearch? _searched;
  Future<List<Row>>? _results;
  Future<List<Row>>? _bookings;

  bool _loadingOrganizations = true;
  bool _admin = false;
  bool _changingStatus = false;

  String? _error;
  int _tab = 0;
  int _organizationRequest = 0;
  bool _handledReturnParams = false;

  String get _zone {
    return _organization?['timezone'] as String? ?? 'America/Edmonton';
  }

  int get _bookingHorizonDays {
    return (_bookingContext?['booking_horizon_days'] as num?)?.toInt() ??
        (_organization?['booking_horizon_days'] as num?)?.toInt() ??
        30;
  }

  bool get _isMember {
    return _bookingContext?['is_member'] == true;
  }

  bool get _feeWaived {
    return _bookingContext?['fee_waived'] == true;
  }

  @override
  void initState() {
    super.initState();
    _loadOrganizations();
  }

  @override
  void dispose() {
    _guests.dispose();
    super.dispose();
  }

  Future<void> _loadOrganizations() async {
  final request = ++_loadRequest;
  ++_organizationRequest;

  setState(() {
    _loadingOrganizations = true;
    _error = null;
    _membershipNotice = null;
    _signupContext = null;
    _bookingContext = null;
    _organizations = [];
    _organization = null;
    _admin = false;
    _tab = 0;
    _results = null;
    _searched = null;
    _bookings = null;
    _publicBranding = null;
  });

  try {
    // Load public branding independently of registration availability.
    final brandingResult = await db.rpc(
      'rm_public_branding',
      params: {
        'p_slug': widget.organizationSlug,
      },
    );

    if (!mounted || request != _loadRequest) return;

    final branding = brandingResult == null
        ? null
        : Map<String, dynamic>.from(brandingResult as Map);

    // An old booking slug can resolve to the current slug.
    final canonicalSlug =
        branding?['slug'] as String? ?? widget.organizationSlug;

    setState(() {
      _publicBranding = branding;
    });

    // This remains null when registration is disabled.
    final signupResult = await db.rpc(
      'rm_get_signup_context',
      params: {
        'p_slug': canonicalSlug,
      },
    );

    if (!mounted || request != _loadRequest) return;

    setState(() {
      _signupContext = signupResult == null
          ? null
          : Map<String, dynamic>.from(signupResult as Map);
    });

    // Preserve the existing membership-completion behavior.
    if (db.auth.currentSession != null) {
      final result = await db.rpc(
        'rm_complete_signup_membership',
      );

      if (!mounted || request != _loadRequest) return;

      final notice = result as String?;

      setState(() {
        _membershipNotice =
            notice == 'No organization membership was requested.'
                ? null
                : notice;
      });
    }

    // Preserve the existing RLS-protected organization lookup.
    final data = await db
        .from('rm_organizations')
        .select()
        .eq('slug', canonicalSlug)
        .limit(1);

    if (!mounted || request != _loadRequest) return;

    setState(() {
      _organizations = rows(data);
    });

    if (_organizations.isNotEmpty) {
      await _selectOrganization(_organizations.first);
    }

    if (!mounted || request != _loadRequest) return;

    setState(() {
      _loadingOrganizations = false;
    });
  } catch (error) {
    if (!mounted || request != _loadRequest) return;

    setState(() {
      _loadingOrganizations = false;
      _error = readableError(error);
    });
  }
}

  Future<void> _selectOrganization(Row organization) async {
    final request = ++_organizationRequest;
    final now = tz.TZDateTime.now(
      tz.getLocation(organization['timezone'] as String),
    );

    setState(() {
      _organization = organization;
      _bookingContext = null;
      _day = DateTime(now.year, now.month, now.day + 1);
      _results = null;
      _searched = null;
      _bookings = null;
      _admin = false;
      _tab = 0;
      _error = null;
    });

    try {
      final ctxResult = await db.rpc(
        'rm_get_organization_booking_context',
        params: {'p_organization_id': organization['id']},
      );
      if (mounted && request == _organizationRequest && ctxResult is Map) {
        setState(() {
          _bookingContext = Map<String, dynamic>.from(ctxResult);
        });
      }
    } catch (_) {
      // Non-fatal fallback to organization row defaults.
    }

    if (db.auth.currentUser == null) return;

    try {
      final isAdmin = await db.rpc(
        'rm_is_admin',
        params: {'p_organization_id': organization['id']},
      );

      if (!mounted || request != _organizationRequest) return;

      setState(() {
        _admin = isAdmin == true;
      });

      if (!_handledReturnParams) {
        _handledReturnParams = true;
        final paymentParam = widget.initialPaymentStatus;
        final connectParam = widget.initialStripeConnect;

        if (paymentParam == 'return' || paymentParam == 'success') {
          setState(() {
            _tab = 1;
            _bookings = _fetchBookings(false);
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Payment submitted! Your booking status is updating.'),
            ),
          );
        } else if (paymentParam == 'cancelled') {
          setState(() {
            _tab = 1;
            _bookings = _fetchBookings(false);
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Payment was cancelled. You can retry anytime from My bookings.'),
            ),
          );
        } else if (connectParam == 'return' && isAdmin == true) {
          try {
            await db.functions.invoke(
              'stripe-connect-onboarding',
              body: {
                'organization_id': organization['id'],
                'action': 'status',
              },
            );
            if (!mounted) return;
            await _loadOrganizations();
          } catch (_) {
            // Non-blocking: admin can still refresh status from Organization profile.
          }
        }
      }
    } catch (error) {
      if (!mounted || request != _organizationRequest) return;
      setState(() => _error = readableError(error));
    }
  }

  void _invalidateSearch() {
    _results = null;
    _searched = null;
    _error = null;
  }

  Future<void> _pickDate() async {
    final now = tz.TZDateTime.now(tz.getLocation(_zone));
    final today = DateTime(now.year, now.month, now.day);
    final maxDays = _admin ? 365 : _bookingHorizonDays;
    final maxDate = today.add(Duration(days: maxDays));
    final initial = _day.isBefore(today)
        ? today
        : (_day.isAfter(maxDate) ? maxDate : _day);

    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: maxDate,
    );

    if (selected == null || !mounted) return;

    setState(() {
      _day = selected;
      _invalidateSearch();
    });
  }

  Future<void> _pickTime(bool start) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
    );

    if (selected == null || !mounted) return;

    setState(() {
      if (start) {
        _start = selected;
      } else {
        _end = selected;
      }
      _invalidateSearch();
    });
  }

  void _openRoomManagement() {
    final organization = _organization;

    if (organization == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AdminRoomsScreen(
          organizationId: organization['id'] as String,
          organizationName: organization['name'] as String,
        ),
      ),
    );
  }

  void _openCalendar() {
    final organization = _organization;

    if (organization == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AdminCalendarScreen(
          organizationId: organization['id'] as String,
          organizationName: organization['name'] as String,
          timezone: _zone,
          province: organization['province'] as String?,
        ),
      ),
    );
  }

  void _openMyCalendar() {
    final organization = _organization;
    if (organization == null || db.auth.currentUser == null) return;

    final now = tz.TZDateTime.now(tz.getLocation(_zone));
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AdminMonthCalendarScreen(
          organizationId: organization['id'] as String,
          organizationName: organization['name'] as String,
          timezone: _zone,
          province: organization['province'] as String?,
          initialDay: DateTime(now.year, now.month, now.day),
          myBookingsOnly: true,
        ),
      ),
    );
  }

  Future<void> _openMemberManagement() async {
    final organization = _organization;

    if (organization == null || !_admin) return;

    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AdminMembersScreen(
          organizationId: organization['id'] as String,
          organizationName: organization['name'] as String,
        ),
      ),
    );

    if (!mounted) return;

    // Refresh organization-related state after returning.
    await _loadOrganizations();
  }

  Future<void> _openAddMember() async {
    final organization = _organization;

    if (organization == null || !_admin) return;

    await showAddMemberDialog(
      context: context,
      organizationId: organization['id'] as String,
      organizationName: organization['name'] as String,
    );
  }

  void _search() {
    if (_organization == null) return;

    try {
      final guests = int.tryParse(_guests.text.trim());

      if (guests == null || guests < 1 || guests > 10000) {
        throw const FormatException(
          'Enter a valid number of guests between 1 and 10,000.',
        );
      }

      final start = facilityUtc(_day, _start, _zone);
      final end = facilityUtc(_day, _end, _zone);

      if (!start.isAfter(DateTime.now().toUtc())) {
        throw const FormatException('Choose a future start time.');
      }

      if (!end.isAfter(start) ||
          end.difference(start) > const Duration(hours: 12)) {
        throw const FormatException(
          'End time must follow start time, with a maximum of 12 hours.',
        );
      }

      final criteria = RoomSearch(
        organizationId: _organization!['id'] as String,
        zone: _zone,
        start: start,
        end: end,
        attendees: guests,
      );

      setState(() {
        _error = null;
        _searched = criteria;
        _results = _fetchRooms(criteria);
      });
    } catch (error) {
      setState(() => _error = readableError(error));
    }
  }

  Future<List<Row>> _fetchRooms(RoomSearch criteria) async {
    final data = await db.rpc('rm_search_rooms', params: criteria.parameters);

    return rows(data);
  }

  Future<List<Row>> _fetchBookings(bool admin) async {
    final user = db.auth.currentUser;
    final organization = _organization;

    if (user == null || organization == null) return [];

    final data = await db.rpc(
      'rm_list_organization_bookings',
      params: {
        'p_organization_id': organization['id'],
        'p_admin': admin && _admin,
        'p_limit': 100,
      },
    );

    return rows(data);
  }

  String _bookingPartyLabel(Row booking) {
    final name = ((booking['booked_by_name'] as String?) ?? '').trim();
    final email = ((booking['booked_by_email'] as String?) ?? '').trim();
    if (name.isNotEmpty && email.isNotEmpty) return '$name ($email)';
    if (email.isNotEmpty) return email;
    if (name.isNotEmpty) return name;
    return '';
  }

  Future<bool> _editManagedBooking(Row booking) async {
    final organization = _organization;

    if (organization == null || db.auth.currentUser == null) {
      return false;
    }

    final status = booking['status'] as String?;

    if (status != 'pending' && status != 'confirmed') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only pending or confirmed bookings can be edited.'),
        ),
      );

      return false;
    }

    try {
      // Load this organization's room choices.
      final data = await db
          .from('rm_rooms')
          .select('id, name, active')
          .eq('organization_id', organization['id'])
          .order('name');

      final roomOptions = <Map<String, dynamic>>[];

      for (final item in data) {
        // Include active rooms and the booking's current room.
        if (item['active'] == true || item['id'] == booking['room_id']) {
          roomOptions.add({'room_id': item['id'], 'room_name': item['name']});
        }
      }

      if (!mounted) return false;

      final currentRoomIncluded = roomOptions.any(
        (room) => room['room_id'] == booking['room_id'],
      );

      if (!currentRoomIncluded) {
        throw StateError('The booking room could not be loaded.');
      }

      // Convert the table fields to the editor's expected keys.
      final editorBooking = <String, dynamic>{
        'booking_id': booking['id'],
        'room_id': booking['room_id'],
        'booking_title': booking['title'],
        'booking_status': booking['status'],
        'booking_starts_at': booking['starts_at'],
        'booking_ends_at': booking['ends_at'],
        'attendees': booking['attendees'],
        'quoted_total_cents': booking['quoted_total_cents'],
        'payment_status': booking['payment_status'],
      };

      final updated = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
          builder: (_) => AdminBookingDetailsScreen(
            organizationId: organization['id'] as String,
            booking: editorBooking,
            rooms: roomOptions,
          ),
        ),
      );

      if (!mounted) return false;

      return updated == true;
    } catch (error) {
      if (!mounted) return false;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not edit booking: $error')));

      return false;
    }
  }

  void _navigate(int index) {
    setState(() {
      _tab = index;
      _error = null;

      if (index != 0) {
        _bookings = _fetchBookings(index == 2);
      }
    });
  }

  Future<void> _authenticate({bool register = false}) async {
    final organizationId =
        _organization?['id'] as String? ??
        _signupContext?['organization_id'] as String?;

    final organizationName =
        _organization?['name'] as String? ??
        _signupContext?['organization_name'] as String?;

    final allowExternal = _organization?['allow_external_bookings'] == true;
    final canRequestInternalJoin = _signupContext != null;

    await showDialog<void>(
      context: context,
      builder: (_) => AuthDialog(
        organizationId: organizationId,
        organizationName: organizationName,
        initialRegister: register,
        allowExternalCustomer: allowExternal,
        allowInternalJoinRequest: canRequestInternalJoin,
      ),
    );
  }

  Future<void> _requestMembership() async {
    final organizationId =
        _organization?['id'] as String? ??
        _signupContext?['organization_id'] as String?;

    if (db.auth.currentUser == null || organizationId == null) {
      await _authenticate(register: true);
      return;
    }

    if (_requestingMembership) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Request membership?'),
        content: Text(
          'Request membership in '
          '${_organization?["name"] ?? _signupContext?["organization_name"] ?? "this organization"}?\n\n'
          'An organization administrator will review your request. '
          'This does not grant administrator access.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Submit request'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _requestingMembership = true;
      _error = null;
    });

    try {
      final result = await db.rpc(
        'rm_request_organization_membership',
        params: {'p_organization_id': organizationId},
      );

      if (!mounted) return;

      setState(() {
        _requestingMembership = false;
        _requestStatus = result as String?;
        _membershipNotice = _requestStatus;
      });

      await _loadOrganizations();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _requestingMembership = false;
        _error = readableError(error);
      });
    }
  }

  Future<void> _chooseRoom(Row room, RoomSearch criteria) async {
    if (db.auth.currentUser == null) {
      await _authenticate();
      // Signing in recreates BookingHome with fresh authorization state.
      return;
    }

    final termsText =
        (_bookingContext?['terms_and_conditions'] as String?) ?? '';
    final termsContact =
        (_bookingContext?['terms_contact_email'] as String?) ??
        (_bookingContext?['contact_email'] as String?) ??
        '';
    final termsRequired = _bookingContext?['terms_required'] == true ||
        (!_isMember && termsText.trim().isNotEmpty);

    final completed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BookingDialog(
        room: room,
        criteria: criteria,
        customerType: _isMember ? 'internal' : 'external',
        feeWaived: _feeWaived,
        termsRequired: termsRequired,
        termsAndConditions: termsText,
        termsContactEmail: termsContact,
        stripeChargesEnabled: _organization?['stripe_charges_enabled'] == true,
        stripeTaxEnabled: _organization?['stripe_tax_enabled'] == true,
        taxEnabled: _organization?['tax_enabled'] == true,
        taxRateBps: (_organization?['tax_rate_bps'] as num?)?.toInt() ?? 0,
        taxLabel: (_organization?['tax_label'] as String?) ?? 'GST',
        province: (_organization?['province'] as String?) ?? 'AB',
        pstEnabled: _organization?['pst_enabled'] == true,
        pstRateBps: (_organization?['pst_rate_bps'] as num?)?.toInt() ?? 0,
        pstLabel: (_organization?['pst_label'] as String?) ?? 'PST',
        pstOnRooms: _organization?['pst_on_rooms'] == true,
        pstOnEquipment: _organization?['pst_on_equipment'] != false,
      ),
    );

    if (!mounted) return;

    if (completed == true) {
      _navigate(1);
    } else if (!_useSlotExplorer) {
      // Availability may have changed while the dialog was open.
      _search();
    }
  }

  Future<void> _chooseSlotFromExplorer(
    Row room,
    DateTime startUtc,
    DateTime endUtc,
    int attendees,
  ) async {
    if (_organization == null) return;
    final criteria = RoomSearch(
      organizationId: _organization!['id'] as String,
      zone: _zone,
      start: startUtc,
      end: endUtc,
      attendees: attendees,
    );
    await _chooseRoom(room, criteria);
  }

  Future<void> _payForBooking(Row booking) async {
    setState(() {
      _changingStatus = true;
      _error = null;
    });

    try {
      final completed = await launchStripeCheckout(
        context,
        booking['id'] as String,
      );
      if (!mounted) return;
      setState(() {
        _changingStatus = false;
        if (completed) {
          _bookings = _fetchBookings(_tab == 2);
        }
      });
      if (completed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Payment completed! Updating your booking status.'),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _changingStatus = false;
        _error = readableError(error);
      });
    }
  }

  Future<void> _approveBookingWithChargeReview(Row booking) async {
    final currentSubtotal =
        ((booking['subtotal_cents'] as num?) ??
                (booking['quoted_total_cents'] as num?) ??
                0)
            .toInt();
    final origSubtotal =
        ((booking['original_subtotal_cents'] as num?) ?? currentSubtotal)
            .toInt();
    final subtotalCtrl = TextEditingController(
      text: (currentSubtotal / 100).toStringAsFixed(2),
    );
    final noteCtrl = TextEditingController(
      text: (booking['admin_price_note'] as String?) ?? '',
    );

    final result = await showDialog<({bool approved, int? overrideCents, String note})>(
      context: context,
      builder: (dialogContext) {
        String? dialogError;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              title: const Text('Review final charge & approve'),
              content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${booking['title']}',
                        style: Theme.of(dialogContext).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'System-calculated pre-tax subtotal: ${money(origSubtotal)}',
                      ),
                      Text(
                        'Current quoted total (incl. tax): '
                        '${money((booking['quoted_total_cents'] as num?) ?? 0)}',
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: subtotalCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Final pre-tax charge (CAD)',
                          prefixText: 'CA\$ ',
                          helperText:
                              'Applicable GST/HST and PST are recalculated automatically.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: noteCtrl,
                        maxLength: 160,
                        decoration: const InputDecoration(
                          labelText: 'Adjustment note (optional)',
                          hintText: 'Shown on customer invoice/email',
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () {
                            setDialogState(() {
                              subtotalCtrl.text = '0.00';
                              if (noteCtrl.text.trim().isEmpty) {
                                noteCtrl.text = 'Fee waived by administrator';
                              }
                            });
                          },
                          icon: const Icon(Icons.money_off_csred_outlined),
                          label: const Text('Waive fee (set to CA\$0.00)'),
                        ),
                      ),
                      if (dialogError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          dialogError!,
                          style: TextStyle(
                            color: Theme.of(dialogContext).colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  onPressed: () {
                    final parsed =
                        double.tryParse(subtotalCtrl.text.trim());
                    if (parsed == null || parsed < 0 || parsed > 1000000) {
                      setDialogState(() {
                        dialogError =
                            'Enter a valid charge of CA\$0.00 or more.';
                      });
                      return;
                    }
                    final cents = (parsed * 100).round();
                    final changed = cents != currentSubtotal ||
                        noteCtrl.text.trim().isNotEmpty;
                    Navigator.pop(
                      dialogContext,
                      (
                        approved: true,
                        overrideCents: changed ? cents : null,
                        note: noteCtrl.text.trim(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Confirm & approve'),
                ),
              ],
            );
          },
        );
      },
    );

    subtotalCtrl.dispose();
    noteCtrl.dispose();

    if (result == null || !result.approved || !mounted) return;

    setState(() {
      _changingStatus = true;
      _error = null;
    });

    try {
      if (result.overrideCents != null) {
        await db.rpc(
          'rm_admin_override_booking_charge',
          params: {
            'p_booking_id': booking['id'],
            'p_override_subtotal_cents': result.overrideCents,
            'p_price_note': result.note,
            'p_clear_override': false,
            'p_approve': true,
          },
        );
      } else {
        await db.rpc(
          'rm_change_booking_status',
          params: {'p_booking_id': booking['id'], 'p_status': 'confirmed'},
        );
      }

      if (!mounted) return;
      setState(() {
        _changingStatus = false;
        _bookings = _fetchBookings(_tab == 2);
        _results = null;
        _searched = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _changingStatus = false;
        _error = readableError(error);
      });
    }
  }

  Future<void> _changeStatus(Row booking, String status) async {
    if (_admin && status == 'confirmed' && booking['status'] == 'pending') {
      await _approveBookingWithChargeReview(booking);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Update booking?'),
        content: Text('Change "${booking['title']}" to $status?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep unchanged'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Update'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _changingStatus = true;
      _error = null;
    });

    try {
      await db.rpc(
        'rm_change_booking_status',
        params: {'p_booking_id': booking['id'], 'p_status': status},
      );

      if (!mounted) return;

      setState(() {
        _changingStatus = false;
        _bookings = _fetchBookings(_tab == 2);
        _results = null;
        _searched = null;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _changingStatus = false;
        _error = readableError(error);
      });
    }
  }

  Future<void> _openOrganizationProfile() async {
    final organization = _organization;

    if (organization == null || !_admin) return;

    final organizationId = organization['id'] as String;

    final savedName = await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(
        builder: (_) =>
            OrganizationProfileScreen(organizationId: organizationId),
      ),
    );

    if (!mounted) return;

    await _loadOrganizations();

    if (!mounted) return;
    if (savedName != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Organization profile updated.')),
      );
    }
  }

  Widget _message(String title, String detail, {Widget? action}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(detail),
          if (action != null) ...[const SizedBox(height: 20), action],
        ],
      ),
    );
  }

  Widget _searchView() {
    if (db.auth.currentUser == null) {
      return _message(
        'Sign in to view room details & open slots',
        'Please sign in or create a Roomly account before viewing room '
            'details, rates, or available time slots.',
        action: Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => _authenticate(register: false),
              child: const Text('Sign in'),
            ),
            FilledButton(
              onPressed: () => _authenticate(register: true),
              child: const Text('Create account'),
            ),
          ],
        ),
      );
    }

    final orgId = _organization?['id'] as String?;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Find an available room',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 6),
                Text(
                  _useSlotExplorer
                      ? 'Browse open time slots across the next $_bookingHorizonDays days.'
                      : 'Choose your exact date, time, and group size.',
                ),
              ],
            ),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment<bool>(
                  value: true,
                  icon: const Icon(Icons.calendar_view_week_outlined),
                  label: Text('Open slots ($_bookingHorizonDays days)'),
                ),
                const ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.access_time_outlined),
                  label: Text('Exact time'),
                ),
              ],
              selected: {_useSlotExplorer},
              onSelectionChanged: (selection) {
                setState(() => _useSlotExplorer = selection.first);
              },
            ),
          ],
        ),
        if (_feeWaived) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                'Internal member privilege: booking fees are waived on your account.',
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        if (_useSlotExplorer && orgId != null)
          AvailabilitySlotExplorer(
            organizationId: orgId,
            timezone: _zone,
            horizonDays: _bookingHorizonDays,
            guestsController: _guests,
            organizationAddress:
                ((_bookingContext?['address'] as String?) ?? '').trim(),
            onChooseSlot: _chooseSlotFromExplorer,
          )
        else ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 16,
                    children: [
                      SizedBox(
                        width: 180,
                        child: OutlinedButton.icon(
                          onPressed: _pickDate,
                          icon: const Icon(Icons.calendar_today_outlined),
                          label: Text(DateFormat('EEE, MMM d').format(_day)),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: OutlinedButton(
                          onPressed: () => _pickTime(true),
                          child: Text('From ${_start.format(context)}'),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: OutlinedButton(
                          onPressed: () => _pickTime(false),
                          child: Text('To ${_end.format(context)}'),
                        ),
                      ),
                      SizedBox(
                        width: 140,
                        child: TextField(
                          controller: _guests,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Guests'),
                          onChanged: (_) {
                            setState(_invalidateSearch);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'All times: $_zone · Advance booking window: $_bookingHorizonDays days. '
                    'Opening hours include setup and cleanup buffers.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _search,
                    icon: const Icon(Icons.search),
                    label: const Text('Find available rooms'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (_results == null)
            _message(
              'Your next gathering starts here',
              'Search to see suitable rooms and estimated rental costs.',
            )
          else
            FutureBuilder<List<Row>>(
              future: _results,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: LinearProgressIndicator(),
                  );
                }

                if (snapshot.hasError) {
                  return _message(
                    'Search could not be completed',
                    readableError(snapshot.error!),
                    action: OutlinedButton(
                      onPressed: _search,
                      child: const Text('Try again'),
                    ),
                  );
                }

                final available = snapshot.data ?? [];
                final criteria = _searched!;

                if (available.isEmpty) {
                  return _message(
                    'No matching rooms',
                    'Try a different time or a smaller group. '
                        'Opening hours and setup/cleanup time also affect availability.',
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${available.length} available rooms',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(criteria.label),
                    const SizedBox(height: 16),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth >= 760
                            ? (constraints.maxWidth - 16) / 2
                            : constraints.maxWidth;

                        return Wrap(
                          spacing: 16,
                          runSpacing: 16,
                          children: available.map((room) {
                            return SizedBox(
                              width: width,
                              child: _roomCard(room, criteria),
                            );
                          }).toList(),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
        ],
      ],
    );
  }

  Widget _roomCard(Row room, RoomSearch criteria) {
  final approval = room['requires_approval'] == true;

  return Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RmMediaImage(
          organizationId: criteria.organizationId,
          kind: 'room',
          roomId: room['id'] as String,
          height: 180,
          width: double.infinity,
          fit: BoxFit.cover,
          fallback: Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            alignment: Alignment.center,
            child: const Icon(Icons.meeting_room_outlined, size: 48),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                room['name'] as String,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
  room['location'] as String,
  style: Theme.of(context).textTheme.bodyMedium,
),
              if (((_bookingContext?['address'] as String?) ?? '')
                  .trim()
                  .isNotEmpty) ...[
                const SizedBox(height: 6),
                Builder(
                  builder: (context) {
                    final orgAddress =
                        (_bookingContext!['address'] as String).trim();
                    return Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        Text(
                          orgAddress,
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
                            final query = Uri.encodeComponent(orgAddress);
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
                    );
                  },
                ),
              ],
              const SizedBox(height: 12),
              Text(
  room['description'] as String,
  style: Theme.of(context).textTheme.bodyLarge,
),
              const SizedBox(height: 16),
             Text(
  'Up to ${room['capacity']} guests',
  style: Theme.of(context).textTheme.bodyMedium,
),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: (room['amenities'] as List)
                    .map(
                      (item) => Chip(label: Text(item as String)),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              Text(
                money(room['hourly_rate_cents'] as num),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              Text(
                money(criteria.estimate(room)),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                approval
                    ? 'Administrator approval required'
                    : 'Instant confirmation',
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => _chooseRoom(room, criteria),
                icon: const Icon(Icons.arrow_forward),
                label: Text(
                  db.auth.currentUser == null
                      ? 'Sign in to choose'
                      : 'Choose room',
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

  List<Row> _bookingEquipment(Row booking) {
    final raw = booking['rm_booking_equipment'];
    if (raw is! List) return const [];
    return raw.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }

  Widget _compactAdminBooking(Row booking) {
    final start = DateTime.parse(booking['starts_at'] as String);
    final end = DateTime.parse(booking['ends_at'] as String);
    final status = booking['status'] as String;
    final equipment = _bookingEquipment(booking);

    final roomData = booking['rm_rooms'];
    final roomName = roomData is Map ? '${roomData['name'] ?? 'Room'}' : 'Room';

    final active = status == 'pending' || status == 'confirmed';
    final canManage = _admin && active && start.isAfter(DateTime.now());

    final scheme = Theme.of(context).colorScheme;

    final statusColor = switch (status) {
      'confirmed' => Colors.green,
      'pending' => Colors.orange.shade800,
      'cancelled' => scheme.error,
      'declined' => scheme.error,
      _ => scheme.onSurfaceVariant,
    };

    final statusBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        status.toUpperCase(),
        style: TextStyle(
          color: statusColor,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    Future<void> editBooking() async {
      final updated = await _editManagedBooking(booking);

      if (!mounted || !updated) return;

      setState(() {
        _error = null;
        _bookings = _fetchBookings(_tab == 2);
        _results = null;
        _searched = null;
      });
    }

    final actions = widgets.Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canManage)
          IconButton(
            tooltip: 'Edit booking',
            visualDensity: VisualDensity.compact,
            onPressed: _changingStatus ? null : editBooking,
            icon: const Icon(Icons.edit_outlined, size: 19),
          ),

        if (canManage && status == 'pending')
          IconButton(
            tooltip: 'Approve booking',
            visualDensity: VisualDensity.compact,
            color: scheme.primary,
            onPressed: _changingStatus
                ? null
                : () => _changeStatus(booking, 'confirmed'),
            icon: const Icon(Icons.check_circle_outline, size: 21),
          ),

        if (canManage)
          PopupMenuButton<String>(
            tooltip: 'More booking actions',
            enabled: !_changingStatus,
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (value) async {
              await _changeStatus(booking, value);
            },
            itemBuilder: (_) => [
              if (status == 'pending')
                const PopupMenuItem<String>(
                  value: 'declined',
                  child: Text('Decline booking'),
                ),
              const PopupMenuItem<String>(
                value: 'cancelled',
                child: Text('Cancel booking'),
              ),
            ],
          ),
      ],
    );

    final identity = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          booking['title'] as String,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18, height: 1.35),
        ),
        const SizedBox(height: 3),
        Text(
          '$roomName · ${booking['attendees']} guests'
          '${booking['booking_customer_type'] == 'external' ? ' · External' : ''}',
          style: TextStyle(fontSize: 16, height: 1.45, color: scheme.onSurfaceVariant),
        ),
        if (_bookingPartyLabel(booking).isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            'Booked by: ${_bookingPartyLabel(booking)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
        ],
        if (((booking['approver_email'] as String?) ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 1),
          Text(
            'Approved by: ${(booking['approver_email'] as String).trim()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
        if (equipment.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            'Equipment: ${equipment.map((e) => e['equipment_name']).join(', ')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
        if (((booking['admin_price_note'] as String?) ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            'Note: ${(booking['admin_price_note'] as String).trim()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.primary),
          ),
        ],
      ],
    );

    final schedule = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${bookingTime(start, _zone)} – ${endTime(end, _zone)}',
          style: const TextStyle(fontSize: 16, height: 1.45),
        ),
        const SizedBox(height: 3),
        Text(
          '${money(booking['quoted_total_cents'] as num)} quoted',
          style: TextStyle(fontSize: 16, height: 1.45, color: scheme.onSurfaceVariant),
        ),
      ],
    );

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 800) {
            return widgets.Row(
              children: [
                Expanded(flex: 3, child: identity),
                const SizedBox(width: 16),
                Expanded(flex: 3, child: schedule),
                const SizedBox(width: 12),
                SizedBox(
                  width: 100,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: statusBadge,
                  ),
                ),
                SizedBox(
                  width: 132,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: actions,
                  ),
                ),
              ],
            );
          }

          // Stack the information on narrower screens.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              identity,
              const SizedBox(height: 10),
              statusBadge,
              const SizedBox(height: 12),
              schedule,
              if (canManage) ...[
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _bookingsView() {
    final adminView = _tab == 2;

    if (db.auth.currentUser == null) {
      return _message(
        'Your bookings, in one place',
        'Sign in to view and manage your bookings.',
        action: FilledButton(
          onPressed: _authenticate,
          child: const Text('Sign in'),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              adminView ? 'Manage bookings' : 'My bookings',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            IconButton(
              tooltip: 'Refresh bookings',
              onPressed: _changingStatus
                  ? null
                  : () {
                      setState(() {
                        _bookings = _fetchBookings(adminView);
                      });
                    },
              icon: const Icon(Icons.refresh),
            ),
            if (!adminView && _organization != null)
              OutlinedButton.icon(
                onPressed: _openMyCalendar,
                icon: const Icon(Icons.calendar_month_outlined),
                label: const Text('Calendar view'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('Latest 100 bookings for the selected organization.'),
        const SizedBox(height: 20),
        FutureBuilder<List<Row>>(
          future: _bookings,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }

            if (snapshot.hasError) {
              return _message(
                'Bookings could not be loaded',
                readableError(snapshot.error!),
              );
            }

            final bookings = snapshot.data ?? [];

            if (bookings.isEmpty) {
              return _message(
                'No bookings yet',
                'Your room reservations will appear here.',
                action: OutlinedButton(
                  onPressed: () => _navigate(0),
                  child: const Text('Find a room'),
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: bookings.map((booking) {
                if (adminView) {
                  return _compactAdminBooking(booking);
                }
                final start = DateTime.parse(booking['starts_at'] as String);
                final end = DateTime.parse(booking['ends_at'] as String);
                final status = booking['status'] as String;
                final active = status == 'pending' || status == 'confirmed';
                final future = start.isAfter(DateTime.now());
                final roomData = booking['rm_rooms'];
                final roomName = roomData is Map ? roomData['name'] : 'Room';
                final equipment = _bookingEquipment(booking);

                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          booking['title'] as String,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text('$roomName · ${booking['attendees']} guests'),
                        if (_bookingPartyLabel(booking).isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Booked by: ${_bookingPartyLabel(booking)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        if (((booking['approver_email'] as String?) ?? '')
                            .trim()
                            .isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Approved by: ${(booking['approver_email'] as String).trim()}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          '${bookingTime(start, _zone)}'
                          ' – ${endTime(end, _zone)}',
                        ),
                        if (equipment.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: equipment.map((item) {
                              final amount = item['line_total_cents'] as num?;
                              final label = amount == null
                                  ? '${item['equipment_name']}'
                                  : '${item['equipment_name']} (${money(amount)})';
                              return Chip(label: Text(label));
                            }).toList(),
                          ),
                        ],
                        const SizedBox(height: 8),
                        if ((booking['tax_cents'] as num? ?? 0) > 0 ||
                            (booking['pst_cents'] as num? ?? 0) > 0) ...[
                          Text(
                            [
                              'Subtotal: ${money((booking['subtotal_cents'] as num?) ?? (booking['quoted_total_cents'] as num))}',
                              if ((booking['tax_cents'] as num? ?? 0) > 0)
                                '${_organization?['tax_label'] ?? 'Tax'}: ${money(booking['tax_cents'] as num)}',
                              if ((booking['pst_cents'] as num? ?? 0) > 0)
                                '${_organization?['pst_label'] ?? 'PST'}: ${money(booking['pst_cents'] as num)}',
                            ].join(' · '),
                          ),
                          const SizedBox(height: 4),
                        ],
                        Text(
                          booking['payment_status'] == 'paid'
                              ? '${money(booking['quoted_total_cents'] as num)} paid'
                              : equipment.isEmpty
                              ? '${money(booking['quoted_total_cents'] as num)} quoted room rental'
                              : '${money(booking['quoted_total_cents'] as num)} quoted total',
                        ),
                        if (((booking['admin_price_note'] as String?) ?? '')
                            .trim()
                            .isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Adjustment note: ${(booking['admin_price_note'] as String).trim()}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Chip(label: Text(status.toUpperCase())),
                            if (booking['fee_waived'] == true)
                              const Chip(label: Text('FEE WAIVED')),
                            if (booking['payment_status'] != null &&
                                booking['payment_status'] != 'not_required')
                              Chip(
                                label: Text(
                                  'PAYMENT: ${(booking['payment_status'] as String).toUpperCase()}',
                                ),
                              ),
                          ],
                        ),
                        if (active && future) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              if (!adminView &&
                                  _organization?['stripe_charges_enabled'] ==
                                      true &&
                                  (booking['payment_status'] == 'unpaid' ||
                                      booking['payment_status'] == 'pending' ||
                                      booking['payment_status'] == 'failed') &&
                                  ((booking['subtotal_cents'] as num?) ??
                                          (booking['quoted_total_cents']
                                              as num)) >
                                      0 &&
                                  (status == 'confirmed' ||
                                      booking['payment_status'] == 'pending'))
                                FilledButton.icon(
                                  onPressed: _changingStatus
                                      ? null
                                      : () => _payForBooking(booking),
                                  icon: const Icon(Icons.payment_outlined),
                                  label: const Text('Pay with Stripe'),
                                ),
                              if (adminView && _admin)
                                OutlinedButton.icon(
                                  onPressed: _changingStatus
                                      ? null
                                      : () async {
                                          final updated =
                                              await _editManagedBooking(
                                                booking,
                                              );

                                          if (!mounted || !updated) return;

                                          setState(() {
                                            _error = null;

                                            // Reload whichever booking tab is currently open.
                                            _bookings = _fetchBookings(
                                              _tab == 2,
                                            );

                                            // Discard availability results made before the edit.
                                            _results = null;
                                            _searched = null;
                                          });
                                        },
                                  icon: const Icon(Icons.edit_outlined),
                                  label: const Text('Edit'),
                                ),

                              if (adminView && status == 'pending')
                                FilledButton(
                                  onPressed: _changingStatus
                                      ? null
                                      : () =>
                                            _changeStatus(booking, 'confirmed'),
                                  child: const Text('Approve'),
                                ),

                              if (adminView && status == 'pending')
                                OutlinedButton(
                                  onPressed: _changingStatus
                                      ? null
                                      : () =>
                                            _changeStatus(booking, 'declined'),
                                  child: const Text('Decline'),
                                ),

                              if (!adminView &&
                                  ((booking['booking_customer_type']
                                          as String?) ??
                                      (_isMember ? 'internal' : 'external')) ==
                                      'external' &&
                                  (((_bookingContext?['admin_email']
                                                  as String?) ??
                                              (_bookingContext?['contact_email']
                                                  as String?) ??
                                              '')
                                          .trim())
                                      .isNotEmpty)
                                OutlinedButton.icon(
                                  onPressed: () {
                                    final email = ((_bookingContext?[
                                                'admin_email'] as String?) ??
                                            (_bookingContext?['contact_email']
                                                as String?) ??
                                            '')
                                        .trim();
                                    final title =
                                        ((booking['title'] as String?) ??
                                                'Booking')
                                            .trim();
                                    final room =
                                        ((booking['room_name'] as String?) ??
                                                '')
                                            .trim();
                                    final id =
                                        ((booking['id'] as String?) ?? '')
                                            .trim();
                                    final subject = room.isNotEmpty
                                        ? 'Booking inquiry: $title ($room)'
                                        : 'Booking inquiry: $title';
                                    final body = id.isNotEmpty
                                        ? 'Booking reference: $id\n\n'
                                        : '';
                                    final uri = Uri(
                                      scheme: 'mailto',
                                      path: email,
                                      query:
                                          'subject=${Uri.encodeComponent(subject)}'
                                          '${body.isNotEmpty ? '&body=${Uri.encodeComponent(body)}' : ''}',
                                    );
                                    launchUrl(
                                      uri,
                                      mode: LaunchMode.externalApplication,
                                    );
                                  },
                                  icon: const Icon(Icons.mail_outline),
                                  label: const Text('Contact admin'),
                                ),

                              TextButton(
                                onPressed: _changingStatus
                                    ? null
                                    : () => _changeStatus(booking, 'cancelled'),
                                child: const Text('Cancel booking'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= 1000;
    final mobile = MediaQuery.sizeOf(context).width < 600;

    final destinations = [
      const NavigationDestination(
        icon: Icon(Icons.search),
        label: 'Find a room',
      ),
      const NavigationDestination(
        icon: Icon(Icons.event_note_outlined),
        label: 'My bookings',
      ),
      if (_admin)
        const NavigationDestination(
          icon: Icon(Icons.admin_panel_settings_outlined),
          label: 'Manage',
        ),
    ];

    final content = _loadingOrganizations
        ? const Center(child: CircularProgressIndicator())
        : SingleChildScrollView(
            padding: EdgeInsets.all(desktop ? 32 : 16),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_membershipNotice != null) ...[
                      Text(_membershipNotice!),
                      const SizedBox(height: 12),
                    ],
                    if (db.auth.currentUser != null) ...[
                      MembershipStatus(userId: db.auth.currentUser!.id),
                      const SizedBox(height: 24),
                    ],
                    if (_organization != null) ...[
                      Text(
                        _organization!['name'] as String,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'All booking times: $_zone',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (_error != null) ...[
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_organizations.isEmpty)
                      _message(
                        'Organization unavailable',
                        'This link may be incorrect, the organization may be '
                            'inactive, or you may need to sign in to access it.',
                        action: db.auth.currentUser == null
                            ? OutlinedButton(
                                onPressed: _authenticate,
                                child: const Text('Sign in'),
                              )
                            : OutlinedButton(
                                onPressed: _loadOrganizations,
                                child: const Text('Try again'),
                              ),
                      )
                    else if (_tab == 0)
                      _searchView()
                    else
                      _bookingsView(),
                  ],
                ),
              ),
            ),
          );

    // Welcome screen for signed-out visitors.
    if (!_loadingOrganizations &&
        _organization == null &&
        db.auth.currentUser == null &&
        _publicBranding != null) {
      return OrganizationWelcome(
        organizationId: _publicBranding!['organization_id'] as String?,
        organizationName:
            _publicBranding!['organization_name'] as String? ??
            'your organization',
        showCreateAccount: _signupContext != null,
        onSignIn: () => _authenticate(),
        onCreateAccount: () => _authenticate(register: true),
        onRetry: () => _loadOrganizations(),
        photoAsset: 'assets/images/community_room.jpg',
        error: _error,
      );
    }

    if (!_loadingOrganizations && _organization == null) {
      final signedIn = db.auth.currentUser != null;

      return Scaffold(
        appBar: AppBar(
        toolbarHeight: 104,
        title: RmBrandTitle(
          organizationId: _signupContext?['organization_id'] as String?,
        ),
      ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    signedIn
                        ? 'Membership required'
                        : _signupContext != null
                        ? 'Sign in or create an account'
                        : 'Organization unavailable',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    signedIn
                        ? 'This account does not currently have access to this organization, '
                              'or the organization is unavailable.'
                        : _signupContext != null
                        ? 'Create an account for ${_signupContext!["organization_name"]}, '
                              'or sign in with an existing account.'
                        : 'Sign in with an authorized account. Registration is not '
                              'available at this link.',
                    textAlign: TextAlign.center,
                  ),
                  if (_membershipNotice != null) ...[
                    const SizedBox(height: 12),
                    Text(_membershipNotice!, textAlign: TextAlign.center),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton(
                        onPressed: _loadOrganizations,
                        child: const Text('Try again'),
                      ),

                      if (!signedIn)
                        FilledButton(
                          onPressed: () => _authenticate(),
                          child: const Text('Sign in'),
                        ),

                      if (!signedIn && _signupContext != null)
                        OutlinedButton(
                          onPressed: () => _authenticate(register: true),
                          child: const Text('Create account'),
                        ),

                      if (signedIn &&
                          _signupContext != null &&
                          _requestStatus == null)
                        FilledButton(
                          onPressed: _requestingMembership
                              ? null
                              : _requestMembership,
                          child: Text(
                            _requestingMembership
                                ? 'Submitting…'
                                : 'Request membership',
                          ),
                        ),

                      if (signedIn)
                        FilledButton(
                          onPressed: () async {
                            try {
                              await db.auth.signOut();
                            } catch (error) {
                              if (!mounted) return;

                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(readableError(error))),
                              );
                            }
                          },
                          child: const Text('Sign out'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final headerActions = <Widget>[
          IconButton(
            tooltip: 'All venues (Marketplace)',
            onPressed: () => context.go('/'),
            icon: const Icon(Icons.storefront_outlined),
          ),
          if (db.auth.currentUser != null)
            FutureBuilder<bool>(
              future: db.rpc('rm_is_system_admin'),
              builder: (context, snapshot) {
                if (snapshot.data != true) {
                  return const SizedBox.shrink();
                }

                return IconButton(
                  tooltip: 'Platform dashboard',
                  onPressed: () {
                    context.push('/platform');
                  },
                  icon: const Icon(Icons.admin_panel_settings_outlined),
                );
              },
            ),
          IconButton(
            tooltip: 'Switch light/dark appearance',
            onPressed: widget.toggleTheme,
            icon: const Icon(Icons.brightness_6_outlined),
          ),
          IconButton(
            tooltip: 'My bookings',
            onPressed: () => _navigate(1),
            icon: const Icon(Icons.event_note_outlined),
          ),
          if (!_admin && db.auth.currentUser != null && _organization != null)
            IconButton(
              tooltip: 'My booking calendar',
              onPressed: _openMyCalendar,
              icon: const Icon(Icons.calendar_month_outlined),
            ),
          if (_admin)
            IconButton(
              tooltip: 'Booking calendar',
              onPressed: _openCalendar,
              icon: const Icon(Icons.calendar_month_outlined),
            ),
          if (_admin)
            IconButton(
              tooltip: 'Manage rooms',
              onPressed: _openRoomManagement,
              icon: const Icon(Icons.meeting_room_outlined),
            ),
          if (_admin)
            IconButton(
              tooltip: 'Manage internal customers',
              onPressed: _openMemberManagement,
              icon: const Icon(Icons.group_outlined),
            ),
          if (_admin)
            IconButton(
              tooltip: 'Create / add internal customer',
              onPressed: _openAddMember,
              icon: const Icon(Icons.person_add_outlined),
            ),
          if (_admin)
            IconButton(
              tooltip: 'Organization profile',
              onPressed: _openOrganizationProfile,
              icon: const Icon(Icons.business_outlined),
            ),
          if (db.auth.currentUser == null) ...[
            TextButton(
              onPressed: () => _authenticate(register: false),
              child: const Text('Sign in'),
            ),
            TextButton(
              onPressed: () => _authenticate(register: true),
              child: const Text('Create account'),
            ),
          ] else
            TextButton(
              onPressed: () async {
                try {
                  await db.auth.signOut();
                } catch (error) {
                  if (mounted) {
                    setState(() => _error = readableError(error));
                  }
                }
              },
              child: const Text('Sign out'),
            ),
          const SizedBox(width: 8),

    ];

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: mobile ? 68 : 104,
        titleSpacing: 16,
        title: RmBrandTitle(
          organizationId: _organization?['id'] as String?,
        ),
        actions: mobile ? null : headerActions,
        bottom: mobile
            ? PreferredSize(
                preferredSize: const Size.fromHeight(56),
                child: SizedBox(
                  height: 56,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: widgets.Row(children: headerActions),
                  ),
                ),
              )
            : null,
      ),
      body: widgets.Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desktop)
            NavigationRail(
              extended: true,
              selectedIndex: _tab,
              onDestinationSelected: _navigate,
              destinations: [
                const NavigationRailDestination(
                  icon: Icon(Icons.search),
                  label: Text('Find a room'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.event_note_outlined),
                  label: Text('My bookings'),
                ),
                if (_admin)
                  const NavigationRailDestination(
                    icon: Icon(Icons.admin_panel_settings_outlined),
                    label: Text('Manage bookings'),
                  ),
              ],
            ),
          Expanded(child: content),
        ],
      ),
      bottomNavigationBar: desktop
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _navigate,
              destinations: destinations,
            ),
    );
  }
}

class AuthDialog extends StatefulWidget {
  const AuthDialog({
    super.key,
    this.organizationId,
    this.organizationName,
    this.initialRegister = false,
    this.allowExternalCustomer = true,
    this.allowInternalJoinRequest = false,
  });

  final String? organizationId;
  final String? organizationName;
  final bool initialRegister;
  final bool allowExternalCustomer;
  final bool allowInternalJoinRequest;

  @override
  State<AuthDialog> createState() => _AuthDialogState();
}

class _AuthDialogState extends State<AuthDialog> {
  final _fullName = TextEditingController();
  final _contactPhone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _joinOrganization = false;
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _register = widget.initialRegister;
    _joinOrganization =
        _register &&
        widget.organizationId != null &&
        !widget.allowExternalCustomer;
  }

  @override
  void dispose() {
    _fullName.dispose();
    _contactPhone.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toggleMode() {
    if (_busy) return;
    setState(() {
      _register = !_register;
      _error = null;
      _notice = null;
      if (_register) {
        _joinOrganization =
            widget.organizationId != null && !widget.allowExternalCustomer;
      }
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final email = _email.text.trim();
    final password = _password.text;
    final name = _fullName.text.trim();
    final phone = _contactPhone.text.trim();

    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    if (_register && (name.isEmpty || name.length > 200)) {
      setState(() => _error = 'Enter your full name, up to 200 characters.');
      return;
    }
    if (_register && phone.length > 50) {
      setState(() => _error = 'Contact phone must be 50 characters or fewer.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (_register) {
        final response = await db.auth.signUp(
          email: email,
          password: password,
          data: {
            'full_name': name,
            'contact_phone': phone,
            if (_joinOrganization && widget.organizationId != null)
              'requested_organization_id': widget.organizationId,
          },
        );
        if (!mounted) return;
        if (response.session != null) {
          Navigator.pop(context);
          return;
        }
        setState(() {
          _busy = false;
          _register = false;
          _password.clear();
          _notice =
              'Check your email for account confirmation, then return '
              'and sign in to continue booking.';
        });
      } else {
        await db.auth.signInWithPassword(email: email, password: password);
        if (!mounted) return;
        Navigator.pop(context);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = readableError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final showJoinToggle =
        _register &&
        widget.organizationId != null &&
        (!widget.allowExternalCustomer || widget.allowInternalJoinRequest);

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(_register ? 'Create your Roomly account' : 'Sign in'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.organizationName != null) ...[
                  Text(
                    widget.organizationName!,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_register && widget.allowExternalCustomer) ...[
                  const Text(
                    'A single Roomly account lets you book public rooms across '
                    'any participating organization.',
                  ),
                  const SizedBox(height: 12),
                ],
                if (_register) ...[
                  TextField(
                    controller: _fullName,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    maxLength: 200,
                    decoration: const InputDecoration(labelText: 'Full name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _contactPhone,
                    enabled: !_busy,
                    keyboardType: TextInputType.phone,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    maxLength: 50,
                    decoration: const InputDecoration(
                      labelText: 'Contact phone — optional',
                      helperText: 'Contact information only; not a phone sign-in method.',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _email,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: 'Email'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  autofillHints: [
                    _register
                        ? AutofillHints.newPassword
                        : AutofillHints.password,
                  ],
                  decoration: const InputDecoration(labelText: 'Password'),
                  onSubmitted: (_) => _submit(),
                ),
                if (showJoinToggle) ...[
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      'Request internal membership in ${widget.organizationName ?? "this organization"}',
                    ),
                    subtitle: const Text(
                      'Optional if you are booking as an external customer. '
                      'Internal membership requires administrator approval.',
                    ),
                    value: _joinOrganization,
                    onChanged: _busy
                        ? null
                        : (value) => setState(
                            () => _joinOrganization = value ?? false,
                          ),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 16),
                  Text(_notice!),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _busy ? null : _toggleMode,
                  child: Text(
                    _register
                        ? 'Already have an account? Sign in'
                        : 'New here? Create an account',
                  ),
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(
              _busy
                  ? 'Please wait…'
                  : _register
                  ? 'Create account'
                  : 'Sign in',
            ),
          ),
        ],
      ),
    );
  }
}

class BookingDialog extends StatefulWidget {
  const BookingDialog({
    super.key,
    required this.room,
    required this.criteria,
    this.customerType = 'external',
    this.feeWaived = false,
    this.termsRequired = false,
    this.termsAndConditions = '',
    this.termsContactEmail = '',
    this.stripeChargesEnabled = false,
    this.stripeTaxEnabled = false,
    this.taxEnabled = false,
    this.taxRateBps = 0,
    this.taxLabel = 'GST',
    this.province = 'AB',
    this.pstEnabled = false,
    this.pstRateBps = 0,
    this.pstLabel = 'PST',
    this.pstOnRooms = false,
    this.pstOnEquipment = true,
  });

  final Row room;
  final RoomSearch criteria;
  final String customerType;
  final bool feeWaived;
  final bool termsRequired;
  final String termsAndConditions;
  final String termsContactEmail;
  final bool stripeChargesEnabled;
  final bool stripeTaxEnabled;
  final bool taxEnabled;
  final int taxRateBps;
  final String taxLabel;
  final String province;
  final bool pstEnabled;
  final int pstRateBps;
  final String pstLabel;
  final bool pstOnRooms;
  final bool pstOnEquipment;

  @override
  State<BookingDialog> createState() => _BookingDialogState();
}

class _BookingDialogState extends State<BookingDialog> {
  final _title = TextEditingController();
  final _requestId = const Uuid().v4();

  int _step = 0;
  bool _busy = false;
  bool _attempted = false;
  bool _acceptedTerms = false;

  List<Row> _equipmentOptions = [];
  final Set<String> _selectedEquipment = {};
  bool _loadingEquipment = true;
  String? _equipmentError;

  Map<String, dynamic>? _serverQuote;
  bool _loadingQuote = false;
  int _quoteRequest = 0;

  String? _error;
  Row? _created;

  bool get _mustAgreeTerms =>
      widget.termsRequired && widget.termsAndConditions.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _loadEquipment();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool _isItemMandatory(Row item) {
    if (widget.customerType == 'internal') {
      return item['mandatory_for_internal'] == true;
    }
    return item['mandatory_for_external'] == true;
  }

  Future<void> _loadEquipment() async {
    setState(() {
      _loadingEquipment = true;
      _equipmentError = null;
    });

    try {
      final data = await db
          .from('rm_room_equipment')
          .select(
            'id, name, description, hourly_rate_cents, '
            'mandatory_for_internal, mandatory_for_external',
          )
          .eq('room_id', widget.room['id'])
          .eq('active', true)
          .order('name');

      if (!mounted) return;

      final items = rows(data);
      for (final item in items) {
        if (_isItemMandatory(item)) {
          _selectedEquipment.add(item['id'] as String);
        }
      }

      setState(() {
        _equipmentOptions = items;
        _loadingEquipment = false;
      });
      await _refreshServerQuote();
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _loadingEquipment = false;
        _equipmentError = readableError(error);
      });
    }
  }

  Future<void> _refreshServerQuote() async {
    final req = ++_quoteRequest;
    setState(() => _loadingQuote = true);

    try {
      final result = await db.rpc(
        'rm_quote_booking',
        params: {
          'p_room_id': widget.room['id'],
          'p_start': widget.criteria.start.toIso8601String(),
          'p_end': widget.criteria.end.toIso8601String(),
          'p_equipment_ids': _selectedEquipment.toList(),
        },
      );

      if (!mounted || req != _quoteRequest) return;
      setState(() {
        _serverQuote = Map<String, dynamic>.from(result as Map);
        _loadingQuote = false;
      });
    } catch (_) {
      if (!mounted || req != _quoteRequest) return;
      setState(() => _loadingQuote = false);
    }
  }

  List<Row> get _selectedEquipmentItems {
    return _equipmentOptions
        .where((item) => _selectedEquipment.contains(item['id']))
        .toList();
  }

  bool get _effectiveFeeWaived =>
      (_serverQuote?['fee_waived'] == true) || widget.feeWaived;

  int get _roomEstimate {
    if (_serverQuote != null) {
      return (_serverQuote!['room_total_cents'] as num).toInt();
    }
    return _effectiveFeeWaived ? 0 : widget.criteria.estimate(widget.room);
  }

  int get _equipmentEstimate {
    if (_serverQuote != null) {
      return (_serverQuote!['equipment_total_cents'] as num).toInt();
    }
    if (_effectiveFeeWaived) return 0;
    return _selectedEquipmentItems.fold(
      0,
      (sum, item) =>
          sum + widget.criteria.estimateRate(item['hourly_rate_cents'] as num),
    );
  }

  int get _subtotalEstimate {
    if (_serverQuote != null && _serverQuote!['subtotal_cents'] != null) {
      return (_serverQuote!['subtotal_cents'] as num).toInt();
    }
    return _roomEstimate + _equipmentEstimate;
  }

  int get _taxEstimate {
    if (_serverQuote != null && _serverQuote!['tax_cents'] != null) {
      return (_serverQuote!['tax_cents'] as num).toInt();
    }
    if (!widget.taxEnabled || widget.taxRateBps <= 0) return 0;
    return (_subtotalEstimate * widget.taxRateBps / 10000).round();
  }

  int get _pstEstimate {
    if (_serverQuote != null && _serverQuote!['pst_cents'] != null) {
      return (_serverQuote!['pst_cents'] as num).toInt();
    }
    if (!widget.pstEnabled || widget.pstRateBps <= 0) return 0;
    final base =
        (widget.pstOnRooms ? _roomEstimate : 0) +
        (widget.pstOnEquipment ? _equipmentEstimate : 0);
    return (base * widget.pstRateBps / 10000).round();
  }

  int get _totalEstimate {
    if (_serverQuote != null && _serverQuote!['total_cents'] != null) {
      return (_serverQuote!['total_cents'] as num).toInt();
    }
    return _subtotalEstimate + _taxEstimate + _pstEstimate;
  }

  Future<void> _submit() async {
    if (_mustAgreeTerms && !_acceptedTerms) {
      setState(() {
        _error =
            'Please read and agree to the Terms & Conditions before submitting.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _attempted = true;
      _error = null;
    });

    try {
      final result = await db.rpc(
        'rm_create_booking_v2',
        params: {
          'p_room_id': widget.room['id'],
          'p_start': widget.criteria.start.toIso8601String(),
          'p_end': widget.criteria.end.toIso8601String(),
          'p_attendees': widget.criteria.attendees,
          'p_title': _title.text.trim(),
          'p_request_id': _requestId,
          'p_equipment_ids': _selectedEquipment.toList(),
          'p_accept_terms': _acceptedTerms,
        },
      );

      if (!mounted) return;

      setState(() {
        _created = Map<String, dynamic>.from(result as Map);
        _busy = false;
        _step = 2;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _busy = false;
        _error = readableError(error);
      });
    }
  }

  bool _payingNow = false;

  Future<void> _payNow() async {
    final bookingId = _created?['id'] as String?;
    if (bookingId == null || _payingNow) return;

    setState(() {
      _payingNow = true;
      _error = null;
    });

    try {
      final completed = await launchStripeCheckout(context, bookingId);
      if (!mounted) return;
      if (completed) {
        Navigator.pop(context, true);
      } else {
        setState(() => _payingNow = false);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _payingNow = false;
        _error = readableError(error);
      });
    }
  }

  Future<void> _showFullTermsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Terms & Conditions'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(widget.termsAndConditions.trim()),
                if (widget.termsContactEmail.trim().isNotEmpty) ...[
                  const Divider(height: 24),
                  SelectableText(
                    'Questions about these Terms & Conditions? '
                    'Contact: ${widget.termsContactEmail.trim()}',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () {
              setState(() => _acceptedTerms = true);
              Navigator.pop(dialogContext);
            },
            child: const Text('I agree'),
          ),
        ],
      ),
    );
  }

  Widget _priceLine(String label, String amount, {bool emphasize = false}) {
    final style = emphasize
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.bodyMedium;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: widgets.Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(amount, style: style),
        ],
      ),
    );
  }

  Widget _buildEquipmentPicker() {
    if (_loadingEquipment) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(),
      );
    }

    if (_equipmentError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Equipment options could not be loaded: $_equipmentError',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy ? null : _loadEquipment,
              child: const Text('Retry equipment'),
            ),
          ],
        ),
      );
    }

    if (_equipmentOptions.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          'Room equipment',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        for (final item in _equipmentOptions)
          Builder(
            builder: (context) {
              final mandatory = _isItemMandatory(item);
              final linePrice = _effectiveFeeWaived
                  ? 0
                  : widget.criteria.estimateRate(
                      item['hourly_rate_cents'] as num,
                    );
              return CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: mandatory || _selectedEquipment.contains(item['id']),
                onChanged: (_busy || mandatory)
                    ? null
                    : (checked) {
                        setState(() {
                          if (checked == true) {
                            _selectedEquipment.add(item['id'] as String);
                          } else {
                            _selectedEquipment.remove(item['id']);
                          }
                        });
                        _refreshServerQuote();
                      },
                title: Text(
                  '${item['name']}${mandatory ? ' (Required)' : ''}',
                ),
                subtitle: Text(
                  [
                    _effectiveFeeWaived
                        ? 'CA\$0.00 (Member fee waived)'
                        : '${money(item['hourly_rate_cents'] as num)} / hour · '
                          '${money(linePrice)} for this booking',
                    if (((item['description'] as String?) ?? '').isNotEmpty)
                      item['description'] as String,
                  ].join('\n'),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildTermsSection() {
    if (widget.termsAndConditions.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    if (!_mustAgreeTerms && widget.customerType == 'internal') {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          widgets.Row(
            children: [
              Expanded(
                child: Text(
                  'Terms & Conditions',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: _busy ? null : _showFullTermsDialog,
                child: const Text('Read full T&C'),
              ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 110),
            child: SingleChildScrollView(
              child: Text(
                widget.termsAndConditions.trim(),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          if (widget.termsContactEmail.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'T&C inquiries: ${widget.termsContactEmail.trim()} '
              '(also included in your confirmation email)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 4),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _acceptedTerms,
            onChanged: _busy
                ? null
                : (checked) => setState(() => _acceptedTerms = checked ?? false),
            title: const Text(
              'I have read and agree to the Terms & Conditions',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCostSummary(bool success) {
    final selected = _selectedEquipmentItems;

    if (success) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (selected.isNotEmpty) ...[
            Text(
              'Equipment: ${selected.map((e) => e['name'] as String).join(', ')}',
            ),
            const SizedBox(height: 8),
          ],
          Text(
            '${money(_created!['quoted_total_cents'] as num)} quoted total',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      );
    }

    final useStripeTaxOnly = !widget.taxEnabled && widget.stripeTaxEnabled;
    final segments = (_serverQuote?['rate_segments'] as List? ?? [])
        .map((s) => Map<String, dynamic>.from(s as Map))
        .toList();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.4,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_loadingQuote)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(),
            ),
          if (_effectiveFeeWaived)
            _priceLine('Internal member (fees waived)', money(0))
          else if (segments.length > 1) ...[
            for (final seg in segments)
              _priceLine(
                'Room · ${seg['label']} '
                '(${((seg['minutes'] as num) / 60).toStringAsFixed((seg['minutes'] as num) % 60 == 0 ? 0 : 1)}h '
                '@ ${money(seg['hourly_rate_cents'] as num)}/hr)',
                money(seg['amount_cents'] as num),
              ),
          ] else if (segments.length == 1 &&
              segments.first['label'] != 'Standard rate') ...[
            _priceLine(
              'Room · ${segments.first['label']} '
              '(${money(segments.first['hourly_rate_cents'] as num)}/hr)',
              money(_roomEstimate),
            ),
          ] else
            _priceLine('Room rental', money(_roomEstimate)),
          for (final item in selected)
            _priceLine(
              '${item['name']}${_isItemMandatory(item) ? ' (Required)' : ''} '
              '(${money(item['hourly_rate_cents'] as num)}/hr)',
              money(
                _effectiveFeeWaived
                    ? 0
                    : widget.criteria.estimateRate(
                        item['hourly_rate_cents'] as num,
                      ),
              ),
            ),
          if ((widget.taxEnabled && _taxEstimate > 0) ||
              (widget.pstEnabled && _pstEstimate > 0)) ...[
            const Divider(height: 16),
            _priceLine('Subtotal', money(_subtotalEstimate)),
            if (widget.taxEnabled && _taxEstimate > 0)
              _priceLine(
                '${widget.taxLabel} (${(widget.taxRateBps / 100).toString()}% · ${widget.province})',
                money(_taxEstimate),
              ),
            if (widget.pstEnabled && _pstEstimate > 0)
              _priceLine(
                '${widget.pstLabel} (${(widget.pstRateBps / 100).toString()}% · ${widget.province})',
                money(_pstEstimate),
              ),
          ],
          const Divider(height: 16),
          _priceLine(
            useStripeTaxOnly ? 'Estimated subtotal' : 'Estimated total',
            money(_totalEstimate),
            emphasize: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final approval = widget.room['requires_approval'] == true;
    final success = _step == 2;

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          success
              ? (_created!['status'] == 'pending'
                    ? 'Booking requested'
                    : 'Booking confirmed')
              : _step == 0
              ? 'Room details'
              : 'Review your booking',
        ),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.room['name'] as String,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(widget.criteria.label),
                const SizedBox(height: 8),
                Text('Timezone: ${widget.criteria.zone}'),
                const SizedBox(height: 8),
                Text(
                  '${widget.criteria.attendees} guests · '
                  '${widget.customerType == 'internal' ? 'Internal customer' : 'External customer'}',
                ),
                const SizedBox(height: 16),
                if (_step == 0) ...[
                  Text(widget.room['description'] as String),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _title,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Event name',
                      hintText: 'For example: Monthly planning meeting',
                    ),
                  ),
                  _buildEquipmentPicker(),
                  const SizedBox(height: 12),
                ] else ...[
                  Text('Event: ${_title.text.trim()}'),
                  const SizedBox(height: 12),
                ],
                _buildCostSummary(success),
                if (!success) _buildTermsSection(),
                const SizedBox(height: 8),
                Text(
                  widget.stripeChargesEnabled
                      ? (widget.taxEnabled
                            ? 'CAD. Includes ${widget.taxLabel} (${widget.province}). Payment is processed securely via Stripe Checkout.'
                            : widget.stripeTaxEnabled
                            ? 'CAD. Applicable GST/HST will be calculated at Stripe Checkout.'
                            : 'CAD. Payment is processed securely via Stripe Checkout.')
                      : 'CAD. Room and equipment rental quote only; taxes, deposits '
                            'and other charges are not calculated. '
                            'No payment is collected.',
                ),
                const SizedBox(height: 16),
                Text(
                  success
                      ? (_created!['payment_status'] == 'pending'
                            ? 'Complete payment via Stripe Checkout to confirm your room.'
                            : _created!['status'] == 'pending'
                            ? (_created!['payment_status'] == 'unpaid'
                                  ? 'Your request is awaiting administrator approval. Once approved, you can pay via Stripe from My bookings.'
                                  : 'Your request is awaiting administrator approval.')
                            : 'Your room is reserved.')
                      : approval
                      ? 'This room requires administrator approval.'
                      : (widget.stripeChargesEnabled && _totalEstimate > 0
                            ? 'You will be directed to Stripe Checkout to complete payment.'
                            : 'This room can be confirmed immediately.'),
                ),
                if (success) ...[
                  const SizedBox(height: 12),
                  SelectableText('Reference: ${_created!['id']}'),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'A retry here uses the same request ID. '
                    'If you close after a connection error, check '
                    'My bookings before starting another request.',
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: success
            ? [
                if (_created!['payment_status'] == 'pending' &&
                    widget.stripeChargesEnabled) ...[
                  TextButton(
                    onPressed: _payingNow
                        ? null
                        : () => Navigator.pop(context, true),
                    child: const Text('Pay later'),
                  ),
                  FilledButton.icon(
                    onPressed: _payingNow ? null : _payNow,
                    icon: const Icon(Icons.payment_outlined),
                    label: Text(
                      _payingNow ? 'Opening Stripe…' : 'Pay with Stripe',
                    ),
                  ),
                ] else
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('View my bookings'),
                  ),
              ]
            : [
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context, false),
                  child: const Text('Close'),
                ),
                if (_step == 1 && !_attempted)
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _step = 0),
                    child: const Text('Back'),
                  ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () {
                          if (_step == 0) {
                            if (_title.text.trim().isEmpty) {
                              setState(() {
                                _error = 'Please enter an event name.';
                              });
                              return;
                            }
                            if (_mustAgreeTerms && !_acceptedTerms) {
                              setState(() {
                                _error =
                                    'Please agree to the Terms & Conditions to continue.';
                              });
                              return;
                            }

                            setState(() {
                              _error = null;
                              _step = 1;
                            });
                          } else {
                            _submit();
                          }
                        },
                  child: Text(
                    _busy
                        ? 'Saving…'
                        : _step == 0
                        ? 'Review booking'
                        : approval
                        ? 'Submit request'
                        : 'Confirm booking',
                  ),
                ),
              ],
      ),
    );
  }
}
