// Require an explicit offset and reject calendar overflow instead of allowing
// DateTime.parse to silently normalize an impossible date into another month.
bool _isDigit(String s, int i) =>
    i < s.length && s.codeUnitAt(i) >= 0x30 && s.codeUnitAt(i) <= 0x39;
bool _digits(String s, int from, int count) {
  for (var i = from; i < from + count; i++) {
    if (!_isDigit(s, i)) return false;
  }
  return true;
}

/// "Z" or "+HH:MM" / "-HH:MM" exactly.
bool isUtcOffset(String zone) =>
    zone == 'Z' ||
    (zone.length == 6 &&
        (zone[0] == '+' || zone[0] == '-') &&
        _digits(zone, 1, 2) &&
        zone[3] == ':' &&
        _digits(zone, 4, 2));

/// Parses YYYY-MM-DDTHH:MM:SS[.f{1,6}](Z|±HH:MM).
DateTime parseTimestamp(Object? value) {
  if (value is! String) throw FormatException('Expected timestamp string');
  final s = value;
  final shape =
      s.length >= 20 &&
      _digits(s, 0, 4) &&
      s[4] == '-' &&
      _digits(s, 5, 2) &&
      s[7] == '-' &&
      _digits(s, 8, 2) &&
      s[10] == 'T' &&
      _digits(s, 11, 2) &&
      s[13] == ':' &&
      _digits(s, 14, 2) &&
      s[16] == ':' &&
      _digits(s, 17, 2);
  var i = 19;
  var fraction = true;
  if (shape && i < s.length && s[i] == '.') {
    var j = i + 1;
    while (_isDigit(s, j)) {
      j++;
    }
    fraction = j - i - 1 >= 1 && j - i - 1 <= 6;
    i = j;
  }
  final zone = shape ? s.substring(i) : '';
  if (!shape || !fraction || !isUtcOffset(zone)) {
    throw FormatException('Expected timestamp with UTC offset');
  }
  final year = int.parse(s.substring(0, 4));
  final month = int.parse(s.substring(5, 7));
  final day = int.parse(s.substring(8, 10));
  final date = DateTime.utc(year, month, day);
  if (date.year != year ||
      date.month != month ||
      date.day != day ||
      int.parse(s.substring(11, 13)) > 23 ||
      int.parse(s.substring(14, 16)) > 59 ||
      int.parse(s.substring(17, 19)) > 59 ||
      (zone != 'Z' &&
          (int.parse(zone.substring(1, 3)) > 23 ||
              int.parse(zone.substring(4, 6)) > 59))) {
    throw FormatException('Invalid timestamp components');
  }
  return DateTime.parse(value).toUtc();
}
