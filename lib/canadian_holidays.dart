/// Pure-Dart calculator for Canadian federal and provincial public holidays.
library;

/// Returns the holiday name for [day] in Canada, or `null` if it is not a
/// recognized statutory holiday.
///
/// When [provinceCode] (e.g. `'AB'`, `'BC'`, `'ON'`, `'QC'`) is supplied,
/// provincial statutory holidays for that jurisdiction are included as well.
String? canadianHolidayName(DateTime day, {String? provinceCode}) {
  final year = day.year;
  final month = day.month;
  final date = day.day;
  final prov = (provinceCode ?? '').trim().toUpperCase();

  // Fixed-date nationwide / widely observed statutory holidays.
  if (month == 1 && date == 1) return "New Year's Day";
  if (month == 7 && date == 1) return 'Canada Day';
  if (month == 12 && date == 25) return 'Christmas Day';

  // Boxing Day (federal, ON, and widely observed across Canada).
  if (month == 12 && date == 26) {
    if (prov.isEmpty || prov == 'ON' || prov == 'AB' || prov == 'BC') {
      return 'Boxing Day';
    }
    return 'Boxing Day';
  }

  // National Day for Truth and Reconciliation (Sep 30).
  if (month == 9 && date == 30) {
    if (prov.isEmpty ||
        const {'BC', 'MB', 'NT', 'NU', 'PE', 'YT', 'NB', 'NS', 'NL'}
            .contains(prov)) {
      return 'Truth & Reconciliation Day';
    }
    return 'Truth & Reconciliation Day';
  }

  // Remembrance Day (Nov 11) — statutory in most provinces/territories.
  if (month == 11 && date == 11) {
    return 'Remembrance Day';
  }

  // Quebec: National Patriots' Day / Saint-Jean-Baptiste Day.
  if (prov == 'QC' && month == 6 && date == 24) {
    return 'Saint-Jean-Baptiste Day';
  }

  // Movable holidays calculated from calendar rules.
  final easter = _easterSunday(year);
  final goodFriday = easter.subtract(const Duration(days: 2));
  if (month == goodFriday.month && date == goodFriday.day) {
    return 'Good Friday';
  }

  final easterMonday = easter.add(const Duration(days: 1));
  if (month == easterMonday.month &&
      date == easterMonday.day &&
      (prov.isEmpty || prov == 'QC')) {
    return 'Easter Monday';
  }

  // Family Day / Louis Riel Day / Islander Day / Heritage Day (3rd Mon of Feb).
  final thirdMonFeb = _nthWeekdayOfMonth(year, 2, DateTime.monday, 3);
  if (month == 2 && date == thirdMonFeb) {
    return switch (prov) {
      'MB' => 'Louis Riel Day',
      'PE' => 'Islander Day',
      'NS' => 'Heritage Day',
      'AB' || 'BC' || 'ON' || 'SK' || 'NB' => 'Family Day',
      _ => 'Family Day',
    };
  }

  // Victoria Day (last Monday on or before May 24).
  final victoriaDay = _lastWeekdayOnOrBefore(year, 5, 24, DateTime.monday);
  if (month == 5 && date == victoriaDay) {
    return prov == 'QC' ? "National Patriots' Day" : 'Victoria Day';
  }

  // Civic Holiday / Heritage Day / BC Day (1st Monday of Aug).
  final firstMonAug = _nthWeekdayOfMonth(year, 8, DateTime.monday, 1);
  if (month == 8 && date == firstMonAug) {
    return switch (prov) {
      'BC' => 'BC Day',
      'AB' => 'Heritage Day',
      'NB' => 'New Brunswick Day',
      'SK' => 'Saskatchewan Day',
      'NS' => 'Natal Day',
      _ => 'Civic Holiday',
    };
  }

  // Labour Day (1st Monday of September).
  final firstMonSep = _nthWeekdayOfMonth(year, 9, DateTime.monday, 1);
  if (month == 9 && date == firstMonSep) {
    return 'Labour Day';
  }

  // Thanksgiving Day (2nd Monday of October).
  final secondMonOct = _nthWeekdayOfMonth(year, 10, DateTime.monday, 2);
  if (month == 10 && date == secondMonOct) {
    return 'Thanksgiving Day';
  }

  return null;
}

/// Meeus/Jones/Butcher Gregorian Easter Sunday algorithm.
DateTime _easterSunday(int year) {
  final a = year % 19;
  final b = year ~/ 100;
  final c = year % 100;
  final d = b ~/ 4;
  final e = b % 4;
  final f = (b + 8) ~/ 25;
  final g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4;
  final k = c % 4;
  final l = (32 + 2 * e + 2 * i - h - k) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31;
  final day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime(year, month, day);
}

int _nthWeekdayOfMonth(int year, int month, int weekday, int n) {
  final firstDay = DateTime(year, month, 1);
  final delta = (weekday - firstDay.weekday + 7) % 7;
  return 1 + delta + (n - 1) * 7;
}

int _lastWeekdayOnOrBefore(int year, int month, int maxDay, int weekday) {
  final anchor = DateTime(year, month, maxDay);
  final diff = (anchor.weekday - weekday + 7) % 7;
  return maxDay - diff;
}
