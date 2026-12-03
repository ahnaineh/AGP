import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
// Keep historical dates and backwards-compatible names.
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

final _zones = (() {
  tzdata.initializeTimeZones();
  return tz.timeZoneDatabase.locations;
})();

const _aliases = {
  'Etc/UTC': 'UTC',
  'US/Eastern': 'America/New_York',
  'Asia/Calcutta': 'Asia/Kolkata',
};

/// A supported IANA name, normalizing common aliases.
String? canonicalTimeZone(String name) {
  final normalized = _aliases[name] ?? name;
  return timeZoneLocation(normalized) == null ? null : normalized;
}

bool validIanaTimeZone(String name) => canonicalTimeZone(name) != null;

/// Looks up the name in the initialized database.
tz.Location? timeZoneLocation(String name) {
  final normalized = _aliases[name] ?? name;
  return _zones[normalized == 'UTC' ? 'Etc/UTC' : normalized];
}

/// Best-effort canonical name of the system zone, or '' when unavailable.
String systemTimeZone() {
  final override = Platform.environment['TZ']?.replaceFirst(':', '');
  if (canonicalTimeZone(override ?? '') case final zone?) return zone;
  if (Platform.isWindows) {
    return canonicalTimeZone(_windowsTimeZone() ?? '') ?? '';
  }
  try {
    final name = Link('/etc/localtime').targetSync().split('zoneinfo/').last;
    return canonicalTimeZone(name) ?? '';
  } on FileSystemException {
    return '';
  }
}

typedef _DefaultZone = Int32 Function(Pointer<Uint16>, Int32, Pointer<Int32>);

// Windows 10 1903 and later ship ICU, which maps the Windows zone to IANA.
String? _windowsTimeZone() {
  try {
    final read = DynamicLibrary.open('icu.dll')
        .lookupFunction<
          _DefaultZone,
          int Function(Pointer<Uint16>, int, Pointer<Int32>)
        >('ucal_getDefaultTimeZone');
    final buffer = calloc<Uint16>(128);
    final status = calloc<Int32>();
    try {
      final length = read(buffer, 128, status);
      return status.value > 0 || length <= 0 || length > 128
          ? null
          : String.fromCharCodes(buffer.asTypedList(length));
    } finally {
      calloc
        ..free(buffer)
        ..free(status);
    }
  } on ArgumentError {
    return null;
  }
}
