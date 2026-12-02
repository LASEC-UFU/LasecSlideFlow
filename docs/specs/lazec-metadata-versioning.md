# Lazec Presentation Metadata and migration policy

Status: **envelope and activity schemas v1 are implemented; top-level schema migration is pending**.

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

## Current gaps

`PresentationMetadataStore.decode` currently accepts exactly schema v1 and there is no top-level migration registry. `InteractiveActivityRegistry` supports per-type one-step migrations, but currently no Quiz/Python/Dashboard migration path is registered or tested. The writer must preserve malformed/unknown future metadata without silently replacing it; the invalid-current-metadata guard exists, but compatibility with future versions and PowerPoint Save As remains unverified.
