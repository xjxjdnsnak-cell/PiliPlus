import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/pages/common/reply/dafeiyu/panel.dart';
import 'package:PiliPlus/pages/common/reply/dafeiyu/worker.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const positive = '这波操作属实把氛围感拉满了！从镜头切换到配乐都恰到好处，看得出来UP主真的很用心，期待下一期！';
const ordinary = '请问背景音乐叫什么？';
const mention = '回复 @小明：[笑哭]';

/// Replay scores from this run of the packaged model in the widget test's fake clock.
class RecordedWorker extends DafeiyuWorker {
  RecordedWorker(this.values) : super(Directory.current.uri);
  final Map<String, double?> values;
  @override
  Future<List<double?>> score(List<String> texts) async =>
      texts.map((s) => values[s]).toList();
}

void main() {
  if (!Platform.isWindows) return;
  final directory = Platform.environment['DAFEIYU_RUNTIME'];
  if (directory == null) {
    test(
      'packaged TinyBERT Windows integration',
      () {},
      skip: 'Set DAFEIYU_RUNTIME to the dafeiyu directory of a packaged build.',
    );
    return;
  }
  late final Directory tmp;
  late final RecordedWorker replay;
  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('pili-dafeiyu-test-');
    Hive.init(tmp.path);
    GStorage.setting = await Hive.openBox('setting');
    final worker = DafeiyuWorker(Directory(directory).absolute.uri);
    try {
      const samples = [positive, ordinary, mention];
      final scores = await worker.score(samples);
      expect(scores.first, closeTo(0.993115, 0.0001));
      expect(scores.sublist(1), [null, null]);
      replay = RecordedWorker(Map.fromIterables(samples, scores));
    } finally {
      worker.close();
    }
  });
  tearDownAll(() async {
    await GStorage.setting.close();
    final reopened = await Hive.openBox('setting');
    expect(reopened.get('dafeiyu.allow.11'), true);
    expect(reopened.get('dafeiyu.allow.12'), isNull);
    await reopened.close();
    await tmp.delete(recursive: true);
  });

  testWidgets('hide, reveal, restore and persist allowance by UID', (
    tester,
  ) async {
    ReplyInfo item(int id, int mid, String body) => ReplyInfo(
      id: Int64(id),
      mid: Int64(mid),
      content: Content(message: body),
    );
    final first = item(1, 11, positive);
    final second = item(2, 12, positive);
    final parent = item(3, 13, ordinary)..replies.add(second);
    final sameUser = item(4, 11, positive);
    Widget row(ReplyInfo reply) => Builder(
      builder: (ctx) =>
          dafeiyuRow(ctx, reply, () => Text('comment-${reply.id}')),
    );
    Widget page((int, int) subject) => MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          slivers: [
            DafeiyuPanel(
              worker: replay,
              subject: subject,
              replies: [first, parent, sameUser],
              sliver: SliverList.list(
                children: [row(first), row(parent), row(second), row(sameUser)],
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(page((1, 100)));
    await tester.pumpAndSettle();
    expect(find.text('已隐藏 3 条疑似 AI 评论'), findsOneWidget);
    expect(find.text('comment-3'), findsOneWidget);
    expect(find.text('comment-1'), findsNothing);
    expect(find.text('comment-2'), findsNothing);
    await tester.tap(find.text('临时查看'));
    await tester.pumpAndSettle();
    expect(find.text('comment-2'), findsOneWidget);
    expect(find.textContaining('TinyBERT 0.993'), findsNWidgets(3));
    await tester.tap(find.text('恢复隐藏'));
    await tester.pumpAndSettle();
    expect(find.text('comment-1'), findsNothing);
    await tester.tap(find.text('临时查看'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.textContaining('误判，放行该账号').first);
      await GStorage.setting.flush();
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('误判，放行该账号'), findsOneWidget);
    await tester.pumpWidget(page((1, 200)));
    await tester.pumpAndSettle();
    expect(find.text('已隐藏 1 条疑似 AI 评论'), findsOneWidget);
    expect(find.text('comment-1'), findsOneWidget);
    expect(find.text('comment-4'), findsOneWidget);
    expect(find.text('comment-2'), findsNothing);
  });
}
