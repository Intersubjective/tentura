import 'package:tentura/domain/port/elapsed_clock_port.dart';

/// [ElapsedClockPort] that moves only when the test calls [advance].
final class FakeElapsedClockPort implements ElapsedClockPort {
  FakeElapsedClockPort([this._elapsed = Duration.zero]);

  Duration _elapsed;

  @override
  Duration get elapsed => _elapsed;

  void advance(Duration by) => _elapsed += by;
}
