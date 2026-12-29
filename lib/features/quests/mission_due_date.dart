import 'package:flutter/material.dart';

import 'package:intl/intl.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:fluffychat/l10n/l10n.dart';

/// A Mission's soft due date as wall-clock time in the course's IANA
/// [timeZone], so everyone in the class reads the same deadline
/// (content-studio.instructions.md). No zone, or one this build does not know,
/// falls back to the viewer's own local time.
DateTime missionDueWallTime(DateTime dueAt, String? timeZone) {
  if (timeZone != null) {
    try {
      _ensureTimeZones();
      final location = tz.getLocation(_currentZoneIds[timeZone] ?? timeZone);
      return tz.TZDateTime.from(dueAt, location);
    } on tz.LocationNotFoundException {
      // silent-ok: an unknown zone name shows the date in the viewer's own
      // zone — the documented fallback for a course with no zone.
    }
  }
  return dueAt.toLocal();
}

/// When a Can-Do runs, as an itinerary line and not a deadline: "Dec 6-12",
/// or "Dec 28-Jan 13" across months; the end date alone when the start is
/// not known. No year and no time of day.
String missionDueLabel(
  BuildContext context,
  DateTime dueAt,
  String? timeZone, {
  DateTime? startAt,
}) {
  final locale = L10n.of(context).localeName;
  final end = missionDueWallTime(dueAt, timeZone);
  final monthDay = DateFormat.MMMd(locale);
  if (startAt == null) return monthDay.format(end);
  final start = missionDueWallTime(startAt, timeZone);
  if (start.year == end.year && start.month == end.month) {
    if (start.day == end.day) return monthDay.format(end);
    return '${monthDay.format(start)}-${DateFormat.d(locale).format(end)}';
  }
  return '${monthDay.format(start)}-${monthDay.format(end)}';
}

/// [missionDueLabel] written out, for where there is room: "Friday, January
/// 8 – Friday, January 15". Still no year and no time of day.
String missionDueLabelFull(
  BuildContext context,
  DateTime dueAt,
  String? timeZone, {
  DateTime? startAt,
}) {
  final day = DateFormat.MMMMEEEEd(L10n.of(context).localeName);
  final end = missionDueWallTime(dueAt, timeZone);
  if (startAt == null) return day.format(end);
  final start = missionDueWallTime(startAt, timeZone);
  if (start.year == end.year &&
      start.month == end.month &&
      start.day == end.day) {
    return day.format(end);
  }
  return '${day.format(start)} – ${day.format(end)}';
}

/// The instant a course's start [day] ("YYYY-MM-DD") begins in its
/// [timeZone] (the viewer's own without one); null for no day.
DateTime? courseStartInstant(String? day, String? timeZone) {
  if (day == null) return null;
  final parts = day.split('-').map(int.tryParse).toList();
  if (parts.length != 3 || parts.contains(null)) return null;
  if (timeZone != null) {
    try {
      _ensureTimeZones();
      final location = tz.getLocation(_currentZoneIds[timeZone] ?? timeZone);
      return tz.TZDateTime(location, parts[0]!, parts[1]!, parts[2]!).toUtc();
    } on tz.LocationNotFoundException {
      // silent-ok: an unknown zone reads the day in the viewer's own zone,
      // the same fallback the dates themselves use.
    }
  }
  return DateTime(parts[0]!, parts[1]!, parts[2]!).toUtc();
}

/// Old IANA ids that browsers still offer (Chrome's Intl names these zones
/// by them, and the dashboard saves the name the teacher's browser gives),
/// mapped to the current ids this app's zone data carries. The data ships
/// only current ids, so without this a course in India, Nepal, Vietnam,
/// Ukraine or Argentina would show its due dates in each viewer's own zone.
const _currentZoneIds = {
  'Africa/Asmera': 'Africa/Asmara',
  'America/Buenos_Aires': 'America/Argentina/Buenos_Aires',
  'America/Catamarca': 'America/Argentina/Catamarca',
  'America/Coral_Harbour': 'America/Atikokan',
  'America/Cordoba': 'America/Argentina/Cordoba',
  'America/Indianapolis': 'America/Indiana/Indianapolis',
  'America/Jujuy': 'America/Argentina/Jujuy',
  'America/Louisville': 'America/Kentucky/Louisville',
  'America/Mendoza': 'America/Argentina/Mendoza',
  'Asia/Calcutta': 'Asia/Kolkata',
  'Asia/Katmandu': 'Asia/Kathmandu',
  'Asia/Saigon': 'Asia/Ho_Chi_Minh',
  'Atlantic/Faeroe': 'Atlantic/Faroe',
  'Europe/Kiev': 'Europe/Kyiv',
  'Pacific/Ponape': 'Pacific/Pohnpei',
  'Pacific/Truk': 'Pacific/Chuuk',
};

bool _timeZonesReady = false;

void _ensureTimeZones() {
  if (_timeZonesReady) return;
  tzdata.initializeTimeZones();
  _timeZonesReady = true;
}
