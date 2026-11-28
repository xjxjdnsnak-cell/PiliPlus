import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Requests share one CPU session. EOF on the pipe also ends the child on exit.
class DafeiyuWorker {
  DafeiyuWorker(this.directory);

  static final shared = DafeiyuWorker(
    Directory(Platform.resolvedExecutable).parent.uri.resolve('dafeiyu/'),
  );
  final Uri directory;
  Process? _process;
  StreamIterator<String>? _output;
  Future<void> _queue = Future.value();

  Future<List<double?>> score(List<String> texts) {
    final result = _queue.then((_) => _request(texts));
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<List<double?>> _request(List<String> texts) async {
    try {
      if (_process == null) {
        final process = await Process.start(
          directory.resolve('python/python.exe').toFilePath(),
          ['-I', '-B', '-u', directory.resolve('worker.py').toFilePath()],
          workingDirectory: directory.toFilePath(),
        );
        _process = process;
        unawaited(process.stderr.drain<void>());
        _output = StreamIterator(
          process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter()),
        );
      }
      _process!.stdin.add(utf8.encode('${jsonEncode(texts)}\n'));
      await _process!.stdin.flush();
      if (!await _output!.moveNext().timeout(const Duration(seconds: 20))) {
        throw const FormatException('TinyBERT process ended');
      }
      final scores = (jsonDecode(_output!.current) as List).cast<double?>();
      if (scores.length != texts.length) {
        throw const FormatException('Score count');
      }
      return scores;
    } catch (_) {
      close();
      rethrow;
    }
  }

  void close() {
    _process?.kill();
    _process = null;
    _output = null;
  }
}
