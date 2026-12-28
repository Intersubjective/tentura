import 'package:injectable/injectable.dart';
import 'package:tentura/domain/port/elapsed_clock_port.dart';

@LazySingleton(as: ElapsedClockPort, env: [Environment.dev, Environment.prod])
final class ElapsedClockService implements ElapsedClockPort {
  final _stopwatch = Stopwatch()..start();

  @override
  Duration get elapsed => _stopwatch.elapsed;
}
