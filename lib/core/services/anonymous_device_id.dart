import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hsro/core/utils/uuid.dart';

/// 로그인 없이 쓰는 기능(셔틀 지연 제보)용 익명 기기 ID.
///
/// 앱을 지우거나 기기를 바꾸면 새로 만든다. 서버는 이 값을 해시로만 저장한다.
class AnonymousDeviceId {
  AnonymousDeviceId({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(migrateWithBackup: true),
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
              synchronizable: false,
            ),
          );

  static final AnonymousDeviceId shared = AnonymousDeviceId();

  static const storageKey = 'hotong_anonymous_device_id_v1';
  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final FlutterSecureStorage _storage;
  String? _cached;
  Future<String>? _inFlight;

  /// 저장된 ID를 돌려주고, 없거나 읽을 수 없으면 새로 만들어 저장한다.
  Future<String> get() {
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  Future<String> _load() async {
    try {
      final stored = await _storage.read(key: storageKey);
      if (stored != null && _uuidPattern.hasMatch(stored)) {
        return _cached = stored;
      }
    } catch (_) {
      // 키체인을 읽지 못하면 새 ID로 바꾼다.
    }
    final created = newTaxiUuid();
    _cached = created;
    try {
      await _storage.write(key: storageKey, value: created);
    } catch (_) {
      // 저장에 실패해도 이번 실행 동안은 같은 ID를 쓴다.
    }
    return created;
  }
}
