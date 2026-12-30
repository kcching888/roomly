import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'main.dart' hide Row;
import 'organization_application_screen.dart';
import 'roomly_customization.dart';

typedef MarketRow = Map<String, dynamic>;

class MarketplaceScreen extends StatefulWidget {
  const MarketplaceScreen({
    super.key,
    required this.toggleTheme,
  });

  final VoidCallback toggleTheme;

  @override
  State<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends State<MarketplaceScreen> {
  final _search = TextEditingController();
  final _minGuests = TextEditingController(text: '1');

  int _tab = 0; // 0 = Browse venues, 1 = My bookings across all venues
  bool _loadingVenues = true;
  String? _venueError;
  List<MarketRow> _venues = [];

  bool _loadingBookings = false;
  bool _busyBookingAction = false;
  String? _bookingsError;
  List<MarketRow> _myBookings = [];
  String _platformContactEmail = '';

  @override
  void initState() {
    super.initState();
    _loadVenues();
    _loadPlatformSettings();
  }

  Future<void> _loadPlatformSettings() async {
    final client = maybeDb;
    if (client == null) return;
    try {
      final data = await client.rpc('rm_get_platform_settings');
      if (!mounted || data is! Map) return;
      final email = (data['contact_email'] as String? ?? '').trim();
      setState(() => _platformContactEmail = email);
    } catch (_) {
      // Non-fatal: banner simply omits the email button if unavailable.
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _minGuests.dispose();
    super.dispose();
  }

  Future<void> _loadVenues() async {
    final client = maybeDb;
    if (client == null) {
      if (!mounted) return;
      setState(() {
        _venues = [];
        _loadingVenues = false;
      });
      return;
    }

    setState(() {
      _loadingVenues = true;
      _venueError = null;
    });

    try {
      final minCap = int.tryParse(_minGuests.text.trim()) ?? 1;
      final data = await client.rpc(
        'rm_list_marketplace_organizations',
        params: {
          'p_search': _search.text.trim(),
          'p_min_capacity': minCap < 1 ? 1 : minCap,
        },
      );

      if (!mounted) return;
      final list = (data as List? ?? [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();

      setState(() {
        _venues = list;
        _loadingVenues = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingVenues = false;
        _venueError = readableError(error);
      });
    }
  }

  Future<void> _loadAllMyBookings() async {
    if (db.auth.currentUser == null) return;
    setState(() {
      _loadingBookings = true;
      _bookingsError = null;
    });

    try {
      final data = await db.rpc('rm_my_all_bookings');
      if (!mounted) return;
      final list = (data as List? ?? [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();

      setState(() {
        _myBookings = list;
        _loadingBookings = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingBookings = false;
        _bookingsError = readableError(error);
      });
    }
  }

  Future<void> _openAuth({bool register = false, String? redirectSlug}) async {
    await showDialog<void>(
      context: context,
      builder: (_) => AuthDialog(initialRegister: register),
    );
    if (!mounted) return;
    if (db.auth.currentUser != null && redirectSlug != null) {
      context.go('/o/$redirectSlug');
      return;
    }
    await _loadVenues();
    if (_tab == 1 && db.auth.currentUser != null) {
      await _loadAllMyBookings();
    }
  }

  Future<void> _promptAuthBeforeExplore(String slug, String orgName) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign in to explore slots'),
        content: Text(
          'Please sign in or create a Roomly account before exploring open '
          'time slots at $orgName.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'signin'),
            child: const Text('Sign in'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'register'),
            child: const Text('Create account'),
          ),
        ],
      ),
    );

    if (!mounted || choice == null) return;
    await _openAuth(
      register: choice == 'register',
      redirectSlug: slug,
    );
  }

  Future<void> _payBooking(MarketRow booking) async {
    setState(() {
      _busyBookingAction = true;
      _bookingsError = null;
    });

    try {
      final completed = await launchStripeCheckout(
        context,
        booking['id'] as String,
      );
      if (!mounted) return;
      setState(() => _busyBookingAction = false);
      if (completed) {
        await _loadAllMyBookings();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busyBookingAction = false;
        _bookingsError = readableError(error);
      });
    }
  }

  Future<void> _cancelBooking(MarketRow booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel booking?'),
        content: Text('Cancel "${booking['title']}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep booking'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel booking'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busyBookingAction = true;
      _bookingsError = null;
    });

    try {
      await db.rpc(
        'rm_change_booking_status',
        params: {
          'p_booking_id': booking['id'],
          'p_status': 'cancelled',
        },
      );
      if (!mounted) return;
      setState(() => _busyBookingAction = false);
      await _loadAllMyBookings();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busyBookingAction = false;
        _bookingsError = readableError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = maybeDb?.auth.currentUser;
    final desktop = MediaQuery.sizeOf(context).width >= 900;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 84,
        title: const RmBrandTitle(title: 'Roomly Marketplace'),
        actions: [
          if (user != null)
            FutureBuilder<bool>(
              future: db.rpc('rm_is_system_admin'),
              builder: (context, snapshot) {
                if (snapshot.data != true) return const SizedBox.shrink();
                return IconButton(
                  tooltip: 'Platform dashboard',
                  onPressed: () => context.push('/platform'),
                  icon: const Icon(Icons.admin_panel_settings_outlined),
                );
              },
            ),
          IconButton(
            tooltip: 'Switch light/dark appearance',
            onPressed: widget.toggleTheme,
            icon: const Icon(Icons.brightness_6_outlined),
          ),
          if (user == null) ...[
            TextButton(
              onPressed: () => _openAuth(register: false),
              child: const Text('Sign in'),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: () => _openAuth(register: true),
                child: const Text('Create account'),
              ),
            ),
          ] else ...[
            TextButton.icon(
              onPressed: () {
                setState(() => _tab = _tab == 0 ? 1 : 0);
                if (_tab == 1) _loadAllMyBookings();
              },
              icon: Icon(
                _tab == 0 ? Icons.event_note_outlined : Icons.storefront_outlined,
              ),
              label: Text(_tab == 0 ? 'My bookings' : 'Browse venues'),
            ),
            TextButton(
              onPressed: () async {
                await db.auth.signOut();
                if (!mounted) return;
                setState(() => _tab = 0);
                await _loadVenues();
              },
              child: const Text('Sign out'),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(desktop ? 32 : 16),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: _tab == 1 && user != null
                ? _buildAllBookingsView()
                : _buildMarketplaceDirectory(desktop),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroPreviewPanel() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF01696F).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.calendar_month_outlined,
                        size: 20,
                        color: Color(0xFF01696F),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Open slots available',
                            style: TextStyle(
                              color: Color(0xFF1F1E1B),
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          Text(
                            'Browse 30+ days ahead after sign-in',
                            style: TextStyle(
                              color: Color(0xFF5C5A55),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const [
                    _HeroSlotPill(label: 'Morning'),
                    _HeroSlotPill(label: 'Afternoon', selected: true),
                    _HeroSlotPill(label: 'Evening'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Row(
            children: [
              Expanded(
                child: _HeroStatChip(
                  icon: Icons.meeting_room_outlined,
                  label: 'Rooms & gear',
                ),
              ),
              SizedBox(width: 8),
              Expanded(
                child: _HeroStatChip(
                  icon: Icons.receipt_long_outlined,
                  label: 'Tax receipts',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSection(bool desktop, User? user) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradientColors = isDark
        ? const [Color(0xFF0A4E52), Color(0xFF0E2B2E)]
        : const [Color(0xFF01696F), Color(0xFF0A4A4F)];

    final heroCopy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.verified_outlined,
                size: 16,
                color: Colors.white,
              ),
              SizedBox(width: 6),
              Text(
                'ROOMLY MARKETPLACE',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Find & book the right\nspace in minutes',
          style: (desktop
                  ? Theme.of(context).textTheme.headlineMedium
                  : Theme.of(context).textTheme.headlineSmall)
              ?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Text(
            user == null
                ? 'Discover public community centres, boardrooms, and event '
                  'halls. Create one free Roomly account to view room details, '
                  'open time slots, and book any venue.'
                : 'Welcome back, ${user.email ?? 'customer'}. Select any '
                  'participating venue below to explore open slots and book rooms.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Colors.white.withValues(alpha: 0.9),
              height: 1.45,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: user == null
              ? [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF01696F),
                    ),
                    onPressed: () => _openAuth(register: true),
                    icon: const Icon(Icons.person_add_outlined),
                    label: const Text('Create free account'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                    onPressed: () => _openAuth(register: false),
                    icon: const Icon(Icons.login),
                    label: const Text('Sign in'),
                  ),
                ]
              : [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF01696F),
                    ),
                    onPressed: () {
                      setState(() => _tab = 1);
                      _loadAllMyBookings();
                    },
                    icon: const Icon(Icons.event_note_outlined),
                    label: const Text('View my bookings'),
                  ),
                ],
        ),
      ],
    );

    final searchBar = Container(
      margin: EdgeInsets.symmetric(horizontal: desktop ? 24 : 12),
      padding: EdgeInsets.all(desktop ? 14 : 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 620;
          if (wide) {
            return Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      labelText: 'Search venue, city, or room',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _loadVenues(),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _minGuests,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Min guests',
                      prefixIcon: Icon(Icons.group_outlined),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _loadVenues(),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: _loadingVenues ? null : _loadVenues,
                  icon: const Icon(Icons.search),
                  label: const Text('Search'),
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                decoration: const InputDecoration(
                  labelText: 'Search venue, city, or room',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
                onSubmitted: (_) => _loadVenues(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _minGuests,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Min guests',
                        prefixIcon: Icon(Icons.group_outlined),
                        isDense: true,
                      ),
                      onSubmitted: (_) => _loadVenues(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _loadingVenues ? null : _loadVenues,
                    icon: const Icon(Icons.search),
                    label: const Text('Search'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    return Column(
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: gradientColors,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF01696F)
                    .withValues(alpha: isDark ? 0.25 : 0.18),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: Image.asset(
                  'assets/images/hero-space.jpg',
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: desktop
                          ? Alignment.centerLeft
                          : Alignment.topCenter,
                      end: desktop
                          ? Alignment.centerRight
                          : Alignment.bottomCenter,
                      stops: desktop
                          ? const [0.0, 0.42, 0.72, 1.0]
                          : const [0.0, 0.55, 1.0],
                      colors: desktop
                          ? [
                              (isDark
                                      ? const Color(0xFF0A4E52)
                                      : const Color(0xFF01696F))
                                  .withValues(alpha: 0.94),
                              (isDark
                                      ? const Color(0xFF0A4E52)
                                      : const Color(0xFF01696F))
                                  .withValues(alpha: 0.76),
                              (isDark
                                      ? const Color(0xFF0E2B2E)
                                      : const Color(0xFF0A4A4F))
                                  .withValues(alpha: 0.30),
                              (isDark
                                      ? const Color(0xFF0E2B2E)
                                      : const Color(0xFF0A4A4F))
                                  .withValues(alpha: 0.08),
                            ]
                          : [
                              (isDark
                                      ? const Color(0xFF0A4E52)
                                      : const Color(0xFF01696F))
                                  .withValues(alpha: 0.90),
                              (isDark
                                      ? const Color(0xFF0A4E52)
                                      : const Color(0xFF01696F))
                                  .withValues(alpha: 0.72),
                              (isDark
                                      ? const Color(0xFF0E2B2E)
                                      : const Color(0xFF0A4A4F))
                                  .withValues(alpha: 0.45),
                            ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  desktop ? 36 : 20,
                  desktop ? 36 : 24,
                  desktop ? 36 : 20,
                  desktop ? 52 : 44,
                ),
                child: desktop
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(flex: 3, child: heroCopy),
                          const SizedBox(width: 28),
                          Expanded(
                            flex: 2,
                            child: _buildHeroPreviewPanel(),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          heroCopy,
                          const SizedBox(height: 20),
                          _buildHeroPreviewPanel(),
                        ],
                      ),
              ),
            ],
          ),
        ),
        Transform.translate(
          offset: const Offset(0, -28),
          child: searchBar,
        ),
      ],
    );
  }

  Widget _buildFeatureHighlights() {
    final scheme = Theme.of(context).colorScheme;
    final items = const [
      (
        icon: Icons.calendar_month_outlined,
        title: 'Live open slots',
        detail: 'Explore available dates and times across every venue once signed in.',
      ),
      (
        icon: Icons.meeting_room_outlined,
        title: 'Rooms & equipment',
        detail: 'Add projectors, audio gear, or required setup items in one request.',
      ),
      (
        icon: Icons.receipt_long_outlined,
        title: 'Clear invoicing & emails',
        detail: 'Transparent tax breakdown, Stripe checkout, and instant email receipts.',
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 820
            ? 3
            : (constraints.maxWidth >= 520 ? 2 : 1);
        final spacing = 12.0;
        final cardWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: items
              .map(
                (item) => SizedBox(
                  width: cardWidth,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            item.icon,
                            size: 20,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.detail,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
              .toList(),
        );
      },
    );
  }

  Future<void> _openVenueApplication() async {
    if (maybeDb?.auth.currentUser == null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Sign in to apply'),
          content: const Text(
            'Please sign in or create a Roomly account before submitting '
            'an application to list your room/venue.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, 'signin'),
              child: const Text('Sign in'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'register'),
              child: const Text('Create account'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AuthDialog(initialRegister: choice == 'register'),
      );
      if (!mounted || maybeDb?.auth.currentUser == null) return;
    }

    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => const OrganizationApplicationScreen(),
      ),
    );
  }

  Future<void> _launchPartnerEmail() async {
    final email = _platformContactEmail.trim();
    if (email.isEmpty) return;
    final subject = Uri.encodeComponent('List my room/venue on Roomly');
    final uri = Uri(
      scheme: 'mailto',
      path: email,
      query: 'subject=$subject',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _buildForOrganizationsBanner() {
    final scheme = Theme.of(context).colorScheme;
    final email = _platformContactEmail.trim();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 14,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.business_outlined,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'List your room/venue on Roomly',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          children: [
                            const TextSpan(
                              text:
                                  'Want to promote your room/venue to more customers? ',
                            ),
                            if (email.isNotEmpty)
                              WidgetSpan(
                                alignment: PlaceholderAlignment.baseline,
                                baseline: TextBaseline.alphabetic,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: _launchPartnerEmail,
                                    child: Text(
                                      'Contact us',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: scheme.primary,
                                            fontWeight: FontWeight.w600,
                                            decoration:
                                                TextDecoration.underline,
                                          ),
                                    ),
                                  ),
                                ),
                              )
                            else
                              const TextSpan(text: 'Contact us'),
                            const TextSpan(
                              text:
                                  ' to participate as an organization on Roomly.',
                            ),
                          ],
                        ),
                      ),
                      if (email.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: _launchPartnerEmail,
                          borderRadius: BorderRadius.circular(4),
                          child: Text(
                            email,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.underline,
                                ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _openVenueApplication,
                icon: const Icon(Icons.add_business_outlined),
                label: const Text('Apply to list venue'),
              ),
              if (email.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _launchPartnerEmail,
                  icon: const Icon(Icons.email_outlined),
                  label: const Text('Contact us to join'),
                ),
              OutlinedButton.icon(
                onPressed: () => _openAuth(register: false),
                icon: const Icon(Icons.admin_panel_settings_outlined),
                label: const Text('Organization sign in'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMarketplaceDirectory(bool desktop) {
    final user = maybeDb?.auth.currentUser;
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeroSection(desktop, user),
        if (user == null) ...[
          _buildFeatureHighlights(),
        ],
        const SizedBox(height: 24),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Participating venues',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (!_loadingVenues && _venueError == null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${_venues.length} ${_venues.length == 1 ? 'venue' : 'venues'}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_loadingVenues)
          const LinearProgressIndicator()
        else if (_venueError != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _venueError!,
                    style: TextStyle(color: scheme.error),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: _loadVenues,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          )
        else if (_venues.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No participating venues match your search right now. '
                'Organization administrators can enable external bookings in '
                'Organization profile → External Marketplace and per room in Manage rooms.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth >= 780
                  ? (constraints.maxWidth - 16) / 2
                  : constraints.maxWidth;

              return Wrap(
                spacing: 16,
                runSpacing: 16,
                children: _venues
                    .map(
                      (venue) => SizedBox(
                        width: cardWidth,
                        child: _venueCard(venue),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        const SizedBox(height: 28),
        _buildForOrganizationsBanner(),
      ],
    );
  }

  Widget _venueCard(MarketRow venue) {
    final scheme = Theme.of(context).colorScheme;
    final orgId = venue['organization_id'] as String;
    final slug = venue['slug'] as String;
    final name = venue['name'] as String;
    final address = ((venue['address'] as String?) ?? '').trim();
    final description = ((venue['description'] as String?) ?? '').trim();
    final isMember = venue['is_member'] == true;
    final roomCount = (venue['available_room_count'] as num?)?.toInt() ?? 0;
    final minRate = (venue['min_hourly_rate_cents'] as num?)?.toInt() ?? 0;
    final maxCap = (venue['max_capacity'] as num?)?.toInt() ?? 0;
    final horizon = (venue['booking_horizon_days'] as num?)?.toInt() ?? 30;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              RmMediaImage(
                organizationId: orgId,
                kind: 'welcome',
                height: 170,
                width: double.infinity,
                fit: BoxFit.cover,
                fallback: Container(
                  height: 170,
                  width: double.infinity,
                  color: scheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(20),
                  child: RmMediaImage(
                    organizationId: orgId,
                    kind: 'logo',
                    fit: BoxFit.contain,
                    height: 118,
                    fallback: Icon(
                      Icons.apartment_outlined,
                      size: 48,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: isMember
                        ? scheme.primaryContainer
                        : scheme.surface.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                  child: Text(
                    isMember ? 'Internal member' : 'Public venue',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: isMember
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (address.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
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
                        address,
                        style: Theme.of(context).textTheme.bodyMedium,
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
                          final query = Uri.encodeComponent(address);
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
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  maybeDb?.auth.currentUser == null
                      ? 'Sign in or create an account to view room details, '
                        'rates, and available time slots.'
                      : '$roomCount bookable room${roomCount == 1 ? '' : 's'} · '
                        'Up to $maxCap guests · '
                        'From ${money(minRate)}/hr · '
                        'Book up to $horizon days ahead',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () {
                    if (maybeDb?.auth.currentUser == null) {
                      _promptAuthBeforeExplore(slug, name);
                    } else {
                      context.go('/o/$slug');
                    }
                  },
                  icon: Icon(
                    maybeDb?.auth.currentUser == null
                        ? Icons.login
                        : Icons.arrow_forward,
                  ),
                  label: Text(
                    maybeDb?.auth.currentUser == null
                        ? 'Sign in to explore slots'
                        : 'Explore rooms & open slots',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAllBookingsView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'My bookings across all venues',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            IconButton(
              tooltip: 'Refresh bookings',
              onPressed:
                  _loadingBookings || _busyBookingAction ? null : _loadAllMyBookings,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loadingBookings)
          const LinearProgressIndicator()
        else if (_bookingsError != null)
          Text(
            _bookingsError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          )
        else if (_myBookings.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('You have no bookings yet.'),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => setState(() => _tab = 0),
                    child: const Text('Browse venues'),
                  ),
                ],
              ),
            ),
          )
        else
          for (final booking in _myBookings) _bookingCard(booking),
      ],
    );
  }

  Future<void> _contactOrgAdmin(MarketRow booking) async {
    final email = ((booking['organization_admin_email'] as String?) ?? '').trim();
    if (email.isEmpty) return;
    final title = ((booking['title'] as String?) ?? 'Booking').trim();
    final room = ((booking['room_name'] as String?) ?? '').trim();
    final bookingId = ((booking['id'] as String?) ?? '').trim();
    final subjectText = room.isNotEmpty
        ? 'Booking inquiry: $title ($room)'
        : 'Booking inquiry: $title';
    final bodyText = bookingId.isNotEmpty
        ? 'Booking reference: $bookingId\n\n'
        : '';
    final uri = Uri(
      scheme: 'mailto',
      path: email,
      query: 'subject=${Uri.encodeComponent(subjectText)}'
          '${bodyText.isNotEmpty ? '&body=${Uri.encodeComponent(bodyText)}' : ''}',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _bookingCard(MarketRow booking) {
    final start = DateTime.parse(booking['starts_at'] as String);
    final end = DateTime.parse(booking['ends_at'] as String);
    final zone = (booking['timezone'] as String?) ?? 'America/Edmonton';
    final status = booking['status'] as String;
    final paymentStatus = (booking['payment_status'] as String?) ?? 'not_required';
    final active = status == 'pending' || status == 'confirmed';
    final future = start.isAfter(DateTime.now());
    final orgSlug = (booking['organization_slug'] as String?) ?? '';
    final adminEmail =
        ((booking['organization_admin_email'] as String?) ?? '').trim();
    final isExternal =
        ((booking['booking_customer_type'] as String?) ?? '') == 'external';
    final showContactAdmin = isExternal && adminEmail.isNotEmpty;
    final equipment = (booking['equipment'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final priceNote = ((booking['admin_price_note'] as String?) ?? '').trim();
    final canPay = booking['stripe_charges_enabled'] == true &&
        active &&
        future &&
        ['unpaid', 'pending', 'failed'].contains(paymentStatus) &&
        ((booking['quoted_total_cents'] as num?) ?? 0) > 0 &&
        (status == 'confirmed' || paymentStatus == 'pending');

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  booking['title'] as String,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Chip(label: Text(status.toUpperCase())),
                if (paymentStatus != 'not_required')
                  Chip(label: Text('PAYMENT: ${paymentStatus.toUpperCase()}')),
                if (booking['fee_waived'] == true)
                  const Chip(label: Text('FEE WAIVED')),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: orgSlug.isEmpty ? null : () => context.go('/o/$orgSlug'),
              child: Text(
                '${booking['organization_name']} · ${booking['room_name']} · ${booking['attendees']} guests',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text('${bookingTime(start, zone)} – ${endTime(end, zone)} ($zone)'),
            if (((booking['booked_by_name'] as String?) ?? '').trim().isNotEmpty ||
                ((booking['booked_by_email'] as String?) ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Builder(
                builder: (context) {
                  final name = ((booking['booked_by_name'] as String?) ?? '').trim();
                  final email = ((booking['booked_by_email'] as String?) ?? '').trim();
                  final label = name.isNotEmpty && email.isNotEmpty
                      ? '$name ($email)'
                      : (email.isNotEmpty ? email : name);
                  return Text(
                    'Booked by: $label',
                    style: Theme.of(context).textTheme.bodySmall,
                  );
                },
              ),
            ],
            if (((booking['approver_email'] as String?) ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Approved by: ${(booking['approver_email'] as String).trim()}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (equipment.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: equipment
                    .map(
                      (item) => Chip(
                        label: Text(
                          '${item['equipment_name']} (${money((item['line_total_cents'] as num?) ?? 0)})',
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            if (priceNote.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Adjustment note: $priceNote'),
            ],
            const SizedBox(height: 8),
            Text(
              paymentStatus == 'paid'
                  ? '${money(booking['quoted_total_cents'] as num)} paid'
                  : '${money(booking['quoted_total_cents'] as num)} total',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if ((active && future) || showContactAdmin) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (canPay)
                    FilledButton.icon(
                      onPressed:
                          _busyBookingAction ? null : () => _payBooking(booking),
                      icon: const Icon(Icons.payment_outlined),
                      label: const Text('Pay with Stripe'),
                    ),
                  if (showContactAdmin)
                    OutlinedButton.icon(
                      onPressed: () => _contactOrgAdmin(booking),
                      icon: const Icon(Icons.mail_outline),
                      label: const Text('Contact admin'),
                    ),
                  if (orgSlug.isNotEmpty)
                    OutlinedButton(
                      onPressed: () => context.go('/o/$orgSlug'),
                      child: const Text('Open venue'),
                    ),
                  if (active && future)
                    TextButton(
                      onPressed:
                          _busyBookingAction ? null : () => _cancelBooking(booking),
                      child: const Text('Cancel booking'),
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

class _HeroSlotPill extends StatelessWidget {
  const _HeroSlotPill({required this.label, this.selected = false});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: selected
            ? const Color(0xFF01696F)
            : const Color(0xFF01696F).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: selected ? Colors.white : const Color(0xFF01696F),
        ),
      ),
    );
  }
}

class _HeroStatChip extends StatelessWidget {
  const _HeroStatChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 15, color: Colors.white),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
