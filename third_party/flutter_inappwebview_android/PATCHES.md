# Local patch

This is `flutter_inappwebview_android` 1.1.3, vendored from pub.dev so the
Android app can build with Android Gradle Plugin 9 and built-in Kotlin.
Only `android/build.gradle` changed, matching what upstream did in
1.2.0-beta.3 (issue pichillilorenzo/flutter_inappwebview#2765):

- `getDefaultProguardFile('proguard-android.txt')` becomes
  `proguard-android-optimize.txt`; AGP 9 rejects the old file.
- `compileSdk` follows `flutter.compileSdkVersion`, Java 17 is set
  explicitly and the buildscript AGP is 8.13.1, as in 1.2.0-beta.3.

The Dart code and native dependencies are unchanged, so it stays compatible
with `flutter_inappwebview` 6.1.5 and the vendored
`flutter_inappwebview_windows`. Remove this override once a stable
`flutter_inappwebview_android` release builds with AGP 9.
