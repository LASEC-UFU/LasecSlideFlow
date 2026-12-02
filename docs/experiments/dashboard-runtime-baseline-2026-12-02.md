# Dashboard runtime baseline — 2026-12-02

## Scope

End-to-end measurement of the locally installed LasecSimul Core and SlideFlow WebView2 runtime. The test uses the production LasecSimul exporter to create a single source/RC/Oscope circuit with a live value display, trend, authorized slider, and enum-backed ComboBox. The latest run measures sequential and sustained slider inputs, output snapshot and trend redraw rates, parameter latency, and sampled resource use for the SlideFlow/Core/WebView2 process tree.

The initial ten-update figures below are historical. Current sustained measurements use one Windows workstation, a Debug build, the installed Core 0.0.112, and one small fixture. They do not measure internal solver sample eviction, production scale, hardware-wide CPU/memory budgets, multiple simultaneous dashboards, or broad Office compatibility.

## Environment

- Windows 11 Pro, build 10.0.26300
- AMD Ryzen 5 PRO 5650G with Radeon Graphics
- 7.4 GiB RAM reported by Windows
- Primary desktop resolution: 3072 × 864
- Dashboard fixture authoring extension: 0.0.100; locally discovered Core extension used in the latest run: 0.0.112
- WebView capture viewport: 1582 × 783
- Package: `lasecsimul-core-cross-repository-fixture`
- Latest package SHA-256: `1eb8d6a9f14603fc94edc8ac52ab917ae1e3717daaf5d338d724d2f9a484c31f`

## Results

| Metric | Result |
|---|---:|
| Provider/Core create and start | 186 ms |
| Slider updates tested | 10 |
| Updates visible in DOM | 10 / 10 |
| Missed target updates | 0 |
| Slider event → visible readout p50 | 191 ms |
| Slider event → visible readout p95 | 215 ms |

Raw samples (ms): `191, 186, 210, 188, 208, 189, 215, 186, 208, 210`.

The Core can briefly return `telemetry not yet published` during startup. The dashboard runtime now waits for three consecutive polling failures before surfacing an error and clears it when telemetry resumes. The test verifies that the numeric readout, trend polyline, and slider label appear in the real WebView2 surface after an authorized slider update.

## Artifacts and reproduction

- [Raw metrics JSON](dashboard-runtime-baseline-2026-12-02.json)
- [WebView2 capture after slider updates](dashboard-runtime-webview-2026-12-02.png)
- [Dashboard package fixture](../../integration_test/fixtures/lasecsimul-core-dashboard.lazecdashboard)
- Generate the package from the LasecSimul extension with `npm run test:dashboard:fixture`.
- Run the Windows measurement with `flutter test -d windows integration_test/dashboard_core_native_test.dart`.

## PowerPoint OPC round-trip

After replacing private Lazec OPC relationships with standard Presentation custom XML data parts, an earlier production test used a 69,748-byte input and saved a 79,930-byte file in PowerPoint 16.0 build 20527. A later preserved round-trip fixture used a 77,699-byte SlideFlow input and an 83,799-byte Office-saved output: [input](../../integration_test/fixtures/dashboard-powerpoint-input-office-16.0-20527.pptx) and [saved result](../../integration_test/fixtures/dashboard-powerpoint-roundtrip-office-16.0-20527.pptx). The Office-saved file reparsed successfully with one Dashboard activity, matching `packageId`/SHA-256 and package contents, and a non-empty PNG fallback image. `flutter test test/dashboard_powerpoint_roundtrip_test.dart` passed with `LAZEC_OFFICE_ROUNDTRIP_PPTX` pointing to the Office-saved file.

PowerPoint exported the first slide to PNG after Save As. The [rendered fallback](dashboard-powerpoint-fallback-2026-12-02.png) shows the static preview as an ordinary picture, without requiring the dashboard runtime. This capture is the package's initial-state preview; its readout is `--` and the trend has no samples, which is expected for the fallback snapshot.

This single file's size increased by 10,182 bytes (14.6%) during Office Save As. The delta includes PowerPoint's normal package rewrite and must not be interpreted as custom XML overhead or a general size estimate. The COM script is `integration_test/scripts/roundtrip-with-powerpoint.ps1`; the structural acceptance test is `test/dashboard_powerpoint_roundtrip_test.dart`. The result proves one Office build's round-trip, not other versions or copying/moving slides between decks.

The fixture contains a small circuit and uses a single local machine. Repeat with warm/cold runs, longer histories, several Core readouts, and sustained use before using these values for architecture or deployment decisions.

## Latest rerun after runtime preflight

The current run measured Core startup at 184 ms and ten sequential slider changes visible out of ten, with p50/p95 of 73/97 ms. The exported runtime polls every 33 ms (30 Hz). Twenty-second phases at 10/30 Hz and a 60-second phase at 60 Hz delivered all 4,557 input events to Core; parameter-write p95/p99 were 12/14, 7/8, and 7/8 ms. In the 60 Hz phase, 2,043 output snapshots and 1,816 trend redraws were observed, with zero output request failures and one maximum concurrent request. Process-tree peaks were 647–699 MB working set and 526–546 MB private bytes; aggregate CPU was 110–131% of one logical core. A 16 ms polling experiment later produced Windows Error Reporting access violations in the Core and WebView2 plugin under sustained load; 33 ms passed the one-minute 60 Hz phase without a new crash event. These measurements count display snapshots/redraws, not all internal solver samples. See [raw measurements](dashboard-runtime-baseline-2026-12-02.json) and [functional status and outstanding release gates](dashboard-functional-status-2026-12-02.md).
