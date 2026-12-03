# Lazec Interactive Runtime API (initial contract)

Desktop and PowerPoint hosts depend on a runtime interface rather than calling
browser globals directly:

```text
initialize() -> availability
probe(dependencies) -> interpreter, version, dependency status
execute(userRequestedCode, timeout, dependencies) -> status, stdout, stderr, MIME outputs, error, duration
cancel() -> stop the running execution
dispose() -> release session resources
```

`PythonRuntime` exposes `probe(dependencies)`, `execute(request)`, `cancel()` and `dispose()`. The Desktop implementation is `LocalPythonRuntime`: the installed CPython in a separate process inside a Windows Job Object (single process, memory and CPU caps, kill on timeout/cancel/dispose, temporary folder ownership, bounded and validated result). It runs outside the PowerPoint process and is not a file/network sandbox. Pyodide is not supported; Web and non-Windows hosts report unavailability. See `lazec-python-activity.md`.
Dashboard HTML runs in the Windows WebView2-backed `DashboardRuntimeView`
using a per-session loopback server that serves only validated package bytes;
external navigation and network resources are denied. The JavaScript bridge
accepts a versioned allowlist and routes Core operations only through an injected
provider contract. The interactive runtime is available for `offline-interactive`
packages. Core packages now carry the source `.lsproj` plus a separately hashed
`simulation/core-model.json`, resolved by the LasecSimul catalog at export time.
SlideFlow validates component identities, portability and wire references, so it
does not need the VS Code Extension Host or catalog to reinterpret the project.
The Windows Desktop provider now locates the installed VS Code extension, checks the Core protocol handshake, starts one isolated process per dashboard and transports NDJSON through a native named-pipe channel. It supports parameter reads/writes, declared telemetry outputs and capability-gated simulation controls. Execution requires an explicit presenter confirmation. The PowerPoint COM host now reads the Dashboard activity and archive from the PPTX Custom XML, verifies the package hash, and starts the isolated viewer without a `.lazecdashboard` sidecar. In the local PowerPoint 16.0 acceptance run, the consent card appeared; after confirmation, the embedded Core process started but the child showed only its dark Flutter background, with no WebView content or visible error. Removing the host-specific fullscreen call did not fix the installed Release 2.2.37. WebView rendering in the COM child remains unaccepted. Dashboard source stays immutable in SlideFlow; authoring remains in VS Code/LasecSimul.
