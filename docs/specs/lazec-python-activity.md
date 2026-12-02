# Lazec Python Activity schema v1

Python activities are records in `PresentationMetadataStore`, identified by a
persistent `activityId` and `slideId`. Their source travels inside the PPTX
metadata part; source code is never evaluated while parsing or opening a deck.

```json
{
  "id": "uuid",
  "slideId": "persistent-slide-id",
  "type": "python",
  "schemaVersion": 1,
  "data": {
    "code": "print('Olá')",
    "runtimePreference": "auto",
    "dependencies": ["numpy"],
    "timeoutSeconds": 30
  }
}
```

`runtimePreference` is `auto`, `local`, or `pyodide`. Dependencies are package
names only: opening a presentation never installs them. V1 caps source at 1 MiB,
dependencies at 64, and requested timeouts at 1–300 seconds. A runtime may
apply a stricter cap. Unknown activity types remain preserved for forward
compatibility; unsupported schema versions cannot execute.

Execution requires a deliberate Run action. Loading source into an editor or
presenter does not authorize it. A future host must show an untrusted-document
consent flow, run code outside the PowerPoint process, and enforce the timeout
and resource limit at the isolation boundary. The current Pyodide adapter is a
runtime abstraction only; it does not yet provide a worker/process isolation
guarantee or a local Python implementation.
