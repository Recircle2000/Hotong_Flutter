import 'package:flutter_dotenv/flutter_dotenv.dart';

class EnvConfig {
  static Future<void> init() async {
    await dotenv.load(fileName: 'assets/.env');
  }

  static String get baseUrl =>
      dotenv.env['BASE_URL'] ?? 'https://hotong.click';

  /// 서버의 실시간 연결 주소. `https`면 `wss`, 로컬 서버(`http`)면 `ws`를 쓴다.
  static Uri webSocketUri(String path) {
    final base = Uri.parse(baseUrl);
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: path,
    );
  }

  static String get naverMapClientId => dotenv.env['NAVER_MAP_CLIENT_ID'] ?? '';
  static String get supabaseProjectUrl =>
      dotenv.env['SUPABASE_PROJECT_URL']?.trim() ?? '';
  static String get supabasePublishableKey =>
      dotenv.env['SUPABASE_PUBLISHABLE_KEY']?.trim() ?? '';
  static Set<String> get authTestEmails =>
      _emailSet('APP_AUTH_TEST_EMAILS');

  /// 앱 심사용 계정. 인증번호 메일 대신 서버가 고정 코드를 인증번호로 바꿔 준다.
  static Set<String> get authReviewEmails =>
      _emailSet('APP_AUTH_REVIEW_EMAILS');

  static Set<String> _emailSet(String key) =>
      dotenv.env[key]
          ?.split(',')
          .map((email) => email.trim().toLowerCase())
          .where((email) => email.isNotEmpty)
          .toSet() ??
      const <String>{};

  /// 디버그 빌드에서 Firebase App Check 디버그 토큰을 고정할 때 사용한다.
  /// 미설정 시 SDK가 기기별 디버그 토큰을 자동 생성해 콘솔에 출력한다.
  static String? get appCheckDebugToken {
    const fromDefine = String.fromEnvironment('APP_CHECK_DEBUG_TOKEN');
    if (fromDefine.trim().isNotEmpty) return fromDefine.trim();
    if (!dotenv.isInitialized) return null;
    final fromEnv = dotenv.env['APP_CHECK_DEBUG_TOKEN']?.trim();
    return (fromEnv == null || fromEnv.isEmpty) ? null : fromEnv;
  }

  static bool get hasSupabaseAuthConfiguration =>
      supabaseProjectUrl.startsWith('https://') &&
      supabasePublishableKey.isNotEmpty;
}
