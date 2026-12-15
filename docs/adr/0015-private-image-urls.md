# 0015: Private uploaded image URLs

## Options

Signed URLs let the browser retrieve images from object storage or a CDN without relaying bytes through Tentura. The signed URL is a bearer credential: anyone who receives it can use it until expiry. Expiry, renewal, URL logging, and CDN cache keys would all need coordination.

An authenticated proxy costs the application an extra storage read and bandwidth but checks the user's session on each download. The URL itself carries no credential and can remain stable for the lifetime of the image.

## Decision

Use an authenticated proxy at `GET /api/v2/images/<authorId>/<imageId>.jpg`. The client sends its normal access JWT; any signed-in Tentura user can retrieve a profile or content image with its URL. This is not a per-Request audience check. The avatar and Request placeholders remain public, including on the image route. Owner-only contact photos keep their separate download rule.

## CDN cache behaviour

Bypass shared caching on the uploaded-image route. Successful uploads served through the proxy use `Cache-Control: private, no-store`; a CDN must not override this or cache those responses. Public placeholders may still use the image CDN. Purge old cached uploaded-image paths from the image CDN at cutover and verify unsigned storage and CDN requests no longer return bytes. Previously downloaded or independently cached copies cannot be recalled.

## Migration of existing objects

Deploy the proxy and its clients together. Older clients use bucket URLs and cannot load uploads after cutover, so complete the client rollout first. Remove any anonymous bucket policy covering uploaded images before declaring the cutover complete; restrict public reads to the two placeholder keys. With the destination bucket's `S3_*` environment variables exported, run `dart run bin/utils/migrate_image_acls.dart` from `packages/server` (requires curl ≥ 7.75 and list/get/put object-ACL permissions). It removes shared group access from existing uploaded image ACLs by setting those objects to private, leaves placeholders untouched, and prints the number changed. After an interruption it can be rerun safely; a completed second run reports zero. If the provider does not implement object ACLs, verify that it ignores them and enforce privacy through the bucket policy instead. Purge the CDN and verify both private image URLs and public placeholders after cutover, before publishing the revised policy.
