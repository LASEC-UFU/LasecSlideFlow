import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import '../models/pptx_models.dart';
import 'chart_parser.dart';
import 'ooxml_helpers.dart';
import '../presentation/infrastructure/pptx_metadata_part.dart';
import '../presentation/infrastructure/dashboard_package.dart';

/// Transformação de um elemento (EMU).
typedef _Xfrm = ({
  double x,
  double y,
  double cx,
  double cy,
  double? rot,
  bool flipH,
  bool flipV,
});

/// Estilos de formatação do tema (a:fmtScheme).
class _ThemeStyles {
  final List<XmlElement> fills;
  final List<XmlElement> lines;
  final List<XmlElement> effects;
  final List<XmlElement> bgFills;
  const _ThemeStyles({
    this.fills = const [],
    this.lines = const [],
    this.effects = const [],
    this.bgFills = const [],
  });
}

/// Camada de estilo de texto: uma lista de estilos (lstStyle/txStyles) ou
/// um ajuste direto de run (p:style/a:fontRef, estilo de tabela).
class _StyleLayer {
  final XmlElement? lstStyle;
  final RunProperties Function(RunProperties base)? runOverride;
  const _StyleLayer.list(this.lstStyle) : runOverride = null;
  const _StyleLayer.run(this.runOverride) : lstStyle = null;
}

class _ResolvedTextDefaults {
  final Map<int, ParagraphProperties> paragraphByLevel;
  final Map<int, RunProperties> runByLevel;
  const _ResolvedTextDefaults({
    required this.paragraphByLevel,
    required this.runByLevel,
  });
}

/// Contexto de uma parte (slide, layout, master, desenho de SmartArt).
class _PartCtx {
  final ColorResolver cr;
  final Map<String, String> rels;
  final String partPath;

  /// Árvores de placeholders para herança (somente ao processar slides).
  final XmlElement? layoutSpTree;
  final XmlElement? masterSpTree;
  final XmlElement? masterTxStyles;
  final int slideNumber;
  final bool inheritPlaceholders;

  const _PartCtx({
    required this.cr,
    required this.rels,
    required this.partPath,
    this.layoutSpTree,
    this.masterSpTree,
    this.masterTxStyles,
    this.slideNumber = 1,
    this.inheritPlaceholders = false,
  });

  _PartCtx withRels(Map<String, String> rels, String partPath) => _PartCtx(
        cr: cr,
        rels: rels,
        partPath: partPath,
        layoutSpTree: layoutSpTree,
        masterSpTree: masterSpTree,
        masterTxStyles: masterTxStyles,
        slideNumber: slideNumber,
        inheritPlaceholders: false,
      );
}

/// Analisa um arquivo .pptx (bytes) e retorna [PresentationData].
class PptxParser {
  final List<String> _warnings = [];
  List<String> get warnings => List.unmodifiable(_warnings);

  /// Partes do pacote, descompactadas sob demanda. Descompactar o ZIP inteiro
  /// de uma vez (vídeos, áudios, mídias não referenciadas) estoura a memória
  /// em aparelhos Android com PPTX grandes.
  final _LazyZipParts _files = _LazyZipParts();
  final Map<String, XmlDocument?> _xmlCache = {};
  final Map<String, Map<String, String>> _relsCache = {};
  final Map<String, Map<String, String>> _externalHyperlinkCache = {};

  _ThemeStyles _themeStyles = const _ThemeStyles();
  OOXMLTheme _theme = OOXMLTheme.defaultTheme;
  XmlElement? _defaultTextStyle;
  final Map<String, XmlElement> _tableStyles = {};
  String? _defaultTableStyleId;

  // ── Pacote ────────────────────────────────────────────────────────────────

  Map<String, String> _rels(String parentPath) {
    final cached = _relsCache[parentPath];
    if (cached != null) return cached;
    final dir = parentPath.contains('/')
        ? parentPath.substring(0, parentPath.lastIndexOf('/'))
        : '';
    final name = parentPath.contains('/')
        ? parentPath.substring(parentPath.lastIndexOf('/') + 1)
        : parentPath;
    final relsPath = dir.isEmpty ? '_rels/$name.rels' : '$dir/_rels/$name.rels';
    final bytes = _files[relsPath];
    final result = <String, String>{};
    if (bytes != null) {
      try {
        final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
        for (final rel in doc.rootElement.children_('Relationship')) {
          if (rel.attr('TargetMode') == 'External') continue;
          final id = rel.attr('Id') ?? '';
          var target = rel.attr('Target') ?? '';
          if (target.startsWith('/')) {
            target = target.substring(1);
          } else {
            target = _resolveRelative(dir, target);
          }
          result[id] = target;
        }
      } catch (_) {
        _warnings.add('Relacionamentos inválidos: $relsPath');
      }
    }
    _relsCache[parentPath] = result;
    return result;
  }

  Map<String, String> _externalHyperlinks(String parentPath) {
    final cached = _externalHyperlinkCache[parentPath];
    if (cached != null) return cached;
    final slash = parentPath.lastIndexOf('/');
    final dir = slash < 0 ? '' : parentPath.substring(0, slash);
    final name = slash < 0 ? parentPath : parentPath.substring(slash + 1);
    final relsPath = dir.isEmpty ? '_rels/$name.rels' : '$dir/_rels/$name.rels';
    final bytes = _files[relsPath];
    final result = <String, String>{};
    if (bytes != null) {
      try {
        final xml = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
        for (final relation in xml.rootElement.children_('Relationship')) {
          if (relation.attr('TargetMode') == 'External' &&
              (relation.attr('Type') ?? '').endsWith('/hyperlink')) {
            final id = relation.attr('Id');
            final target = relation.attr('Target');
            if (id != null && target != null) result[id] = target;
          }
        }
      } catch (_) {
        _warnings.add('Relacionamentos inválidos: $relsPath');
      }
    }
    _externalHyperlinkCache[parentPath] = result;
    return result;
  }

  String _resolveRelative(String base, String rel) {
    final parts = (base.isEmpty ? rel : '$base/$rel').split('/');
    final result = <String>[];
    for (final p in parts) {
      if (p == '..') {
        if (result.isNotEmpty) result.removeLast();
      } else if (p != '.' && p.isNotEmpty) {
        result.add(p);
      }
    }
    return result.join('/');
  }

  XmlDocument? _parseXml(String path) {
    if (_xmlCache.containsKey(path)) return _xmlCache[path];
    final b = _files[path];
    XmlDocument? doc;
    if (b == null) {
      _warnings.add('Parte XML ausente: $path');
    } else {
      try {
        doc = XmlDocument.parse(utf8.decode(b, allowMalformed: true));
      } catch (_) {
        _warnings.add('XML inválido: $path');
      }
    }
    _xmlCache[path] = doc;
    return doc;
  }

  ({Uint8List bytes, String? mime})? _blip(
    Map<String, String> rels,
    String rId,
  ) {
    final path = rels[rId];
    if (path == null) return null;
    final bytes = _files[path];
    if (bytes == null) {
      _warnings.add('Imagem ausente: $path');
      return null;
    }
    final mime = _detectImageMimeType(path, bytes);
    if (mime == 'image/svg+xml') {
      return (bytes: _normalizeSvgBytes(bytes), mime: mime);
    }
    return (bytes: bytes, mime: mime);
  }

  BlipResolver _blipResolver(Map<String, String> rels) =>
      (rId) => _blip(rels, rId);

  // ── Ponto de entrada ───────────────────────────────────────────────────────

  /// Lê o arquivo inteiro de uma vez.
  PresentationData parse(Uint8List pptxBytes) {
    final count = open(pptxBytes);
    for (var i = 0; i < count; i++) {
      parseSlideAt(i);
    }
    return snapshot(complete: true);
  }

  // ── Abertura progressiva ─────────────────────────────────────────────────
  // [open] lê só a estrutura (tamanho, tema, fontes, lista de slides) e é
  // rápido; cada slide é desenhado depois com [parseSlideAt], na ordem que a
  // interface preferir; [snapshot] monta o documento com o que já está pronto.

  double _slideWidthEmu = 9144000;
  double _slideHeightEmu = 6858000;
  List<EmbeddedFontFace> _embeddedFonts = const [];
  PptxMetadataPart? _metadataPart;
  String? _metadataError;
  Map<String, Uint8List> _lazecResources = const {};
  final List<({String? path, String? persistentId})> _slideRefs = [];
  final Map<int, SlideData> _parsedSlides = {};
  final Set<int> _failedSlides = {};

  int get slideCount => _slideRefs.length;
  bool isSlideReady(int index) =>
      _parsedSlides.containsKey(index) || _failedSlides.contains(index);

  /// Desenha o slide [index] (uma vez); falhas viram avisos.
  void parseSlideAt(int index) {
    if (isSlideReady(index)) return;
    final ref = _slideRefs[index];
    final path = ref.path;
    if (path == null) {
      _failedSlides.add(index);
      return;
    }
    try {
      final slide = _parseSlide(index, path);
      if (slide == null) {
        _failedSlides.add(index);
      } else {
        _parsedSlides[index] = slide.copyWith(persistentId: ref.persistentId);
      }
    } catch (e) {
      _failedSlides.add(index);
      _warnings.add('Slide ${index + 1}: falha ao interpretar ($e).');
    } finally {
      _releaseSlideParts();
    }
  }

  /// Partes usadas por um único slide: depois de desenhá-lo, a árvore XML
  /// (bem maior que o arquivo) não é mais necessária. Layouts, masters, tema
  /// e mídias continuam em cache porque são compartilhados entre slides.
  static final _perSlidePart = RegExp(
      r'(^|/)(slides|notesSlides|charts|diagrams|embeddings)/',
      caseSensitive: false);

  void _releaseSlideParts() {
    bool perSlide(String path) =>
        _perSlidePart.hasMatch(path) && !path.contains('/media/');
    _xmlCache.removeWhere((path, _) => perSlide(path));
    _relsCache.removeWhere((path, _) => perSlide(path));
    _externalHyperlinkCache.removeWhere((path, _) => perSlide(path));
    _files.forgetWhere(perSlide);
  }

  /// O documento com os slides prontos. Incompleto, os que faltam aparecem
  /// em branco (mesmo ID), para a lista de slides já ter o tamanho final.
  PresentationData snapshot({required bool complete}) => PresentationData(
        slides: [
          for (var i = 0; i < _slideRefs.length; i++)
            if (_parsedSlides[i] case final slide?)
              slide
            else if (!complete)
              SlideData(index: i, elements: const [])
                  .copyWith(persistentId: _slideRefs[i].persistentId),
        ],
        slideWidthEmu: _slideWidthEmu,
        slideHeightEmu: _slideHeightEmu,
        theme: _theme,
        embeddedFonts: _embeddedFonts,
        lazecMetadata: _metadataPart?.toJson(),
        lazecMetadataError: _metadataError,
        lazecResources: _lazecResources,
      );

