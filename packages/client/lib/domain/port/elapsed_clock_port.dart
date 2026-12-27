/// Monotonic time boundary: unlike a wall clock it never jumps.
// ignore: one_member_abstracts -- injectable boundary with a test replacement
abstract interface class ElapsedClockPort {
  /// Time passed since a fixed but arbitrary start.
  Duration get elapsed;
}
