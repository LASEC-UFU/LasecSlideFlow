# Lazec Presentation Metadata and migration policy

Status: **envelope and activity schemas v1 are implemented; top-level migration is intentionally deferred until a concrete v2 format exists**.

## Envelope v1

The OPC metadata part stores `format`, `formatVersion`, `metadataStore`, and native-slide-ID to persistent-slide-ID mappings. The store contains `schemaVersion`, `presentationId`, `settings`, and typed `activities[]`. Each activity has `id`, `slideId`, `type`, `schemaVersion`, and JSON-only `data`. Dashboard bytes are separate content-addressed OPC parts; Python source is data and is never executed during parse/open.

Unknown activity types remain preserved for round-trip but are not dispatched. Unknown fields inside activity data are preserved unless the activity validator explicitly rejects them. Unknown top-level envelope versions are not guessed: readers preserve the raw bytes, show an incompatibility warning, and must not rewrite them on save without an explicit migration.

## Migration rules

1. Migrations are pure functions `vN -> vN+1`, deterministic and idempotent after the version is advanced.
2. Validate input limits before migration and output limits afterward.
3. Preserve IDs and unknown fields unless the migration records an explicit replacement.
4. Migrate transactionally; if any activity fails, keep the original metadata bytes and report the failing activity/version.
5. Legacy Quiz AltText migration is a separate adapter. It must be repeatable and deduplicate by stable slide ID + native shape ID.
6. Never use slide order as identity. Reorder preserves IDs; duplicate creates a new slide ID and new activity IDs; package bytes may be shared by hash.

## Migration trigger

There is no historical top-level schema below v1 to migrate, and no proposed v2 field or semantic change. A migration registry without a real source/target transformation would add unexercised code and imply compatibility that does not exist. The current reader accepts exactly v1 and rejects unknown top-level versions; `presentation_metadata_store_test.dart` locks this fail-closed rule. Per-activity one-step migrations are supported by `InteractiveActivityRegistry`; no built-in activity currently needs a version transition.

When a concrete v2 change is approved, implement a pure v1-to-v2 transformation and transactional read/write path in the same change, preserve the original bytes on failure, and add fixtures for v1, v2, malformed input, and unknown future versions before changing `currentSchemaVersion`. PowerPoint Save As preservation remains a separate Office matrix item.
