import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:fymemos/data/services/shared_preference_service.dart';
import 'package:fymemos/model/memo_request.dart';
import 'package:fymemos/model/memos.dart';
import 'package:fymemos/model/resources.dart';
import 'package:fymemos/model/users.dart';
import 'package:fymemos/utils/load_state.dart';
import 'package:fymemos/utils/result.dart';

class ApiClient {
  int PAGE_SIZE = 5;

  static final instance = ApiClient();

  final dio = Dio();
  final Map<String, String> requestHeaders = {};

  String _accessToken = '';
  String? _refreshToken;
  DateTime? _accessTokenExpireTime;
  VoidCallback? _onAuthExpired;
  Future<bool>? _refreshFuture;

  String get baseUrl {
    return dio.options.baseUrl;
  }

  String? get refreshToken => _refreshToken;
  DateTime? get accessTokenExpireTime => _accessTokenExpireTime;

  /// Extract memos_refresh cookie value from either grpc-metadata-set-cookie or set-cookie.
  static String? extractRefreshTokenFromHeaders(Headers headers) {
    final candidates = <String>[
      ...?headers['grpc-metadata-set-cookie'],
      ...?headers['set-cookie'],
    ];
    final regExp = RegExp(r'(?:^|;\s*)memos_refresh=([^;]+)');
    for (final line in candidates) {
      final match = regExp.firstMatch(line);
      if (match != null) {
        final value = match.group(1)?.trim();
        if (value != null && value.isNotEmpty) {
          return value;
        }
      }
    }
    return null;
  }

  void _applyAccessToken(String token) {
    _accessToken = token;
    if (token.isNotEmpty) {
      requestHeaders["Authorization"] = "Bearer $token";
    } else {
      requestHeaders.remove("Authorization");
    }
  }

  void resetAuth() {
    _accessToken = '';
    _refreshToken = null;
    _accessTokenExpireTime = null;
    _refreshFuture = null;
    requestHeaders.remove("Authorization");
  }

  bool _isAuthEndpoint(String path) {
    return path.contains('/api/auth/signin') ||
        path.contains('/api/auth/refresh') ||
        path.contains('/api/auth/signout');
  }

