import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The channel between the presenter engine and the audience engine.
///
/// On desktop both engines belong to desktop_multi_window. On Android the
/// audience engine runs inside an `android.app.Presentation` on the external
/// display, and `MainActivity` relays this channel between the two engines.
abstract interface class PresentationPeerChannel {
  factory PresentationPeerChannel(String name) =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? _AndroidPeerChannel(name)
          : _DesktopPeerChannel(name);

  Future<void> setMethodCallHandler(
      Future<dynamic> Function(MethodCall call)? handler);

  Future<T?> invokeMethod<T>(String method, [Object? arguments]);
}

class _DesktopPeerChannel implements PresentationPeerChannel {
  _DesktopPeerChannel(String name) : _channel = WindowMethodChannel(name);

  final WindowMethodChannel _channel;

  @override
  Future<void> setMethodCallHandler(
          Future<dynamic> Function(MethodCall call)? handler) =>
      _channel.setMethodCallHandler(handler);

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) =>
      _channel.invokeMethod<T>(method, arguments);
}

class _AndroidPeerChannel implements PresentationPeerChannel {
  _AndroidPeerChannel(String name) : _channel = MethodChannel(name);

  final MethodChannel _channel;

  @override
  Future<void> setMethodCallHandler(
      Future<dynamic> Function(MethodCall call)? handler) async {
    _channel.setMethodCallHandler(handler);
  }

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) =>
      _channel.invokeMethod<T>(method, arguments);
}
