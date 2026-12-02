# Lazec Interactive Runtime API (initial contract)

Desktop and PowerPoint hosts depend on a runtime interface rather than calling
browser globals directly:

```text
initialize() -> availability
execute(userRequestedCode, timeout) -> stdout, stderr, MIME outputs, error, duration
dispose() -> release session resources
```

`PythonRuntime` currently defines this shape and the first Pyodide adapter maps
the existing text and PNG plot output into MIME bundles. Native platforms report
runtime unavailability. A future `LocalPythonRuntime` must use a managed worker
process with bounded I/O, cancellation, temporary-directory ownership, and no
PowerPoint process execution. These limits are not implemented by the current
adapter. Dashboard HTML runs in the Windows WebView2-backed `DashboardRuntimeView`
using a per-session loopback server that serves only validated package bytes;
external navigation and network resources are denied. The JavaScript bridge
accepts a versioned allowlist and routes Core operations only through an injected
provider contract. The interactive runtime is available for `offline-interactive`
packages. Core packages now carry the source `.lsproj` plus a separately hashed
`simulation/core-model.json`, resolved by the LasecSimul catalog at export time.
SlideFlow validates component identities, portability and wire references, so it
does not need the VS Code Extension Host or catalog to reinterpret the project.
The Windows Desktop provider now locates the installed VS Code extension, checks the Core protocol handshake, starts one isolated process per dashboard and transports NDJSON through a native named-pipe channel. It supports parameter reads/writes, declared telemetry outputs and capability-gated simulation controls. Execution requires an explicit presenter confirmation. The PowerPoint Add-in host and end-to-end export UI are still pending. Dashboard source stays immutable in SlideFlow;
authoring remains in VS Code/LasecSimul.
