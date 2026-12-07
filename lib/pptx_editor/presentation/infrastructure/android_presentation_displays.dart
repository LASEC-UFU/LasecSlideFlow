import 'dart:convert';

import 'package:flutter/services.dart';

/// An external display Android offers for presentations (HDMI, USB-C,
/// Miracast/Chromecast mirroring that exposes a second display).
class AndroidPresentationDisplay {
  const AndroidPresentationDisplay({
    required this.id,
    required this.name,
    required this.width,
    required this.height,
  });

  final String id;
  final String name;
  final int width;
  final int height;

  String get label => '$name · $width × $height';
}

/// Controls the audience engine that `MainActivity` shows on an external
/// display through the Android Presentation API.
class AndroidPresentationDisplays {
  const AndroidPresentationDisplays._();

  static const _channel = MethodChannel('lasec.slideflow/displays');

  static Future<List<AndroidPresentationDisplay>> list() async {
    final raw = await _channel.invokeListMethod<Object?>('list') ?? const [];
    return [
      for (final item in raw)
        if (item is Map &&
            item['id'] is String &&
            item['width'] is int &&
            item['height'] is int)
          AndroidPresentationDisplay(
            id: item['id'] as String,
            name: item['name'] is String && (item['name'] as String).isNotEmpty
                ? item['name'] as String
                : 'Tela externa',
            width: item['width'] as int,
            height: item['height'] as int,
          ),
    ];
  }

  /// Starts the audience engine on [displayId]. Its Dart entry point is
  /// `publicPresentationMain` and it receives [arguments] as JSON.
  static Future<void> open({
    required String displayId,
    required Map<String, Object?> arguments,
  }) =>
      _channel.invokeMethod<void>('open', {
        'displayId': displayId,
        'arguments': jsonEncode(arguments),
      });

  static Future<void> close() => _channel.invokeMethod<void>('close');
}
