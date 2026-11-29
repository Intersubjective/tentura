import 'package:logging/logging.dart';

import 'package:tentura_server/domain/entity/task_entity.dart';

abstract class TaskRepositoryPort {
  Future<T?> acquire<T extends TaskEntity>();

  Future<String> schedule(TaskEntity task);

  Future<void> complete(String id);

  Future<void> fail(String id);
}

extension TaskImageHashScheduling on TaskRepositoryPort {
  /// Schedules blur-hash calculation for an image that is already stored and
  /// referenced; a scheduling failure only delays its blur hash.
  Future<void> scheduleImageHashNonFatal(
    String imageId, {
    required Logger logger,
  }) async {
    try {
      await schedule(
        TaskEntity(details: TaskCalculateImageHashDetails(imageId: imageId)),
      );
    } catch (e, st) {
      logger.warning('failed to schedule hash task for image $imageId', e, st);
    }
  }
}
