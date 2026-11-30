import 'dart:ui';

import 'package:screen_retriever/screen_retriever.dart';

class PublicDisplayPlacement {
  const PublicDisplayPlacement({
    required this.displayId,
    required this.bounds,
    required this.fullScreen,
  });

  final String displayId;
  final Rect bounds;
  final bool fullScreen;
}

PublicDisplayPlacement choosePublicDisplay(
  List<Display> displays,
  Display primary,
  String preferredId,
) {
  if (displays.isEmpty) {
    throw ArgumentError.value(displays, 'displays', 'Nenhuma tela disponível.');
  }
  final primaryId = displays.any((display) => display.id == primary.id)
      ? primary.id
      : displays.first.id;
  final preferred =
      displays.where((display) => display.id == preferredId).firstOrNull;
  final secondary =
      displays.where((display) => display.id != primaryId).firstOrNull;
  final target = preferred ?? secondary ?? displays.first;
  final fullScreen = target.id != primaryId;
  final size = target.visibleSize ?? target.size;
  final position = target.visiblePosition ?? Offset.zero;
  return PublicDisplayPlacement(
    displayId: target.id,
    fullScreen: fullScreen,
    bounds: Rect.fromLTWH(
      position.dx,
      position.dy,
      fullScreen ? size.width : size.width * 0.8,
      fullScreen ? size.height : size.height * 0.8,
    ),
  );
}
