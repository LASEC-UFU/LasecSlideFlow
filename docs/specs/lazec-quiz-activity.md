# Lazec Quiz Activity schema v1

Status: **Desktop runtime, strict validation, v0→v1 migration, credential removal and PowerPoint 16.0.20527 Save As parity are verified; other Office hosts, Moodle and in-PowerPoint presentation remain unverified**.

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

SlideFlow writes a generated 16:9 PNG preview as an ordinary picture on each Quiz slide. It shows the question and answer choices so PowerPoint and other PPTX viewers have a useful visual when the SlideFlow runtime is unavailable. The Quiz definition remains in the existing AltText marker for compatibility. The image must never reveal the correct answer, Moodle credentials, or connection details. SlideFlow refreshes the picture when the Quiz definition changes and creates it when opening a legacy Quiz slide that has no preview.

## Legacy bridge

Existing Desktop and Office.js consumers read `{QUIZ}` in shape/image alternative text. During migration, the reader imports that definition into the activity store and preserves accessible text around the marker. The writer continues to emit the legacy marker for compatibility until the supported Office clients can read the OPC metadata contract. The AltText marker remains authoritative; the canonical record is derived from it on open and only for markers this version can read. Existing fields may include Moodle mode, base URL, IDs and XML.

## Credentials

The student join password is a local teacher setting (`AuthController` settings), never deck content. Since 2026-12-03:

- `PptxQuizDefinition` has no password field; `toJson`/`toMarker` drop every credential-like key (`password`, `senha`, `token`, `secret`, `apiKey`, `sesskey`, `cookie`, `authorization`, `credential`), recursively inside unknown fields too.
- Opening a legacy deck that stored `studentPassword` removes it from the AltText in memory, so the next save does not propagate it. A Quiz slide never changes the local password (`QuizSlideRuntime` used to copy the deck value into the app settings).
- The password dialogs (Desktop ribbon, agent `quiz.setStudentPassword`, PowerPoint COM host) save only the local setting.
- `quiz.insert`, `quiz.configure` and `element.setQuizMarker` reject markers containing credentials, and Moodle URLs with user info or credential query parameters.

## Validation and migration

| Marker | Status | Behaviour |
| --- | --- | --- |
| `{QUIZ}` with options only (`quiz_tempo`, `quiz_tipo`, ...) | `legacyOptions` ("v0") | Runnable; written as v1 on the next edit. Migration is deterministic and idempotent. |
| `quiz_data` with `schemaVersion: 1` | `valid` | Runnable. Unknown fields preserved; out-of-range or ill-typed values are clamped for display and reported by `validate()`/`decodeIssues`. |
| `quiz_data` with another `schemaVersion` | `unsupportedVersion` | Not runnable or editable; `toMarker` returns the original bytes; no canonical record is derived; the existing preview is kept; the command bus refuses to overwrite it. |
| Undecodable `quiz_data` | `malformed` | Same as above. |

Strict structural validation (`PptxQuizDefinition.validate`, `validateQuizActivityData` in the registry) checks: question type is a Moodle type identifier, `mode` is `local|moodle`, `correctIndex` addresses an existing choice, `points` 0..1 000 000, `durationSeconds` 0..86 400, booleans/strings are typed, Moodle IDs are positive, no credentials. Drafts (empty question/choices) are valid. A legacy marker whose values would fail canonical validation keeps working from AltText but produces no canonical record, so it cannot block saving. Tests: `quiz_definition_migration_test.dart`, `quiz_slide_runtime_policy_test.dart`.

## Parity matrix (2026-12-03)

Evidence: `test/quiz_office_parity_test.dart`, `tool/quiz_host_probe/Test-QuizOfficeParity.ps1`, fixtures `integration_test/fixtures/quiz-parity-powerpoint-{input-,}office-16.0-20527.pptx`. The PowerPoint step opened the Desktop deck, compared every marker, moved a slide, added a text box, saved as, closed, reopened and saved as again. The Desktop then reopened that file, compared each definition (timer, feedback, start-on-first-response), graded right and wrong answers with `LocalQuestionGrader`, checked the static preview on every Quiz slide and re-saved it. The Lazec OPC metadata part came out of PowerPoint byte-identical.

| Format | Desktop save/reopen | PowerPoint 16.0.20527 open + Save As ×2 | Grading after Office round trip |
| --- | --- | --- | --- |
| Multiple choice, single | ✅ | ✅ | ✅ right/wrong |
| Multiple response | ✅ | ✅ | ✅ all-correct only |
| True/false | ✅ | ✅ | ✅ |
| Short answer (case-insensitive) | ✅ | ✅ | ✅ |
| Numerical with tolerance | ✅ | ✅ | ✅ |
| Matching | ✅ | ✅ | ✅ |
| Essay | ✅ | ✅ | manual review (no auto-grade) |
| Moodle remote (IDs, URL) | ✅ | ✅ | not executed (needs Moodle server) |
| Future schema version | ✅ preserved | ✅ preserved byte for byte | refused (not runnable) |
| Timer / feedback / start-on-first-response fields | ✅ | ✅ | runtime timer not exercised in Office |

Execution hosts:

| Host path | Status |
| --- | --- |
| Desktop local session (`QuizSlideRuntime`) | Starts from the deck questions; refuses unsupported markers; does not touch the local password (widget test). |
| Audience window (`QuizAudienceSlide`) | Shows the QR of the current machine IP and the unsupported reason; polling is not integration-tested. |
| PowerPoint COM host (`embedded_quiz_host_io`) | Reuses `QuizSlideRuntime`; ignores saves of unsupported markers. Not re-run against PowerPoint in this pass. |
| Moodle (`RemoteQuizSlide`) | Unchanged; no Moodle server available, so not validated. |
| Office.js add-in | Not exercised. |

## Current gaps

Only one Office build (16.0.20527) is installed; other builds, PowerPoint for Mac/Web and Office.js are unverified. Presenter controls and the timer were not driven inside PowerPoint. Moodle sessions need a reachable Moodle instance. Gapselect, ddwtos, ordering, cloze and calculated questions have grader unit tests but are not yet in the Office parity deck. Copying a Quiz slide between presentations in PowerPoint was not tested for Quiz (the Dashboard equivalent loses the package; the Quiz marker lives in AltText and should travel with the slide).
