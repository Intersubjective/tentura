/// Request events shared by the Field and Dashboard. Only the Dashboard
/// includes publications; Field clients receive transitions only.
enum ConstellationFieldEventType { closure, enoughHelp, newRequest }

/// The image is the public author avatar in the local domain model.
final class ConstellationFieldEvent<Avatar> {
  const ConstellationFieldEvent({
    required this.key,
    required this.type,
    required this.beaconId,
    required this.title,
    required this.authorId,
    required this.authorName,
    required this.authorImage,
    required this.occurredAt,
  });

  final String key;
  final ConstellationFieldEventType type;
  final String beaconId;
  final String title;
  final String authorId;
  final String authorName;
  final Avatar? authorImage;
  final DateTime occurredAt;
}

typedef ConstellationFieldEvents<Avatar> = ({
  List<ConstellationFieldEvent<Avatar>> events,
  bool capped,
});
