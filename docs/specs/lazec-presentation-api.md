# Lazec Presentation API (target contract)

Status: **partially implemented in Desktop through `PresentationCommandBus` and `PresentationTools`; not yet host-neutral**.

## Boundary

An adapter exposes presentation state and typed commands without exposing its storage/UI implementation:

```text
PresentationPort
  readSnapshot() -> PresentationSnapshot
  execute(Command, origin, expectedRevision) -> CommandResult
  executeBatch(commands, origin, expectedRevision) -> CommandResult
  observe() -> revisioned change stream
  undo()/redo() -> CommandResult             # optional host capability
  save()/export() -> ArtifactResult           # optional host capability
```

`Command` has a stable name, schema-versioned JSON input, `activityId`/`slideId` references, and an idempotency key for remote/Office adapters. Results carry `ok`, typed error code, revision, and the changed resource IDs. Batches are atomic: either every command applies to the same document revision or none applies. A stale revision returns a conflict instead of overwriting concurrent user edits.

## Capability discovery

Adapters publish capabilities instead of pretending every host supports every operation. Desktop may provide slide editing, local file save, Presenter, Python and Dashboard. A PowerPoint adapter uses native Office editing for slide content and may provide only Lazec activities, Quiz, agent operations and presentation controls. Unsupported commands return `capability_unavailable`; the agent receives the available schema set before acting.

## Security and agent behavior

Tool schemas are allowlists, not arbitrary host invocation. Slide/PPTX text is untrusted data, never agent instructions. Read commands return sanitized metadata; secret Moodle tokens/passwords are excluded. Mutations require schema validation and are recorded with origin. Image generation and runtime execution are explicit capabilities with consent. Preview is a read-only result tied to the document revision it rendered.

## Current implementation boundary

`PresentationCommandBus` provides revision-local undo/redo and atomic `executeBatch`; `PresentationTools` supplies stable JSON tool names to the Desktop agent and UI. However, the tools still depend directly on `PresentationCommandBus`, use Desktop `PresentationDocument` types, and have no PowerPoint adapter implementation. The code is a useful transition point, not evidence that the shared API requirement is complete.
