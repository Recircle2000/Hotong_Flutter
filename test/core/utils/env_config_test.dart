import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/core/utils/env_config.dart';

void main() {
  tearDown(dotenv.clean);

  void useBaseUrl(String url) => dotenv.testLoad(fileInput: 'BASE_URL=$url');

  test('운영 서버는 wss, 로컬 서버는 ws로 연결한다', () {
    useBaseUrl('https://hotong.click');
    expect(
      EnvConfig.webSocketUri('/ws/bus').toString(),
      'wss://hotong.click/ws/bus',
    );

    useBaseUrl('http://127.0.0.1:8000');
    expect(
      EnvConfig.webSocketUri('/ws/bus').toString(),
      'ws://127.0.0.1:8000/ws/bus',
    );
  });

  test('서버 주소 끝에 /가 있어도 겹치지 않는다', () {
    useBaseUrl('https://hotong.click/');
    expect(
      EnvConfig.webSocketUri('/subway/ws').toString(),
      'wss://hotong.click/subway/ws',
    );
  });
}
