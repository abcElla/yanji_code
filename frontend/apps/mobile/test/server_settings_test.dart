import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:yanji_mobile/src/app.dart';
import 'package:yanji_mobile/src/data.dart';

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

  testWidgets('login lets users save a server and restores it after restart',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const YanjiApp()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('服务器设置'));
    await tester.tap(find.text('服务器设置'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('server-address')),
        'http://192.168.1.69:8000/');
    await tester.tap(find.text('保存地址'));
    await tester.pumpAndSettle();
    expect(container.read(apiClientProvider).dio.options.baseUrl,
        'http://192.168.1.69:8000/api/v1');
    expect(await SessionController.storage.read(key: 'api_base_url'),
        'http://192.168.1.69:8000');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    await restarted.read(sessionProvider.notifier).restore();
    expect(restarted.read(apiClientProvider).dio.options.baseUrl,
        'http://192.168.1.69:8000/api/v1');
  });

  testWidgets('invalid server cannot replace saved address', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: YanjiApp()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('服务器设置'));
    await tester.tap(find.text('服务器设置'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('server-address')), 'file:///private');
    await tester.tap(find.text('保存地址'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入完整的 HTTP 或 HTTPS 地址'), findsOneWidget);
    expect(await SessionController.storage.read(key: 'api_base_url'), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });
}
