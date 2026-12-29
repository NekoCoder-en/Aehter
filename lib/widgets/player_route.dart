import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import 'full_player.dart';
import 'mini_player.dart';
import 'song_artwork.dart';

/// Abre el reproductor completo. Con [from] (posición del mini reproductor en
/// pantalla) la tarjeta crece hasta llenar la pantalla y la portada viaja a su
/// lugar; sin él, sube desde abajo.
Future<void> openFullPlayer(BuildContext context, {Rect? from, Color Function()? color}) {
  return Navigator.of(context, rootNavigator: true).push(
    _PlayerRoute(from: from, color: color ?? () => const Color(0xFF121212)),
  );
}

class _PlayerRoute extends PageRoute<void> {
  _PlayerRoute({required this.from, required this.color});

  final Rect? from;

  /// Color actual del mini reproductor; cambia si se salta de canción.
  final Color Function() color;
  final GlobalKey _pageKey = GlobalKey();
  final GlobalKey _artworkKey = GlobalKey();

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 450);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 320);

  // La curva va en el controlador y no en la vista, para que al arrastrar la
  // tarjeta siga al dedo y al soltarla continúe sin brincos.
  @override
  TickerFuture didPush() {
    super.didPush();
    return controller!.animateTo(1, duration: transitionDuration, curve: Curves.fastEaseInToSlowEaseOut);
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    controller!.animateBack(0, duration: reverseTransitionDuration, curve: Curves.easeOutCubic);
    return popped;
  }

  void _onDragUpdate(DragUpdateDetails details, double travel) {
    if (!isCurrent) return;
    controller!.value = (controller!.value - details.delta.dy / travel).clamp(0.02, 1.0);
  }

  void _onDragEnd(double velocity) {
    if (!isCurrent) return;
    final close = velocity > 700 || (velocity > -300 && controller!.value < 0.75);
    if (close) {
      navigator!.pop();
    } else {
      controller!.animateTo(1, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return KeyedSubtree(
      key: _pageKey,
      child: FullPlayer(
        initialColor: color(),
        artworkKey: _artworkKey,
        // Mientras la portada viaja, la del reproductor queda oculta.
        artworkTransition: from != null ? animation : null,
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final size = MediaQuery.sizeOf(context);
    final travel = from != null && from!.top > 0 ? from!.top : size.height;
    return _PlayerTransition(
      animation: animation,
      from: from,
      color: color,
      pageKey: _pageKey,
      artworkKey: _artworkKey,
      child: GestureDetector(
        onVerticalDragUpdate: (details) => _onDragUpdate(details, travel),
        onVerticalDragEnd: (details) => _onDragEnd(details.primaryVelocity ?? 0),
        onVerticalDragCancel: () {
          if (controller!.value < 1 && !controller!.isAnimating) _onDragEnd(0);
        },
        child: child,
      ),
    );
  }
}

class _PlayerTransition extends StatelessWidget {
  final Animation<double> animation;
  final Rect? from;
  final Color Function() color;
  final GlobalKey pageKey;
  final GlobalKey artworkKey;
  final Widget child;

  const _PlayerTransition({
    required this.animation,
    required this.from,
    required this.color,
    required this.pageKey,
    required this.artworkKey,
    required this.child,
  });

  /// Dónde queda la portada con el reproductor ya abierto.
  Rect? _artworkTarget() {
    final page = pageKey.currentContext?.findRenderObject();
    final artwork = artworkKey.currentContext?.findRenderObject();
    if (page is! RenderBox || artwork is! RenderBox) return null;
    if (!page.hasSize || !artwork.hasSize) return null;
    return artwork.localToGlobal(Offset.zero, ancestor: page) & artwork.size;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final full = Offset.zero & size;
    final origin = from;
    final start = origin ?? Rect.fromLTWH(0, size.height, size.width, size.height);

    final flyingArtwork = origin == null ? null : _FlyingArtwork(size: size.width - 48);
    final miniContent = origin == null
        ? null
        : const Material(type: MaterialType.transparency, child: MiniPlayerContent(showArtwork: false));

    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, page) {
        final t = animation.value.clamp(0.0, 1.0);
        final rect = Rect.lerp(start, full, t)!;
        final pageOpacity = origin == null ? 1.0 : ((t - 0.1) / 0.4).clamp(0.0, 1.0);
        final miniOpacity = (1 - t / 0.25).clamp(0.0, 1.0);
        final artworkStart = origin == null
            ? null
            : (origin.topLeft + MiniPlayerContent.artworkOffset) & const Size.square(PlayerArtwork.thumbnailSize);

        return Stack(
          children: [
            Positioned.fromRect(
              rect: rect,
              child: ClipRRect(
                clipBehavior: t == 1 ? Clip.none : Clip.antiAlias,
                borderRadius: BorderRadius.circular(origin == null ? 0 : MiniPlayer.radius * (1 - t)),
                child: ColoredBox(
                  color: color(),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // El reproductor siempre mide la pantalla completa: la
                      // tarjeta solo lo va descubriendo, sin recalcularlo.
                      OverflowBox(
                        alignment: Alignment.topCenter,
                        minWidth: size.width,
                        maxWidth: size.width,
                        minHeight: size.height,
                        maxHeight: size.height,
                        child: Opacity(opacity: pageOpacity, child: page),
                      ),
                      if (origin != null && miniOpacity > 0)
                        Positioned(
                          left: 0,
                          top: 0,
                          width: origin.width,
                          height: origin.height,
                          child: IgnorePointer(child: Opacity(opacity: miniOpacity, child: miniContent)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (artworkStart != null && t < 1)
              Positioned.fromRect(
                rect: Rect.lerp(artworkStart, _artworkTarget() ?? artworkStart, t)!,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5 * t),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        MiniPlayerContent.artworkRadius + (FullPlayer.artworkRadius - MiniPlayerContent.artworkRadius) * t,
                      ),
                      child: FittedBox(fit: BoxFit.cover, child: flyingArtwork),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Portada que viaja entre los dos reproductores. Mide siempre lo mismo y solo
/// se escala, así no se vuelve a decodificar en cada cuadro.
class _FlyingArtwork extends StatelessWidget {
  final double size;

  const _FlyingArtwork({required this.size});

  @override
  Widget build(BuildContext context) {
    final (id, url) = context.select<AudioManager, (int?, String?)>((m) {
      final song = m.currentSong;
      return (song?.id, song == null ? null : m.simulatedMetadata[song.data]?['artworkUrl']?.toString());
    });
    if (id == null) return SizedBox.square(dimension: size);
    return RepaintBoundary(child: PlayerArtwork(songId: id, artworkUrl: url, size: size));
  }
}
