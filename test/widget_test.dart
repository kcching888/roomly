import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

import 'package:roomly/main.dart';

void main() {
  setUpAll(() {
    tzdata.initializeTimeZones();
  });

  testWidgets('Roomly Marketplace home route builds', (tester) async {
    await tester.pumpWidget(const RoomlyApp());
    await tester.pumpAndSettle();

    expect(
      find.text('Book rooms across participating venues'),
      findsOneWidget,
    );
    expect(find.text('Search venues'), findsOneWidget);
  });

  test('RoomSearch calculates hourly estimate accurately', () {
    final search = RoomSearch(
      organizationId: '11111111-1111-4111-8111-111111111111',
      zone: 'America/Edmonton',
      start: DateTime.utc(2026, 12, 28, 16, 0),
      end: DateTime.utc(2026, 12, 28, 18, 30),
      attendees: 10,
    );

    expect(search.estimateRate(4000), 10000);
    expect(money(6500), contains('65.00'));
  });
}
