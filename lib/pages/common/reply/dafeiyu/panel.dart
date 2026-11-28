import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/pages/common/reply/dafeiyu/worker.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:material_ui/material_ui.dart';

class _Subject {
  int viewers = 0;
  final reveal = ValueNotifier(false);
}

class DafeiyuPanel extends StatefulWidget {
  const DafeiyuPanel({
    super.key,
    required this.subject,
    required this.replies,
    required this.sliver,
    this.root,
    this.previews = true,
    this.worker,
  });

  final (int, int) subject;
  final List<ReplyInfo> replies;
  final ReplyInfo? root;
  final bool previews;
  final Widget sliver;
  final DafeiyuWorker? worker;

  @override
  State<DafeiyuPanel> createState() => _PanelState();
}

class _PanelState extends State<DafeiyuPanel> {
  static final _subjects = <(int, int), _Subject>{};
  static final _allowChanges = ValueNotifier(0);
  static String _key(ReplyInfo reply) => 'dafeiyu.allow.${reply.mid}';
  static bool allowed(ReplyInfo reply) =>
      GStorage.setting.get(_key(reply)) == true;

  late _Subject subject;
  Map<String, double?> scores = {};
  List<ReplyInfo> rows = [];
  bool busy = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    if (!Platform.isWindows) return;
    _attach();
    _allowChanges.addListener(_refresh);
    _collect();
  }

  void _attach() {
    subject = _subjects.putIfAbsent(widget.subject, _Subject.new);
    subject.viewers++;
    subject.reveal.addListener(_refresh);
  }

  void _detach((int, int) key) {
    subject.reveal.removeListener(_refresh);
    if (--subject.viewers == 0) {
      _subjects.remove(key);
      subject.reveal.dispose();
    }
  }

  @override
  void didUpdateWidget(DafeiyuPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!Platform.isWindows) return;
    if (oldWidget.subject != widget.subject) {
      _detach(oldWidget.subject);
      _attach();
    }
    _collect();
  }

  void _refresh() => setState(() {});

  void _collect() {
    final byId = <int, ReplyInfo>{};
    void add(ReplyInfo r) => byId[r.id.toInt()] = r;
    if (widget.root case final r?) add(r);
    for (final r in widget.replies) {
      add(r);
      if (widget.previews) {
        for (final child in r.replies) {
          add(child);
        }
      }
    }
    rows = byId.values.toList();
    final current = rows.map((r) => r.content.message).toSet();
    scores.removeWhere((key, _) => !current.contains(key));
    if (!busy && !failed) unawaited(_score());
  }

  Future<void> _score() async {
    final missing = rows
        .where((r) => !allowed(r))
        .map((r) => r.content.message)
        .where((text) => !scores.containsKey(text))
        .toSet()
        .take(64)
        .toList();
    if (missing.isEmpty) return;
    busy = true;
    try {
      final values = await (widget.worker ?? DafeiyuWorker.shared).score(
        missing,
      );
      if (!mounted) return;
      scores.addAll(Map.fromIterables(missing, values));
    } catch (_) {
      failed = true;
    } finally {
      busy = false;
    }
    if (!mounted) return;
    setState(_collect);
  }

  Future<void> allow(ReplyInfo reply) async {
    try {
      await GStorage.setting.put(_key(reply), true);
      _allowChanges.value++;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('放行未保存，请重试')),
        );
      }
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) {
      _detach(widget.subject);
      _allowChanges.removeListener(_refresh);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return widget.sliver;
    final visible = subject.reveal.value;
    final count = rows
        .where((r) => scores[r.content.message] != null && !allowed(r))
        .length;
    final root = widget.root;
    final rootHidden =
        root != null &&
        !visible &&
        !allowed(root) &&
        scores[root.content.message] != null;
    return _Scope(
      state: this,
      child: SliverMainAxisGroup(
        slivers: [
          if (count > 0 || failed || busy)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    if (count > 0) ...[
                      Text(
                        visible
                            ? '正在查看 $count 条 TinyBERT 命中评论'
                            : '已隐藏 $count 条疑似 AI 评论',
                      ),
                      TextButton(
                        onPressed: () => subject.reveal.value = !visible,
                        child: Text(visible ? '恢复隐藏' : '临时查看'),
                      ),
                    ],
                    if (failed)
                      TextButton(
                        onPressed: () => setState(() {
                          failed = false;
                          _collect();
                        }),
                        child: const Text('识别暂不可用 · 重试'),
                      )
                    else if (busy)
                      const Text('TinyBERT 正在检查评论…'),
                  ],
                ),
              ),
            ),
          if (!rootHidden) widget.sliver,
        ],
      ),
    );
  }
}

class _Scope extends InheritedWidget {
  const _Scope({required this.state, required super.child});
  final _PanelState state;
  @override
  bool updateShouldNotify(_Scope oldWidget) => true;
}

/// Keep the original list indices and ReplyInfo objects for all row actions.
Widget dafeiyuRow(
  BuildContext context,
  ReplyInfo reply,
  Widget Function() build,
) {
  final panel = context.dependOnInheritedWidgetOfExactType<_Scope>()?.state;
  if (panel == null || _PanelState.allowed(reply)) return build();
  final text = reply.content.message;
  final score = panel.scores[text];
  if (score == null) {
    if (panel.busy && !panel.scores.containsKey(text)) {
      return const SizedBox(height: 48);
    }
    return build();
  }
  if (!panel.subject.reveal.value) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: TextButton.icon(
            icon: const Icon(Icons.visibility_outlined, size: 16),
            label: Text('TinyBERT ${score.toStringAsFixed(3)} · 误判，放行该账号'),
            onPressed: reply.mid.toInt() > 0 ? () => panel.allow(reply) : null,
          ),
        ),
      ),
      build(),
    ],
  );
}
