import 'dart:math';

import 'package:shelf/shelf.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';

import 'cookies.dart';

Response? dbAdmissionResponse(Object error) {
  if (error case ConstellationException(
    code: ConstellationExceptionCodes(
      exceptionCode: ConstellationExceptionCode.retryLater,
    ),
    :final retryAfter,
  )) {
    final seconds =
        ((retryAfter ?? Duration.zero).inMicroseconds /
                Duration.microsecondsPerSecond)
            .ceil();
    return Response(
      503,
      headers: {
        'retry-after': max(1, seconds).toString(),
        kHeaderCacheControl: kCacheControlNoStore,
      },
    );
  }
  return null;
}
