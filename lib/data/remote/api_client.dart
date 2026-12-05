import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/config/app_config.dart';
import '../local/app_database.dart';
import '../models/models.dart';

/// Thrown for any API failure. [isNetwork] means the server could not be reached
/// (offline / server stopped) — the operation should simply be retried later.
class ApiException implements Exception {
  final int? status;
  final String code;
  final String message;
  final Map<String, dynamic>? fieldErrors;

  const ApiException({
    this.status,
    required this.code,
    required this.message,
    this.fieldErrors,
  });

  bool get isNetwork => status == null;
  bool get isAuth => status == 401;
  bool get isNotFound => status == 404;

  /// Validation / business-rule rejections that will never succeed on retry as-is.
  bool get isPermanent => status != null && status! >= 400 && status! < 500 && status != 401 && status != 408 && status != 429;

  String get displayMessage {
    final fe = fieldErrors;
    if (fe != null && fe.isNotEmpty) {
      final first = fe.entries.first;
      final v = first.value;
      final msg = v is List && v.isNotEmpty ? v.first.toString() : v.toString();
      return '${first.key}: $msg';
    }
    return message;
  }

  @override
  String toString() => 'ApiException($status, $code): $displayMessage';
}

class LoginResult {
  final AppUser user;
  const LoginResult(this.user);
}

class SyncPullResponse {
  final String serverTime;
  final bool full;
  final AppUser? user;
  final PlanInfo? plan;
  final List<AccountModel> accounts;
  final List<CategoryModel> categories;
  final List<ContactModel> contacts;
  final List<TagModel> tags;
  final List<TransactionModel> transactions;
  final List<BudgetModel> budgets;
  final List<GoalModel> goals;
  final List<DepositSchemeModel> deposits;
  final List<SyncTombstoneRecord> deleted;

  const SyncPullResponse({
    required this.serverTime,
    required this.full,
    this.user,
    this.plan,
    required this.accounts,
    required this.categories,
    required this.contacts,
    required this.tags,
    required this.transactions,
    required this.budgets,
    required this.goals,
    required this.deposits,
    required this.deleted,
  });
}

class ApiClient {
  final AppConfigStore config;
  late final Dio _dio;
  Future<bool>? _refreshing;

  /// Called when the refresh token is rejected (session revoked/expired).
  void Function()? onSessionExpired;

