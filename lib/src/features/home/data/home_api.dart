import '../../../core/json.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../domain/home_snapshot.dart';

/// The four calls behind the home screen's counts.
///
/// The same four the website's owner and worker dashboards make — they share
/// one `dashboard.js`, which is why both profiles' home screens are identical
/// here too. The endpoints are taken from that file rather than invented, so
/// the counts on the phone match the counts on the site. The notification
/// tray under the counts lists the app's own notification inbox.
class HomeApi {
  const HomeApi(this._client);

  final ApiClient _client;

  /// Task states that count as "aktiv": everything the task manager still
  /// expects someone to act on. The complement — completed, cancelled,
  /// rejected, archived — is done with.
  static const List<String> activeTaskStatuses = <String>[
    'pending',
    'in_progress',
    'overdue',
    'pending_approval',
    'waiting',
    'paused',
  ];

  /// Loads the three counts.
  ///
  /// The requests run concurrently, and each one falls back to empty on its
  /// own rather than taking the screen down with it: a company with no
  /// partner relationships legitimately 404s on `parent-companies`, and one
  /// dead section should not blank the others. A total failure — nothing came
  /// back at all — is rethrown so the screen can show a retry.
  Future<HomeSnapshot> load({required String? companyCode}) async {
    if (companyCode == null || companyCode.isEmpty) {
      // Nothing is scoped without it; the task list is the only thing the
      // backend can still answer, since it scopes by token.
      return HomeSnapshot(
        employeeCount: 0,
        companyCount: 0,
        activeTaskCount: (await _activeTasks()).length,
      );
    }

    final List<_Section> sections =
        await Future.wait<_Section>(<Future<_Section>>[
          _section(() => _employees(companyCode)),
          _section(() => _customerCompanies(companyCode)),
          _section(() => _executorCompanies(companyCode)),
          _section(_activeTasks),
        ]);

    if (sections.every((_Section s) => s.failure != null)) {
      throw sections.first.failure!;
    }

    final List<Map<String, Object?>> companies = _distinctCompanies(
      <Map<String, Object?>>[...sections[1].rows, ...sections[2].rows],
      excluding: companyCode,
    );
    return HomeSnapshot(
      employeeCount: sections[0].rows.length,
      companyCount: companies.length,
      activeTaskCount: sections[3].rows.length,
    );
  }

  /// Active people in this company.
  Future<List<Map<String, Object?>>> _employees(String companyCode) async {
    final Object? payload = await _client.get(
      '/users/company/$companyCode',
      query: <String, String>{'include_inactive': 'false'},
    );
    // `include_inactive=false` is honoured by most deployments but not all —
    // the website filters again client-side for the same reason.
    return asRows(
      payload,
      keys: <String>['users', 'employees'],
    ).where(isActiveRow).toList(growable: false);
  }

  /// Sifarişçi şirkətlər — the companies this one works *for*, which the
  /// backend models as its sub-companies.
  Future<List<Map<String, Object?>>> _customerCompanies(
    String companyCode,
  ) async {
    final Object? payload = await _client.get(
      '/companies/$companyCode/sub-companies',
    );
    return asRows(payload, keys: <String>['sub_companies']);
  }

  /// İcraçı şirkətlər — the companies that carry work out for this one.
  Future<List<Map<String, Object?>>> _executorCompanies(
    String companyCode,
  ) async {
    final Object? payload = await _client.get(
      '/companies/$companyCode/parent-companies',
    );
    return asRows(payload, keys: <String>['parent_companies']);
  }

  /// Everything still open in the internal task manager.
  Future<List<Map<String, Object?>>> _activeTasks() async {
    final Object? payload = await _client.get(
      '/tasks/detailed',
      query: <String, String>{
        'page': '1',
        'limit': '100',
        'status': activeTaskStatuses.join(','),
      },
    );
    // The endpoint takes `status` as a hint, not a guarantee — a deployment
    // that ignores it would otherwise inflate the count with finished work.
    return asRows(payload, keys: <String>['tasks'])
        .where((row) {
          final String? status = readString(row, <String>[
            'status',
            'task_status',
          ]);
          return status == null || activeTaskStatuses.contains(status);
        })
        .toList(growable: false);
  }

  /// One entry per company, own company removed.
  ///
  /// A partner can be both an executor and a customer, and the two endpoints
  /// then return it twice; counting it twice would overstate the total.
  List<Map<String, Object?>> _distinctCompanies(
    List<Map<String, Object?>> rows, {
    required String excluding,
  }) {
    final Set<String> seen = <String>{excluding.toLowerCase()};
    final List<Map<String, Object?>> out = <Map<String, Object?>>[];
    for (final Map<String, Object?> row in rows) {
      final String key =
          (readString(row, <String>['company_code', 'companyCode', 'code']) ??
                  readString(row, <String>['id', 'company_id']) ??
                  '')
              .toLowerCase();
      if (key.isEmpty || seen.add(key)) out.add(row);
    }
    return out;
  }

  /// Runs one section, capturing its failure instead of propagating it.
  Future<_Section> _section(
    Future<List<Map<String, Object?>>> Function() request,
  ) async {
    try {
      return _Section(rows: await request());
    } on ApiException catch (error) {
      return _Section(rows: const <Map<String, Object?>>[], failure: error);
    }
  }
}

/// One of the four concurrent loads: what came back, or why nothing did.
class _Section {
  const _Section({required this.rows, this.failure});

  final List<Map<String, Object?>> rows;
  final ApiException? failure;
}
