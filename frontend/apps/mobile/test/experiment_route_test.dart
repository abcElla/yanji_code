import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/experiment_route.dart';
import 'improvement_support.dart';

void main() {
  test('record route loads the exact task and rejects another selected student',
      () async {
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      expect(r.path, '/tasks/task-real');
      resolveData(r, h, {
        'id': 'task-real',
        'student_id': 'student-real',
        'stage_id': 'stage-real',
        'title': '定稿观察表'
      });
    }));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    final keep = container.listen(
        experimentTaskContextProvider('task-real'), (_, __) {});
    addTearDown(keep.close);
    final task =
        await container.read(experimentTaskContextProvider('task-real').future);
    expect(task['id'], 'task-real');
    expect(task['stage_id'], 'stage-real');
    container.read(selectedStudentProvider.notifier).state = 'student-b';
    await expectLater(
        container.read(experimentTaskContextProvider('task-real').future),
        throwsA(isA<ApiFailure>()));
  });

  test(
      'record route without a selected mentor student makes no business request',
      () async {
    var requests = 0;
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      requests++;
      resolveData(r, h, {});
    }));
    final container = testContainer(api, mentor: true, selected: null);
    addTearDown(container.dispose);
    await expectLater(
        container.read(experimentTaskContextProvider('task-real').future),
        throwsA(isA<ApiFailure>()));
    expect(requests, 0);
  });
}
