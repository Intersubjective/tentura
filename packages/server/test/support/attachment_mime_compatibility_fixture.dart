const compatibilityMimeUnion = {
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  // Server-only extensions retain the previous server fallback.
  'gif': 'image/jpeg',
  'heic': 'image/jpeg',
  'heif': 'image/jpeg',
};
