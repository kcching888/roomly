import 'package:flutter_test/flutter_test.dart';
import 'package:roomly/canadian_holidays.dart';

void main() {
  test('recognizes core Canadian public holidays in 2026', () {
    expect(canadianHolidayName(DateTime(2026, 1, 1)), "New Year's Day");
    expect(canadianHolidayName(DateTime(2026, 2, 16), provinceCode: 'AB'), 'Family Day');
    expect(canadianHolidayName(DateTime(2026, 4, 3)), 'Good Friday');
    expect(canadianHolidayName(DateTime(2026, 5, 18)), 'Victoria Day');
    expect(canadianHolidayName(DateTime(2026, 7, 1)), 'Canada Day');
    expect(canadianHolidayName(DateTime(2026, 8, 3), provinceCode: 'BC'), 'BC Day');
    expect(canadianHolidayName(DateTime(2026, 9, 7)), 'Labour Day');
    expect(canadianHolidayName(DateTime(2026, 9, 30)), 'Truth & Reconciliation Day');
    expect(canadianHolidayName(DateTime(2026, 10, 12)), 'Thanksgiving Day');
    expect(canadianHolidayName(DateTime(2026, 11, 11)), 'Remembrance Day');
    expect(canadianHolidayName(DateTime(2026, 12, 25)), 'Christmas Day');
    expect(canadianHolidayName(DateTime(2026, 12, 26)), 'Boxing Day');
    expect(canadianHolidayName(DateTime(2026, 6, 10)), isNull);
  });
}
