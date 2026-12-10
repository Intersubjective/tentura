@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/attachment_normalization_probe.dart';
import 'attachment_normalization_ownership_test.dart';

void main() {
  test(
    'picker and upload MIME compatibility holds across concurrent cold runs',
    () async {
      final root = Directory('../..').absolute.uri;
      // Match the eight concurrent test slots in the affected run that timed
      // out. Each run gets a cold graph, as it would in its own suite.
      await Future.wait(
        List.generate(
          8,
          (_) => checkPickerAndUploadMimeCompatibility(
            AttachmentNormalizationGraph(root),
          ),
        ),
        eagerError: true,
      ).timeout(const Duration(seconds: 30));
    },
    timeout: const Timeout(Duration(seconds: 32)),
  );
}
