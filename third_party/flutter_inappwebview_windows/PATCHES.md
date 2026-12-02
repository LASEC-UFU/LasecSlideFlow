# Local patch

This is `flutter_inappwebview_windows` 0.6.0, vendored from pub.dev so the
Windows paired-presentation lifecycle can use a tested fix before an upstream
release is available.

- `custom_platform_view.dart` guards asynchronous platform-view callbacks after
  widget disposal and releases a WebView2 view created after disposal began.
- `windows/CMakeLists.txt` removes `DEPENDS` from the target-form
  `add_custom_command`; newer CMake versions warn that this argument is invalid,
  and Windows PowerShell 5.1 promotes that native warning to a failed build.
- The same CMake file defines
  `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS` for the plugin target;
  Visual Studio 18 otherwise turns its legacy C++/WinRT coroutine header into
  an error.

These changes address the secondary-engine stop/navigation lifecycle exercised
by `integration_test/dashboard_paired_smoke.dart`. Rebase or remove the local
override after an upstream version includes equivalent lifecycle handling.
