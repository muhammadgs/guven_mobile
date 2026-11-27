/// The home screen's three counts, as of one refresh.
///
/// The notification tray under them is not part of it: it lists the app's
/// notification inbox, which `NotificationController` keeps.
class HomeSnapshot {
  const HomeSnapshot({
    required this.employeeCount,
    required this.companyCount,
    required this.activeTaskCount,
  });

  const HomeSnapshot.empty()
    : employeeCount = 0,
      companyCount = 0,
      activeTaskCount = 0;

  /// Active people in the user's own company.
  final int employeeCount;

  /// İcraçı + sifarişçi companies, deduplicated, excluding the user's own.
  final int companyCount;

  /// Everything in the task manager that is not finished, cancelled or
  /// archived.
  final int activeTaskCount;
}
