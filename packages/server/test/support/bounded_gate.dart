import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Runs `bash [args]` and never waits past [limit].
///
/// An overdue gate is killed with its whole session, and the output carries
/// what it had printed plus the processes that were still running: the outer
/// chunk timeout reports neither.
Future<({int exitCode, String output})> runBoundedGate(
  List<String> args, {
  required String workingDirectory,
  required Duration limit,
}) async {
  // setsid: the gate leads its own session, so ps and kill reach every child.
  final process = await Process.start('setsid', [
    'bash',
    ...args,
  ], workingDirectory: workingDirectory);
  final buffer = StringBuffer();
  final drained = Future.wait([
    for (final stream in [process.stdout, process.stderr])
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .forEach(buffer.write),
  ]);
  Future<int> finish() async {
    final exitCode = await process.exitCode;
    await drained;
    return exitCode;
  }

  try {
    final exitCode = await finish().timeout(limit);
    return (exitCode: exitCode, output: '$buffer');
  } on TimeoutException {
    final processes = await Process.run('ps', [
      '-o',
      'pid,ppid,stat,etime,time,wchan:32,args',
      '--forest',
      '-s',
      '${process.pid}',
    ]);
    await Process.run('kill', ['-KILL', '--', '-${process.pid}']);
    final exitCode = await finish();
    return (
      exitCode: exitCode,
      output:
          '$buffer\nHUNG: still running after ${limit.inSeconds}s, killed.\n'
          '${processes.stdout}',
    );
  }
}
