import 'dart:convert';
import '../../models/pptx_models.dart';
import '../domain/presentation_document.dart';
import '../domain/animation_cue.dart';
import 'native_codec.dart';

class PresentationProjectCodec {
  static const schemaVersion = 1;

  String encode(PresentationDocument document) => jsonEncode({
        'schemaVersion': schemaVersion,
        'source': encodeNative(document.source),
        'slides': [
          for (final slide in document.slides)
            {
              'id': slide.id,
              'source': encodeNative(slide.source),
              'notes': slide.notes,
              'animations': slide.animations.map((a) => a.toJson()).toList(),
              'layers': [
                for (final layer in slide.layers)
                  {...layer.describe(), 'content': encodeNative(layer.content)},
              ],
            },
        ],
      });

  PresentationDocument decode(String text) {
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      if (data['schemaVersion'] != schemaVersion) {
        throw const FormatException('Versão de projeto não suportada.');
      }
      final source = decodeNative(data['source']) as PresentationData;
      if (!source.slideWidthEmu.isFinite ||
          source.slideWidthEmu <= 0 ||
          !source.slideHeightEmu.isFinite ||
          source.slideHeightEmu <= 0) {
        throw const FormatException('Dimensões inválidas.');
      }
      final ids = <String>{};
      String id(Object? value) {
        if (value is! String || value.isEmpty || !ids.add(value)) {
          throw const FormatException('ID vazio ou duplicado.');
        }
        return value;
      }

      double number(
        Map<String, dynamic> m,
        String key, {
        double? min,
        double? max,
      }) {
        final v = m[key];
        if (v is! num ||
            !v.isFinite ||
            (min != null && v < min) ||
            (max != null && v > max)) {
          throw FormatException('Valor inválido: $key');
        }
        return v.toDouble();
      }

      final document = PresentationDocument(
        source: source,
        slides: [
          for (final raw in data['slides'] as List)
            PresentationSlide(
              id: id(raw['id']),
              source: decodeNative(raw['source']) as SlideData,
              notes: raw['notes'] as String,
              animations: [
                for (final cue in raw['animations'] as List? ?? [])
                  AnimationCue.fromJson(cue as Map<String, dynamic>),
              ],
              layers: [
                for (final item in raw['layers'] as List)
                  PresentationLayer(
                    id: id(item['id']),
                    content: decodeNative(item['content']) as SlideElement,
                    x: number(item, 'x'),
                    y: number(item, 'y'),
                    width: number(item, 'width', min: 0),
                    height: number(item, 'height', min: 0),
                    rotation: number(item, 'rotation'),
                    opacity: number(item, 'opacity', min: 0, max: 1),
                    visible: item['visible'] as bool,
                    locked: item['locked'] as bool,
                    nativeSourceSlideIndex:
                        item['nativeSourceSlideIndex'] as int?,
                  ),
              ],
            ),
        ],
      );
      for (final slide in document.slides) {
        final layerIds = slide.layers.map((e) => e.id).toSet();
        for (final layer in slide.layers) {
          final sourceIndex = layer.nativeSourceSlideIndex;
          if (sourceIndex != null &&
              (sourceIndex < 0 || sourceIndex >= source.slides.length)) {
            throw const FormatException('Origem nativa de camada inválida.');
          }
        }
        for (final cue in slide.animations) {
          id(cue.id);
          if (!layerIds.contains(cue.elementId)) {
            throw const FormatException('Animação referencia camada ausente.');
          }
        }
      }
      return document;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Estrutura do projeto inválida.');
    }
  }
}
