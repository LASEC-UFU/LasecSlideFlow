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

## Execution (2026-12-03)

Status: **local CPython execution on SlideFlow Desktop for Windows is implemented and tested; Pyodide, Web, other desktop OSes and PowerPoint execution are not supported.**

| Preference | Behaviour |
| --- | --- |
| `auto`, `local` | Python installed on the machine (`LocalPythonRuntime`). |
| `pyodide` | Refused with a message; the adapter that called undefined `__copilotEnsurePyodide`/`__copilotRunPython` globals was removed. |
| any, on Web or non-Windows | Reported as unavailable. |

Flow, all after a deliberate Run click (opening or reopening a deck never probes, starts or loads anything):

1. Policy check (`PythonExecutionPolicy`).
2. Probe: finds the interpreter (`LAZEC_PYTHON`, then `py -3`, then `where python`; skips the Microsoft Store alias and rejects venv launchers, which would need a second process), requires Python ≥ 3.9 and checks declared dependencies with `importlib.metadata` without importing them. Missing packages stop the run with a message; **SlideFlow never installs packages**.
3. Confirmation dialog **on every run**, showing interpreter path/version, dependency versions, timeout, memory cap and the warning that the code runs with the user's permissions.
4. Execution in a separate process placed in a **Windows Job Object** before any deck code runs (the helper waits for a `go` on stdin): one process only (subprocesses fail), 1 GiB committed-memory cap, CPU time = timeout + 5 s, kill-on-close. The declared `timeoutSeconds` is enforced by terminating the job; Cancel and closing the slide (`dispose`) also terminate it. The process gets a minimal environment, `-E -B -X utf8`, and a temporary working folder that is deleted afterwards.
5. Result: a JSON file validated by `PythonResultProtocol` (protocol/version, types, ≤ 256 Ki characters per stream with truncation flags, ≤ 8 PNG images of ≤ 4 MiB each with signature check). Anything else is shown as invalid output. stdout, stderr, matplotlib figures (Agg backend, PNG) and the traceback (deck frames only) are displayed separately; status is typed (`completed`, `failed`, `timedOut`, `cancelled`, `unavailable`, `rejected`, `invalidOutput`, `crashed`).

**This is not a sandbox.** After confirmation the code can read and write the user's files and use the network. The Job Object bounds time, memory and process creation; it does not restrict file or network access. Imported decks are untrusted content and the dialog says so.

## Evidence

- `test/python_local_runtime_test.dart` (real Python 3.12.5 on Windows 11): output and unicode, traceback, infinite loop killed at 2 s, cancel, dispose kills and cleans up, `subprocess` refused, 1 GiB allocation fails under a 256 MiB cap, output truncation, raw fd writes, forged result file → invalid output, exit without result → crash, missing interpreter. Matplotlib 3.9.2 PNG capture passes with `LAZEC_TEST_PY_SITE` pointing to a `pip install --target` folder.
- `test/python_execution_ui_test.dart`: opening/reopening calls nothing; confirmation every run; decline runs nothing; activity timeout and dependencies reach the request; cancel; Pyodide refused; missing dependency and missing interpreter reported without a dialog.
- `test/python_result_protocol_test.dart`: 15 malformed/oversized result cases.
- `integration_test/python_local_execution_test.dart` (`flutter test -d windows`): real app, real interpreter, confirmation, output, declared 2 s timeout.

## Open limits

No file-system or network isolation (would need an AppContainer/restricted token or a VM). Memory is a commit cap, not a working-set guarantee. Package versions are whatever is installed: dependencies are names, not pinned versions or hashes. Not validated on Windows on ARM, 32-bit Windows, other Python distributions (Anaconda, Store) or a clean machine. Execution inside PowerPoint remains disabled.
