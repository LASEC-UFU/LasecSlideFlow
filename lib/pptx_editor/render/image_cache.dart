import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

/// Cache de imagens decodificadas para pintura direta no canvas.
///
/// Decodifica de forma assíncrona e notifica os ouvintes quando a imagem
/// fica pronta (os painters usam este objeto como `repaint`).
class PptxImageCache extends ChangeNotifier {
  PptxImageCache._();
  static final PptxImageCache instance = PptxImageCache._();

  final Map<_Key, ui.Image?> _images = {};
  final Set<_Key> _pending = {};

  /// Retorna a imagem pronta ou `null` (e agenda a decodificação).
  ui.Image? get(Uint8List bytes, {Color? transparentColor}) {
    final key = _Key(bytes, transparentColor);
    if (_images.containsKey(key)) return _images[key];
    if (_pending.add(key)) {
      unawaited(_decode(key));
    }
    return null;
  }

  /// Aguarda todas as decodificações pendentes (útil em testes/exportação).
  Future<void> settle() async {
    for (var i = 0; i < 200 && _pending.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> _decode(_Key key) async {
    ui.Image? result;
    try {
      var bytes = key.bytes;
      if (key.transparentColor != null) {
        bytes = _makeTransparent(bytes, key.transparentColor!) ?? bytes;
      }
      result = await _decodeUi(bytes);
      if (result == null) {
        // Formatos que o mecanismo não decodifica (TIFF, alguns BMP…).
        final decoded = img.decodeImage(key.bytes);
        if (decoded != null) {
          result = await _decodeUi(Uint8List.fromList(img.encodePng(decoded)));
        }
      }
    } catch (_) {
      result = null;
    }
    _images[key] = result;
    _pending.remove(key);
    notifyListeners();
  }

  static Future<ui.Image?> _decodeUi(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      return null;
    }
  }

  static Uint8List? _makeTransparent(Uint8List bytes, Color color) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final rgba = decoded.convert(numChannels: 4);
    final tr = (color.r * 255).round();
    final tg = (color.g * 255).round();
    final tb = (color.b * 255).round();
    for (final p in rgba) {
      if ((p.r - tr).abs() <= 2 &&
          (p.g - tg).abs() <= 2 &&
          (p.b - tb).abs() <= 2) {
        p.a = 0;
      }
    }
    return Uint8List.fromList(img.encodePng(rgba));
  }
}

class _Key {
  final Uint8List bytes;
  final Color? transparentColor;
  final int _hash;
  _Key(this.bytes, this.transparentColor)
      : _hash = Object.hash(_contentHash(bytes), transparentColor);

  static int _contentHash(Uint8List b) {
    var h = b.length;
    final step = b.length > 4096 ? b.length ~/ 2048 : 1;
    for (var i = 0; i < b.length; i += step) {
      h = 0x1fffffff & (h * 31 + b[i]);
    }
    return h;
  }

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other._hash == _hash &&
      other.transparentColor == transparentColor &&
      (identical(other.bytes, bytes) || listEquals(other.bytes, bytes));

  @override
  int get hashCode => _hash;
}
