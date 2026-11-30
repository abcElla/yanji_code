import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/app.dart';
import 'package:yanji_mobile/src/data.dart';
import 'improvement_support.dart';

void main() {
  testWidgets(
      'refreshing a protected page restores the account before showing it',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'saved-token'});
    tester.binding.platformDispatcher.defaultRouteNameTestValue = '/profile';
    addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.path == '/me') {
        expect(r.headers['Authorization'], 'Bearer saved-token');
        resolveData(r, h, {
          'user': {'id': 'student-real', 'display_name': '李雨桐'},
          'allowed_roles': ['student'],
          'memberships': [
            {'lab_id': 'lab-real', 'role': 'student', 'status': 'active'}
          ],
          'collaboration_enabled': true
        });
      } else {
        resolveData(r, h, {});
      }
    }));
    final container = ProviderContainer(
        overrides: [apiClientProvider.overrideWithValue(api)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const YanjiApp()));
    await tester.pumpAndSettle();
    expect(find.text('李雨桐'), findsOneWidget);
    expect(find.text('尚未加入实验室'), findsNothing);
  });

  testWidgets('opening a protected page without a session shows login',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.binding.platformDispatcher.defaultRouteNameTestValue = '/profile';
    addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    await tester.pumpWidget(const ProviderScope(child: YanjiApp()));
    await tester.pumpAndSettle();
    expect(find.text('欢迎回到研迹'), findsOneWidget);
    expect(find.text('退出账号'), findsNothing);
  });

  test(
      'student-scoped library changes immediately when selecting another student',
      () async {
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (r, h) => resolveData(r, h, {
              'papers': [
                {'id': 'a', 'owner_id': 'student-real', 'title': '食堂'},
                {'id': 'b', 'owner_id': 'student-b', 'title': '台灯'},
              ]
            })));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    expect(
        (await container.read(libraryPapersProvider.future))
            .map((r) => r['id']),
        ['a']);
    container.read(selectedStudentProvider.notifier).state = 'student-b';
    expect(
        (await container.read(libraryPapersProvider.future))
            .map((r) => r['id']),
        ['b']);
    container.read(selectedStudentProvider.notifier).state = null;
    expect((await container.read(libraryPapersProvider.future)).length, 2);
  });
}
