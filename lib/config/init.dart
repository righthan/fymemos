import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:fymemos/config/refena.dart';
import 'package:fymemos/data/services/api/api_client.dart';
import 'package:fymemos/data/services/shared_preference_service.dart';
import 'package:fymemos/utils/result.dart';
import 'package:fymemos/ui/core/theme/dynamic_colors.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Global notifier that GoRouter.refreshListenable listens to.
/// Pre-loaded synchronously in preinit so redirect can read it.
final loginNotifier = ValueNotifier<bool?>(null); // null = not checked yet

Future<RefenaContainer> preinit(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final dynamicColors = await getDynamicColors();

  // Pre-check login state so GoRouter redirect can use it synchronously
  final sp = SharedPreferencesService.instance;
  final (baseUrlResult, tokenResult, refreshTokenResult, expireTimeResult) =
      await (
        sp.fetchBaseUrl(),
        sp.fetchToken(),
        sp.fetchRefreshToken(),
        sp.fetchAccessTokenExpireTime(),
      ).wait;
  final baseUrl = baseUrlResult is Ok<String?> ? baseUrlResult.value : null;
  final token = tokenResult is Ok<String?> ? tokenResult.value : null;
  final refreshToken =
      refreshTokenResult is Ok<String?> ? refreshTokenResult.value : null;
  final expireTime =
      expireTimeResult is Ok<DateTime?> ? expireTimeResult.value : null;

  final isLoggedIn =
      baseUrl != null &&
      baseUrl.isNotEmpty &&
      ((token != null && token.isNotEmpty) ||
          (refreshToken != null && refreshToken.isNotEmpty));
  if (isLoggedIn) {
    ApiClient.instance.initDio(
      baseUrl: baseUrl,
      token: token ?? '',
      refreshToken: refreshToken,
      accessTokenExpireTime: expireTime,
      onAuthExpired: () {
        loginNotifier.value = false;
      },
    );
  }
  loginNotifier.value = isLoggedIn;

  final container = RefenaContainer(
    observers: kDebugMode ? [CustomRefenaObserver()] : [],
    overrides: [dynamicColorsProvider.overrideWithValue(dynamicColors)],
  );

  return container;
}
