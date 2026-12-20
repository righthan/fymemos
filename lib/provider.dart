import 'package:fymemos/config/init.dart';
import 'package:fymemos/data/services/api/api_client.dart';
import 'package:fymemos/data/services/shared_preference_service.dart';
import 'package:fymemos/model/memos.dart';
import 'package:fymemos/model/users.dart';
import 'package:fymemos/utils/result.dart';
import 'package:refena_flutter/refena_flutter.dart';

final memoDetailsProvider = FutureProvider.family<Memo, String>((
  ref,
  id,
) async {
  return ApiClient.instance.getMemoDirect(id);
});

class AuthInfo {
  final String userId;
  final UserProfile profile;
  final UserStats stats;
  AuthInfo(this.userId, this.profile, this.stats);
}

final authProvider = FutureProvider((ref) async {
  final sp = SharedPreferencesService.instance;
  final (baseUrl, accessToken, refreshToken, expireTime) =
      await (
        sp.fetchBaseUrl(),
        sp.fetchToken(),
        sp.fetchRefreshToken(),
        sp.fetchAccessTokenExpireTime(),
      ).wait;
  if (baseUrl is Error || accessToken is Error) {
    throw Exception('user not login');
  }
  final baseUrlVal = (baseUrl as Ok<String?>).value;
  final tokenVal = (accessToken as Ok<String?>).value;
  final refreshTokenVal =
      refreshToken is Ok<String?> ? refreshToken.value : null;
  final expireTimeVal = expireTime is Ok<DateTime?> ? expireTime.value : null;

  if (baseUrlVal == null ||
      baseUrlVal.isEmpty ||
      ((tokenVal == null || tokenVal.isEmpty) &&
          (refreshTokenVal == null || refreshTokenVal.isEmpty))) {
    throw Exception('user not login');
  }
  ApiClient.instance.initDio(
    baseUrl: baseUrlVal,
    token: tokenVal ?? '',
    refreshToken: refreshTokenVal,
    accessTokenExpireTime: expireTimeVal,
    onAuthExpired: () {
      loginNotifier.value = false;
    },
  );
  final profile = await ApiClient.instance.getAuthStatusDirect();
  final userId = await SharedPreferencesService.instance.fetchUserDirect();
  if (userId == null) {
    SharedPreferencesService.instance.saveUser(profile.username);
  }
  final stats = await ApiClient.instance.getUserStatsDirect(profile.name);
  return AuthInfo(profile.name, profile, stats);
});

final userSettingProvider = FutureProvider((ref) async {
  final userId = await SharedPreferencesService.instance.fetchUserDirect();
  return await ApiClient.instance.getUserSettings(userId!);
});