  /// Abre o pacote e lê só a estrutura; devolve o número de slides.
  int open(Uint8List pptxBytes) {
    _warnings.clear();
    _slideRefs.clear();
    _parsedSlides.clear();
    _failedSlides.clear();
    _files.clear();
    _xmlCache.clear();
    _relsCache.clear();
    _externalHyperlinkCache.clear();
    _tableStyles.clear();
    _defaultTableStyleId = null;

    _files.load(ZipDecoder().decodeBytes(pptxBytes));

    final rootRels = _rels('');
    final presentationPath = rootRels.values.firstWhere(
      (v) => v.endsWith('.xml') && v.contains('presentation'),
      orElse: () => 'ppt/presentation.xml',
    );

    final presDoc = _parseXml(presentationPath);
    if (presDoc == null) throw Exception('presentation.xml não encontrado');
    final presRoot = presDoc.rootElement;

    final sldSz = presRoot.child('sldSz') ?? presRoot.deep('sldSz');
    final slideWidthEmu =
        double.tryParse(sldSz?.attr('cx') ?? '9144000') ?? 9144000;
    final slideHeightEmu =
        double.tryParse(sldSz?.attr('cy') ?? '6858000') ?? 6858000;
    _defaultTextStyle = presRoot.child('defaultTextStyle');

    final presRels = _rels(presentationPath);
    PptxMetadataPart? metadataPart;
    String? metadataError;
    final lazecResources = <String, Uint8List>{};
    final presentationDirectory = presentationPath.contains('/')
        ? presentationPath.substring(0, presentationPath.lastIndexOf('/'))
        : '';
    final presentationName = presentationPath.contains('/')
        ? presentationPath.substring(presentationPath.lastIndexOf('/') + 1)
        : presentationPath;
    final presentationRelsPath = presentationDirectory.isEmpty
        ? '_rels/$presentationName.rels'
        : '$presentationDirectory/_rels/$presentationName.rels';
    final presentationRelsXml = _parseXml(presentationRelsPath);
    if (presentationRelsXml != null) {
      final customXmlRelations = presentationRelsXml.rootElement.children
          .whereType<XmlElement>()
          .where((element) =>
              element.name.local == 'Relationship' &&
              element.getAttribute('Type') ==
                  PptxMetadataPart.customXmlRelationshipType);
      for (final relation in customXmlRelations) {
        final target = relation.getAttribute('Target');
        if (target == null || target.isEmpty) continue;
        final customXmlPath = target.startsWith('/')
            ? target.substring(1)
            : _resolveRelative(presentationDirectory, target);
        final bytes = _files[customXmlPath];
        if (bytes == null) continue;
        XmlElement root;
        try {
          root = XmlDocument.parse(utf8.decode(bytes)).rootElement;
        } catch (_) {
          // A malformed unrelated customer-data part belongs to its producer.
          continue;
        }
        if (root.name.namespaceUri == PptxMetadataPart.metadataNamespace &&
            root.name.local == PptxMetadataPart.customXmlMetadataRoot) {
          try {
            if (metadataPart != null) {
              throw const FormatException(
                  'Duplicate Lazec metadata custom XML parts.');
            }
            metadataPart =
                PptxMetadataPart.decodeCustomXml(Uint8List.fromList(bytes));
          } catch (e) {
            metadataError = 'Parte custom XML Lazec invÃ¡lida.';
            _warnings.add('Falha ao validar $customXmlPath ($e).');
          }
        } else if (root.name.namespaceUri ==
                PptxMetadataPart.dashboardNamespace &&
            root.name.local == PptxMetadataPart.customXmlDashboardRoot) {
          try {
            final (packageId, hash, packageBytes) =
                PptxMetadataPart.decodeDashboardCustomXml(
                    Uint8List.fromList(bytes));
            if (sha256.convert(packageBytes).toString() != hash ||
                DashboardPackage.decode(packageBytes).packageId != packageId) {
              throw const FormatException(
                  'Dashboard custom XML identity or hash is invalid.');
            }
            if (lazecResources.containsKey(hash)) {
              throw const FormatException(
                  'Duplicate dashboard package custom XML parts.');
            }
            lazecResources[hash] = packageBytes;
          } catch (e) {
            metadataError = 'Parte custom XML Lazec invÃ¡lida.';
            _warnings.add('Falha ao validar $customXmlPath ($e).');
          }
        }
      }
    }
    final metadataTarget = presentationRelsXml == null
        ? null
        : PptxMetadataPart.relationshipTarget(presentationRelsXml);
    if (metadataTarget != null && metadataPart == null) {
      final metadataPath = metadataTarget.startsWith('/')
          ? metadataTarget.substring(1)
          : _resolveRelative(presentationDirectory, metadataTarget);
      final metadataBytes = _files[metadataPath];
      if (metadataBytes != null) {
        try {
          metadataPart = PptxMetadataPart.decode(metadataBytes);
        } catch (e) {
          metadataError = 'Parte de metadata Lazec inválida.';
          _warnings
              .add('Metadata Lazec invÃ¡lida; IDs nativos serÃ£o usados ($e).');
        }
        final metadataRelsPath = _relationshipPartPath(metadataPath);
        final metadataRels = _parseXml(metadataRelsPath);
        if (metadataRels != null) {
          for (final relation in metadataRels.rootElement.children
              .whereType<XmlElement>()
              .where((element) =>
                  element.name.local == 'Relationship' &&
                  element.getAttribute('Type') ==
                      PptxMetadataPart.dashboardRelationshipType)) {
            final target = relation.getAttribute('Target');
            if (target == null || target.isEmpty) {
              metadataError = 'Relationship de dashboard sem destino.';
              continue;
            }
            final resourceDirectory = metadataPath.contains('/')
                ? metadataPath.substring(0, metadataPath.lastIndexOf('/'))
                : '';
            final resourcePath = target.startsWith('/')
                ? target.substring(1)
                : _resolveRelative(resourceDirectory, target);
            final fileName =
                resourcePath.substring(resourcePath.lastIndexOf('/') + 1);
            final hash = fileName.endsWith(PptxMetadataPart.dashboardPartSuffix)
                ? fileName.substring(
                    0,
                    fileName.length -
                        PptxMetadataPart.dashboardPartSuffix.length,
                  )
                : '';
            final bytes = _files[resourcePath];
            if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) || bytes == null) {
              metadataError = 'Parte de dashboard invÃ¡lida ou ausente.';
              _warnings.add('Parte de dashboard invÃ¡lida: $resourcePath.');
              continue;
            }
            if (sha256.convert(bytes).toString() != hash) {
              metadataError = 'Hash da parte de dashboard invÃ¡lido.';
              _warnings.add('Hash incorreto para o dashboard $hash.');
              continue;
            }
            try {
              DashboardPackage.decode(bytes);
              lazecResources[hash] = bytes;
            } catch (e) {
              metadataError = 'Pacote de dashboard invÃ¡lido.';
              _warnings.add('Pacote de dashboard invÃ¡lido ($hash): $e.');
            }
          }
        }
      } else {
        metadataError = 'Parte de metadata Lazec ausente.';
        _warnings.add('Parte de metadata Lazec ausente: $metadataPath.');
      }
    }
    if (metadataPart != null) {
      for (final activity in metadataPart.store.activities
          .where((item) => item.type == 'dashboard')) {
        final hash = activity.data['sha256'];
        final packageId = activity.data['packageId'];
        final bytes = hash is String ? lazecResources[hash] : null;
        if (bytes == null || packageId is! String) {
          metadataError = 'Atividade de dashboard sem pacote relacionado.';
          _warnings
              .add('Atividade ${activity.id}: pacote de dashboard ausente.');
          continue;
        }
        try {
          if (DashboardPackage.decode(bytes).packageId != packageId) {
            metadataError = 'ID do pacote diverge da atividade.';
            _warnings.add('Atividade ${activity.id}: packageId divergente.');
          }
        } catch (_) {
          metadataError = 'Atividade de dashboard invÃ¡lida.';
        }
      }
    }
    // O tema "da apresentação" é o do primeiro master.
    final firstMaster = presRels.values.firstWhere(
      (v) => v.contains('slideMaster'),
      orElse: () => '',
    );
    var themePath = '';
    if (firstMaster.isNotEmpty) {
      themePath = _rels(firstMaster).values.firstWhere(
            (v) => v.contains('theme'),
            orElse: () => '',
          );
    }
    if (themePath.isEmpty) {
      themePath = presRels.values.firstWhere(
        (v) => v.contains('theme'),
        orElse: () => '',
      );
    }
    _loadTheme(themePath);
    final embeddedFonts = _parseEmbeddedFonts(
      presRoot,
      presentationRels: presRels,
    );

    final tableStylesPath = presRels.values.firstWhere(
      (v) => v.contains('tableStyles'),
      orElse: () => '',
    );
    if (tableStylesPath.isNotEmpty) {
      final ts = _parseXml(tableStylesPath)?.rootElement;
      if (ts != null) {
        _defaultTableStyleId = ts.attr('def');
        for (final s in ts.children_('tblStyle')) {
          final id = s.attr('styleId');
          if (id != null) _tableStyles[id] = s;
        }
      }
    }

    final sldIdLst = presRoot.child('sldIdLst') ?? presRoot.deep('sldIdLst');
    final slideIds = sldIdLst?.children_('sldId').toList() ?? [];

    for (var i = 0; i < slideIds.length; i++) {
      final actualRid = _extractRid(slideIds[i]);
      final slidePath = actualRid == null ? null : presRels[actualRid];
      if (actualRid == null) {
        _warnings.add('Slide ${i + 1}: relacionamento ausente.');
      } else if (slidePath == null) {
        _warnings.add('Slide ${i + 1}: destino de $actualRid ausente.');
      }
      final nativeId = int.tryParse(slideIds[i].attr('id') ?? '');
      final persistentId = nativeId == null
          ? null
          : metadataPart?.slideIds[nativeId] ?? 'pptx-$nativeId';
      _slideRefs.add((path: slidePath, persistentId: persistentId));
    }

    _slideWidthEmu = slideWidthEmu;
    _slideHeightEmu = slideHeightEmu;
    _embeddedFonts = embeddedFonts;
    _metadataPart = metadataPart;
    _metadataError = metadataError;
    _lazecResources = Map.unmodifiable(lazecResources);
    return _slideRefs.length;
  }

  String _relationshipPartPath(String partPath) {
    final directory = partPath.contains('/')
        ? partPath.substring(0, partPath.lastIndexOf('/'))
        : '';
    final name = partPath.contains('/')
        ? partPath.substring(partPath.lastIndexOf('/') + 1)
        : partPath;
    return directory.isEmpty
        ? '_rels/$name.rels'
        : '$directory/_rels/$name.rels';
  }

  // ── Tema ──────────────────────────────────────────────────────────────────

  void _loadTheme(String path) {
    _theme = OOXMLTheme.defaultTheme;
    _themeStyles = const _ThemeStyles();
    if (path.isEmpty) return;
    final doc = _parseXml(path);
    if (doc == null) return;
    _theme = _themeFrom(doc.rootElement);
    final fmt = doc.rootElement.deep('fmtScheme');
    if (fmt != null) {
      List<XmlElement> list(String tag) =>
          fmt.child(tag)?.elementChildren.toList() ?? const [];
      _themeStyles = _ThemeStyles(
        fills: list('fillStyleLst'),
        lines: list('lnStyleLst'),
        effects: list('effectStyleLst'),
        bgFills: list('bgFillStyleLst'),
      );
    }
  }

  OOXMLTheme _themeFrom(XmlElement root) {
    final colorScheme = <String, Color>{};
    final clrScheme = root.deep('clrScheme');
    if (clrScheme != null) {
      for (final el in clrScheme.elementChildren) {
        Color? c;
        final srgb = el.child('srgbClr');
        if (srgb != null) c = ColorResolver.hexToColor(srgb.attr('val'));
        final sys = el.child('sysClr');
        if (sys != null) c = ColorResolver.hexToColor(sys.attr('lastClr'));
        if (c != null) colorScheme[el.localName] = c;
      }
    }
    final defaults = OOXMLTheme.defaultTheme.colorScheme;
    for (final e in defaults.entries) {
      colorScheme.putIfAbsent(e.key, () => e.value);
    }
    final fontScheme = root.deep('fontScheme');
    String font(String which, String script, String fallback) {
      final f = fontScheme?.child(which)?.child(script)?.attr('typeface');
      return (f == null || f.isEmpty) ? fallback : f;
    }

    return OOXMLTheme(
      colorScheme: colorScheme,
      majorFontLatin: font('majorFont', 'latin', 'Calibri Light'),
      minorFontLatin: font('minorFont', 'latin', 'Calibri'),
      majorFontEa: font('majorFont', 'ea', ''),
      minorFontEa: font('minorFont', 'ea', ''),
    );
  }

  List<EmbeddedFontFace> _parseEmbeddedFonts(
    XmlElement presentationRoot, {
    required Map<String, String> presentationRels,
  }) {
    final faces = <EmbeddedFontFace>[];
    final dedup = <String>{};

    void collectFrom(XmlElement root, Map<String, String> rels) {
      final embeddedFontLst = root.deep('embeddedFontLst');
      if (embeddedFontLst == null) return;

      for (final embedded in embeddedFontLst.children_('embeddedFont')) {
        final family = embedded.child('font')?.attr('typeface')?.trim() ?? '';
        if (family.isEmpty) continue;

        final sharedKey = _extractFontKey(embedded);
        const variants = [
          ('regular', false, false),
          ('embedRegular', false, false),
          ('bold', true, false),
          ('embedBold', true, false),
          ('italic', false, true),
          ('embedItalic', false, true),
          ('boldItalic', true, true),
          ('embedBoldItalic', true, true),
        ];

        for (final (tag, bold, italic) in variants) {
          final variant = embedded.child(tag);
          if (variant == null) continue;
          final rid = _extractRid(variant);
          if (rid == null) continue;
          final target = rels[rid];
          if (target == null || target.isEmpty) continue;
          final raw = _files[target];
          if (raw == null || raw.isEmpty) continue;
          final key = _extractFontKey(variant) ?? sharedKey;
          final decoded =
              _decodeEmbeddedFontPart(raw, target: target, key: key);
          final dedupKey =
              '${family.toLowerCase()}|${bold ? 1 : 0}|${italic ? 1 : 0}|$target';
          if (!dedup.add(dedupKey)) continue;
          faces.add(
            EmbeddedFontFace(
              family: family,
              bold: bold,
              italic: italic,
              bytes: decoded,
            ),
          );
        }
      }
    }

    collectFrom(presentationRoot, presentationRels);
    final fontTablePath = presentationRels.values.firstWhere(
      (v) => v.contains('fontTable'),
      orElse: () => '',
    );
    if (fontTablePath.isNotEmpty) {
      final fontTableDoc = _parseXml(fontTablePath);
      if (fontTableDoc != null) {
        collectFrom(fontTableDoc.rootElement, _rels(fontTablePath));
      }
    }
    return faces;
  }

  String? _extractRid(XmlElement element) {
    return element.attributes
        .where(
          (a) =>
              a.localName == 'id' &&
              (a.name.prefix == 'r' ||
                  (a.namespaceUri?.contains('relationships') ?? false)),
        )
        .map((a) => a.value)
        .firstOrNull;
  }

  String? _attrRel(XmlElement element, String local) => element.attributes
      .where((a) => a.localName == local)
      .map((a) => a.value)
      .firstOrNull;

  String? _extractFontKey(XmlElement element) {
    final direct = element.attr('fontKey') ?? element.attr('key');
    if (direct != null && direct.trim().isNotEmpty) return direct.trim();
    final keyChild = element.child('fontKey');
    final keyVal = keyChild?.attr('val') ?? keyChild?.attr('fontKey');
    if (keyVal != null && keyVal.trim().isNotEmpty) return keyVal.trim();
    return null;
  }

  Uint8List _decodeEmbeddedFontPart(
    Uint8List bytes, {
    required String target,
    required String? key,
  }) {
    if (!target.toLowerCase().endsWith('.odttf') &&
        !target.toLowerCase().endsWith('.fntdata')) {
      return bytes;
    }
    final guid = _guidToBytes(key);
    if (guid == null) return bytes;
    final result = Uint8List.fromList(bytes);
    final reversed = guid.reversed.toList(growable: false);
    final limit = result.length < 32 ? result.length : 32;
    for (var i = 0; i < limit; i++) {
      result[i] = result[i] ^ reversed[i % 16];
    }
    return result;
  }

  List<int>? _guidToBytes(String? key) {
    if (key == null || key.isEmpty) return null;
    final clean = key.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    if (clean.length != 32) return null;
    final bytes = <int>[];
    for (var i = 0; i < 32; i += 2) {
      final value = int.tryParse(clean.substring(i, i + 2), radix: 16);
      if (value == null) return null;
      bytes.add(value);
    }
    return bytes;
  }

  // ── Slide ─────────────────────────────────────────────────────────────────

  Map<String, String>? _clrMapOf(XmlElement? el) {
    if (el == null) return null;
    final map = <String, String>{};
    for (final a in el.attributes) {
      map[a.localName] = a.value;
    }
    return map.isEmpty ? null : map;
  }

  SlideData? _parseSlide(int index, String slidePath) {
    final doc = _parseXml(slidePath);
    if (doc == null) return null;
    final slideRoot = doc.rootElement;
    final slideRels = _rels(slidePath);

    final layoutPath = slideRels.values.firstWhere(
      (v) => v.contains('slideLayout'),
      orElse: () => '',
    );
    final layoutDoc = layoutPath.isNotEmpty ? _parseXml(layoutPath) : null;
    final layoutRels =
        layoutPath.isNotEmpty ? _rels(layoutPath) : <String, String>{};

    var masterPath = '';
    if (layoutPath.isNotEmpty) {
      masterPath = layoutRels.values.firstWhere(
        (v) => v.contains('slideMaster'),
        orElse: () => '',
      );
    }
    final masterDoc = masterPath.isNotEmpty ? _parseXml(masterPath) : null;
    final masterRels =
        masterPath.isNotEmpty ? _rels(masterPath) : <String, String>{};

    // Tema do master (apresentações com vários masters/temas).
    if (masterPath.isNotEmpty) {
      final tp = masterRels.values.firstWhere(
        (v) => v.contains('theme'),
        orElse: () => '',
      );
      if (tp.isNotEmpty) _loadTheme(tp);
    }

    // Mapa de cores efetivo: master → layout (override) → slide (override).
    var clrMap = _clrMapOf(masterDoc?.rootElement.child('clrMap')) ??
        ColorResolver.defaultClrMap;
    for (final root in [layoutDoc?.rootElement, slideRoot]) {
      final ovr = root?.child('clrMapOvr')?.child('overrideClrMapping');
      final m = _clrMapOf(ovr);
      if (m != null) clrMap = m;
    }
    final cr = ColorResolver(_theme, clrMap: clrMap);

    final masterSpTree = masterDoc?.rootElement.deep('spTree');
    final layoutSpTree = layoutDoc?.rootElement.deep('spTree');
    final masterTxStyles = masterDoc?.rootElement.child('txStyles');

    // ── Fundo ──────────────────────────────────────────────────────────────
    final background = _parseBackground([
      (slideRoot, slideRels),
      if (layoutDoc != null) (layoutDoc.rootElement, layoutRels),
      if (masterDoc != null) (masterDoc.rootElement, masterRels),
    ], cr);

    // showMasterSp: o slide e o layout podem ocultar as formas do master.
    final slideShowsMaster = slideRoot.attr('showMasterSp') != '0';
    final layoutShowsMaster =
        layoutDoc?.rootElement.attr('showMasterSp') != '0';

    final masterElements = <SlideElement>[];
    if (masterSpTree != null && slideShowsMaster && layoutShowsMaster) {
      final ctx = _PartCtx(
        cr: cr,
        rels: masterRels,
        partPath: masterPath,
        slideNumber: index + 1,
      );
      var z = 0;
      for (final child in masterSpTree.elementChildren) {
        if (_isPlaceholder(child)) continue;
        final els = _parseSpTreeChild(child, z, ctx);
        masterElements.addAll(els);
        z += els.length;
      }
    }

    final layoutElements = <SlideElement>[];
    if (layoutSpTree != null && slideShowsMaster) {
      final ctx = _PartCtx(
        cr: cr,
        rels: layoutRels,
        partPath: layoutPath,
        slideNumber: index + 1,
      );
      var z = 1000;
      for (final child in layoutSpTree.elementChildren) {
        if (_isPlaceholder(child)) continue;
        final els = _parseSpTreeChild(child, z, ctx);
        layoutElements.addAll(els);
        z += els.length;
      }
    }

    final slideCtx = _PartCtx(
      cr: cr,
      rels: slideRels,
      partPath: slidePath,
      layoutSpTree: layoutSpTree,
      masterSpTree: masterSpTree,
      masterTxStyles: masterTxStyles,
      slideNumber: index + 1,
      inheritPlaceholders: true,
    );
    final spTree = slideRoot.deep('spTree');
    final slideElements = <SlideElement>[];
    var zOrder = 2000;
    if (spTree != null) {
      for (final child in spTree.elementChildren) {
        final els = _parseSpTreeChild(child, zOrder, slideCtx);
        slideElements.addAll(els);
        zOrder += els.length;
      }
    }

    final allElements = [
      ...masterElements.map(_zeroShapeId),
      ...layoutElements.map(_zeroShapeId),
      ...slideElements,
    ];

    final transition = slideRoot.deep('transition');
    var transitionMs = 500;
    var transitionType = 'none';
    var advanceOnClick = true;
    var advanceAfterMs = 0;
    if (transition != null) {
      final dur = transition.attr('dur');
      if (dur != null) {
        transitionMs = (int.tryParse(dur) ?? 500).clamp(0, 5000);
      }
      for (final child in transition.elementChildren) {
        if (const {'fade', 'wipe', 'push'}.contains(child.localName)) {
          transitionType = child.localName;
          break;
        }
      }
      advanceOnClick = transition.attr('advClick') != '0';
      advanceAfterMs = (int.tryParse(transition.attr('advTm') ?? '') ?? 0)
          .clamp(0, 86400000);
    }

    return SlideData(
      index: index,
      elements: allElements,
      background: background,
      animSteps: _parseTiming(slideRoot),
      nativeAnimations: _parseNativeAnimations(slideRoot),
      transitionMs: transitionMs,
      transitionType: transitionType,
      advanceOnClick: advanceOnClick,
      advanceAfterMs: advanceAfterMs,
      notes: _parseNotes(slideRels),
      hidden: slideRoot.attr('show') == '0',
    );
  }

  // ── Anotações ─────────────────────────────────────────────────────────────

  String? _parseNotes(Map<String, String> slideRels) {
    final notesPath = slideRels.values.firstWhere(
      (v) => v.contains('notesSlide'),
      orElse: () => '',
    );
    if (notesPath.isEmpty) return null;
    final doc = _parseXml(notesPath);
    if (doc == null) return null;
    final spTree = doc.rootElement.deep('cSld')?.deep('spTree');
    if (spTree == null) return null;

    final preferred = StringBuffer();
    final fallback = StringBuffer();

    void appendParagraphs(StringBuffer target, XmlElement txBody) {
      for (final p in txBody.children_('p')) {
        final line = p.elementChildren
            .where((e) => e.localName == 'r' || e.localName == 'fld')
            .map((r) => r.child('t')?.innerText ?? '')
            .join('');
        if (target.isNotEmpty) target.write('\n');
        target.write(line);
      }
    }

    for (final sp in spTree.children_('sp')) {
      final ph = sp.child('nvSpPr')?.child('nvPr')?.child('ph');
      final txBody = sp.child('txBody');
      if (txBody == null) continue;
      final idx = ph?.attr('idx');
      final type = ph?.attr('type');
      if (idx == '1' || type == 'body') {
        appendParagraphs(preferred, txBody);
      } else if (type != 'dt' &&
          type != 'ftr' &&
          type != 'sldNum' &&
          type != 'sldImg' &&
          type != 'hdr') {
        appendParagraphs(fallback, txBody);
      }
    }
    final result =
        (preferred.isNotEmpty ? preferred : fallback).toString().trimRight();
    return result.isEmpty ? null : result;
  }

  // ── Fundo ────────────────────────────────────────────────────────────────

  SlideBackground? _parseBackground(
    List<(XmlElement, Map<String, String>)> chain,
    ColorResolver cr,
  ) {
    for (final (source, rels) in chain) {
      final bg = source.child('cSld')?.child('bg') ?? source.child('bg');
      if (bg == null) continue;
      final bgPr = bg.child('bgPr');
      if (bgPr != null) {
        final fill = parseFill(bgPr, cr, blip: _blipResolver(rels));
        if (fill != null) return _backgroundFrom(fill);
      }
      final bgRef = bg.child('bgRef');
      if (bgRef != null) {
        final idx = int.tryParse(bgRef.attr('idx') ?? '0') ?? 0;
        final color = cr.resolveColorElement(bgRef);
        final fill = _themeFill(idx, cr.withPhColor(color), rels);
        if (fill != null) return _backgroundFrom(fill);
        if (color != null) return SlideBackground(fill: SolidFill(color));
      }
    }
    return null;
  }

  SlideBackground _backgroundFrom(ShapeFill fill) => SlideBackground(
        fill: fill,
        imageBytes: fill is ImageFill && !fill.tile && fill.crop == null
            ? fill.bytes
            : null,
      );

  /// Preenchimento do tema por índice (1..3 fillStyleLst, 1001+ bgFillStyleLst).
  ShapeFill? _themeFill(int idx, ColorResolver cr, Map<String, String> rels) {
    if (idx <= 0) return null;
    XmlElement? el;
    if (idx >= 1001) {
      final i = idx - 1001;
      if (i < _themeStyles.bgFills.length) el = _themeStyles.bgFills[i];
    } else {
      final i = idx - 1;
      if (i < _themeStyles.fills.length) el = _themeStyles.fills[i];
    }
    if (el == null) return null;
    return parseFillElement(el, cr, blip: _blipResolver(rels));
  }

  ShapeLine? _themeLine(int idx, ColorResolver cr) {
    if (idx <= 0 || idx > _themeStyles.lines.length) return null;
    return parseLine(_themeStyles.lines[idx - 1], cr);
  }

  ShapeEffects? _themeEffects(int idx, ColorResolver cr) {
    if (idx <= 0 || idx > _themeStyles.effects.length) return null;
    return parseEffects(_themeStyles.effects[idx - 1].child('effectLst'), cr);
  }

  // ── Despacho de elementos ─────────────────────────────────────────────────

  List<SlideElement> _parseSpTreeChild(
    XmlElement el,
    int zOrder,
    _PartCtx ctx, {
    ShapeFill? groupFill,
  }) {
    try {
      final hidden = attrBool(_nvProps(el)?.child('cNvPr'), 'hidden') == true;
      switch (el.localName) {
        case 'sp':
          final e = _parseSp(el, zOrder, ctx, groupFill: groupFill);
          return e != null ? [e.copyWith(hidden: hidden)] : [];
        case 'cxnSp':
          final e =
              _parseSp(el, zOrder, ctx, groupFill: groupFill, connector: true);
          return e != null ? [e.copyWith(hidden: hidden)] : [];
        case 'pic':
          final e = _parsePic(el, zOrder, ctx, groupFill: groupFill);
          return e != null ? [e.copyWith(hidden: hidden)] : [];
        case 'graphicFrame':
          return _parseGraphicFrame(el, zOrder, ctx)
              .map((element) => element.copyWith(hidden: hidden))
              .toList();
        case 'grpSp':
          return _parseGrpSp(el, zOrder, ctx, parentGroupFill: groupFill)
              .map((element) =>
                  element.copyWith(hidden: hidden || element.hidden))
              .toList();
        case 'AlternateContent':
          final choice = _pickAlternate(el);
          if (choice == null) return [];
          final out = <SlideElement>[];
          var z = zOrder;
          for (final c in choice.elementChildren) {
            final els = _parseSpTreeChild(c, z, ctx, groupFill: groupFill);
            out.addAll(els);
            z += els.length;
          }
          return out;
        case 'contentPart':
          _warnings.add('Tinta digital (contentPart) não suportada.');
          return [];
        default:
          return [];
      }
    } catch (e) {
      _warnings.add('Elemento ${el.localName} ignorado: $e');
      return [];
    }
  }

  /// mc:AlternateContent — prefere o conteúdo alternativo (Fallback) quando
  /// a escolha usa recursos não suportados (equações a14:m, tinta, etc.).
  XmlElement? _pickAlternate(XmlElement alt) {
    final choice = alt.child('Choice');
    final fallback = alt.child('Fallback');
    if (choice == null) return fallback;
    if (fallback == null) return choice;
    final usesMath = choice.deepAll('m').isNotEmpty ||
        choice.deepAll('oMath').isNotEmpty ||
        choice.deepAll('oMathPara').isNotEmpty;
    final usesInk = choice.deep('contentPart') != null;
    if (usesMath || usesInk) return fallback;
    final requires = choice.attr('Requires') ?? '';
    const supported = {'p14', 'a14', 'v', 'p15', 'a16', 'p159', 'pslz'};
    if (requires
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .every(supported.contains)) {
      return choice;
    }
    return fallback;
  }

  // ── Transform helper ──────────────────────────────────────────────────────

  _Xfrm _xfrmOf(XmlElement? xfrm) {
    if (xfrm == null) {
      return (
        x: 0,
        y: 0,
        cx: 0,
        cy: 0,
        rot: null,
        flipH: false,
        flipV: false,
      );
    }
    final off = xfrm.child('off');
    final ext = xfrm.child('ext');
    final rotRaw = xfrm.attr('rot');
    return (
      x: double.tryParse(off?.attr('x') ?? '0') ?? 0,
      y: double.tryParse(off?.attr('y') ?? '0') ?? 0,
      cx: double.tryParse(ext?.attr('cx') ?? '0') ?? 0,
      cy: double.tryParse(ext?.attr('cy') ?? '0') ?? 0,
      rot: rotRaw != null ? (int.tryParse(rotRaw) ?? 0) / 60000.0 : null,
      flipH: attrBool(xfrm, 'flipH') ?? false,
      flipV: attrBool(xfrm, 'flipV') ?? false,
    );
  }

  XmlElement? _spPrXfrm(XmlElement shape) {
    final spPr = shape.child('spPr') ?? shape.child('grpSpPr');
    return spPr?.child('xfrm') ?? shape.child('xfrm');
  }

  String? _extractAltText(XmlElement? cNvPr) {
    if (cNvPr == null) return null;
    final descr = cNvPr.attr('descr');
    if (descr != null && descr.trim().isNotEmpty) return descr.trim();
    final title = cNvPr.attr('title');
    if (title != null && title.trim().isNotEmpty) return title.trim();
    final name = cNvPr.attr('name');
    if (name != null && name.trim().isNotEmpty) return name.trim();
    return null;
  }

  XmlElement? _nvProps(XmlElement shape) => shape.elementChildren
      .where((e) => e.localName.startsWith('nv'))
      .firstOrNull;

  // ── Placeholders ──────────────────────────────────────────────────────────

  static String _normPhType(String? type) => switch (type) {
        null || '' || 'obj' => 'body',
        'ctrTitle' => 'title',
        'subTitle' => 'body',
        _ => type,
      };

  XmlElement? _phOf(XmlElement shape) =>
      _nvProps(shape)?.child('nvPr')?.child('ph');

  /// Encontra o placeholder correspondente numa árvore (layout ou master).
  XmlElement? _findPlaceholder(
    XmlElement? spTree, {
    required String? type,
    required String? idx,
    bool byTypeOnly = false,
  }) {
    if (spTree == null) return null;
    XmlElement? byIdx;
    XmlElement? byType;
    XmlElement? byNormType;
    final wantedType = type ?? '';
    final wantedNorm = _normPhType(type);
    for (final sp in spTree.elementChildren) {
      final ph = _phOf(sp);
      if (ph == null) continue;
      final pIdx = ph.attr('idx') ?? '0';
      final pType = ph.attr('type') ?? '';
      if (!byTypeOnly && idx != null && pIdx == idx && byIdx == null) {
        byIdx = sp;
      }
      if (pType == wantedType && byType == null) byType = sp;
      if (_normPhType(pType) == wantedNorm && byNormType == null) {
        byNormType = sp;
      }
    }
    if (byIdx != null) {
      // Um idx igual com tipo incompatível (ex.: título × corpo) é ignorado.
      final t = _phOf(byIdx)?.attr('type');
      if (type == null || _normPhType(t) == wantedNorm) return byIdx;
    }
    return byType ?? byNormType;
  }

  /// Cadeia de herança [master, layout] para um placeholder de slide.
  List<XmlElement> _placeholderChain(XmlElement shape, _PartCtx ctx) {
    if (!ctx.inheritPlaceholders) return const [];
    final ph = _phOf(shape);
    if (ph == null) return const [];
    final type = ph.attr('type');
    final idx = ph.attr('idx');
    final layoutPh = _findPlaceholder(ctx.layoutSpTree, type: type, idx: idx);
    final layoutType = layoutPh == null ? type : _phOf(layoutPh)?.attr('type');
    final masterPh = _findPlaceholder(
      ctx.masterSpTree,
      type: layoutType ?? type,
      idx: null,
      byTypeOnly: true,
    );
    return [if (masterPh != null) masterPh, if (layoutPh != null) layoutPh];
  }

  // ── Shape (p:sp / p:cxnSp) ────────────────────────────────────────────────

  ShapeElement? _parseSp(
    XmlElement sp,
    int zOrder,
    _PartCtx ctx, {
    ShapeFill? groupFill,
    bool connector = false,
  }) {
    final nv = _nvProps(sp);
    final cNvPr = nv?.child('cNvPr');
    final shapeId = int.tryParse(cNvPr?.attr('id') ?? '') ?? 0;
    ConnectorAttachment? attachment(String tag) {
      final connection = nv?.child('cNvCxnSpPr')?.child(tag);
      final target = int.tryParse(connection?.attr('id') ?? '');
      final site = int.tryParse(connection?.attr('idx') ?? '');
      if (target == null || site == null) return null;
      return ConnectorAttachment(shapeId: target, siteIndex: site);
    }

    final altText = _extractAltText(cNvPr);
    final ph = nv?.child('nvPr')?.child('ph');
    final placeholderType = ph?.attr('type');
    final chain = _placeholderChain(sp, ctx);
    final spPr = sp.child('spPr');

    // Transformação (herdada do layout/master quando ausente).
    var xfrm = _xfrmOf(_spPrXfrm(sp));
    if (xfrm.cx == 0 && xfrm.cy == 0) {
      for (final inherited in chain.reversed) {
        final ix = _xfrmOf(_spPrXfrm(inherited));
        if (ix.cx > 0 || ix.cy > 0) {
          xfrm = (
            x: ix.x,
            y: ix.y,
            cx: ix.cx,
            cy: ix.cy,
            rot: xfrm.rot ?? ix.rot,
            flipH: xfrm.flipH || ix.flipH,
            flipV: xfrm.flipV || ix.flipV,
          );
          break;
        }
      }
    }

    // Estilo (p:style) — do próprio shape ou herdado.
    final style = sp.child('style') ??
        chain.reversed.map((e) => e.child('style')).nonNulls.firstOrNull;
    final cr = ctx.cr;
    final blip = _blipResolver(ctx.rels);

    // Geometria.
    XmlElement? geomSource;
    for (final s in [spPr, ...chain.reversed.map((e) => e.child('spPr'))]) {
      if (s?.child('prstGeom') != null || s?.child('custGeom') != null) {
        geomSource = s;
        break;
      }
    }
    final prstGeomEl = geomSource?.child('prstGeom');
    final custGeomEl = geomSource?.child('custGeom');
    final prstGeom =
        prstGeomEl?.attr('prst') ?? (custGeomEl != null ? null : 'rect');
    final adjust = _adjustValues(prstGeomEl?.child('avLst'));

    // Preenchimento: próprio → layout → master → estilo do tema.
    ShapeFill? fill;
    for (final s in [spPr, ...chain.reversed.map((e) => e.child('spPr'))]) {
      fill = parseFill(s, cr, blip: blip, groupFill: groupFill);
      if (fill != null) break;
    }
    final fillRef = style?.child('fillRef');
    if (fill == null && fillRef != null) {
      final idx = int.tryParse(fillRef.attr('idx') ?? '0') ?? 0;
      fill = _themeFill(
        idx,
        cr.withPhColor(cr.resolveColorElement(fillRef)),
        ctx.rels,
      );
      if (idx == 0) fill = NoFill();
    }
    if (connector && fill == null) fill = NoFill();

    // Linha: estilo do tema como base, sobrescrito por master/layout/shape.
    ShapeLine? outline;
    var lineExplicitNone = false;
    final lnRef = style?.child('lnRef');
    if (lnRef != null) {
      final idx = int.tryParse(lnRef.attr('idx') ?? '0') ?? 0;
      outline = _themeLine(
        idx,
        cr.withPhColor(cr.resolveColorElement(lnRef)),
      );
    }
    for (final s in [...chain.map((e) => e.child('spPr')), spPr]) {
      final ln = s?.child('ln');
      if (ln == null) continue;
      if (ln.child('noFill') != null) {
        outline = null;
        lineExplicitNone = true;
        continue;
      }
      final parsed = parseLine(ln, cr, base: outline);
      if (parsed != null) {
        outline = parsed;
        lineExplicitNone = false;
      }
    }
    if (lineExplicitNone) outline = null;

    // Efeitos.
    ShapeEffects? effects;
    var explicitEffects = false;
    for (final s in [spPr, ...chain.reversed.map((e) => e.child('spPr'))]) {
      final lst = s?.child('effectLst');
      if (lst != null) {
        explicitEffects = true;
        effects = parseEffects(lst, cr);
        break;
      }
    }
    final effectRef = style?.child('effectRef');
    if (!explicitEffects && effects == null && effectRef != null) {
      effects = _themeEffects(
        int.tryParse(effectRef.attr('idx') ?? '0') ?? 0,
        cr.withPhColor(cr.resolveColorElement(effectRef)),
      );
    }

    // Texto.
    final txBody = sp.child('txBody');
    final layers = _textLayersFor(sp, chain, ctx, style: style);
    final textDefaults =
        txBody != null ? _resolveTextDefaults(layers, txBody, cr) : null;
    final paragraphs = txBody != null
        ? _parseTxBody(txBody, ctx, defaults: textDefaults)
        : <TextParagraph>[];
    final bodyProps = _resolveBodyProps(txBody?.child('bodyPr'), chain);

    return ShapeElement(
      xEmu: xfrm.x,
      yEmu: xfrm.y,
      cxEmu: xfrm.cx,
      cyEmu: xfrm.cy,
      zOrder: zOrder,
      rotationDeg: xfrm.rot,
      flipH: xfrm.flipH,
      flipV: xfrm.flipV,
      shapeId: shapeId,
      effects: effects,
      presetGeometry: prstGeom,
      fill: fill,
      outline: outline,
      paragraphs: paragraphs,
      bodyProps: bodyProps,
      adjValue: adjust['adj'] ?? adjust['adj1'],
      adjustValues: adjust,
      customGeometry:
          custGeomEl != null ? CustomGeometry(custGeomEl.toXmlString()) : null,
      altText: altText,
      placeholderType: placeholderType,
      isConnector: connector,
      startConnection: connector ? attachment('stCxn') : null,
      endConnection: connector ? attachment('endCxn') : null,
    );
  }

  Map<String, double> _adjustValues(XmlElement? avLst) {
    if (avLst == null) return const {};
    final map = <String, double>{};
    for (final gd in avLst.children_('gd')) {
      final name = gd.attr('name');
      final fmla = gd.attr('fmla') ?? '';
      if (name == null) continue;
      final m = RegExp(r'^val\s+(-?[\d.]+)').firstMatch(fmla.trim());
      if (m != null) map[name] = double.tryParse(m.group(1)!) ?? 0;
    }
    return map;
  }

  // ── Imagem (p:pic) ────────────────────────────────────────────────────────

  ImageElement? _parsePic(
    XmlElement pic,
    int zOrder,
    _PartCtx ctx, {
    ShapeFill? groupFill,
    _Xfrm? frame,
  }) {
    final nv = _nvProps(pic);
    final cNvPr = nv?.child('cNvPr');
    final shapeId = int.tryParse(cNvPr?.attr('id') ?? '') ?? 0;
    final altText = _extractAltText(cNvPr);
    final chain = _placeholderChain(pic, ctx);

    var xfrm = frame ?? _xfrmOf(_spPrXfrm(pic));
    if (xfrm.cx == 0 && xfrm.cy == 0) {
      for (final inherited in chain.reversed) {
        final ix = _xfrmOf(_spPrXfrm(inherited));
        if (ix.cx > 0 || ix.cy > 0) {
          xfrm = ix;
          break;
        }
      }
    }

    final blipFill = pic.child('blipFill');
    final blip = blipFill?.child('blip');
    if (blip == null) return null;
    final cr = ctx.cr;

    // Prefere o bitmap; usa o SVG (asvg:svgBlip) quando não houver.
    final rasterId = embedId(blip);
    final svgBlip = blip.deep('svgBlip');
    final svgId = svgBlip == null ? null : embedId(svgBlip);
    var img = rasterId == null ? null : _blip(ctx.rels, rasterId);
    if (img == null && svgId != null) img = _blip(ctx.rels, svgId);
    if (img == null) {
      _warnings.add('Imagem ausente no shape $shapeId.');
    }

    // Ajustes de cor da imagem.
    var alpha = 1.0;
    var grayscale = false;
    double? biLevel;
    var bright = 0.0, contrast = 0.0;
    Color? duoDark, duoLight, transparent;
    for (final e in blip.elementChildren) {
      switch (e.localName) {
        case 'alphaModFix':
          alpha = (attrDouble(e, 'amt') ?? 100000) / 100000.0;
        case 'grayscl':
          grayscale = true;
        case 'biLevel':
          biLevel = (attrDouble(e, 'thresh') ?? 50000) / 100000.0;
        case 'lum':
          bright = (attrDouble(e, 'bright') ?? 0) / 100000.0;
          contrast = (attrDouble(e, 'contrast') ?? 0) / 100000.0;
        case 'duotone':
          final colors =
              e.elementChildren.map(cr.resolveColor).nonNulls.toList();
          if (colors.length >= 2) {
            duoDark = colors[0];
            duoLight = colors[1];
          }
        case 'clrChange':
          final from = cr.resolveColorElement(e.child('clrFrom'));
          final to = cr.resolveColorElement(e.child('clrTo'));
          if (from != null && (to == null || to.a < 0.01)) transparent = from;
        case 'extLst':
          // Brilho/contraste do Office 2010+ (a14:imgEffect).
          for (final eff in e.deepAll('brightnessContrast')) {
            bright = (attrDouble(eff, 'bright') ?? 0) / 100000.0;
            contrast = (attrDouble(eff, 'contrast') ?? 0) / 100000.0;
          }
          if (e.deep('saturation') != null &&
              (attrDouble(e.deep('saturation'), 'sat') ?? 100000) == 0) {
            grayscale = true;
          }
      }
    }
    final adjustments = (alpha < 1 ||
            grayscale ||
            biLevel != null ||
            bright != 0 ||
            contrast != 0 ||
            duoDark != null ||
            transparent != null)
        ? ImageAdjustments(
            alpha: alpha,
            grayscale: grayscale,
            biLevelThreshold: biLevel,
            brightness: bright,
            contrast: contrast,
            duotoneDark: duoDark,
            duotoneLight: duoLight,
            transparentColor: transparent,
          )
        : null;

    final spPr = pic.child('spPr');
    final style = pic.child('style');
    final prstGeomEl = spPr?.child('prstGeom');
    final custGeomEl = spPr?.child('custGeom');
    var outline = parseLine(spPr?.child('ln'), cr);
    final lnRef = style?.child('lnRef');
    if (spPr?.child('ln') == null && lnRef != null) {
      outline = _themeLine(
        int.tryParse(lnRef.attr('idx') ?? '0') ?? 0,
        cr.withPhColor(cr.resolveColorElement(lnRef)),
      );
    }
    final fill = parseFill(spPr, cr, groupFill: groupFill);

    return ImageElement(
      xEmu: xfrm.x,
      yEmu: xfrm.y,
      cxEmu: xfrm.cx,
      cyEmu: xfrm.cy,
      zOrder: zOrder,
      rotationDeg: xfrm.rot,
      flipH: xfrm.flipH,
      flipV: xfrm.flipV,
      shapeId: shapeId,
      effects: parseEffects(spPr?.child('effectLst'), cr),
      imageBytes: img?.bytes,
      mimeType: img?.mime,
      altText: altText,
      crop: parseRelRect(blipFill?.child('srcRect')),
      presetGeometry: prstGeomEl?.attr('prst'),
      adjustValues: _adjustValues(prstGeomEl?.child('avLst')),
      customGeometry:
          custGeomEl != null ? CustomGeometry(custGeomEl.toXmlString()) : null,
      outline: outline,
      adjustments: adjustments,
      fill: fill is NoFill ? null : fill,
    );
  }

  Uint8List _normalizeSvgBytes(Uint8List original) {
    try {
      final svg = utf8.decode(original, allowMalformed: true);
      final fillMatch = RegExp(
        r'\.iconFill\s*\{\s*fill\s*:\s*(#[0-9A-Fa-f]{3,8})\s*;?\s*\}',
      ).firstMatch(svg);
      if (fillMatch == null) return original;
      final fill = fillMatch.group(1);
      if (fill == null || fill.isEmpty) return original;
      final normalized = svg
          .replaceAll('class="iconFill"', 'class="iconFill" fill="$fill"')
          .replaceAll("class='iconFill'", "class='iconFill' fill='$fill'")
          .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?<\/style>'), '');
      return Uint8List.fromList(utf8.encode(normalized));
    } catch (_) {
      return original;
    }
  }

  String? _detectImageMimeType(String? path, Uint8List? bytes) {
    if (path != null) {
      final lower = path.toLowerCase();
      if (lower.endsWith('.svg')) return 'image/svg+xml';
      if (lower.endsWith('.png')) return 'image/png';
      if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        return 'image/jpeg';
      }
      if (lower.endsWith('.gif')) return 'image/gif';
      if (lower.endsWith('.webp')) return 'image/webp';
      if (lower.endsWith('.bmp')) return 'image/bmp';
      if (lower.endsWith('.emf')) return 'image/emf';
      if (lower.endsWith('.wmf')) return 'image/wmf';
      if (lower.endsWith('.tif') || lower.endsWith('.tiff')) {
        return 'image/tiff';
      }
    }
    if (bytes == null || bytes.length < 8) return null;
    if (bytes[0] == 0x89 && bytes[1] == 0x50) return 'image/png';
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) return 'image/jpeg';
    if (bytes[0] == 0x47 && bytes[1] == 0x49) return 'image/gif';
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45) {
      return 'image/webp';
    }
    final headLen = bytes.length < 64 ? bytes.length : 64;
    final head = String.fromCharCodes(bytes.sublist(0, headLen)).toLowerCase();
    if (head.contains('<svg') || head.contains('<?xml')) return 'image/svg+xml';
    return null;
  }

  // ── Graphic Frame (tabela, gráfico, SmartArt, OLE) ────────────────────────

  List<SlideElement> _parseGraphicFrame(
    XmlElement gf,
    int zOrder,
    _PartCtx ctx,
  ) {
    final nv = _nvProps(gf);
    final cNvPr = nv?.child('cNvPr');
    final xfrm = _xfrmOf(gf.child('xfrm'));
    final shapeId = int.tryParse(cNvPr?.attr('id') ?? '') ?? 0;
    final graphicData = gf.deep('graphicData');
    if (graphicData == null) return [];
    final uri = graphicData.attr('uri') ?? '';

    final tbl = graphicData.child('tbl');
    if (tbl != null) {
      return [_parseTable(tbl, xfrm, zOrder, ctx, shapeId: shapeId)];
    }

    if (uri.contains('/chart')) {
      final chartRef = graphicData.elementChildren.firstOrNull;
      final rid = chartRef == null ? null : _extractRid(chartRef);
      final path = rid == null ? null : ctx.rels[rid];
      final doc = path == null ? null : _parseXml(path);
      if (doc != null) {
        try {
          final spec = ChartParser(
            colorResolver: ctx.cr,
            theme: _theme,
          ).parse(doc.rootElement);
          return [
            ChartElement(
              xEmu: xfrm.x,
              yEmu: xfrm.y,
              cxEmu: xfrm.cx,
              cyEmu: xfrm.cy,
              zOrder: zOrder,
              shapeId: shapeId,
              chart: spec,
            ),
          ];
        } catch (e) {
          _warnings.add('Gráfico não interpretado: $e');
        }
      }
      return [];
    }

    if (uri.contains('/diagram')) {
      final els = _parseSmartArt(graphicData, xfrm, zOrder, ctx, shapeId);
      if (els.isNotEmpty) return els;
      _warnings.add('SmartArt sem desenho pré-calculado; não importado.');
      return [];
    }

    // Objetos OLE / mídia: usam a imagem de pré-visualização.
    final pic = graphicData.deep('pic');
    if (pic != null) {
      final e = _parsePic(pic, zOrder, ctx, frame: xfrm);
      if (e != null) {
        return [e.copyWith(shapeId: shapeId)];
      }
    }
    _warnings.add('Objeto gráfico não suportado ($uri); não importado.');
    return [];
  }

  List<SlideElement> _parseSmartArt(
    XmlElement graphicData,
    _Xfrm xfrm,
    int zOrder,
    _PartCtx ctx,
    int shapeId,
  ) {
    final relIds = graphicData.child('relIds');
    if (relIds == null) return [];
    final dmRid = _attrRel(relIds, 'dm');
    final dataPath = dmRid == null ? null : ctx.rels[dmRid];
    String? drawingPath;
    if (dataPath != null) {
      final dataDoc = _parseXml(dataPath);
      final ext = dataDoc?.rootElement.deep('dataModelExt');
      final drawingRid = ext?.attr('relId');
      if (drawingRid != null) drawingPath = ctx.rels[drawingRid];
      if (drawingPath == null) {
        final num = RegExp(r'(\d+)\.xml$').firstMatch(dataPath)?.group(1);
        drawingPath = ctx.rels.values
            .where((v) => v.contains('diagrams/drawing$num.xml'))
            .firstOrNull;
      }
    }
    if (drawingPath == null) return [];
    final drawing = _parseXml(drawingPath);
    final spTree = drawing?.rootElement.deep('spTree');
    if (spTree == null) return [];
    final drawingCtx = ctx.withRels(_rels(drawingPath), drawingPath);
    final out = <SlideElement>[];
    var z = zOrder;
    for (final child in spTree.elementChildren) {
      for (final el in _parseSpTreeChild(child, z, drawingCtx)) {
        // As coordinates do desenho são relativas ao quadro.
        out.add(
          el.copyWith(
            xEmu: el.xEmu + xfrm.x,
            yEmu: el.yEmu + xfrm.y,
            zOrder: z,
            shapeId: shapeId,
          ),
        );
        z++;
      }
    }
    return out;
  }

  // ── Tabelas ───────────────────────────────────────────────────────────────

  TableElement _parseTable(
    XmlElement tbl,
    _Xfrm xfrm,
    int zOrder,
    _PartCtx ctx, {
    int shapeId = 0,
  }) {
    final cr = ctx.cr;
    final tblPr = tbl.child('tblPr');
    bool flag(String n) => attrBool(tblPr, n) ?? false;
    final firstRow = flag('firstRow');
    final firstCol = flag('firstCol');
    final lastRow = flag('lastRow');
    final lastCol = flag('lastCol');
    final bandRow = flag('bandRow');
    final bandCol = flag('bandCol');
    final styleId =
        tblPr?.child('tableStyleId')?.innerText.trim() ?? _defaultTableStyleId;
    final style = tblPr?.child('tableStyle') ??
        (styleId == null ? null : _tableStyles[styleId]);
    final tableBg = parseFill(tblPr, cr);

    final colWidthsEmu = tbl
            .child('tblGrid')
            ?.children_('gridCol')
            .map((c) => double.tryParse(c.attr('w') ?? '0') ?? 0.0)
            .toList() ??
        <double>[];
    final trs = tbl.children_('tr').toList();
    final nRows = trs.length;
    final nCols = colWidthsEmu.isNotEmpty
        ? colWidthsEmu.length
        : trs.fold<int>(0, (m, tr) => math.max(m, tr.children_('tc').length));

    // Partes do estilo aplicáveis a uma célula, da menor para a maior
    // precedência, com a região (linhas/colunas) que cada uma cobre.
    List<(XmlElement, int, int, int, int)> partsFor(int r, int c) {
      if (style == null) return const [];
      final parts = <(XmlElement, int, int, int, int)>[];
      void add(String tag, int r0, int r1, int c0, int c1) {
        final p = style.child(tag);
        if (p != null) parts.add((p, r0, r1, c0, c1));
      }

      add('wholeTbl', 0, nRows - 1, 0, nCols - 1);
      final bodyR0 = firstRow ? 1 : 0;
      final bodyR1 = lastRow ? nRows - 2 : nRows - 1;
      final bodyC0 = firstCol ? 1 : 0;
      final bodyC1 = lastCol ? nCols - 2 : nCols - 1;
      if (bandCol && c >= bodyC0 && c <= bodyC1) {
        add((c - bodyC0).isEven ? 'band1V' : 'band2V', 0, nRows - 1, c, c);
      }
      if (bandRow && r >= bodyR0 && r <= bodyR1) {
        add((r - bodyR0).isEven ? 'band1H' : 'band2H', r, r, 0, nCols - 1);
      }
      if (lastCol && c == nCols - 1) add('lastCol', 0, nRows - 1, c, c);
      if (firstCol && c == 0) add('firstCol', 0, nRows - 1, 0, 0);
      if (lastRow && r == nRows - 1) add('lastRow', r, r, 0, nCols - 1);
      if (firstRow && r == 0) add('firstRow', 0, 0, 0, nCols - 1);
      if (firstRow && lastCol && r == 0 && c == nCols - 1) {
        add('neCell', r, r, c, c);
      }
      if (firstRow && firstCol && r == 0 && c == 0) add('nwCell', r, r, c, c);
      if (lastRow && lastCol && r == nRows - 1 && c == nCols - 1) {
        add('seCell', r, r, c, c);
      }
      if (lastRow && firstCol && r == nRows - 1 && c == 0) {
        add('swCell', r, r, c, c);
      }
      return parts;
    }

    // Borda de estilo: (definida?, linha).
    (bool, ShapeLine?) styleBorder(XmlElement? bdrEl) {
      if (bdrEl == null) return (false, null);
      final ln = bdrEl.child('ln');
      if (ln != null) return (true, parseLine(ln, cr));
      final lnRef = bdrEl.child('lnRef');
      if (lnRef != null) {
        return (
          true,
          _themeLine(
            int.tryParse(lnRef.attr('idx') ?? '0') ?? 0,
            cr.withPhColor(cr.resolveColorElement(lnRef)),
          ),
        );
      }
      return (false, null);
    }

    ShapeFill? styleFill(XmlElement? tcStyle) {
      if (tcStyle == null) return null;
      final fillEl = tcStyle.child('fill');
      if (fillEl != null) return parseFill(fillEl, cr);
      final fillRef = tcStyle.child('fillRef');
      if (fillRef != null) {
        return _themeFill(
          int.tryParse(fillRef.attr('idx') ?? '0') ?? 0,
          cr.withPhColor(cr.resolveColorElement(fillRef)),
          ctx.rels,
        );
      }
      return null;
    }

    final rows = <SlideTableRow>[];
    for (var r = 0; r < nRows; r++) {
      final tr = trs[r];
      final heightEmu = double.tryParse(tr.attr('h') ?? '0') ?? 0;
      final cells = <SlideTableCell>[];
      var c = 0;
      for (final tc in tr.children_('tc')) {
        final parts = partsFor(r, c);
        ShapeFill? fill;
        ShapeLine? left, right, top, bottom, diagDown, diagUp;
        final runOverrides = <RunProperties Function(RunProperties)>[];
        final gridSpan = int.tryParse(tc.attr('gridSpan') ?? '1') ?? 1;
        final rowSpan = int.tryParse(tc.attr('rowSpan') ?? '1') ?? 1;
        final cEnd = c + gridSpan - 1;
        final rEnd = r + rowSpan - 1;
        for (final (part, r0, r1, c0, c1) in parts) {
          final tcStyle = part.child('tcStyle');
          final f = styleFill(tcStyle);
          if (f != null) fill = f;
          final bdr = tcStyle?.child('tcBdr');
          if (bdr != null) {
            (bool, ShapeLine?) pick(String outer, String inner, bool isOuter) =>
                styleBorder(bdr.child(isOuter ? outer : inner));
            final l = pick('left', 'insideV', c <= c0);
            if (l.$1) left = l.$2;
            final rr = pick('right', 'insideV', cEnd >= c1);
            if (rr.$1) right = rr.$2;
            final t = pick('top', 'insideH', r <= r0);
            if (t.$1) top = t.$2;
            final b = pick('bottom', 'insideH', rEnd >= r1);
            if (b.$1) bottom = b.$2;
            final d1 = styleBorder(bdr.child('tl2br'));
            if (d1.$1) diagDown = d1.$2;
            final d2 = styleBorder(bdr.child('tr2bl'));
            if (d2.$1) diagUp = d2.$2;
          }
          final tx = part.child('tcTxStyle');
          if (tx != null) runOverrides.add(_tableTextOverride(tx, cr));
        }

        final tcPr = tc.child('tcPr');
        final ownFill = parseFill(tcPr, cr, blip: _blipResolver(ctx.rels));
        if (ownFill != null) fill = ownFill;
        (bool, ShapeLine?) own(String tag) {
          final ln = tcPr?.child(tag);
          if (ln == null) return (false, null);
          return (true, parseLine(ln, cr));
        }

        final oL = own('lnL');
        if (oL.$1) left = oL.$2;
        final oR = own('lnR');
        if (oR.$1) right = oR.$2;
        final oT = own('lnT');
        if (oT.$1) top = oT.$2;
        final oB = own('lnB');
        if (oB.$1) bottom = oB.$2;
        final oD = own('lnTlToBr');
        if (oD.$1) diagDown = oD.$2;
        final oU = own('lnBlToTr');
        if (oU.$1) diagUp = oU.$2;

        final txBodyEl = tc.child('txBody');
        final layers = <_StyleLayer>[
          _StyleLayer.list(_defaultTextStyle),
          for (final o in runOverrides) _StyleLayer.run(o),
          if (txBodyEl?.child('lstStyle') != null)
            _StyleLayer.list(txBodyEl!.child('lstStyle')),
        ];
        final defaults = txBodyEl == null
            ? null
            : _resolveTextDefaults(layers, txBodyEl, cr);
        final paras = txBodyEl != null
            ? _parseTxBody(txBodyEl, ctx, defaults: defaults)
            : <TextParagraph>[];

        cells.add(
          SlideTableCell(
            paragraphs: paras,
            fill: fill ?? (r == 0 && c == 0 ? null : null),
            gridSpan: gridSpan,
            rowSpan: rowSpan,
            hMerge: attrBool(tc, 'hMerge') ?? false,
            vMerge: attrBool(tc, 'vMerge') ?? false,
            borderLeft: left,
            borderRight: right,
            borderTop: top,
            borderBottom: bottom,
            borderDiagDown: diagDown,
            borderDiagUp: diagUp,
            marginLeftEmu: attrDouble(tcPr, 'marL') ?? 91440,
            marginRightEmu: attrDouble(tcPr, 'marR') ?? 91440,
            marginTopEmu: attrDouble(tcPr, 'marT') ?? 45720,
            marginBottomEmu: attrDouble(tcPr, 'marB') ?? 45720,
            anchor: switch (tcPr?.attr('anchor')) {
              'ctr' => VerticalAlignment.middle,
              'b' => VerticalAlignment.bottom,
              _ => VerticalAlignment.top,
            },
            vert: tcPr?.attr('vert'),
          ),
        );
        c++;
      }
      rows.add(SlideTableRow(cells: cells, heightEmu: heightEmu));
    }

    // Fundo da tabela inteira (tblPr fill ou tblBg do estilo).
    ShapeFill? background = tableBg;
    final tblBg = style?.child('tblBg');
    if (background == null && tblBg != null) {
      background = parseFill(tblBg, cr) ??
          (tblBg.child('fillRef') != null
              ? _themeFill(
                  int.tryParse(tblBg.child('fillRef')!.attr('idx') ?? '0') ?? 0,
                  cr.withPhColor(
                    cr.resolveColorElement(tblBg.child('fillRef')),
                  ),
                  ctx.rels,
                )
              : null);
    }
    final finalRows = background == null || background is NoFill
        ? rows
        : [
            for (final row in rows)
              SlideTableRow(
                heightEmu: row.heightEmu,
                cells: [
                  for (final cell in row.cells)
                    cell.fill == null ? _cellWithFill(cell, background) : cell,
                ],
              ),
          ];

    return TableElement(
      xEmu: xfrm.x,
      yEmu: xfrm.y,
      cxEmu: xfrm.cx,
      cyEmu: xfrm.cy,
      zOrder: zOrder,
      shapeId: shapeId,
      rows: finalRows,
      colWidthsEmu: colWidthsEmu,
    );
  }

  SlideTableCell _cellWithFill(SlideTableCell c, ShapeFill fill) =>
      SlideTableCell(
        paragraphs: c.paragraphs,
        fill: fill,
        gridSpan: c.gridSpan,
        rowSpan: c.rowSpan,
        hMerge: c.hMerge,
        vMerge: c.vMerge,
        borderLeft: c.borderLeft,
        borderRight: c.borderRight,
        borderTop: c.borderTop,
        borderBottom: c.borderBottom,
        borderDiagDown: c.borderDiagDown,
        borderDiagUp: c.borderDiagUp,
        marginLeftEmu: c.marginLeftEmu,
        marginRightEmu: c.marginRightEmu,
        marginTopEmu: c.marginTopEmu,
        marginBottomEmu: c.marginBottomEmu,
        anchor: c.anchor,
        vert: c.vert,
      );

  RunProperties Function(RunProperties) _tableTextOverride(
    XmlElement tx,
    ColorResolver cr,
  ) {
    final b = tx.attr('b');
    final i = tx.attr('i');
    final fontRef = tx.child('fontRef');
    final font = tx.child('font')?.child('latin')?.attr('typeface');
    Color? color = cr.resolveColorElement(tx);
    if (fontRef != null) color ??= cr.resolveColorElement(fontRef);
    final family = font ??
        switch (fontRef?.attr('idx')) {
          'major' => '+mj-lt',
          'minor' => '+mn-lt',
          _ => null,
        };
    return (base) => RunProperties(
          fontSizePt: base.fontSizePt,
          letterSpacingPt: base.letterSpacingPt,
          baselinePct: base.baselinePct,
          kerningPt: base.kerningPt,
          capsType: base.capsType,
          bold: b == null ? base.bold : b == 'on',
          italic: i == null ? base.italic : i == 'on',
          underline: base.underline,
          underlineStyle: base.underlineStyle,
          underlineColor: base.underlineColor,
          strikethrough: base.strikethrough,
          doubleStrikethrough: base.doubleStrikethrough,
          color: color ?? base.color,
          fontFamily: family ?? base.fontFamily,
          isPlaceholder: base.isPlaceholder,
        );
  }

  // ── Grupo (p:grpSp) ───────────────────────────────────────────────────────

  List<SlideElement> _parseGrpSp(
    XmlElement grp,
    int zOrderStart,
    _PartCtx ctx, {
    ShapeFill? parentGroupFill,
  }) {
    final cNvPr = _nvProps(grp)?.child('cNvPr');
    final groupAltText = _extractAltText(cNvPr);
    final groupId = int.tryParse(cNvPr?.attr('id') ?? '0') ?? 0;

    final grpSpPr = grp.child('grpSpPr');
    final grpXfrm = grpSpPr?.child('xfrm');
    final g = _xfrmOf(grpXfrm);
    final chOff = grpXfrm?.child('chOff');
    final chExt = grpXfrm?.child('chExt');
    final chOffX = double.tryParse(chOff?.attr('x') ?? '') ?? g.x;
    final chOffY = double.tryParse(chOff?.attr('y') ?? '') ?? g.y;
    final chExtCx = double.tryParse(chExt?.attr('cx') ?? '') ?? g.cx;
    final chExtCy = double.tryParse(chExt?.attr('cy') ?? '') ?? g.cy;
    final scaleX = chExtCx > 0 ? g.cx / chExtCx : 1.0;
    final scaleY = chExtCy > 0 ? g.cy / chExtCy : 1.0;
    final groupFill = parseFill(grpSpPr, ctx.cr, groupFill: parentGroupFill) ??
        parentGroupFill;

    final result = <SlideElement>[];
    var zOrder = zOrderStart;
    for (final child in grp.elementChildren) {
      if (child.localName == 'grpSpPr' || child.localName == 'nvGrpSpPr') {
        continue;
      }
      final els = _parseSpTreeChild(child, zOrder, ctx, groupFill: groupFill);
      for (final el in els) {
        result.add(
          _withCommandText(
            _applyGroupTransform(
              el,
              g,
              chOffX,
              chOffY,
              scaleX,
              scaleY,
              zOrder,
            ),
            groupAltText,
          ),
        );
        zOrder++;
      }
    }
    // O ID do filho continua próprio para que a escrita encontre o nó nativo.
    // A ancestralidade é separada para seleção e animações do grupo.
    if (groupId != 0) {
      return result
          .map((el) => el.copyWith(groupIds: [...el.groupIds, groupId]))
          .toList();
    }
    return result;
  }

  /// Compõe a transformação do grupo (escala, espelhamento e rotação em
  /// torno do centro do grupo) com a do filho.
  SlideElement _applyGroupTransform(
    SlideElement el,
    _Xfrm g,
    double chOffX,
    double chOffY,
    double scaleX,
    double scaleY,
    int zOrder,
  ) {
    var nx = g.x + (el.xEmu - chOffX) * scaleX;
    var ny = g.y + (el.yEmu - chOffY) * scaleY;
    final ncx = el.cxEmu * scaleX;
    final ncy = el.cyEmu * scaleY;
    var cx = nx + ncx / 2;
    var cy = ny + ncy / 2;
    final gcx = g.x + g.cx / 2;
    final gcy = g.y + g.cy / 2;
    var rot = el.rotationDeg ?? 0;
    var flipH = el.flipH;
    var flipV = el.flipV;
    if (g.flipH) {
      cx = 2 * gcx - cx;
      flipH = !flipH;
      rot = -rot;
    }
    if (g.flipV) {
      cy = 2 * gcy - cy;
      flipV = !flipV;
      rot = -rot;
    }
    final gr = g.rot ?? 0;
    if (gr != 0) {
      final a = gr * math.pi / 180;
      final dx = cx - gcx, dy = cy - gcy;
      cx = gcx + dx * math.cos(a) - dy * math.sin(a);
      cy = gcy + dx * math.sin(a) + dy * math.cos(a);
      rot += gr;
    }
    rot = rot % 360;
    nx = cx - ncx / 2;
    ny = cy - ncy / 2;
    return el.copyWith(
      xEmu: nx,
      yEmu: ny,
      cxEmu: ncx,
      cyEmu: ncy,
      zOrder: zOrder,
      rotationDeg: rot == 0 ? null : rot,
      clearRotation: rot == 0,
      flipH: flipH,
      flipV: flipV,
    );
  }

  bool _isPlaceholder(XmlElement el) => _phOf(el) != null;

  // ── Timing / Animações ────────────────────────────────────────────────────

  /// Parseia p:timing e retorna lista de steps de animação indexada por clique.
  List<List<int>> _parseTiming(XmlElement slideRoot) {
    final timing = slideRoot.child('timing') ?? slideRoot.deep('timing');
    if (timing == null) return [];
    final seq = timing.deep('seq');
    if (seq == null) return [];
    final seqChildren = seq.child('cTn')?.child('childTnLst');
    if (seqChildren == null) return [];

    final clickSteps = <List<int>>[];
    for (final clickPar in seqChildren.elementChildren) {
      final cond = clickPar.child('cTn')?.child('stCondLst')?.child('cond');
      final delay = cond?.attr('delay');
      final evt = cond?.attr('evt');
      final isClickTriggered = (delay == 'indefinite') || (evt == 'onClick');
      if (!isClickTriggered) continue;
      final spIds = <int>{};
      for (final spTgt in clickPar.deepAll('spTgt')) {
        final id = int.tryParse(spTgt.attr('spid') ?? '');
        if (id != null) spIds.add(id);
      }
      if (spIds.isNotEmpty) clickSteps.add(spIds.toList());
    }
    return clickSteps;
  }

  List<SlideAnimationData> _parseNativeAnimations(XmlElement slideRoot) {
    final groups = slideRoot
        .deep('timing')
        ?.deep('seq')
        ?.child('cTn')
        ?.child('childTnLst');
    if (groups == null) return const [];
    final result = <SlideAnimationData>[];
    for (final group in groups.elementChildren) {
      final groupCond = group.child('cTn')?.child('stCondLst')?.child('cond');
      if (groupCond?.attr('delay') != 'indefinite' &&
          groupCond?.attr('evt') != 'onClick') {
        continue;
      }
      var first = true;
      for (final effectNode in group.deepAll('cTn').where((node) => const {
            'clickEffect',
            'withEffect',
            'afterEffect'
          }.contains(node.attr('nodeType')))) {
        final spid = int.tryParse(effectNode.deep('spTgt')?.attr('spid') ?? '');
        if (spid == null) continue;
        final animation = effectNode.deep('animEffect');
        final filter = animation?.attr('filter') ?? '';
        final isExit = effectNode.attr('presetClass') == 'exit' ||
            animation?.attr('transition') == 'out';
        String? effect;
        if (filter == 'fade') {
          effect = isExit ? 'fadeOut' : 'fadeIn';
        } else if (filter.startsWith('wipe')) {
          effect = 'wipe';
        } else if (effectNode.deep('set')?.deep('attrName')?.innerText ==
            'style.visibility') {
          effect = isExit ? 'disappear' : 'appear';
        }
        if (effect == null) continue;
        final durationMs =
            int.tryParse(animation?.deep('cTn')?.attr('dur') ?? '') ?? 0;
        final delayMs = int.tryParse(
                effectNode.child('stCondLst')?.child('cond')?.attr('delay') ??
                    '') ??
            0;
        result.add(SlideAnimationData(
          shapeId: spid,
          timingId: int.tryParse(effectNode.attr('id') ?? ''),
          effect: effect,
          trigger: switch (effectNode.attr('nodeType')) {
            'afterEffect' => 'afterPrevious',
            'withEffect' => 'withPrevious',
            _ => first ? 'onClick' : 'withPrevious',
          },
          duration: durationMs / 1000,
          delay: delayMs / 1000,
        ));
        first = false;
      }
    }
    return result;
  }

  SlideElement _zeroShapeId(SlideElement el) =>
      el.shapeId == 0 ? el : el.copyWith(shapeId: 0);

  SlideElement _withCommandText(SlideElement el, String? commandText) {
    final merged = _mergeCommandText(el.commandText, commandText);
    if (merged == el.commandText) return el;
    return el.copyWith(commandText: merged);
  }

  String? _mergeCommandText(String? current, String? incoming) {
    final a = current?.trim();
    final b = incoming?.trim();
    if (b == null || b.isEmpty) return a;
    if (a == null || a.isEmpty) return b;
    if (a.contains(b)) return a;
    if (b.contains(a)) return b;
    return '$a $b';
  }

  // ── Estilos de texto ──────────────────────────────────────────────────────

  List<_StyleLayer> _textLayersFor(
    XmlElement shape,
    List<XmlElement> chain,
    _PartCtx ctx, {
    XmlElement? style,
  }) {
    final layers = <_StyleLayer>[];
    final ph = _phOf(shape);
    final cr = ctx.cr;
    if (ph != null && ctx.masterTxStyles != null) {
      final type = ph.attr('type');
      final t = _normPhType(type);
      final node = switch (t) {
        'title' => ctx.masterTxStyles!.child('titleStyle'),
        'body' => ctx.masterTxStyles!.child('bodyStyle'),
        _ => ctx.masterTxStyles!.child('otherStyle'),
      };
      layers.add(_StyleLayer.list(node));
    } else {
      layers.add(_StyleLayer.list(_defaultTextStyle));
    }
    final fontRef = style?.child('fontRef');
    if (fontRef != null) {
      final color = cr.resolveColorElement(fontRef);
      final family = switch (fontRef.attr('idx')) {
        'major' => '+mj-lt',
        'minor' => '+mn-lt',
        _ => null,
      };
      layers.add(_StyleLayer.run((base) => _overrideRun(
            base,
            color: color,
            fontFamily: family,
          )));
    }
    for (final inherited in chain) {
      layers
          .add(_StyleLayer.list(inherited.child('txBody')?.child('lstStyle')));
    }
    layers.add(_StyleLayer.list(shape.child('txBody')?.child('lstStyle')));
    return layers;
  }

  RunProperties _overrideRun(
    RunProperties base, {
    Color? color,
    String? fontFamily,
  }) =>
      RunProperties(
        fontSizePt: base.fontSizePt,
        letterSpacingPt: base.letterSpacingPt,
        baselinePct: base.baselinePct,
        kerningPt: base.kerningPt,
        capsType: base.capsType,
        bold: base.bold,
        italic: base.italic,
        underline: base.underline,
        underlineStyle: base.underlineStyle,
        underlineColor: base.underlineColor,
        strikethrough: base.strikethrough,
        doubleStrikethrough: base.doubleStrikethrough,
        color: color ?? base.color,
        fontFamily: fontFamily ?? base.fontFamily,
        isPlaceholder: base.isPlaceholder,
        highlight: base.highlight,
        outline: base.outline,
        gradientFill: base.gradientFill,
        noFill: color != null ? false : base.noFill,
        shadow: base.shadow,
        glow: base.glow,
        eastAsianFont: base.eastAsianFont,
        complexFont: base.complexFont,
        symbolFont: base.symbolFont,
        hyperlink: base.hyperlink,
        hyperlinkTarget: base.hyperlinkTarget,
      );

  _ResolvedTextDefaults _resolveTextDefaults(
    List<_StyleLayer> layers,
    XmlElement txBody,
    ColorResolver cr,
  ) {
    final paragraphByLevel = <int, ParagraphProperties>{
      for (var i = 0; i < 9; i++) i: ParagraphProperties(level: i),
    };
    final runByLevel = <int, RunProperties>{
      for (var i = 0; i < 9; i++) i: const RunProperties(),
    };

    void applyPPr(XmlElement pPr, int level) {
      paragraphByLevel[level] = _parsePPr(
        pPr,
        cr,
        inherit: paragraphByLevel[level],
        forcedLevel: level,
      );
      runByLevel[level] = _parseRPr(
        pPr.child('defRPr'),
        cr,
        inherit: runByLevel[level],
      );
    }

    for (final layer in layers) {
      final lst = layer.lstStyle;
      if (lst != null) {
        final defPPr = lst.child('defPPr');
        if (defPPr != null) {
          for (var i = 0; i < 9; i++) {
            applyPPr(defPPr, i);
          }
        }
        for (final child in lst.elementChildren) {
          final level = _levelFromPPrTag(child.localName);
          if (level != null) applyPPr(child, level);
        }
      }
      final ro = layer.runOverride;
      if (ro != null) {
        for (var i = 0; i < 9; i++) {
          runByLevel[i] = ro(runByLevel[i]!);
        }
      }
    }
    return _ResolvedTextDefaults(
      paragraphByLevel: paragraphByLevel,
      runByLevel: runByLevel,
    );
  }

  int? _levelFromPPrTag(String localName) {
    final m = RegExp(r'^lvl(\d+)pPr$').firstMatch(localName);
    if (m == null) return null;
    final oneBased = int.tryParse(m.group(1) ?? '');
    if (oneBased == null) return null;
    return (oneBased - 1).clamp(0, 8);
  }

  // ── Corpo de texto ────────────────────────────────────────────────────────

  List<TextParagraph> _parseTxBody(
    XmlElement txBody,
    _PartCtx ctx, {
    _ResolvedTextDefaults? defaults,
  }) {
    return txBody
        .children_('p')
        .map((p) => _parseParagraph(p, ctx, defaults: defaults))
        .toList();
  }

  TextParagraph _parseParagraph(
    XmlElement p,
    _PartCtx ctx, {
    _ResolvedTextDefaults? defaults,
  }) {
    final cr = ctx.cr;
    final pPr = p.child('pPr');
    final level = (int.tryParse(pPr?.attr('lvl') ?? '') ?? 0).clamp(0, 8);
    final inheritedPPr =
        defaults?.paragraphByLevel[level] ?? ParagraphProperties(level: level);
    var props = _parsePPr(pPr, cr, inherit: inheritedPPr, forcedLevel: level);
    final bullet = props.bullet;
    if (bullet != null && pPr?.child('buBlip') != null) {
      final rid = embedId(pPr!.child('buBlip')!.deep('blip') ?? pPr);
      final img = rid == null ? null : _blip(ctx.rels, rid);
      if (img != null) {
        props = ParagraphProperties(
          alignment: props.alignment,
          spaceBeforePt: props.spaceBeforePt,
          spaceBeforePct: props.spaceBeforePct,
          spaceAfterPt: props.spaceAfterPt,
          spaceAfterPct: props.spaceAfterPct,
          lineSpacingPct: props.lineSpacingPct,
          lineSpacingPt: props.lineSpacingPt,
          marLeftEmu: props.marLeftEmu,
          level: props.level,
          indentEmu: props.indentEmu,
          tabStopsEmu: props.tabStopsEmu,
          defaultTabEmu: props.defaultTabEmu,
          distributed: props.distributed,
          rtl: props.rtl,
          bullet: BulletSpec(
            char: bullet.char,
            color: bullet.color,
            sizePct: bullet.sizePct,
            sizePts: bullet.sizePts,
            imageBytes: img.bytes,
          ),
        );
      }
    }
    final inheritedRun = defaults?.runByLevel[level] ?? const RunProperties();
    final runs = <TextRun>[];

    for (final child in p.elementChildren) {
      switch (child.localName) {
        case 'r':
          final t = child.child('t');
          if (t != null) {
            runs.add(
              TextRun(
                text: t.innerText,
                props: _parseRPr(child.child('rPr'), cr,
                    inherit: inheritedRun, partPath: ctx.partPath),
              ),
            );
          }
        case 'br':
          runs.add(
            TextRun(
              text: '\n',
              props: _parseRPr(child.child('rPr'), cr,
                  inherit: inheritedRun, partPath: ctx.partPath),
            ),
          );
        case 'fld':
          final t = child.child('t');
          var text = t?.innerText ?? '';
          if ((child.attr('type') ?? '') == 'slidenum') {
            text = '${ctx.slideNumber}';
          }
          if (text.isNotEmpty) {
            runs.add(
              TextRun(
                text: text,
                props: _parseRPr(child.child('rPr'), cr,
                    inherit: inheritedRun, partPath: ctx.partPath),
              ),
            );
          }
      }
    }

    // Props do endParaRPr para preservar a altura de parágrafos vazios.
    final endParaRPr = p.child('endParaRPr');
    final endParaProps = _parseRPr(endParaRPr, cr,
        inherit: inheritedRun, partPath: ctx.partPath);
    return TextParagraph(runs: runs, props: props, endProps: endParaProps);
  }

  ParagraphProperties _parsePPr(
    XmlElement? pPr,
    ColorResolver cr, {
    ParagraphProperties? inherit,
    int? forcedLevel,
  }) {
    final base = inherit ?? const ParagraphProperties();
    if (pPr == null && forcedLevel == null) return base;

    var alignment = base.alignment;
    var distributed = base.distributed;
    switch (pPr?.attr('algn')) {
      case 'l':
        alignment = TextAlign.left;
        distributed = false;
      case 'ctr':
        alignment = TextAlign.center;
        distributed = false;
      case 'r':
        alignment = TextAlign.right;
        distributed = false;
      case 'just':
      case 'justLow':
      case 'thaiDist':
        alignment = TextAlign.justify;
        distributed = false;
      case 'dist':
        alignment = TextAlign.justify;
        distributed = true;
    }

    final lvl = forcedLevel ??
        int.tryParse(pPr?.attr('lvl') ?? '${base.level}') ??
        base.level;
    final marL = attrDouble(pPr, 'marL') ?? base.marLeftEmu;
    final indent = attrDouble(pPr, 'indent') ?? base.indentEmu;
    final defTab = attrDouble(pPr, 'defTabSz') ?? base.defaultTabEmu;
    final rtl = attrBool(pPr, 'rtl') ?? base.rtl;
    var tabs = base.tabStopsEmu;
    final tabLst = pPr?.child('tabLst');
    if (tabLst != null) {
      tabs = tabLst
          .children_('tab')
          .map((t) => double.tryParse(t.attr('pos') ?? '') ?? 0)
          .where((v) => v > 0)
          .toList();
    }

    (double?, double?) spacing(XmlElement? el, double? pt, double? pct) {
      if (el == null) return (pt, pct);
      final spcPts = el.child('spcPts');
      final spcPct = el.child('spcPct');
      if (spcPts != null) {
        return ((int.tryParse(spcPts.attr('val') ?? '0') ?? 0) / 100.0, null);
      }
      if (spcPct != null) {
        return (
          null,
          (int.tryParse(spcPct.attr('val') ?? '100000') ?? 100000) / 1000.0,
        );
      }
      return (pt, pct);
    }

    final (spaceBefore, spaceBeforePct) =
        spacing(pPr?.child('spcBef'), base.spaceBeforePt, base.spaceBeforePct);
    final (spaceAfter, spaceAfterPct) =
        spacing(pPr?.child('spcAft'), base.spaceAfterPt, base.spaceAfterPct);
    final (lineSpacingPt, lineSpacingPct) =
        spacing(pPr?.child('lnSpc'), base.lineSpacingPt, base.lineSpacingPct);

    var bullet = base.bullet;
    if (pPr != null) {
      final buNone = pPr.child('buNone');
      final buChar = pPr.child('buChar');
      final buAutoNum = pPr.child('buAutoNum');
      final buBlip = pPr.child('buBlip');
      final buClr = pPr.child('buClr');
      final buClrTx = pPr.child('buClrTx');
      final buSzPct = pPr.child('buSzPct');
      final buSzPts = pPr.child('buSzPts');
      final buSzTx = pPr.child('buSzTx');
      final buFont = pPr.child('buFont');
      final buFontTx = pPr.child('buFontTx');

      Color? color = bullet?.color;
      if (buClr != null) color = cr.resolveColorElement(buClr);
      if (buClrTx != null) color = null;
      double? sizePct = bullet?.sizePct;
      double? sizePts = bullet?.sizePts;
      if (buSzPct != null) {
        sizePct =
            (int.tryParse(buSzPct.attr('val') ?? '100000') ?? 100000) / 1000.0;
        sizePts = null;
      }
      if (buSzPts != null) {
        sizePts = (int.tryParse(buSzPts.attr('val') ?? '0') ?? 0) / 100.0;
        sizePct = null;
      }
      if (buSzTx != null) {
        sizePct = null;
        sizePts = null;
      }
      String? font = bullet?.fontFamily;
      if (buFont != null) font = buFont.attr('typeface');
      if (buFontTx != null) font = null;

      if (buNone != null) {
        bullet = null;
      } else if (buChar != null) {
        bullet = BulletSpec(
          char: buChar.attr('char') ?? '•',
          color: color,
          sizePct: sizePct,
          sizePts: sizePts,
          fontFamily: font,
        );
      } else if (buAutoNum != null) {
        bullet = BulletSpec(
          isAutoNum: true,
          autoNumScheme: buAutoNum.attr('type') ?? 'arabicPeriod',
          startAt: int.tryParse(buAutoNum.attr('startAt') ?? '1') ?? 1,
          color: color,
          sizePct: sizePct,
          sizePts: sizePts,
          fontFamily: font,
        );
      } else if (buBlip != null) {
        bullet = BulletSpec(
          char: '•',
          color: color,
          sizePct: sizePct,
          sizePts: sizePts,
        );
      } else if (bullet != null) {
        bullet = BulletSpec(
          char: bullet.char,
          isAutoNum: bullet.isAutoNum,
          autoNumScheme: bullet.autoNumScheme,
          startAt: bullet.startAt,
          imageBytes: bullet.imageBytes,
          color: color,
          sizePct: sizePct,
          sizePts: sizePts,
          fontFamily: font,
        );
      }
    }

    return ParagraphProperties(
      alignment: alignment,
      spaceBeforePt: spaceBefore,
      spaceBeforePct: spaceBeforePct,
      spaceAfterPt: spaceAfter,
      spaceAfterPct: spaceAfterPct,
      lineSpacingPct: lineSpacingPct,
      lineSpacingPt: lineSpacingPt,
      marLeftEmu: marL,
      level: lvl,
      bullet: bullet,
      indentEmu: indent,
      tabStopsEmu: tabs,
      defaultTabEmu: defTab,
      distributed: distributed,
      rtl: rtl,
    );
  }

  RunProperties _parseRPr(
    XmlElement? rPr,
    ColorResolver cr, {
    RunProperties? inherit,
    String? partPath,
  }) {
    final base = inherit ?? const RunProperties();
    if (rPr == null) return base;

    final szAttr = rPr.attr('sz');
    final parsedSize =
        szAttr != null ? (int.tryParse(szAttr) ?? 0) / 100.0 : null;
    final fontSizePt = (parsedSize == 0 ? null : parsedSize) ?? base.fontSizePt;

    final spcAttr = rPr.attr('spc');
    final letterSpacingPt = spcAttr == null
        ? base.letterSpacingPt
        : (int.tryParse(spcAttr) ?? 0) / 100.0;

    final baselineAttr = rPr.attr('baseline');
    final baselinePct = baselineAttr == null
        ? base.baselinePct
        : (int.tryParse(baselineAttr) ?? 0) / 1000.0;

    final kernAttr = rPr.attr('kern');
    final kerningPt = kernAttr == null
        ? base.kerningPt
        : (int.tryParse(kernAttr) ?? 0) / 100.0;

    final capsType = rPr.attr('cap') ?? base.capsType;
    final bold = attrBool(rPr, 'b') ?? base.bold;
    final italic = attrBool(rPr, 'i') ?? base.italic;

    var underline = base.underline;
    var underlineStyle = base.underlineStyle;
    var underlineColor = base.underlineColor;
    final uVal = rPr.attr('u');
    if (uVal != null) {
      underline = uVal != 'none';
      underlineStyle = uVal;
    }
    final uFill = rPr.child('uFill');
    if (uFill != null) {
      underlineColor =
          cr.resolveColorElement(uFill.child('solidFill')) ?? underlineColor;
    } else {
      final uLn = rPr.child('uLn');
      if (uLn != null) {
        underlineColor =
            cr.resolveColorElement(uLn.child('solidFill')) ?? underlineColor;
      }
    }

    var strike = base.strikethrough;
    var doubleStrike = base.doubleStrikethrough;
    final strikeVal = rPr.attr('strike');
    if (strikeVal != null) {
      strike = strikeVal != 'noStrike';
      doubleStrike = strikeVal == 'dblStrike';
    }

    var color = base.color;
    var gradient = base.gradientFill;
    var noFill = base.noFill;
    final solidFill = rPr.child('solidFill');
    final gradFill = rPr.child('gradFill');
    if (solidFill != null) {
      color = cr.resolveColorElement(solidFill) ?? color;
      gradient = null;
      noFill = false;
    } else if (gradFill != null) {
      gradient = parseGradient(gradFill, cr);
      color = gradient?.stops.first.color ?? color;
      noFill = false;
    } else if (rPr.child('noFill') != null) {
      noFill = true;
    } else if (rPr.child('pattFill') != null) {
      color = cr.resolveColorElement(rPr.child('pattFill')!.child('fgClr')) ??
          color;
    }

    final hlink = rPr.child('hlinkClick');
    var hyperlink = base.hyperlink;
    var hyperlinkTarget = base.hyperlinkTarget;
    if (hlink != null) {
      hyperlink = true;
      final relationId = _extractRid(hlink);
      hyperlinkTarget = partPath == null || relationId == null
          ? null
          : _externalHyperlinks(partPath)[relationId];
      if (solidFill == null) color = cr.schemeColor('hlink');
      if (uVal == null) {
        underline = true;
        underlineStyle = 'sng';
      }
    }

    final highlight = rPr.child('highlight') != null
        ? cr.resolveColorElement(rPr.child('highlight'))
        : base.highlight;
    final lnEl = rPr.child('ln');
    final outline = lnEl != null ? parseLine(lnEl, cr) : base.outline;
    final effects = parseEffects(rPr.child('effectLst'), cr);

    var fontFamily = base.fontFamily;
    final latin = rPr.child('latin')?.attr('typeface');
    if (latin != null && latin.isNotEmpty) fontFamily = latin;
    final ea = rPr.child('ea')?.attr('typeface') ?? base.eastAsianFont;
    final cs = rPr.child('cs')?.attr('typeface') ?? base.complexFont;
    final sym = rPr.child('sym')?.attr('typeface') ?? base.symbolFont;

    return RunProperties(
      fontSizePt: fontSizePt,
      letterSpacingPt: letterSpacingPt,
      baselinePct: baselinePct,
      kerningPt: kerningPt,
      capsType: capsType,
      bold: bold,
      italic: italic,
      underline: underline,
      underlineStyle: underlineStyle,
      underlineColor: underlineColor,
      strikethrough: strike,
      doubleStrikethrough: doubleStrike,
      color: color,
      fontFamily: fontFamily,
      isPlaceholder: inherit != null,
      highlight: highlight,
      outline: outline,
      gradientFill: gradient,
      noFill: noFill,
      shadow:
          rPr.child('effectLst') != null ? effects?.outerShadow : base.shadow,
      glow: rPr.child('effectLst') != null ? effects?.glow : base.glow,
      eastAsianFont: ea,
      complexFont: cs,
      symbolFont: sym,
      hyperlink: hyperlink,
      hyperlinkTarget: hyperlinkTarget,
    );
  }

  TextBodyProperties _resolveBodyProps(
    XmlElement? localBodyPr,
    List<XmlElement> chain,
  ) {
    var resolved = TextBodyProperties.defaults;
    for (final inherited in chain) {
      resolved = _parseBodyPr(
        inherited.child('txBody')?.child('bodyPr'),
        inherit: resolved,
      );
    }
    return _parseBodyPr(localBodyPr, inherit: resolved);
  }

  TextBodyProperties _parseBodyPr(
    XmlElement? bodyPr, {
    TextBodyProperties? inherit,
  }) {
    final base = inherit ?? TextBodyProperties.defaults;
    if (bodyPr == null) return base;

    var vertAlign = base.vertAlign;
    switch (bodyPr.attr('anchor')) {
      case 'ctr':
        vertAlign = VerticalAlignment.middle;
      case 'b':
        vertAlign = VerticalAlignment.bottom;
      case 't':
      case 'just':
      case 'dist':
        vertAlign = VerticalAlignment.top;
    }

    final wrap = bodyPr.attr('wrap');
    final wordWrap = wrap == null ? base.wordWrap : wrap != 'none';

    var fontScale = base.fontScale;
    var lineSpaceReduction = base.lineSpaceReduction;
    var autoFit = base.autoFit;
    final normAutofit = bodyPr.child('normAutofit');
    if (normAutofit != null) {
      autoFit = 'norm';
      final fs = int.tryParse(normAutofit.attr('fontScale') ?? '');
      fontScale = fs != null ? fs / 100000.0 : 1.0;
      final lsr = int.tryParse(normAutofit.attr('lnSpcReduction') ?? '');
      lineSpaceReduction = lsr != null ? lsr / 100000.0 : 0.0;
    } else if (bodyPr.child('spAutoFit') != null) {
      autoFit = 'shape';
      fontScale = 1;
      lineSpaceReduction = 0;
    } else if (bodyPr.child('noAutofit') != null) {
      autoFit = 'none';
      fontScale = 1;
      lineSpaceReduction = 0;
    }

    return TextBodyProperties(
      vertAlign: vertAlign,
      wordWrap: wordWrap,
      insetLeftEmu: attrDouble(bodyPr, 'lIns') ?? base.insetLeftEmu,
      insetRightEmu: attrDouble(bodyPr, 'rIns') ?? base.insetRightEmu,
      insetTopEmu: attrDouble(bodyPr, 'tIns') ?? base.insetTopEmu,
      insetBottomEmu: attrDouble(bodyPr, 'bIns') ?? base.insetBottomEmu,
      fontScale: fontScale,
      lineSpaceReduction: lineSpaceReduction,
      vert: bodyPr.attr('vert') ?? base.vert,
      columns: int.tryParse(bodyPr.attr('numCol') ?? '') ?? base.columns,
      columnSpacingEmu: attrDouble(bodyPr, 'spcCol') ?? base.columnSpacingEmu,
      rotationDeg: bodyPr.attr('rot') != null
          ? (attrDouble(bodyPr, 'rot') ?? 0) / 60000.0
          : base.rotationDeg,
      anchorCenter: attrBool(bodyPr, 'anchorCtr') ?? base.anchorCenter,
      upright: attrBool(bodyPr, 'upright') ?? base.upright,
      autoFit: autoFit,
      warp: bodyPr.child('prstTxWarp')?.attr('prst') ?? base.warp,
    );
  }
}

/// Acesso somente-leitura às partes de um ZIP, descompactando cada parte só
/// quando ela é lida pela primeira vez.
class _LazyZipParts {
  final Map<String, ArchiveFile> _entries = {};
  final Map<String, Uint8List> _bytes = {};

  void load(Archive archive) {
    clear();
    for (final file in archive.files) {
      if (file.isFile) _entries[file.name] = file;
    }
  }

  Uint8List? operator [](String path) {
    final cached = _bytes[path];
    if (cached != null) return cached;
    final entry = _entries[path];
    if (entry == null) return null;
    final bytes = entry.readBytes() ?? Uint8List(0);
    // O ArchiveFile guarda sua própria cópia descompactada; libera-a para
    // manter só a referência deste cache.
    entry.clear();
    _entries.remove(path);
    _bytes[path] = bytes;
    return bytes;
  }

  /// Esquece bytes já lidos (a parte não será lida de novo).
  void forgetWhere(bool Function(String path) test) =>
      _bytes.removeWhere((path, _) => test(path));

  void clear() {
    _entries.clear();
    _bytes.clear();
  }
}