  bool _shouldProactivelyRefresh() {
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      return false;
    }
    if (_accessToken.isEmpty) {
      return true;
    }
    if (_accessTokenExpireTime == null) {
      return false;
    }
    return DateTime.now()
        .toUtc()
        .isAfter(_accessTokenExpireTime!.toUtc().subtract(const Duration(seconds: 60)));
  }

  void initDio({
    required String baseUrl,
    required String token,
    String? refreshToken,
    DateTime? accessTokenExpireTime,
    VoidCallback? onAuthExpired,
  }) {
    final normalizedBaseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');
    dio.options.baseUrl = normalizedBaseUrl;
    MemoResource.setServerBaseUrl(normalizedBaseUrl);
    _applyAccessToken(token);
    _refreshToken = refreshToken;
    _accessTokenExpireTime = accessTokenExpireTime;
    if (onAuthExpired != null) {
      _onAuthExpired = onAuthExpired;
    }
    dio.interceptors.clear();
    dio.interceptors.add(
      QueuedInterceptorsWrapper(
        onRequest: (RequestOptions options, RequestInterceptorHandler handler) async {
          if (!_isAuthEndpoint(options.path)) {
            if (_shouldProactivelyRefresh()) {
              await refreshAccessToken();
            }
            if (_accessToken.isNotEmpty) {
              options.headers["Authorization"] = "Bearer $_accessToken";
            }
          }
          return handler.next(options);
        },
        onError: (DioException err, ErrorInterceptorHandler handler) async {
          final statusCode = err.response?.statusCode;
          final alreadyRetried = err.requestOptions.extra['_retried'] == true;
          if (statusCode == 401 &&
              !alreadyRetried &&
              !_isAuthEndpoint(err.requestOptions.path) &&
              _refreshToken != null &&
              _refreshToken!.isNotEmpty) {
            final refreshed = await refreshAccessToken();
            if (refreshed && _accessToken.isNotEmpty) {
              final opts = err.requestOptions;
              opts.headers["Authorization"] = "Bearer $_accessToken";
              opts.extra['_retried'] = true;
              try {
                final retryResponse = await dio.fetch(opts);
                return handler.resolve(retryResponse);
              } on DioException catch (retryErr) {
                return handler.next(retryErr);
              }
            } else {
              await SharedPreferencesService.instance.clearAuth();
              resetAuth();
              _onAuthExpired?.call();
            }
          }
          return handler.next(err);
        },
      ),
    );
    dio.interceptors.add(
      LogInterceptor(
        responseBody: true,
        requestHeader: true,
        requestBody: true,
        logPrint: (o) => debugPrint(o.toString()),
      ),
    );
    dio.transformer = BackgroundTransformer();
  }

  /// Memos 26.x: POST /api/auth/refresh
  /// Sends memos_refresh cookie via both Cookie and grpc-metadata-cookie headers.
  /// Deduplicates concurrent refresh attempts and persists rotated tokens.
  Future<bool> refreshAccessToken() {
    if (_refreshFuture != null) {
      return _refreshFuture!;
    }
    _refreshFuture = _doRefreshAccessToken().whenComplete(() {
      _refreshFuture = null;
    });
    return _refreshFuture!;
  }

  Future<bool> _doRefreshAccessToken() async {
    final currentRefreshToken = _refreshToken;
    final currentBaseUrl = dio.options.baseUrl;
    if (currentRefreshToken == null ||
        currentRefreshToken.isEmpty ||
        currentBaseUrl.isEmpty) {
      return false;
    }
    try {
      final refreshDio = Dio(
        BaseOptions(
          baseUrl: currentBaseUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (kDebugMode) {
        refreshDio.interceptors.add(
          LogInterceptor(
            responseBody: true,
            requestHeader: false,
            requestBody: false,
            logPrint: (o) => debugPrint('[Refresh] $o'),
          ),
        );
      }
      final res = await refreshDio.post(
        "/api/auth/refresh",
        data: const <String, dynamic>{},
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            'Cookie': 'memos_refresh=$currentRefreshToken',
            'grpc-metadata-cookie': 'memos_refresh=$currentRefreshToken',
          },
        ),
      );
      final data = res.data as Map<String, dynamic>;
      final newAccessToken = data['accessToken'] as String?;
      if (newAccessToken == null || newAccessToken.isEmpty) {
        return false;
      }
      final expireRaw = data['accessTokenExpireTime'] as String?;
      final newExpireTime = expireRaw != null ? DateTime.tryParse(expireRaw) : null;
      final rotatedRefreshToken = extractRefreshTokenFromHeaders(res.headers);

      _applyAccessToken(newAccessToken);
      _accessTokenExpireTime = newExpireTime;
      if (rotatedRefreshToken != null && rotatedRefreshToken.isNotEmpty) {
        _refreshToken = rotatedRefreshToken;
      }

      final sp = SharedPreferencesService.instance;
      await sp.saveToken(newAccessToken);
      await sp.saveAccessTokenExpireTime(newExpireTime);
      if (rotatedRefreshToken != null && rotatedRefreshToken.isNotEmpty) {
        await sp.saveRefreshToken(rotatedRefreshToken);
      }
      return true;
    } catch (e) {
      debugPrint('Failed to refresh access token: $e');
      return false;
    }
  }

  /// Best-effort server signout so refresh session is revoked.
  Future<void> signOut() async {
    final currentBaseUrl = dio.options.baseUrl;
    if (currentBaseUrl.isEmpty) {
      resetAuth();
      return;
    }
    try {
      final signOutDio = Dio(BaseOptions(baseUrl: currentBaseUrl));
      final headers = <String, dynamic>{
        'Content-Type': 'application/json',
        if (_accessToken.isNotEmpty) 'Authorization': 'Bearer $_accessToken',
        if (_refreshToken != null && _refreshToken!.isNotEmpty) ...{
          'Cookie': 'memos_refresh=$_refreshToken',
          'grpc-metadata-cookie': 'memos_refresh=$_refreshToken',
        },
      };
      await signOutDio.post(
        "/api/auth/signout",
        data: const <String, dynamic>{},
        options: Options(headers: headers),
      );
    } catch (_) {
      // Ignore network/401 errors during signout
    } finally {
      resetAuth();
    }
  }

  /// Memos 26.x: POST /api/auth/signin
  /// Request body: { "passwordCredentials": { "username": "...", "password": "..." } }
  /// Response: { "user": {...}, "accessToken": "...", "accessTokenExpireTime": "..." }
  /// Header: grpc-metadata-set-cookie / set-cookie: memos_refresh=...
  Future<Result<UserProfile>> signIn(
    String baseUrl,
    String userName,
    String password,
  ) async {
    try {
      final normalizedBaseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');
      final res = await dio.post(
        "$normalizedBaseUrl/api/auth/signin",
        data: {
          "passwordCredentials": {
            "username": userName,
            "password": password,
          },
        },
      );
      final data = res.data as Map<String, dynamic>;
      final token = data['accessToken'] as String?;
      final expireRaw = data['accessTokenExpireTime'] as String?;
      final expireTime = expireRaw != null ? DateTime.tryParse(expireRaw) : null;
      final refreshToken = extractRefreshTokenFromHeaders(res.headers);
      return Result.ok(
        UserProfile.fromJson(data['user'] as Map<String, dynamic>).copyWith(
          token: token,
          refreshToken: refreshToken,
          accessTokenExpireTime: expireTime,
        ),
      );
    } on DioException catch (e) {
      return Result.error(e);
    }
  }

  /// Memos 26.x: GET /api/memos (global memos list, use filter for user-specific)
  Future<MemosResponse> fetchMemos({
    String? parent,
    String? pageToken,
    String? state,
    String? filter,
  }) async {
    final res = await dio.get(
      "/api/memos",
      queryParameters: {
        if (parent != null) 'parent': parent,
        if (pageToken != null) 'pageToken': pageToken,
        if (state != null) 'state': state,
        if (filter != null) 'filter': filter,
        'pageSize': PAGE_SIZE,
      },
    );
    return MemosResponse.fromJson(res.data as Map<String, dynamic>);
  }

  /// Memos 26.x: GET /api/memos with filter for specific user
  /// e.g. filter = 'creator == "users/username"'
  Future<LoadState<MemosResponse>> fetchUserMemos({
    required user,
    String? pageToken,
    String? state,
    String? filter,
  }) async {
    try {
      // v0.29+: no per-user endpoint, use global with filter
      final userFilter = 'creator == "users/$user"';
      final combinedFilter = filter != null
          ? '$userFilter && ($filter)'
          : userFilter;
      final res = await dio.get(
        "/api/memos",
        queryParameters: {
          if (pageToken != null) 'pageToken': pageToken,
          if (state != null) 'state': state,
          'filter': combinedFilter,
          'orderBy': 'pinned desc',
          'pageSize': PAGE_SIZE,
        },
      );
      return LoadState.ok(
        MemosResponse.fromJson(res.data as Map<String, dynamic>),
      );
    } on DioException catch (e) {
      return LoadState.error(e);
    }
  }

  /// v0.29: same as fetchUserMemos but throws on error
  Future<MemosResponse> fetchUserMemosDirect({
    required user,
    String? pageToken,
    String? state,
    String? filter,
  }) async {
    final userFilter = 'creator == "users/$user"';
    final combinedFilter = filter != null
        ? '$userFilter && ($filter)'
        : userFilter;
    final res = await dio.get(
      "/api/memos",
      queryParameters: {
        if (pageToken != null) 'pageToken': pageToken,
        if (state != null) 'state': state,
        'filter': combinedFilter,
        'orderBy': 'pinned desc',
        'pageSize': PAGE_SIZE,
      },
    );
    return MemosResponse.fromJson(res.data as Map<String, dynamic>);
  }

  /// Memos 26.x: GET /api/attachments (renamed from resources)
  Future<List<MemoResource>> fetchMemoResources() async {
    final res = await dio.get("/api/attachments");
    final data = res.data as Map<String, dynamic>;
    // 使用 MemoResourcesResponse.fromJson 安全解析，兼容 attachments 和旧版 resources 字段
    final response = MemoResourcesResponse.fromJson(data);
    return response.resources ?? [];
  }

  /// Memos 26.x: POST /api/attachments (renamed from resources)
  Future<MemoResource> createResource(CreateResourceRequest request) async {
    final res = await dio.post(
      "/api/attachments",
      data: jsonEncode(request.toJson()),
      options: Options(
        headers: {
          'Content-Type': 'application/json',
        },
      ),
    );
    return MemoResource.fromJson(res.data as Map<String, dynamic>);
  }

  /// Memos 26.x: DELETE /api/{name=attachments/*}
  Future<void> deleteResource(String id) async {
    final path = id.startsWith("attachments/") ? id : "attachments/$id";
    await dio.delete("/api/$path");
  }

  /// v0.29: tags endpoints removed; delete tag by removing #tag across user memos.
  Future<Result<void>> deleteTag(String name) async {
    try {
      final cleanTag = name.trim().replaceFirst(RegExp(r'^#+'), '');
      if (cleanTag.isEmpty) {
        return const Result.ok(null);
      }
      final user = await SharedPreferencesService.instance.fetchUserDirect();
      if (user == null || user.isEmpty) {
        return Result.error(Exception('User not logged in'));
      }
      final escaped = RegExp.escape(cleanTag);
      final tagRegex = RegExp('#$escaped(?=[\\s,.;:!?，。；：！？\\)\\]]|\$)');
      String? pageToken;
      do {
        final resp = await fetchUserMemosDirect(
          user: user,
          pageToken: pageToken,
          filter: 'content.contains("#$cleanTag")',
        );
        for (final memo in resp.memos ?? const <Memo>[]) {
          final updated = memo.content.replaceAll(tagRegex, '').replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim();
          if (updated != memo.content) {
            final res = await updateMemo(
              memo.name,
              UpdateMemoRequest.copyFromMemo(memo, content: updated),
            );
            if (res is Error<Memo>) {
              return Result.error(res.error);
            }
          }
        }
        pageToken =
            (resp.nextPageToken != null && resp.nextPageToken!.isNotEmpty)
                ? resp.nextPageToken
                : null;
      } while (pageToken != null);
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.error(e);
    } on Exception catch (e) {
      return Result.error(e);
    }
  }

  /// v0.29: tags:rename endpoint removed; rename tag by updating #oldName -> #newName across user memos.
  Future<Result<void>> renameTag(String oldName, String newName) async {
    try {
      final cleanOld = oldName.trim().replaceFirst(RegExp(r'^#+'), '');
      final cleanNew = newName.trim().replaceFirst(RegExp(r'^#+'), '');
      if (cleanOld.isEmpty || cleanNew.isEmpty || cleanOld == cleanNew) {
        return const Result.ok(null);
      }
      final user = await SharedPreferencesService.instance.fetchUserDirect();
      if (user == null || user.isEmpty) {
        return Result.error(Exception('User not logged in'));
      }
      final escaped = RegExp.escape(cleanOld);
      final tagRegex = RegExp('#$escaped(?=[\\s/,.;:!?，。；：！？\\)\\]]|\$)');
      String? pageToken;
      do {
        final resp = await fetchUserMemosDirect(
          user: user,
          pageToken: pageToken,
          filter: 'content.contains("#$cleanOld")',
        );
        for (final memo in resp.memos ?? const <Memo>[]) {
          final updated = memo.content.replaceAll(tagRegex, '#$cleanNew');
          if (updated != memo.content) {
            final res = await updateMemo(
              memo.name,
              UpdateMemoRequest.copyFromMemo(memo, content: updated),
            );
            if (res is Error<Memo>) {
              return Result.error(res.error);
            }
          }
        }
        pageToken =
            (resp.nextPageToken != null && resp.nextPageToken!.isNotEmpty)
                ? resp.nextPageToken
                : null;
      } while (pageToken != null);
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.error(e);
    } on Exception catch (e) {
      return Result.error(e);
    }
  }

  /// Memos 26.x: POST /api/memos
  /// ignores "memo" wrapper for create, use flat format
  Future<Result<Memo>> createMemo(CreateMemoRequest request) async {
    try {
      final res = await dio.post(
        "/api/memos",
        data: jsonEncode(request.toJson()),
        options: Options(
          headers: {
            'Content-Type': 'application/json',
          },
        ),
      );
      return Result.ok(Memo.fromJson(res.data as Map<String, dynamic>));
    } on DioException catch (e) {
      return Result.error(e);
    }
  }

  String _normalizeMemoName(String name) {
    return name.startsWith("memos/") ? name : "memos/$name";
  }

  /// Memos 26.x: GET /api/{name=memos/*}
  Future<LoadState<Memo>> getMemo(String name) async {
    try {
      final res = await dio.get("/api/${_normalizeMemoName(name)}");
      return LoadState.success(Memo.fromJson(res.data as Map<String, dynamic>));
    } on DioException catch (e) {
      return LoadState.error(e);
    }
  }

  /// Memos 26.x: GET /api/{name=memos/*}
  Future<Memo> getMemoDirect(String name) async {
    final res = await dio.get("/api/${_normalizeMemoName(name)}");
    return Memo.fromJson(res.data as Map<String, dynamic>);
  }

  String _normalizeUserName(String name) {
    return name.startsWith("users/") ? name : "users/$name";
  }

  /// Memos 26.x: GET /api/{name=users/*}:getStats
  /// Accepts either "username" or "users/username".
  Future<Result<UserStats>> getUserStats(String name) async {
    try {
      final res = await dio.get("/api/${_normalizeUserName(name)}:getStats");
      return Result.ok(UserStats.fromJson(res.data as Map<String, dynamic>));
    } on DioException catch (e) {
      return Result.error(e);
    }
  }

  /// Memos 26.x: GET /api/auth/me
  Future<Result<UserProfile>> getAuthStatus() async {
    try {
      final res = await dio.get("/api/auth/me");
      final data = res.data as Map<String, dynamic>;
      return Result.ok(
        UserProfile.fromJson(data['user'] as Map<String, dynamic>),
      );
    } on DioException catch (e) {
      return Result.error(e);
    }
  }

  /// Memos 26.x: GET /api/{name=users/*/settings/GENERAL}
  /// Not critical for basic functionality, skip if not found.
  Future<UserSttings> getUserSettings(String name) async {
    try {
      final res = await dio.get("/api/${_normalizeUserName(name)}/settings/GENERAL");
      return UserSttings.fromJson(res.data as Map<String, dynamic>);
    } on DioException catch (_) {
      // Return default if settings endpoint not available
      return UserSttings(memoVisibility: MemoVisibility.Private);
    }
  }

  /// Memos 26.x: GET /api/{name=users/*}:getStats
  Future<UserStats> getUserStatsDirect(String name) async {
    final res = await dio.get("/api/${_normalizeUserName(name)}:getStats");
    return UserStats.fromJson(res.data as Map<String, dynamic>);
  }

  /// Memos 26.x: GET /api/auth/me
  Future<UserProfile> getAuthStatusDirect() async {
    final res = await dio.get("/api/auth/me");
    final data = res.data as Map<String, dynamic>;
    return UserProfile.fromJson(data['user'] as Map<String, dynamic>);
  }

  Map<String, dynamic> _parseAndDecode(String response) {
    return jsonDecode(response) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> parseJson(String text) {
    return compute(_parseAndDecode, text);
  }

  /// Memos 26.x: DELETE /api/{name=memos/*}
  Future<Result<void>> deleteMemo(String name) async {
    try {
      await dio.delete("/api/${_normalizeMemoName(name)}");
      return Result.ok(null);
    } on DioException catch (e) {
      return Result.error(e);
    }
  }

  /// Memos 26.x: DELETE /api/{name=memos/*}
  Future<void> deleteMemoDirect(String name) async {
    await dio.delete("/api/${_normalizeMemoName(name)}");
  }

  /// Memos 26.x: PATCH /api/{memo.name=memos/*} (flat body, without "memo" wrapper or "name")
  Future<Result<Memo>> updateMemo(
    String name,
    UpdateMemoRequest request,
  ) async {
    try {
      final res = await dio.patch(
        "/api/${_normalizeMemoName(name)}",
        data: jsonEncode(request.toJson()),
        options: Options(
          headers: {
            'Content-Type': 'application/json',
          },
        ),
      );
      return Result.ok(Memo.fromJson(res.data as Map<String, dynamic>));
    } on DioException catch (e) {
      return Result.error(e);
    }
  }

  /// Memos 26.x: GET /api/{name=users/*}
  Future<UserProfile> getUser(String id) async {
    final res = await dio.get("/api/${_normalizeUserName(id)}");
    return UserProfile.fromJson(res.data as Map<String, dynamic>);
  }

  String getId(String name) {
    return name.contains("/") ? name.split("/").last : name;
  }
}
