import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fymemos/data/services/api/api_client.dart';
import 'package:fymemos/mark/ast/node.dart';
import 'package:fymemos/mark/parser/parser.dart';
import 'package:fymemos/model/memos.dart';
import 'package:fymemos/widgets/memo.dart';

void main() {
  group('Refresh token cookie extraction', () {
    test('extracts memos_refresh from grpc-metadata-set-cookie', () {
      final headers = Headers.fromMap({
        'grpc-metadata-set-cookie': [
          'memos_refresh=abc.def.ghi; Path=/; HttpOnly; SameSite=Lax',
        ],
      });
      expect(ApiClient.extractRefreshTokenFromHeaders(headers), 'abc.def.ghi');
    });

    test('extracts memos_refresh from set-cookie', () {
      final headers = Headers.fromMap({
        'set-cookie': [
          'p_uv_id=12345; path=/',
          'memos_refresh=xyz.123.456; Path=/; HttpOnly',
        ],
      });
      expect(ApiClient.extractRefreshTokenFromHeaders(headers), 'xyz.123.456');
    });

    test('returns null when memos_refresh is absent', () {
      final headers = Headers.fromMap({
        'set-cookie': ['p_uv_id=12345; path=/'],
      });
      expect(ApiClient.extractRefreshTokenFromHeaders(headers), isNull);
    });
  });

  group('Task list parsing and toggling', () {
    List<TaskListItem> collectTasks(List<BaseNode> nodes) {
      final result = <TaskListItem>[];
      for (final node in nodes) {
        if (node is TaskListItem) {
          result.add(node);
        } else if (node is ListBlock) {
          result.addAll(collectTasks(node.children));
        } else if (node is Blockquote) {
          result.addAll(collectTasks(node.children));
        }
      }
      return result;
    }

    test('parses unchecked, lowercase [x], and uppercase [X] task items', () {
      const md = '#diary #life 标题\n\n- [x] 已完成1\n- [X] 已完成2\n- [ ] 未完成3';
      final nodes = parse(md) ?? [];
      final tasks = collectTasks(nodes);
      expect(tasks.length, 3);
      expect(tasks[0].complete, isTrue);
      expect(tasks[1].complete, isTrue);
      expect(tasks[2].complete, isFalse);
    });

    test('buildUpdatedTaskContent toggles exact task without altering other lines', () {
      const md = '#diary #life 午后散步\n\n- [x] 修复登录接口\n- [ ] 完成全页面真机截图测试';
      final memo = Memo.fromJson({
        'name': 'memos/123',
        'creator': 'users/test',
        'content': md,
        'visibility': 'PRIVATE',
        'state': 'NORMAL',
        'pinned': false,
        'createTime': '2026-12-20T03:55:59Z',
      });
      final tasks = collectTasks(memo.nodes);
      expect(tasks.length, 2);

      // Toggle second task from unchecked -> checked
      tasks[1].complete = true;
      final updated = buildUpdatedTaskContent(memo, tasks[1]);
      expect(
        updated,
        '#diary #life 午后散步\n\n- [x] 修复登录接口\n- [x] 完成全页面真机截图测试',
      );

      // Toggle first task from checked -> unchecked
      tasks[0].complete = false;
      final updated2 = buildUpdatedTaskContent(memo, tasks[0]);
      expect(
        updated2,
        '#diary #life 午后散步\n\n- [ ] 修复登录接口\n- [ ] 完成全页面真机截图测试',
      );
    });
  });
}
