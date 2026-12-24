/// Whether the browser's first language preference is Russian, including
/// regional variants such as ru-RU. Auth pages otherwise default to English.
bool prefersRussianAuthPage(String? acceptLanguage) {
  final preferred = acceptLanguage?.split(',').first.split(';').first.trim();
  return preferred?.toLowerCase().split('-').first == 'ru';
}
