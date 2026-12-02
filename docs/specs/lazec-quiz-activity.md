# Lazec Quiz Activity schema v1

Status: **Desktop runtime and legacy `{QUIZ}` interoperability exist; canonical metadata migration and Office-host parity are incomplete**.

## Activity record

```json
{
  "id": "persistent-activity-id",
  "slideId": "persistent-slide-id",
  "type": "quiz",
  "schemaVersion": 1,
  "data": {
    "question": "Question text",
    "choices": ["A", "B", "C", "D"],
    "correctIndex": 1,
    "points": 1,
    "showFeedback": true,
    "durationSeconds": 30,
    "type": "multichoice",
    "developerMode": false,
    "startOnFirstResponse": true,
    "mode": "local"
  }
}
```

The record is data only. A host chooses a Quiz runtime and session provider; decoding or opening the presentation never starts a session. `slideId` and `id` are stable identifiers, not display indices.

## Static slide preview

SlideFlow writes a generated 16:9 PNG preview as an ordinary picture on each Quiz slide. It shows the question and answer choices so PowerPoint and other PPTX viewers have a useful visual when the SlideFlow runtime is unavailable. The Quiz definition remains in the existing AltText marker for compatibility. The image must never reveal the correct answer, student password, Moodle credentials, or connection details. SlideFlow refreshes the picture when the Quiz definition changes and creates it when opening a legacy Quiz slide that has no preview.

## Legacy bridge

Existing Desktop and Office.js consumers read `{QUIZ}` in shape/image alternative text. During migration, the reader imports that definition into the activity store and preserves accessible text around the marker. The writer continues to emit the legacy marker for compatibility until the supported Office clients can read the OPC metadata contract. Existing fields may include Moodle mode, base URL, IDs and XML. Credentials/tokens must not be added to the portable activity; the legacy `studentPassword` field remains compatibility data and should be treated as public deck content.

## Validation and migration

`choices` is a list of text; `correctIndex` must address an existing choice; `points` and `durationSeconds` are bounded integers; `mode` is `local` or `moodle`. Unknown fields are preserved for forward compatibility. Unsupported schema versions cannot execute. Future migrations are explicit, monotonic functions in `InteractiveActivityRegistry`; no migration may silently discard Moodle or session configuration.

## Current gaps

The registry's Quiz validator is intentionally shallow and the legacy marker is still an active storage path. There is no version-to-version Quiz migration test, no multi-select/short-answer parity matrix across Desktop and PowerPoint, and no proof that PowerPoint preserves AltText and the Lazec OPC part after Save As. Moodle authentication continues to use the existing account/session flow and must not be serialized into the deck.
