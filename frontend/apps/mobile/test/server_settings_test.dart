import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:yanji_mobile/src/app.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/server_settings.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('switching servers clears credentials before sending to the new server',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final oldApi = container.read(apiClientProvider);
    oldApi.setAccessToken('old-server-token');
    oldApi.userScope = 'old-user';
    await SessionController.storage
        .write(key: 'access_token', value: 'old-server-token');
    await container
        .read(sessionProvider.notifier)
        .changeServer('http://192.168.1.70:8000');
    final newApi = container.read(apiClientProvider);
    expect(newApi.dio.options.baseUrl, 'http://192.168.1.70:8000/api/v1');
    expect(newApi.dio.options.headers['Authorization'], isNull);
    expect(newApi.userScope, isNull);
    expect(await SessionController.storage.read(key: 'access_token'), isNull);
    expect(container.read(sessionProvider).valueOrNull, isNull);
  });

  testWidgets('login uses configured server without a settings entry',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const YanjiApp()));
    await tester.pumpAndSettle();
    expect(find.text('服务器设置'), findsNothing);
    expect(find.text('欢迎回到研迹'), findsOneWidget);
  });

  testWidgets('invalid server cannot replace saved address', (tester) async {
    await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: ServerSettingsDialog())));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('server-address')), 'file:///private');
    await tester.tap(find.text('保存地址'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入完整的 HTTP 或 HTTPS 地址'), findsOneWidget);
    expect(await SessionController.storage.read(key: 'api_base_url'), isNull);
  });
}
