# Lazec Dashboard JavaScript Bridge v1

Status: **implemented for the Windows Desktop WebView and wired into the PowerPoint COM host; actual PowerPoint WebView rendering is still under acceptance testing**.

Dashboard code receives only `window.lazec`; it never receives the named pipe, process handle, filesystem, native method channel, app credentials or arbitrary Core API. Each viewer creates a random session ID and injects the bridge before the package's main-frame script.

## Request envelope

```json
{
  "protocol": "lazec-dashboard",
  "version": 1,
  "sessionId": "host-issued-random-session-id",
  "requestId": "r12",
  "type": "telemetry.get",
  "payload": {}
}
```

The host checks protocol/version, exact current session, request ID syntax, allowlisted method, JSON payload size (16 KiB maximum), package capability and per-operation schema. Responses echo protocol, version, session and request ID, then return either `{ok:true,payload}` or a coarse error code. The iframe/runtime must never accept a response for a different session or request.

## Methods

| JavaScript API | Bridge type | Contract |
|---|---|---|
| `getState()` / `setState(state)` | `state.get` / `state.set` | Ephemeral viewer state only; bounded JSON; does not edit package definition or save to PPTX. |
| `emit(name, data)` | `event.emit` | Named event under `dashboard-events`; no arbitrary host command. |
| `getParameters()` / `setParameter(name, value)` | `parameters.get` / `parameters.set` | Reads/writes only manifest-declared component/property bindings with declared value schema. A write changes the active simulation session only; it never changes the exported dashboard, its `VisualDocument`, or the PPTX package. |
| `getTelemetry()` | `telemetry.get` | Reads only named outputs in the manifest; Core state is decoded by the trusted host. |
| `requestFullscreen()` / `exitFullscreen()` | `fullscreen.request` / `fullscreen.exit` | Host-mediated display control. |
| `simulation.start()` / `pause()` / `reset()` | matching `simulation.*` | Isolated dashboard session only; individually capability-gated. |

Unknown methods fail closed. Missing capability means denial. Network, remote navigation, downloads, pop-ups, file access, workers, arbitrary HTML injection into the host, and editing/saving HTML/CSS/JS are not bridge operations. SlideFlow has no dashboard authoring surface: its dashboard actions are import, preview, and run. To change layout, widgets, bindings, source, or exported assets, edit in VS Code/LasecSimul, export a new `.lazecdashboard`, and import that package into the presentation. Runtime parameter changes are transient and are discarded when the dashboard session closes unless a future, separately specified session-state feature is explicitly enabled.

## Host lifecycle

1. Validate the dashboard archive, manifest, hashes, entry point and resolved Core model before showing Run.
2. Ask the presenter to authorize execution; never execute on open/import/slide navigation.
3. Create one isolated Core session per active Core dashboard and a fresh random bearer/session credential.
4. Serve only validated package files from an ephemeral loopback origin; require exact WebView origin and token for provider requests.
5. On close, revoke the bridge session, stop Core, close pipe/server, and release WebView resources.

## Current limits

Desktop Windows uses WebView2 and a native Core provider. Other Desktop platforms and the PowerPoint host do not execute Core dashboards yet. The manifest and bridge are v1 without a top-level migration path. Fullscreen currently means the viewer dialog fills the app window; it does not yet claim projector/OS display ownership. API payload schemas for all event and state values need a generated contract shared with the LasecSimul exporter before third-party producers can rely on them.