  ApiClient(this.config) {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
        headers: {
          'X-Requested-With': 'finlog',
          'X-Client-Platform': 'mobile',
          'Accept': 'application/json',
        },
        // We handle status codes ourselves.
        validateStatus: (_) => true,
      ),
    );
  }

  String get baseUrl => config.serverUrl;

  // ── Low-level ──────────────────────────────────────────────────────────────

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool auth = true,
    bool retried = false,
    String? baseOverride,
  }) async {
    final headers = <String, dynamic>{};
    if (auth) {
      final token = await config.getAccessToken();
      if (token != null) headers['Authorization'] = 'Bearer $token';
    }
    Response<dynamic> res;
    try {
      res = await _dio.request<dynamic>(
        '${baseOverride ?? baseUrl}$path',
        data: body,
        queryParameters: query,
        options: Options(method: method, headers: headers),
      );
    } on DioException catch (e) {
      throw ApiException(
        code: 'NETWORK',
        message: _networkMessage(e),
      );
    }

    final status = res.statusCode ?? 0;
    if (status == 401 && auth && !retried) {
      if (await _refreshSession()) {
        return _send(method, path, body: body, query: query, auth: auth, retried: true, baseOverride: baseOverride);
      }
    }
    if (status >= 200 && status < 300) {
      return res.data;
    }

    final data = res.data;
    String code = 'HTTP_$status';
    String message = res.statusMessage ?? 'Request failed ($status)';
    Map<String, dynamic>? fieldErrors;
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      code = (err['code'] as String?) ?? code;
      message = (err['message'] as String?) ?? message;
      final details = err['details'];
      if (details is Map && details['fieldErrors'] is Map) {
        fieldErrors = Map<String, dynamic>.from(details['fieldErrors'] as Map);
      }
    }
    throw ApiException(status: status, code: code, message: message, fieldErrors: fieldErrors);
  }

  String _networkMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'Server timed out — is the Finlog server running?';
      default:
        return 'Cannot reach the Finlog server at $baseUrl';
    }
  }

  /// Single in-flight refresh shared by all callers (refresh tokens rotate, so
  /// two parallel refreshes would trip the server's reuse detection).
  Future<bool> _refreshSession() {
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  Future<bool> _doRefresh() async {
    final rt = await config.getRefreshToken();
    if (rt == null) return false;
    try {
      final res = await _dio.post<dynamic>(
        '$baseUrl/auth/refresh',
        data: {'refreshToken': rt},
      );
      final data = res.data;
      if ((res.statusCode ?? 0) == 200 && data is Map && data['accessToken'] is String) {
        await config.saveTokens(
          accessToken: data['accessToken'] as String,
          refreshToken: data['refreshToken'] as String?,
        );
        return true;
      }
      if ((res.statusCode ?? 0) == 401) onSessionExpired?.call();
      return false;
    } on DioException {
      return false;
    }
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) => _send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body: body ?? <String, dynamic>{});
  Future<dynamic> put(String path, Object body) => _send('PUT', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  // ── Health & auth ──────────────────────────────────────────────────────────

  /// Returns true if the server (and its database) is reachable.
  Future<bool> ping({String? baseOverride}) async {
    try {
      final data = await _send('GET', '/health', auth: false, baseOverride: baseOverride);
      return data is Map && data['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<LoginResult> login(String email, String password) async {
    final data = await _send('POST', '/auth/login', body: {'email': email.trim(), 'password': password}, auth: false);
    return _handleAuthResponse(data);
  }

  Future<LoginResult> register(String name, String email, String password) async {
    final data = await _send(
      'POST',
      '/auth/register',
      body: {'name': name.trim(), 'email': email.trim(), 'password': password},
      auth: false,
    );
    return _handleAuthResponse(data);
  }

  Future<LoginResult> _handleAuthResponse(dynamic data) async {
    if (data is! Map || data['accessToken'] is! String) {
      throw const ApiException(
        status: 500,
        code: 'NO_MOBILE_TOKENS',
        message: 'Server did not return mobile tokens. Update/rebuild the Finlog backend.',
      );
    }
    await config.saveTokens(
      accessToken: data['accessToken'] as String,
      refreshToken: data['refreshToken'] as String?,
    );
    return LoginResult(AppUser.fromJson(Map<String, dynamic>.from(data['user'] as Map)));
  }

  Future<(AppUser, PlanInfo?)> me() async {
    final data = await get('/auth/me') as Map;
    final user = AppUser.fromJson(Map<String, dynamic>.from(data['user'] as Map));
    final plan = data['plan'] is Map ? PlanInfo.fromJson(Map<String, dynamic>.from(data['plan'] as Map)) : null;
    return (user, plan);
  }

  Future<void> logout() async {
    final rt = await config.getRefreshToken();
    try {
      await _send('POST', '/auth/logout', body: {'refreshToken': rt}, auth: false);
    } catch (_) {
      // Best effort — offline logout is fine.
    }
  }

  // ── Snapshot pulls ─────────────────────────────────────────────────────────

  List<Map<String, dynamic>> _list(dynamic data) =>
      (data as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

  Future<List<AccountModel>> fetchAccounts() async {
    final data = await get('/accounts', query: {'includeArchived': 'true'}) as Map;
    return _list(data['items']).map(AccountModel.fromApi).toList();
  }

  Future<List<CategoryModel>> fetchCategories() async =>
      _list(await get('/categories', query: {'includeArchived': 'true'})).map(CategoryModel.fromApi).toList();

  Future<List<ContactModel>> fetchContacts() async =>
      _list(await get('/contacts', query: {'includeArchived': 'true'})).map(ContactModel.fromApi).toList();

  Future<List<TagModel>> fetchTags() async => _list(await get('/tags')).map(TagModel.fromApi).toList();

  Future<List<BudgetModel>> fetchBudgets() async {
    final data = await get('/budgets') as Map;
    return _list(data['items']).map(BudgetModel.fromApi).toList();
  }

  Future<List<GoalModel>> fetchGoals() async => _list(await get('/goals')).map(GoalModel.fromApi).toList();

  /// Incremental delta sync (or full initial snapshot when [since] is null).
  Future<SyncPullResponse> fetchSync({String? since}) async {
    final data = await get('/sync', query: since != null ? {'since': since} : null) as Map;
    final changes = Map<String, dynamic>.from(data['changes'] as Map);
    return SyncPullResponse(
      serverTime: data['serverTime'] as String,
      full: data['full'] == true,
      user: data['user'] is Map ? AppUser.fromJson(Map<String, dynamic>.from(data['user'] as Map)) : null,
      plan: data['plan'] is Map ? PlanInfo.fromJson(Map<String, dynamic>.from(data['plan'] as Map)) : null,
      accounts: _list(changes['accounts']).map(AccountModel.fromApi).toList(),
      categories: _list(changes['categories']).map(CategoryModel.fromApi).toList(),
      contacts: _list(changes['contacts']).map(ContactModel.fromApi).toList(),
      tags: _list(changes['tags']).map(TagModel.fromApi).toList(),
      transactions: _list(changes['transactions']).map(TransactionModel.fromApi).toList(),
      budgets: _list(changes['budgets']).map(BudgetModel.fromApi).toList(),
      goals: _list(changes['goals']).map(GoalModel.fromApi).toList(),
      deposits: changes['deposits'] is List ? _list(changes['deposits']).map(DepositSchemeModel.fromApi).toList() : const [],
      deleted: _list(data['deleted']).map(SyncTombstoneRecord.fromApi).toList(),
    );
  }

  /// All transactions, page by page (server caps perPage at 100).
  Future<List<TransactionModel>> fetchAllTransactions() async {
    final out = <TransactionModel>[];
    var page = 1;
    var totalPages = 1;
    do {
      final data = await get('/transactions', query: {'page': page, 'perPage': 100, 'sort': 'date_desc'}) as Map;
      out.addAll(_list(data['items']).map(TransactionModel.fromApi));
      totalPages = ((data['meta'] as Map?)?['totalPages'] as num?)?.toInt() ?? 1;
      page++;
    } while (page <= totalPages && page < 1000);
    return out;
  }
}

