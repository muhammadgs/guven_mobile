/// When a notification arrived, short enough to sit beside its title.
///
/// * the same day — `Bu gün, 14:32`
/// * the day before — `Dünən, 09:15`
/// * earlier this year — `25.11, 14:32`
/// * an earlier year — `25.11.2025`
///
/// Calendar days, not 24-hour spans: something from 23:50 last night is
/// `Dünən` at 00:10, as a person would say it. A stamp a few minutes in the
/// future — the phone's clock behind the server's — is still today.
String notificationStamp(DateTime at, {DateTime? now}) {
  final DateTime local = at.toLocal();
  final DateTime today = _day(now ?? DateTime.now());
  final DateTime day = _day(local);
  final String clock = '${_two(local.hour)}:${_two(local.minute)}';

  if (day == today) return 'Bu gün, $clock';
  if (day == DateTime(today.year, today.month, today.day - 1)) {
    return 'Dünən, $clock';
  }
  final String date = '${_two(local.day)}.${_two(local.month)}';
  if (local.year == today.year) return '$date, $clock';
  return '$date.${local.year}';
}

DateTime _day(DateTime moment) {
  final DateTime local = moment.toLocal();
  return DateTime(local.year, local.month, local.day);
}

String _two(int value) => value.toString().padLeft(2, '0');
