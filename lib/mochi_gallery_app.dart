import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'services/gallery_store.dart';
import 'services/native_gallery_bridge.dart';

/// ============================================================================
/// MOCHI GALLERY — SOFT FLUID GLASS PERSONAL GALLERY APP (PURE FLUTTER)
/// Features:
/// - Soft Fluid Glass optical engine (Impeller GLSL shader + Matrix fallback,
///   crisp top/bottom light rim, tight soft side light rim, reactive pointer rim)
/// - Squishy SpringSimulation physics on buttons, cards, keypad & bottom dock
/// - Collections layout (Memories, Pinned with Edit, Albums, Featured Photos)
/// - Smart AI Analysis (Duplicates, Suggested Cleanup, Work Files, Videos)
/// - 3D Vertical Stacked Album Card Deck (coverflow swipe deck)
/// - Password / PIN Protected Hidden Album (default PIN: 1234 + Change PIN)
/// - Two-Stage Safe Delete Trash (30-day recovery, Restore & Empty Trash)
/// - Built-in Photo Editor (Adjustments, 7 Filters, Rotate/Flip/Crop, Markup)
/// - Library Date Grid (2/3/4 cols, Filters, Multi-Select), Lightbox, EXIF, Search
/// - Full Light Mode & Dark Mode support
/// ============================================================================

enum GalleryMediaKind { photo, video }

/// InheritedWidget controlling Clean (Default 120fps) vs Soft Fluid Glass across all screens & dialogs.
class MochiStyleScope extends InheritedWidget {
  final bool isGlass;
  const MochiStyleScope({super.key, required this.isGlass, required super.child});

  static bool isGlassOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MochiStyleScope>()?.isGlass ?? false;

  @override
  bool updateShouldNotify(covariant MochiStyleScope oldWidget) => oldWidget.isGlass != isGlass;
}

class PhotoEditParams {
  double brightness; // -0.5 .. 0.6
  double contrast; // 0.5 .. 1.7
  double saturation; // 0.0 .. 2.0
  double warmth; // -0.4 .. 0.5
  double vignette; // 0.0 .. 1.0
  int quarterTurns;
  bool flipH;
  bool flipV;
  String cropRatio; // free | 1:1 | 4:5 | 16:9
  List<DrawStroke> strokes;

  PhotoEditParams({
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.warmth = 0.0,
    this.vignette = 0.0,
    this.quarterTurns = 0,
    this.flipH = false,
    this.flipV = false,
    this.cropRatio = 'free',
    List<DrawStroke>? strokes,
  }) : strokes = strokes ?? <DrawStroke>[];

  PhotoEditParams copy() => PhotoEditParams(
        brightness: brightness,
        contrast: contrast,
        saturation: saturation,
        warmth: warmth,
        vignette: vignette,
        quarterTurns: quarterTurns,
        flipH: flipH,
        flipV: flipV,
        cropRatio: cropRatio,
        strokes: strokes.map((s) => DrawStroke(s.color, List<Offset>.from(s.points))).toList(),
      );

  Map<String, dynamic> toJson() => {
        'b': brightness,
        'c': contrast,
        's': saturation,
        'w': warmth,
        'v': vignette,
        'q': quarterTurns,
        'fh': flipH,
        'fv': flipV,
        'cr': cropRatio,
        'st': strokes
            .map((st) => {
                  'col': st.color.value,
                  'pts': st.points.map((pt) => [pt.dx, pt.dy]).toList(),
                })
            .toList(),
      };

  static PhotoEditParams fromJson(Map<String, dynamic> j) {
    final rawSt = (j['st'] as List?) ?? const [];
    final parsedStrokes = <DrawStroke>[];
    for (final s in rawSt) {
      if (s is Map) {
        final col = Color((s['col'] as num?)?.toInt() ?? 0xFFA855F7);
        final pts = <Offset>[];
        for (final pt in (s['pts'] as List?) ?? const []) {
          if (pt is List && pt.length >= 2) {
            pts.add(Offset((pt[0] as num).toDouble(), (pt[1] as num).toDouble()));
          }
        }
        parsedStrokes.add(DrawStroke(col, pts));
      }
    }
    return PhotoEditParams(
      brightness: (j['b'] as num?)?.toDouble() ?? 0.0,
      contrast: (j['c'] as num?)?.toDouble() ?? 1.0,
      saturation: (j['s'] as num?)?.toDouble() ?? 1.0,
      warmth: (j['w'] as num?)?.toDouble() ?? 0.0,
      vignette: (j['v'] as num?)?.toDouble() ?? 0.0,
      quarterTurns: (j['q'] as num?)?.toInt() ?? 0,
      flipH: j['fh'] == true,
      flipV: j['fv'] == true,
      cropRatio: (j['cr'] as String?) ?? 'free',
      strokes: parsedStrokes,
    );
  }
}

class DrawStroke {
  final Color color;
  final List<Offset> points;
  DrawStroke(this.color, this.points);
}

class GalleryItem {
  final String id;
  String title;
  final GalleryMediaKind kind;
  final String duration;
  final String dateGroup;
  final String dateStr;
  final String location;
  final double sizeMb;
  final String resolution;
  final String camera;
  String album;
  String? watermarkText;
  final String? contentUri;
  final int dateAddedMs;
  final bool isWork;
  final String? dupGroup;
  final bool isClutter;
  final String? clutterReason;
  final Color colorA;
  final Color colorB;
  final Color colorC;
  final String artKind;
  final List<String> tags;
  bool isFavorite;
  bool isHidden;
  bool isTrashed;
  int trashDaysLeft;
  PhotoEditParams edits;

  GalleryItem({
    required this.id,
    required this.title,
    required this.kind,
    this.duration = '',
    required this.dateGroup,
    required this.dateStr,
    required this.location,
    required this.sizeMb,
    required this.resolution,
    required this.camera,
    required this.album,
    this.isWork = false,
    this.dupGroup,
    this.isClutter = false,
    this.clutterReason,
    required this.colorA,
    required this.colorB,
    required this.colorC,
    required this.artKind,
    this.tags = const [],
    this.isFavorite = false,
    this.isHidden = false,
    this.isTrashed = false,
    this.trashDaysLeft = 30,
    this.watermarkText,
    this.contentUri,
    this.dateAddedMs = 0,
    PhotoEditParams? edits,
  }) : edits = edits ?? PhotoEditParams();
}

/// Loads `shaders/liquid_glass.frag` once for Impeller Soft Fluid Glass.
class _SoftFluidShaderHost {
  static ui.FragmentProgram? program;
  static bool _loading = false;

  static Future<void> ensureLoaded() async {
    if (program != null || _loading) return;
    _loading = true;
    try {
      program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } catch (_) {
      program = null;
    } finally {
      _loading = false;
    }
  }
}

/// Squishy Spring-Physics Tap Wrapper
class _SquishyTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const _SquishyTap({required this.child, this.onTap, this.onLongPress});

  @override
  State<_SquishyTap> createState() => _SquishyTapState();
}

class _SquishyTapState extends State<_SquishyTap> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  static const _spring = SpringDescription(mass: 1.0, stiffness: 320.0, damping: 16.0);

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController.unbounded(vsync: this, value: 0.0);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _press() => _ctrl.animateWith(SpringSimulation(_spring, _ctrl.value, 1.0, 2.0));
  void _release() => _ctrl.animateWith(SpringSimulation(_spring, _ctrl.value, 0.0, -2.5));

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _press(),
      onTapUp: (_) => _release(),
      onTapCancel: _release,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, child) {
          final v = _ctrl.value;
          final sx = (1.0 + v * 0.055).clamp(0.88, 1.14);
          final sy = (1.0 - v * 0.055).clamp(0.88, 1.14);
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(sx, sy, 1.0),
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Soft Fluid Glass Surface:
/// - Full-panel optical backdrop response (contrast + saturate + brightness)
/// - Crisp top/bottom 1.2px thin light rim (NOT softened)
/// - Tight ~3.5px soft feathered left/right side light rim (NO dark side shadow!)
/// - Interactive reactive cursor/touch rim glow!
/// 120fps Optimized Soft Fluid Glass Surface:
/// - IDENTICAL Soft Fluid Glass visual physics (optical backdrop response, crisp top/bottom light rim,
///   tight soft feathered side rim, reactive cursor/touch rim glow)
/// - ZERO widget rebuilds during touch/hover via ValueNotifier repaint listener + RepaintBoundary!
/// - `nestedInGlass`: skips redundant inner BackdropFilter when already inside a blurred glass parent!
class _SoftFluidGlass extends StatefulWidget {
  final bool isDark;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Gradient? tintGradient;
  final double blurSigma;
  final bool nestedInGlass;
  final Widget child;

  const _SoftFluidGlass({
    required this.isDark,
    required this.borderRadius,
    this.padding,
    this.tintGradient,
    this.blurSigma = 20.0,
    this.nestedInGlass = false,
    required this.child,
  });

  @override
  State<_SoftFluidGlass> createState() => _SoftFluidGlassState();
}

class _SoftFluidGlassState extends State<_SoftFluidGlass> {
  final ValueNotifier<Offset?> _ptrNotifier = ValueNotifier<Offset?>(null);

  static const _darkMatrix = <double>[
    2.7577, -1.1903, -0.1202, 0.0, -46.818,
    -0.3538, 1.9212, -0.1202, 0.0, -46.818,
    -0.3538, -1.1903, 2.9913, 0.0, -46.818,
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];
  static const _lightMatrix = <double>[
    2.0811, -0.7840, -0.0791, 0.0, -21.420,
    -0.2331, 1.5302, -0.0791, 0.0, -21.420,
    -0.2331, -0.7840, 2.2351, 0.0, -21.420,
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];

  @override
  void dispose() {
    _ptrNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final br = widget.borderRadius;
    final isGlass = MochiStyleScope.isGlassOf(context);

    // V6 CLEAN THEME (DEFAULT — ZERO BACKDROP BLUR, ZERO SHADER, PURE 120FPS ON MOBILE!)
    if (!isGlass) {
      final cleanBg = widget.nestedInGlass
          ? (isDark ? const Color(0xFF211E33) : const Color(0xFFF3F1FA))
          : (isDark ? const Color(0xFF191727) : Colors.white);
      final cleanBorder = isDark
          ? Colors.white.withOpacity(widget.nestedInGlass ? 0.08 : 0.10)
          : const Color(0xFF6C5CA8).withOpacity(0.13);
      return Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          borderRadius: br,
          gradient: widget.tintGradient,
          color: widget.tintGradient == null ? cleanBg : null,
          border: Border.all(color: cleanBorder, width: 1.0),
          boxShadow: widget.nestedInGlass
              ? null
              : [
                  BoxShadow(
                    color: isDark ? const Color(0x52000000) : const Color(0x14221648),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: widget.child,
      );
    }

    final radPx = br.topLeft.x;

    final body = RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: br,
          boxShadow: [
            BoxShadow(
              color: isDark ? const Color(0x5A000000) : const Color(0x1B221648),
              blurRadius: widget.nestedInGlass ? 12 : 22,
              offset: Offset(0, widget.nestedInGlass ? 4 : 7),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: br,
          child: widget.nestedInGlass
              ? CustomPaint(
                  foregroundPainter: _SoftFluidRimPainter(
                    borderRadius: br,
                    isDark: isDark,
                    pointerListenable: _ptrNotifier,
                    reactiveOnly: false,
                  ),
                  child: Container(
                    padding: widget.padding,
                    decoration: BoxDecoration(
                      borderRadius: br,
                      gradient: widget.tintGradient,
                      color: widget.tintGradient == null
                          ? (isDark ? const Color(0x2E141028) : const Color(0x5CFFFFFF))
                          : null,
                    ),
                    child: widget.child,
                  ),
                )
              : LayoutBuilder(
                  builder: (context, c) {
                    final prog = _SoftFluidShaderHost.program;
                    final useShader = prog != null &&
                        ui.ImageFilter.isShaderFilterSupported &&
                        c.hasBoundedWidth &&
                        c.hasBoundedHeight;

                    ui.ImageFilter filter;
                    if (useShader) {
                      final shader = prog.fragmentShader()
                        ..setFloat(0, c.maxWidth)
                        ..setFloat(1, c.maxHeight)
                        ..setFloat(2, radPx)
                        ..setFloat(3, 3.0)
                        ..setFloat(4, isDark ? 1.0 : 0.0)
                        ..setFloat(5, 0.0)
                        ..setFloat(6, widget.tintGradient != null ? 11.0 : 10.0);
                      final effBlur = math.max(4.0, widget.blurSigma - 3.0);
                      filter = ui.ImageFilter.compose(
                        outer: ui.ImageFilter.shader(shader),
                        inner: ui.ImageFilter.blur(sigmaX: effBlur, sigmaY: effBlur, tileMode: TileMode.mirror),
                      );
                    } else {
                      filter = ui.ImageFilter.compose(
                        outer: ColorFilter.matrix(isDark ? _darkMatrix : _lightMatrix),
                        inner: ui.ImageFilter.blur(sigmaX: widget.blurSigma, sigmaY: widget.blurSigma),
                      );
                    }

                    return BackdropFilter(
                      filter: filter,
                      child: CustomPaint(
                        foregroundPainter: _SoftFluidRimPainter(
                          borderRadius: br,
                          isDark: isDark,
                          pointerListenable: _ptrNotifier,
                          reactiveOnly: useShader,
                        ),
                        child: Container(
                          padding: widget.padding,
                          decoration: BoxDecoration(
                            borderRadius: br,
                            gradient: useShader ? null : widget.tintGradient,
                            color: useShader
                                ? Colors.transparent
                                : (widget.tintGradient == null
                                    ? (isDark ? const Color(0x2E0C0818) : const Color(0x52FFFFFF))
                                    : null),
                          ),
                          child: widget.child,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );

    return MouseRegion(
      opaque: false,
      onHover: (e) => _ptrNotifier.value = e.localPosition,
      onExit: (_) => _ptrNotifier.value = null,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => _ptrNotifier.value = e.localPosition,
        onPointerMove: (e) => _ptrNotifier.value = e.localPosition,
        onPointerUp: (_) => _ptrNotifier.value = null,
        onPointerCancel: (_) => _ptrNotifier.value = null,
        child: body,
      ),
    );
  }
}

class _SoftFluidRimPainter extends CustomPainter {
  final BorderRadius borderRadius;
  final bool isDark;
  final ValueNotifier<Offset?> pointerListenable;
  final bool reactiveOnly;

  _SoftFluidRimPainter({
    required this.borderRadius,
    required this.isDark,
    required this.pointerListenable,
    this.reactiveOnly = false,
  }) : super(repaint: pointerListenable);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect);
    final stroke = rrect.deflate(0.65);
    final rad = math.min(borderRadius.topLeft.x, math.min(size.width, size.height) * 0.5);
    final hFade = ((rad * 0.90) / math.max(1.0, size.width)).clamp(0.10, 0.36);
    final vFade = ((rad * 0.72) / math.max(1.0, size.height)).clamp(0.14, 0.38);

    if (!reactiveOnly) {
      // 1. Tight ~3.5px soft feathered side light rim ONLY on left & right
      canvas.save();
      canvas.clipRRect(rrect);
      final sideCol = Colors.white.withOpacity(isDark ? 0.26 : 0.40);
      canvas.drawRRect(
        rrect.deflate(1.1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.8)
          ..shader = ui.Gradient.linear(
            Offset(0, size.height * 0.5),
            Offset(size.width, size.height * 0.5),
            [sideCol, Colors.transparent, Colors.transparent, sideCol],
            [0.0, hFade, 1.0 - hFade, 1.0],
          ),
      );
      canvas.restore();

      // 2. Exact crisp 1.2px Liquid Glass light rim on top & bottom ONLY
      canvas.drawRRect(
        stroke,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.20
          ..shader = ui.Gradient.linear(
            Offset(size.width * 0.5, 0),
            Offset(size.width * 0.5, size.height),
            [Colors.white.withOpacity(0.48), Colors.transparent, Colors.transparent, Colors.white.withOpacity(0.38)],
            [0.0, vFade, 1.0 - vFade, 1.0],
          ),
      );
    }

    // 3. Split Reactive Cursor/Touch Rim Light (Repaints ONLY the 1px rim without rebuilding widgets!)
    final pointer = pointerListenable.value;
    if (pointer != null) {
      final px = pointer.dx;
      final py = pointer.dy.clamp(0.0, size.height);
      final sideReach = math.min(96.0, math.max(44.0, size.width * 0.45));
      final leftG = (1.0 - (px.abs() / sideReach)).clamp(0.0, 1.0);
      final rightG = (1.0 - ((size.width - px).abs() / sideReach)).clamp(0.0, 1.0);
      if (leftG > 0.02 || rightG > 0.02) {
        canvas.save();
        canvas.clipRRect(rrect);
        if (leftG > 0.02) {
          canvas.drawOval(
            Rect.fromCenter(center: Offset(0, py), width: 22.0, height: math.max(30.0, size.height * 0.56)),
            Paint()
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.2)
              ..color = Colors.white.withOpacity((isDark ? 0.28 : 0.42) * math.pow(leftG, 1.4)),
          );
        }
        if (rightG > 0.02) {
          canvas.drawOval(
            Rect.fromCenter(center: Offset(size.width, py), width: 22.0, height: math.max(30.0, size.height * 0.56)),
            Paint()
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.2)
              ..color = Colors.white.withOpacity((isDark ? 0.28 : 0.42) * math.pow(rightG, 1.4)),
          );
        }
        canvas.restore();
      }
      final dTop = py.abs();
      final dBot = (size.height - py).abs();
      final dTB = math.min(dTop, dBot);
      final tbReach = math.min(80.0, math.max(40.0, size.height * 0.65));
      final tbG = (1.0 - (dTB / tbReach)).clamp(0.0, 1.0);
      if (tbG > 0.02) {
        final edgeY = dTop <= dBot ? 0.0 : size.height;
        canvas.drawRRect(
          stroke,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.35
            ..shader = ui.Gradient.radial(
              Offset(px.clamp(0.0, size.width), edgeY),
              math.max(48.0, math.min(115.0, size.width * 0.42)),
              [Colors.white.withOpacity(0.74 * math.pow(tbG, 1.5)), Colors.transparent],
            ),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SoftFluidRimPainter old) =>
      old.borderRadius != borderRadius ||
      old.isDark != isDark ||
      old.pointerListenable != pointerListenable ||
      old.reactiveOnly != reactiveOnly;
}

class _SoftFluidOrb extends StatelessWidget {
  final double size;
  final bool isDark;
  final Widget child;
  final VoidCallback? onTap;
  const _SoftFluidOrb({required this.size, required this.isDark, required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    final orb = SizedBox(
      width: size,
      height: size,
      child: _SoftFluidGlass(
        isDark: isDark,
        borderRadius: BorderRadius.circular(size),
        blurSigma: 20.0,
        child: Center(child: child),
      ),
    );
    return onTap != null ? _SquishyTap(onTap: onTap, child: orb) : orb;
  }
}

/// Smooth Fade + Scale Reveal PageRoute (120Hz Butter Feel!)
PageRouteBuilder<T> _smoothRevealRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 340),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) {
        final c = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: c,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(c),
            child: child,
          ),
        );
      },
    );

/// Universal Gliding Soft Fluid Glass Segmented Switch (Spring Droplet!)
class _SoftFluidSegmentedSwitch extends StatefulWidget {
  final bool isDark;
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final double height;
  final bool neutralDroplet;

  const _SoftFluidSegmentedSwitch({
    required this.isDark,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    this.height = 36.0,
    this.neutralDroplet = false,
  });

  @override
  State<_SoftFluidSegmentedSwitch> createState() => _SoftFluidSegmentedSwitchState();
}

class _SoftFluidSegmentedSwitchState extends State<_SoftFluidSegmentedSwitch> with SingleTickerProviderStateMixin {
  late final AnimationController _spring;
  static const _desc = SpringDescription(mass: 1.0, stiffness: 340.0, damping: 24.0);

  @override
  void initState() {
    super.initState();
    _spring = AnimationController.unbounded(vsync: this, value: widget.selectedIndex.toDouble());
  }

  @override
  void didUpdateWidget(covariant _SoftFluidSegmentedSwitch old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) {
      final dir = widget.selectedIndex > old.selectedIndex ? 1.4 : -1.4;
      _spring.animateWith(SpringSimulation(_desc, _spring.value, widget.selectedIndex.toDouble(), dir));
    }
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: _SoftFluidGlass(
        isDark: widget.isDark,
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.all(3.5),
        child: LayoutBuilder(
          builder: (_, box) {
            final n = widget.labels.length;
            final slotW = box.maxWidth / math.max(1, n);
            return Stack(
              children: [
                AnimatedBuilder(
                  animation: _spring,
                  builder: (_, __) {
                    final v = _spring.value.clamp(0.0, (n - 1).toDouble());
                    return Positioned(
                      left: v * slotW,
                      top: 0,
                      bottom: 0,
                      width: slotW,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: widget.neutralDroplet
                              ? null
                              : const LinearGradient(colors: [Color(0xC28B5CF6), Color(0xBA38BDF8)]),
                          color: widget.neutralDroplet ? const Color(0x36FFFFFF) : null,
                          border: Border.all(color: Colors.white.withOpacity(0.36), width: 1.0),
                        ),
                      ),
                    );
                  },
                ),
                Row(
                  children: List.generate(n, (i) {
                    final active = i == widget.selectedIndex;
                    return Expanded(
                      child: _SquishyTap(
                        onTap: () => widget.onChanged(i),
                        child: Center(
                          child: Text(
                            widget.labels[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.4,
                              fontWeight: FontWeight.w700,
                              color: active
                                  ? Colors.white
                                  : (widget.isDark ? const Color(0xB8FFFFFF) : const Color(0xFF5D5676)),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// High-Res Procedural Photo Artwork Renderer + Live PhotoEditParams Filter/Transform/Markup!
class _DeviceMediaImage extends StatefulWidget {
  final String contentUri;
  final bool isVideo;
  final bool fullRes;
  final Widget fallback;

  const _DeviceMediaImage({
    required this.contentUri,
    required this.isVideo,
    required this.fullRes,
    required this.fallback,
  });

  @override
  State<_DeviceMediaImage> createState() => _DeviceMediaImageState();
}

class _DeviceMediaImageState extends State<_DeviceMediaImage> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _DeviceMediaImage old) {
    super.didUpdateWidget(old);
    if (old.contentUri != widget.contentUri || old.fullRes != widget.fullRes) {
      _load();
    }
  }

  Future<void> _load() async {
    final cached = NativeGalleryBridge.getCachedThumb(widget.contentUri, size: 320);
    if (cached != null && !widget.fullRes) {
      if (mounted) setState(() => _bytes = cached);
      return;
    }
    if (cached != null && mounted && _bytes == null) {
      setState(() => _bytes = cached);
    }
    final loaded = widget.fullRes && !widget.isVideo
        ? await NativeGalleryBridge.loadFullBytes(widget.contentUri, maxDim: 1800)
        : await NativeGalleryBridge.loadThumbnail(widget.contentUri, size: widget.fullRes ? 720 : 320, isVideo: widget.isVideo);
    if (mounted && loaded != null && loaded.isNotEmpty) {
      setState(() => _bytes = loaded);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes == null) return widget.fallback;
    return Image.memory(
      _bytes!,
      fit: BoxFit.cover,
      cacheWidth: widget.fullRes ? null : 360,
      gaplessPlayback: true,
      filterQuality: widget.fullRes ? FilterQuality.medium : FilterQuality.low,
    );
  }
}

class _GalleryArtwork extends StatelessWidget {
  final GalleryItem item;
  final PhotoEditParams? overrideEdits;
  final bool ignoreEdits;
  final bool fullRes;

  const _GalleryArtwork({required this.item, this.overrideEdits, this.ignoreEdits = false, this.fullRes = false});

  List<double> _buildColorMatrix(PhotoEditParams e) {
    final c = e.contrast;
    final b = e.brightness * 255.0;
    final s = e.saturation;
    final w = e.warmth;
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final rW = 1.0 + math.max(0.0, w) * 0.24;
    final bW = 1.0 + math.max(0.0, -w) * 0.24 - math.max(0.0, w) * 0.14;
    final t = 0.5 * (1.0 - c) * 255.0 + b;
    return [
      (lr * (1 - s) + s) * c * rW, lg * (1 - s) * c * rW, lb * (1 - s) * c * rW, 0, t,
      lr * (1 - s) * c, (lg * (1 - s) + s) * c, lb * (1 - s) * c, 0, t,
      lr * (1 - s) * c * bW, lg * (1 - s) * c * bW, (lb * (1 - s) + s) * c * bW, 0, t,
      0, 0, 0, 1, 0,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final e = ignoreEdits ? PhotoEditParams() : (overrideEdits ?? item.edits);
    final placeholder = CustomPaint(
      painter: _GalleryArtPainter(item: item),
      size: Size.infinite,
    );
    Widget art = (item.contentUri != null && item.contentUri!.isNotEmpty)
        ? _DeviceMediaImage(
            contentUri: item.contentUri!,
            isVideo: item.kind == GalleryMediaKind.video,
            fullRes: fullRes,
            fallback: placeholder,
          )
        : placeholder;
    art = ColorFiltered(colorFilter: ColorFilter.matrix(_buildColorMatrix(e)), child: art);
    if (e.flipH || e.flipV) {
      art = Transform.scale(scaleX: e.flipH ? -1.0 : 1.0, scaleY: e.flipV ? -1.0 : 1.0, child: art);
    }
    if (e.quarterTurns != 0) {
      art = RotatedBox(quarterTurns: e.quarterTurns, child: art);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        art,
        if (e.vignette > 0.01)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 0.92,
                  colors: [Colors.transparent, Colors.black.withOpacity((e.vignette * 0.76).clamp(0.0, 0.82))],
                ),
              ),
            ),
          ),
        if (e.strokes.isNotEmpty)
          IgnorePointer(
            child: CustomPaint(painter: _MarkupPainter(strokes: e.strokes)),
          ),
        if (item.watermarkText != null && item.watermarkText!.isNotEmpty)
          IgnorePointer(
            child: Center(
              child: Transform.rotate(
                angle: -0.45,
                child: Text(
                  item.watermarkText!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withOpacity(0.42), fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 1.0),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MarkupPainter extends CustomPainter {
  final List<DrawStroke> strokes;
  const _MarkupPainter({required this.strokes});

  @override
  void paint(Canvas canvas, Size size) {
    for (final st in strokes) {
      if (st.points.length < 2) continue;
      final p = Paint()
        ..color = st.color
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(st.points.first.dx * size.width, st.points.first.dy * size.height);
      for (int i = 1; i < st.points.length; i++) {
        path.lineTo(st.points[i].dx * size.width, st.points[i].dy * size.height);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _MarkupPainter old) => true;
}

class _GalleryArtPainter extends CustomPainter {
  final GalleryItem item;
  const _GalleryArtPainter({required this.item});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(size.width, size.height),
          [item.colorA, item.colorB, item.colorC],
          const [0.0, 0.52, 1.0],
        ),
    );
    final w = size.width, h = size.height;
    if (item.artKind == 'sunset') {
      canvas.drawCircle(
        Offset(w * 0.5, h * 0.55),
        w * 0.24,
        Paint()..color = const Color(0xCCFFE8B6)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
      );
      canvas.drawRect(Rect.fromLTWH(0, h * 0.66, w, h * 0.34), Paint()..color = const Color(0xC8140E26));
    } else if (item.artKind == 'glacier') {
      final ice = Path()
        ..moveTo(w * 0.16, h * 0.68)
        ..lineTo(w * 0.44, h * 0.30)
        ..lineTo(w * 0.65, h * 0.52)
        ..lineTo(w * 0.80, h * 0.40)
        ..lineTo(w * 0.92, h * 0.68)
        ..close();
      canvas.drawPath(ice, Paint()..color = const Color(0xD8BAE6FD));
      canvas.drawRect(Rect.fromLTWH(0, h * 0.68, w, h * 0.32), Paint()..color = const Color(0xB80F172A));
    } else if (item.artKind == 'work') {
      final card = RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.12, w * 0.80, h * 0.76), const Radius.circular(18));
      canvas.drawRRect(card, Paint()..color = const Color(0x28FFFFFF));
      canvas.drawRRect(card, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = const Color(0x55FFFFFF));
      final barColors = [const Color(0xFFA855F7), const Color(0xFF38BDF8), const Color(0xFFF472B6), const Color(0xFF34D399)];
      for (int i = 0; i < 4; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * (0.16 + i * 0.04), h * (0.36 + i * 0.11), w * (0.58 - i * 0.06), h * 0.065), const Radius.circular(8)),
          Paint()..color = barColors[i],
        );
      }
    } else if (item.artKind == 'cat') {
      canvas.drawCircle(Offset(w * 0.5, h * 0.54), w * 0.25, Paint()..color = const Color(0xFFFFF7ED));
      canvas.drawCircle(Offset(w * 0.41, h * 0.52), w * 0.032, Paint()..color = const Color(0xFF1E1B4B));
      canvas.drawCircle(Offset(w * 0.59, h * 0.52), w * 0.032, Paint()..color = const Color(0xFF1E1B4B));
      canvas.drawCircle(Offset(w * 0.50, h * 0.58), w * 0.022, Paint()..color = const Color(0xFFFB7185));
    } else if (item.artKind == 'clutter') {
      final p = Paint()..color = const Color(0x36FFFFFF)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.18, w * 0.76, h * 0.12), const Radius.circular(8)), p);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.36, w * 0.58, h * 0.32), const Radius.circular(10)), p);
    } else {
      canvas.drawCircle(
        Offset(w * 0.5, h * 0.48),
        w * 0.24,
        Paint()..color = const Color(0x55FFFFFF)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GalleryArtPainter old) => old.item.id != item.id;
}

/// ============================================================================
/// MAIN UNIFIED MOCHI GALLERY SCREEN
/// ============================================================================
class MochiGalleryScreen extends StatefulWidget {
  final bool isDark;
  final bool isGlass;
  final VoidCallback onToggleTheme;
  final ValueChanged<bool> onSetGlass;

  const MochiGalleryScreen({
    super.key,
    required this.isDark,
    required this.isGlass,
    required this.onToggleTheme,
    required this.onSetGlass,
  });

  @override
  State<MochiGalleryScreen> createState() => _MochiGalleryScreenState();
}

class _MochiGalleryScreenState extends State<MochiGalleryScreen> with TickerProviderStateMixin {
  int _tabIdx = 1; // 0 = Library, 1 = Collections
  String _libFilter = 'all';
  int _gridCols = 3;
  bool _selectMode = false;
  final Set<String> _selectedIds = <String>{};
  bool _editPinned = false;
  bool _analyzing = false;
  String _sortMode = 'added'; // 'capture' | 'added'
  GalleryItem? _wallpaperItem;
  late final AnimationController _radarCtrl;
  bool _hasDevicePerm = false;
  // V3 Secret Gestures: Top Pull-Down & Hold = Hidden Album · Bottom Pull-Up & Hold = Trash Bin
  String? _secretDir; // 'top' | 'bottom'
  double _secretProgress = 0.0; // 0..1
  Timer? _secretHoldTimer;
  double _secretPullPx = 0.0;

  // Collapsible sections in Collections
  bool _memCollapsed = false;
  bool _pinCollapsed = false;
  bool _albCollapsed = false;

  // Hidden Vault PIN (default: 1234)
  String _vaultPin = '1234';
  bool _vaultUnlocked = false;

  final List<String> _pinnedKeys = ['favorites', 'work', 'videos', 'duplicates', 'clutter'];
  final List<String> _customAlbums = ['At the Lake', 'Work & Studio', 'Spring in Bloom', 'My Cats', 'Reykjavik Trip'];

  late List<GalleryItem> _items;
  late final AnimationController _navDropletSpring;
  static const _dropDesc = SpringDescription(mass: 1.0, stiffness: 320.0, damping: 22.0);

  final Set<String> _deletedForeverIds = <String>{};

  @override
  void initState() {
    super.initState();
    _SoftFluidShaderHost.ensureLoaded();
    _navDropletSpring = AnimationController.unbounded(vsync: this, value: 1.0);
    _radarCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
    _vaultPin = GalleryStore.vaultPin;
    _items = _seedGalleryItems();
    _restoreFromSnapshot();
    _syncRealDeviceMedia(autoPrompt: false);
  }

  String _fmtDurationMs(int ms) {
    final s = math.max(1, (ms / 1000).round());
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  String _dateGroupFor(int ms) {
    if (ms <= 0) return 'Earlier';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final diff = now.difference(dt).inDays;
    if (diff <= 0 && dt.day == now.day) return 'Today';
    if (diff <= 1) return 'Yesterday';
    if (diff <= 7) return 'This Week';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.year}';
  }

  String _dateStrFor(int ms) {
    if (ms <= 0) return 'Saved';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  Future<void> _syncRealDeviceMedia({bool autoPrompt = false}) async {
    if (!NativeGalleryBridge.isSupported) return;
    bool ok = await NativeGalleryBridge.hasPermissions();
    if (!ok && autoPrompt) {
      ok = await NativeGalleryBridge.requestPermissions();
    }
    if (!mounted) return;
    setState(() => _hasDevicePerm = ok);
    if (!ok) return;

    final recs = await NativeGalleryBridge.queryMedia(limit: 360);
    if (!mounted || recs.isEmpty) return;

    // On-device real duplicate hash grouping (matching exact byte size + dimensions)
    final sizeKeyCount = <String, int>{};
    for (final r in recs) {
      final k = '${r.sizeBytes}_${r.width}x${r.height}';
      sizeKeyCount[k] = (sizeKeyCount[k] ?? 0) + 1;
    }

    final realItems = <GalleryItem>[];
    final realAlbums = <String>{};
    for (final r in recs) {
      if (_deletedForeverIds.contains(r.id)) continue;
      final lower = '${r.name} ${r.album}'.toLowerCase();
      final isWork = RegExp(r'(work|studio|apex|design|export|render|canva|figma|menu|slide|doc|edit|pdf)').hasMatch(lower) || r.mime == 'image/png';
      final isClutter = RegExp(r'(screenshot|screen_shot|temp|cache|blur|img_000)').hasMatch(lower) || (!r.isVideo && r.sizeBytes < 65 * 1024);
      final sk = '${r.sizeBytes}_${r.width}x${r.height}';
      final dupG = (sizeKeyCount[sk] ?? 0) > 1 ? 'dup_$sk' : null;
      final alb = r.album.trim().isEmpty ? 'Camera' : r.album.trim();
      realAlbums.add(alb);

      realItems.add(GalleryItem(
        id: r.id,
        title: r.name.replaceAll(RegExp(r'\.[^.]+$'), ''),
        kind: r.isVideo ? GalleryMediaKind.video : GalleryMediaKind.photo,
        duration: r.isVideo ? _fmtDurationMs(r.durationMs) : '',
        dateGroup: _dateGroupFor(r.dateAddedMs),
        dateStr: _dateStrFor(r.dateAddedMs),
        location: alb,
        sizeMb: math.max(0.05, r.sizeBytes / (1024.0 * 1024.0)),
        resolution: r.width > 0 && r.height > 0 ? '${r.width} × ${r.height}' : r.mime.toUpperCase(),
        camera: alb,
        album: alb,
        isWork: isWork,
        dupGroup: dupG,
        isClutter: isClutter,
        clutterReason: isClutter ? 'Screenshot / Temp · ${(r.sizeBytes / (1024.0 * 1024.0)).toStringAsFixed(1)} MB' : null,
        colorA: const Color(0xFF1E1B4B),
        colorB: const Color(0xFF4C1D95),
        colorC: const Color(0xFF0E7490),
        artKind: 'sunset',
        contentUri: r.uri,
        dateAddedMs: r.dateAddedMs,
        tags: [alb.toLowerCase(), if (r.isVideo) 'video' else 'photo', if (isWork) 'work'],
      ));
    }

    setState(() {
      _items = realItems;
      for (final a in realAlbums) {
        if (!_customAlbums.contains(a)) _customAlbums.add(a);
      }
      _customAlbums.removeWhere((a) => !realAlbums.contains(a) && !_items.any((m) => m.album == a));
      if (_customAlbums.isEmpty && realAlbums.isNotEmpty) _customAlbums.addAll(realAlbums.take(6));
    });
    _restoreFromSnapshot();
    if (mounted) setState(() {});
  }

  void _restoreFromSnapshot() {
    final snap = GalleryStore.loadSnapshot();
    if (snap == null) return;
    try {
      final pin = snap['vaultPin'] as String?;
      if (pin != null && pin.length == 4) _vaultPin = pin;
      final sort = snap['sortMode'] as String?;
      if (sort == 'capture' || sort == 'added') _sortMode = sort;
      final cols = (snap['gridCols'] as num?)?.toInt();
      if (cols != null && (cols == 2 || cols == 3 || cols == 4)) _gridCols = cols;
      final filt = snap['libFilter'] as String?;
      if (filt != null && const ['all', 'photo', 'video', 'work', 'fav'].contains(filt)) _libFilter = filt;
      final albs = (snap['customAlbums'] as List?)?.whereType<String>().toList();
      if (albs != null && albs.isNotEmpty) {
        _customAlbums
          ..clear()
          ..addAll(albs);
      }
      final pins = (snap['pinnedKeys'] as List?)?.whereType<String>().toList();
      if (pins != null && pins.isNotEmpty) {
        _pinnedKeys
          ..clear()
          ..addAll(pins);
      }
      final del = (snap['deletedForever'] as List?)?.whereType<String>();
      if (del != null) {
        _deletedForeverIds
          ..clear()
          ..addAll(del);
        _items.removeWhere((m) => _deletedForeverIds.contains(m.id));
      }
      final itemMeta = snap['itemMeta'] as Map?;
      if (itemMeta != null) {
        for (final m in _items) {
          final raw = itemMeta[m.id];
          if (raw is Map<String, dynamic>) {
            if (raw['title'] is String) m.title = raw['title'] as String;
            if (raw['album'] is String) m.album = raw['album'] as String;
            if (raw['wm'] is String?) m.watermarkText = raw['wm'] as String?;
            if (raw['fav'] is bool) m.isFavorite = raw['fav'] as bool;
            if (raw['hid'] is bool) m.isHidden = raw['hid'] as bool;
            if (raw['trsh'] is bool) m.isTrashed = raw['trsh'] as bool;
            if (raw['days'] is num) m.trashDaysLeft = (raw['days'] as num).toInt();
            if (raw['edits'] is Map<String, dynamic>) {
              m.edits = PhotoEditParams.fromJson(raw['edits'] as Map<String, dynamic>);
            }
          }
        }
      }
      final wpId = snap['wallpaperId'] as String?;
      if (wpId != null) {
        for (final m in _items) {
          if (m.id == wpId) {
            _wallpaperItem = m;
            break;
          }
        }
      }
    } catch (_) {}
  }

  void _persistState() {
    GalleryStore.setVaultPin(_vaultPin);
    final meta = <String, dynamic>{};
    for (final m in _items) {
      meta[m.id] = {
        'title': m.title,
        'album': m.album,
        'wm': m.watermarkText,
        'fav': m.isFavorite,
        'hid': m.isHidden,
        'trsh': m.isTrashed,
        'days': m.trashDaysLeft,
        'edits': m.edits.toJson(),
      };
    }
    GalleryStore.saveSnapshot({
      'v': 4,
      'vaultPin': _vaultPin,
      'sortMode': _sortMode,
      'gridCols': _gridCols,
      'libFilter': _libFilter,
      'customAlbums': _customAlbums,
      'pinnedKeys': _pinnedKeys,
      'deletedForever': _deletedForeverIds.toList(),
      'wallpaperId': _wallpaperItem?.id,
      'itemMeta': meta,
    });
  }

  @override
  void dispose() {
    _secretHoldTimer?.cancel();
    _radarCtrl.dispose();
    _navDropletSpring.dispose();
    super.dispose();
  }

  List<GalleryItem> _seedGalleryItems() => [
        GalleryItem(id: 'm1', title: 'Golden Lake Horizon', kind: GalleryMediaKind.photo, dateGroup: 'Today', dateStr: 'Dec 15, 2026', location: 'Inya Lake, Yangon', sizeMb: 4.8, resolution: '4032 × 3024', camera: 'iPhone 13 Pro Max · f/1.5', album: 'At the Lake', dupGroup: 'dup_lake', colorA: const Color(0xFF1E3A5F), colorB: const Color(0xFF4F46E5), colorC: const Color(0xFFF472B6), artKind: 'sunset', isFavorite: true, tags: ['sunset', 'lake']),
        GalleryItem(id: 'm2', title: 'Golden Lake Horizon (Copy)', kind: GalleryMediaKind.photo, dateGroup: 'Today', dateStr: 'Dec 15, 2026', location: 'Inya Lake, Yangon', sizeMb: 4.6, resolution: '4032 × 3024', camera: 'iPhone 13 Pro Max · f/1.5', album: 'At the Lake', dupGroup: 'dup_lake', colorA: const Color(0xFF1E3A5F), colorB: const Color(0xFF4F46E5), colorC: const Color(0xFFF472B6), artKind: 'sunset', tags: ['sunset', 'duplicate']),
        GalleryItem(id: 'm3', title: 'Apex Commercial Reel 4K', kind: GalleryMediaKind.video, duration: '0:36', dateGroup: 'Today', dateStr: 'Dec 15, 2026', location: 'Apex Studio', sizeMb: 48.4, resolution: '3840 × 2160 · 60fps', camera: 'After Effects Export · HEVC', album: 'Work & Studio', isWork: true, colorA: const Color(0xFF1E1B4B), colorB: const Color(0xFF6D28D9), colorC: const Color(0xFF0EA5E9), artKind: 'work', isFavorite: true, tags: ['work', 'video', '4k']),
        GalleryItem(id: 'm4', title: 'Reykjavik Glacier Drift', kind: GalleryMediaKind.photo, dateGroup: 'Today', dateStr: 'Dec 15, 2026', location: 'Reykjavik, Iceland', sizeMb: 5.2, resolution: '4032 × 3024', camera: 'iPhone 13 Pro Max · ProRAW', album: 'Reykjavik Trip', colorA: const Color(0xFF0F172A), colorB: const Color(0xFF1E40AF), colorC: const Color(0xFF38BDF8), artKind: 'glacier', isFavorite: true, tags: ['ice', 'travel']),
        GalleryItem(id: 'm5', title: 'Cozy Kitten Morning', kind: GalleryMediaKind.photo, dateGroup: 'Yesterday', dateStr: 'Dec 14, 2026', location: 'Home, Yangon', sizeMb: 3.1, resolution: '3024 × 3024', camera: 'Redmi Turbo 3 · 50MP', album: 'My Cats', dupGroup: 'dup_cat', colorA: const Color(0xFFFDE68A), colorB: const Color(0xFFFBCFE8), colorC: const Color(0xFFC4B5FD), artKind: 'cat', isFavorite: true, tags: ['cat', 'pet']),
        GalleryItem(id: 'm6', title: 'Cozy Kitten Morning (Burst)', kind: GalleryMediaKind.photo, dateGroup: 'Yesterday', dateStr: 'Dec 14, 2026', location: 'Home, Yangon', sizeMb: 2.9, resolution: '3024 × 3024', camera: 'Redmi Turbo 3 · Burst', album: 'My Cats', dupGroup: 'dup_cat', colorA: const Color(0xFFFDE68A), colorB: const Color(0xFFFBCFE8), colorC: const Color(0xFFC4B5FD), artKind: 'cat', tags: ['cat', 'duplicate']),
        GalleryItem(id: 'm7', title: 'OASIX 4K Menu Layout', kind: GalleryMediaKind.photo, dateGroup: 'Yesterday', dateStr: 'Dec 14, 2026', location: 'Apex Studio', sizeMb: 12.6, resolution: '3840 × 2160 · PNG', camera: 'Adobe Illustrator Export', album: 'Work & Studio', isWork: true, colorA: const Color(0xFF0F172A), colorB: const Color(0xFF312E81), colorC: const Color(0xFFEC4899), artKind: 'work', tags: ['work', 'design']),
        GalleryItem(id: 'm8', title: 'Spring in Bloom', kind: GalleryMediaKind.photo, dateGroup: 'This Week', dateStr: 'Dec 12, 2026', location: 'Bago Garden', sizeMb: 3.9, resolution: '4032 × 3024', camera: 'iPhone 13 Pro Max · f/1.5', album: 'Spring in Bloom', colorA: const Color(0xFF38BDF8), colorB: const Color(0xFF93C5FD), colorC: const Color(0xFFFEF08A), artKind: 'bloom', isFavorite: true, tags: ['flowers', 'spring']),
        GalleryItem(id: 'm9', title: 'Neon Cinema Intro Clip', kind: GalleryMediaKind.video, duration: '0:18', dateGroup: 'This Week', dateStr: 'Dec 11, 2026', location: 'Apex Studio', sizeMb: 29.5, resolution: '3840 × 2160 · 60fps', camera: 'DaVinci Resolve Render', album: 'Work & Studio', isWork: true, colorA: const Color(0xFF0F0728), colorB: const Color(0xFF581C87), colorC: const Color(0xFF0284C7), artKind: 'neon', isFavorite: true, tags: ['video', 'work', 'neon']),
        GalleryItem(id: 'm10', title: 'Emerald Meadow Wind', kind: GalleryMediaKind.video, duration: '0:24', dateGroup: 'This Week', dateStr: 'Dec 10, 2026', location: 'Shan Highlands', sizeMb: 34.2, resolution: '3840 × 2160 · 30fps', camera: 'iPhone 13 Pro Max · Dolby', album: 'At the Lake', colorA: const Color(0xFF60A5FA), colorB: const Color(0xFFA7F3D0), colorC: const Color(0xFF34D399), artKind: 'sunset', tags: ['video', 'nature']),
        GalleryItem(id: 'm11', title: 'Mochi UI Component Kit', kind: GalleryMediaKind.photo, dateGroup: 'Earlier', dateStr: 'Dec 06, 2026', location: 'MacBook Air M4', sizeMb: 8.4, resolution: '2560 × 1600 · PNG', camera: 'Glass Studio', album: 'Work & Studio', isWork: true, colorA: const Color(0xFF134E4A), colorB: const Color(0xFF0D9488), colorC: const Color(0xFF38BDF8), artKind: 'work', tags: ['work', 'ui']),
        GalleryItem(id: 'm12', title: 'IMG_Blurry_Pocket_01', kind: GalleryMediaKind.photo, dateGroup: 'Earlier', dateStr: 'Dec 04, 2026', location: 'Unknown', sizeMb: 6.8, resolution: '3024 × 4032 · Blurry', camera: 'Auto-detected Blurry (91%)', album: 'Camera Roll', isClutter: true, clutterReason: 'Blurry · 6.8 MB', colorA: const Color(0xFF334155), colorB: const Color(0xFF475569), colorC: const Color(0xFF1E293B), artKind: 'clutter', tags: ['blurry', 'cleanup']),
        GalleryItem(id: 'm13', title: 'Screenshot_Temp_0814', kind: GalleryMediaKind.photo, dateGroup: 'Earlier', dateStr: 'Dec 02, 2026', location: 'Screenshots', sizeMb: 4.1, resolution: '1170 × 2532 · PNG', camera: 'Old Temporary Screenshot', album: 'Camera Roll', isClutter: true, clutterReason: 'Old screenshot · 4.1 MB', colorA: const Color(0xFF1E1B4B), colorB: const Color(0xFF312E81), colorC: const Color(0xFF1E293B), artKind: 'clutter', tags: ['screenshot', 'cleanup']),
        GalleryItem(id: 'm14', title: 'Seoul Video Call Memory', kind: GalleryMediaKind.photo, dateGroup: 'Earlier', dateStr: 'Nov 28, 2026', location: 'Seoul · Yangon', sizeMb: 3.4, resolution: '2048 × 2048', camera: 'Private Vault', album: 'Hidden', isHidden: true, isFavorite: true, colorA: const Color(0xFF3B0764), colorB: const Color(0xFF9333EA), colorC: const Color(0xFFEC4899), artKind: 'vault', tags: ['private']),
        GalleryItem(id: 'm15', title: 'Studio License Backup', kind: GalleryMediaKind.photo, dateGroup: 'Earlier', dateStr: 'Nov 24, 2026', location: 'Private Vault', sizeMb: 1.8, resolution: '1920 × 1080', camera: 'Private Vault', album: 'Hidden', isHidden: true, isWork: true, colorA: const Color(0xFF172554), colorB: const Color(0xFF2563EB), colorC: const Color(0xFF38BDF8), artKind: 'vault', tags: ['private', 'docs']),
        GalleryItem(id: 'm16', title: 'Old Draft Render v1', kind: GalleryMediaKind.video, duration: '0:12', dateGroup: 'Earlier', dateStr: 'Nov 20, 2026', location: 'Apex Studio', sizeMb: 22.0, resolution: '1920 × 1080', camera: 'Deleted 2 days ago', album: 'Work & Studio', isWork: true, isTrashed: true, trashDaysLeft: 28, colorA: const Color(0xFF334155), colorB: const Color(0xFF475569), colorC: const Color(0xFF0F172A), artKind: 'clutter', tags: ['trash']),
      ];

  List<GalleryItem> get _visible => _items.where((m) => !m.isHidden && !m.isTrashed).toList();

  List<List<GalleryItem>> get _dupGroups {
    final map = <String, List<GalleryItem>>{};
    for (final m in _visible) {
      if (m.dupGroup != null) {
        map.putIfAbsent(m.dupGroup!, () => []).add(m);
      }
    }
    return map.values.where((g) => g.length > 1).toList();
  }

  List<GalleryItem> get _dupExtras => _dupGroups.expand((g) => g.skip(1)).toList();
  List<GalleryItem> get _clutter => _visible.where((m) => m.isClutter).toList();
  List<GalleryItem> get _work => _visible.where((m) => m.isWork).toList();
  List<GalleryItem> get _videos => _visible.where((m) => m.kind == GalleryMediaKind.video).toList();
  List<GalleryItem> get _favs => _visible.where((m) => m.isFavorite).toList();

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 2000),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ));
  }

  void _switchTab(int idx) {
    setState(() => _tabIdx = idx);
    _navDropletSpring.animateWith(SpringSimulation(_dropDesc, _navDropletSpring.value, idx.toDouble(), idx == 1 ? 1.8 : -1.8));
    if (idx == 1) _runSmartAnalysis(silent: true);
  }

  void _runSmartAnalysis({bool silent = false}) {
    setState(() => _analyzing = true);
    _radarCtrl.repeat();
    Timer(const Duration(milliseconds: 1050), () {
      if (!mounted) return;
      _radarCtrl.stop();
      setState(() => _analyzing = false);
      if (!silent) {
        final mb = [..._dupExtras, ..._clutter].fold<double>(0, (s, x) => s + x.sizeMb);
        _toast('AI Analysis complete · ${mb.toStringAsFixed(1)} MB reclaimable');
      }
    });
  }

  Future<void> _openAlbumKey(String key) async {
    if (key == 'hidden' && !_vaultUnlocked) {
      final ok = await _showPinDialog(changeMode: false);
      if (!ok || !mounted) return;
      setState(() => _vaultUnlocked = true);
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      _smoothRevealRoute<void>(
        _AlbumDetailScreen(
          albumKey: key,
          isDark: widget.isDark,
          itemsProvider: () => _items,
          dupGroupsProvider: () => _dupGroups,
          onMutate: () { setState(() {}); _persistState(); },
          onOpenItem: (item) => _openLightbox(item),
          onOpenDeck: (list, title) => _openDeckWithItems(list, title),
          onLockVault: () {
            setState(() => _vaultUnlocked = false);
            Navigator.of(context).pop();
            _toast('Hidden Vault locked');
          },
        ),
      ),
    );
    setState(() {});
  }

  void _openAlbumDeck({String category = 'all'}) {
    Navigator.of(context).push(
      _smoothRevealRoute<void>(
        _Album3DDeckScreen(
          isDark: widget.isDark,
          initialCategory: category,
          items: _visible,
          customAlbums: _customAlbums,
          onOpenAlbum: (key) {
            Navigator.of(context).pop();
            _openAlbumKey(key);
          },
          onOpenItem: (item) {
            Navigator.of(context).pop();
            _openLightbox(item);
          },
        ),
      ),
    );
  }

  void _openDeckWithItems(List<GalleryItem> list, String title) {
    if (list.isEmpty) return;
    Navigator.of(context).push(
      _smoothRevealRoute<void>(
        _Album3DDeckScreen(
          isDark: widget.isDark,
          initialCategory: 'items',
          items: list,
          overrideTitle: title,
          customAlbums: _customAlbums,
          onOpenAlbum: (_) {},
          onOpenItem: (item) {
            Navigator.of(context).pop();
            _openLightbox(item);
          },
        ),
      ),
    );
  }

  Future<void> _openLightbox(GalleryItem item) async {
    await Navigator.of(context).push(
      _smoothRevealRoute<void>(
        _LightboxScreen(
          item: item,
          isDark: widget.isDark,
          customAlbums: _customAlbums,
          onMutate: () { setState(() {}); _persistState(); },
          onSetWallpaper: (m) {
            setState(() => _wallpaperItem = m); _persistState();
            _toast('Applied "${m.title}" as live Soft Fluid wallpaper');
          },
          onAddCopy: (copy) {
            setState(() => _items.insert(0, copy));
            _persistState();
          },
          onDeleteForever: (id) async {
            final match = _items.where((m) => m.id == id).toList();
            if (match.isNotEmpty && match.first.contentUri != null) {
              await NativeGalleryBridge.deleteMedia([match.first.contentUri!]);
            }
            if (!mounted) return;
            setState(() { _deletedForeverIds.add(id); _items.removeWhere((m) => m.id == id); });
            _persistState();
          },
        ),
      ),
    );
    setState(() {});
  }

  void _resetSecretPull() {
    _secretHoldTimer?.cancel();
    _secretHoldTimer = null;
    if (_secretDir != null || _secretProgress > 0 || _secretPullPx > 0) {
      setState(() {
        _secretDir = null;
        _secretProgress = 0.0;
        _secretPullPx = 0.0;
      });
    }
  }

  void _startSecretHold(String dir) {
    if (_secretDir == dir && _secretHoldTimer != null) return;
    _secretHoldTimer?.cancel();
    setState(() {
      _secretDir = dir;
      _secretProgress = 0.05;
    });
    const stepMs = 30;
    const totalMs = 720;
    _secretHoldTimer = Timer.periodic(const Duration(milliseconds: stepMs), (t) {
      if (!mounted) { t.cancel(); return; }
      final next = (_secretProgress + stepMs / totalMs).clamp(0.0, 1.0);
      if (next >= 1.0) {
        t.cancel();
        final openDir = _secretDir;
        _resetSecretPull();
        if (openDir == 'top') _openAlbumKey('hidden');
        else if (openDir == 'bottom') _openAlbumKey('trash');
      } else {
        setState(() => _secretProgress = next);
      }
    });
  }

  bool _handleSecretScrollNotification(ScrollNotification n) {
    if (n is OverscrollNotification) {
      if (n.overscroll < -1.0 && n.metrics.pixels <= 2.0) {
        _secretPullPx = (_secretPullPx + n.overscroll.abs()).clamp(0.0, 140.0);
        if (_secretPullPx >= 36.0) _startSecretHold('top');
      } else if (n.overscroll > 1.0 && n.metrics.pixels >= n.metrics.maxScrollExtent - 2.0) {
        _secretPullPx = (_secretPullPx + n.overscroll.abs()).clamp(0.0, 140.0);
        if (_secretPullPx >= 36.0) _startSecretHold('bottom');
      }
    } else if (n is ScrollUpdateNotification) {
      if (n.metrics.pixels < -42.0) {
        _startSecretHold('top');
      } else if (n.metrics.pixels > n.metrics.maxScrollExtent + 42.0) {
        _startSecretHold('bottom');
      } else if (_secretDir != null && n.metrics.pixels >= -10.0 && n.metrics.pixels <= n.metrics.maxScrollExtent + 10.0) {
        _resetSecretPull();
      }
    } else if (n is ScrollEndNotification) {
      _resetSecretPull();
    }
    return false;
  }

  // Image 1 Soft Fluid Glass Popover: Sort by / View / Filter / Hidden Vault / Trash Bin!
  void _showHeaderMoreMenu() {
    bool viewOpen = false;
    bool filterOpen = false;
    showDialog<void>(
      context: context,
      barrierColor: const Color(0x3D060410),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final isDark = widget.isDark;
          final fg = isDark ? const Color(0xFFF6F5FC) : const Color(0xFF161326);
          final sub = isDark ? const Color(0xFFA098BE) : const Color(0xFF6B628A);
          final acc = isDark ? const Color(0xFF60A5FA) : const Color(0xFF5B37E8);
          final viewLbl = _gridCols == 3 ? 'Compact' : (_gridCols == 4 ? 'Comfortable' : 'Large');
          final filtLbl = switch (_libFilter) {
            'photo' => 'Photos',
            'video' => 'Videos',
            'work' => 'Work files',
            'fav' => 'Favorites',
            _ => 'All items',
          };
          return Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, MediaQuery.of(ctx).padding.top + 56, 16, 16),
              child: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: 248,
                  child: _SoftFluidGlass(
                    isDark: isDark,
                    borderRadius: BorderRadius.circular(26),
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          dense: true,
                          title: Text('Sort by capture date', style: TextStyle(color: _sortMode == 'capture' ? acc : fg, fontWeight: FontWeight.w700, fontSize: 13.8)),
                          trailing: _sortMode == 'capture' ? Icon(Icons.check_rounded, color: acc, size: 18) : null,
                          onTap: () { setState(() => _sortMode = 'capture'); _persistState(); Navigator.pop(ctx); _toast('Sorted by capture date'); },
                        ),
                        ListTile(
                          dense: true,
                          title: Text('Sort by date added', style: TextStyle(color: _sortMode == 'added' ? acc : fg, fontWeight: FontWeight.w700, fontSize: 13.8)),
                          trailing: _sortMode == 'added' ? Icon(Icons.check_rounded, color: acc, size: 18) : null,
                          onTap: () { setState(() => _sortMode = 'added'); _persistState(); Navigator.pop(ctx); _toast('Sorted by date added'); },
                        ),
                        Divider(height: 6, color: Colors.white.withOpacity(isDark ? 0.12 : 0.35)),
                        ListTile(
                          dense: true,
                          title: Text('View', style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13.8)),
                          subtitle: Text(viewLbl, style: TextStyle(color: sub, fontSize: 11.4)),
                          trailing: Icon(viewOpen ? Icons.keyboard_arrow_down_rounded : Icons.chevron_right_rounded, color: sub, size: 19),
                          onTap: () => setD(() { viewOpen = !viewOpen; filterOpen = false; }),
                        ),
                        if (viewOpen)
                          for (final (lbl, cols) in const [('Compact (3 Cols)', 3), ('Comfortable (4 Cols)', 4), ('Large Cards (2 Cols)', 2)])
                            ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.only(left: 24, right: 12),
                              title: Text(lbl, style: TextStyle(color: _gridCols == cols ? acc : sub, fontSize: 12.6, fontWeight: FontWeight.w600)),
                              trailing: _gridCols == cols ? Icon(Icons.check_rounded, color: acc, size: 16) : null,
                              onTap: () { setState(() { _gridCols = cols; _tabIdx = 0; }); _persistState(); Navigator.pop(ctx); },
                            ),
                        ListTile(
                          dense: true,
                          title: Text('Filter', style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13.8)),
                          subtitle: Text(filtLbl, style: TextStyle(color: sub, fontSize: 11.4)),
                          trailing: Icon(filterOpen ? Icons.keyboard_arrow_down_rounded : Icons.chevron_right_rounded, color: sub, size: 19),
                          onTap: () => setD(() { filterOpen = !filterOpen; viewOpen = false; }),
                        ),
                        if (filterOpen)
                          for (final (k, lbl) in const [('all', 'All items'), ('photo', 'Photos'), ('video', 'Videos'), ('work', 'Work files'), ('fav', 'Favorites')])
                            ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.only(left: 24, right: 12),
                              title: Text(lbl, style: TextStyle(color: _libFilter == k ? acc : sub, fontSize: 12.6, fontWeight: FontWeight.w600)),
                              trailing: _libFilter == k ? Icon(Icons.check_rounded, color: acc, size: 16) : null,
                              onTap: () { setState(() { _libFilter = k; _tabIdx = 0; }); _persistState(); Navigator.pop(ctx); },
                            ),
                        Divider(height: 6, color: Colors.white.withOpacity(isDark ? 0.12 : 0.35)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Theme Style', style: TextStyle(color: sub, fontSize: 10.8, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              _SoftFluidSegmentedSwitch(
                                isDark: isDark,
                                height: 34,
                                labels: const ['Clean', 'Glass'],
                                selectedIndex: widget.isGlass ? 1 : 0,
                                onChanged: (i) {
                                  final wantGlass = i == 1;
                                  if (wantGlass != widget.isGlass) {
                                    widget.onSetGlass(wantGlass);
                                    Navigator.pop(ctx);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Appearance', style: TextStyle(color: sub, fontSize: 10.8, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              _SoftFluidSegmentedSwitch(
                                isDark: isDark,
                                height: 34,
                                labels: const ['Light', 'Dark'],
                                selectedIndex: isDark ? 1 : 0,
                                onChanged: (i) {
                                  if ((i == 1) != isDark) {
                                    widget.onToggleTheme();
                                    Navigator.pop(ctx);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 8, color: Colors.white.withOpacity(isDark ? 0.12 : 0.35)),
                        ListTile(
                          dense: true,
                          leading: Icon(Icons.key_rounded, color: fg, size: 18),
                          title: Text('Vault PIN Settings', style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13.4)),
                          subtitle: Text('Change 4-digit password', style: TextStyle(color: sub, fontSize: 11.0)),
                          onTap: () { Navigator.pop(ctx); _showPinDialog(changeMode: true); },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<bool> _showPinDialog({required bool changeMode}) async {
    final res = await showDialog<String>(
      context: context,
      barrierColor: const Color(0xB8080614),
      builder: (_) => _PinVaultDialog(
        currentPin: _vaultPin,
        changeMode: changeMode,
        isDark: widget.isDark,
      ),
    );
    if (res == null) return false;
    if (changeMode) {
      setState(() => _vaultPin = res); _persistState();
      _toast('Hidden Vault PIN updated to $res');
      return true;
    }
    return res == _vaultPin;
  }

  void _openSearchSheet() {
    String query = '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = query.trim().toLowerCase();
          final matches = _visible.where((m) =>
              q.isEmpty ||
              m.title.toLowerCase().contains(q) ||
              m.album.toLowerCase().contains(q) ||
              m.location.toLowerCase().contains(q) ||
              m.tags.any((t) => t.contains(q))).toList();
          return Padding(
            padding: EdgeInsets.fromLTRB(12, 60, 12, MediaQuery.of(ctx).viewInsets.bottom + 14),
            child: _SoftFluidGlass(
              isDark: widget.isDark,
              borderRadius: BorderRadius.circular(30),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(99))),
                  const SizedBox(height: 10),
                  const Align(alignment: Alignment.centerLeft, child: Text('Smart Gallery Search', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                  const SizedBox(height: 10),
                  _SoftFluidGlass(
                    isDark: widget.isDark,
                    borderRadius: BorderRadius.circular(999),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    child: TextField(
                      autofocus: true,
                      onChanged: (v) => setS(() => query = v),
                      decoration: const InputDecoration(
                        icon: Icon(Icons.search_rounded, size: 20),
                        hintText: 'Search photos, videos, work, sunset, cat...',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 290,
                    child: GridView.builder(
                      itemCount: matches.length,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 4, mainAxisSpacing: 4),
                      itemBuilder: (_, i) {
                        final m = matches[i];
                        return _SquishyTap(
                          onTap: () {
                            Navigator.pop(ctx);
                            _openLightbox(m);
                          },
                          child: ClipRRect(borderRadius: BorderRadius.circular(12), child: _GalleryArtwork(item: m)),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _promptCreateAlbum() {
    final ctrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Custom Album'),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(hintText: 'Album name (e.g. Korea Trip)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isNotEmpty && !_customAlbums.contains(v)) {
                setState(() => _customAlbums.insert(0, v)); _persistState();
                _toast('Created album "$v"');
              }
              Navigator.pop(ctx);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final topPad = MediaQuery.of(context).padding.top;
    final textCol = isDark ? const Color(0xFFF6F5FC) : const Color(0xFF161326);
    final subCol = isDark ? const Color(0xFFB8B0D2) : const Color(0xFF5D5676);

    return Scaffold(
      backgroundColor: isDark ? (widget.isGlass ? const Color(0xFF0A0814) : const Color(0xFF0B0A12)) : const Color(0xFFF3F2F8),
      body: Stack(
        children: [
          // Live Custom Wallpaper Layer ("Set as wallpaper" feature!)
          if (_wallpaperItem != null)
            Positioned.fill(
              child: Opacity(
                opacity: isDark ? 0.56 : 0.30,
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                  child: _GalleryArtwork(item: _wallpaperItem!),
                ),
              ),
            ),
          // Ambient Luminous Orbs behind Soft Fluid Glass
          Positioned(
            top: -55, right: -45,
            child: Container(
              width: 250, height: 250,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  (isDark ? const Color(0x70A855F7) : const Color(0x88C084FC)),
                  Colors.transparent,
                ]),
              ),
            ),
          ),
          Positioned(
            bottom: 85, left: -85,
            child: Container(
              width: 270, height: 270,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  (isDark ? const Color(0x6606B6D4) : const Color(0x8067E8F9)),
                  Colors.transparent,
                ]),
              ),
            ),
          ),
          Positioned(
            bottom: -35, right: -25,
            child: Container(
              width: 220, height: 220,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  (isDark ? const Color(0x5EEC4899) : const Color(0x80F9A8D4)),
                  Colors.transparent,
                ]),
              ),
            ),
          ),

          // Main Tab Content (with Secret Top Pull-Down = Hidden Album · Bottom Pull-Up = Trash Bin!)
          Positioned.fill(
            child: NotificationListener<ScrollNotification>(
              onNotification: _handleSecretScrollNotification,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                child: _tabIdx == 0
                    ? _buildLibraryTab(isDark, topPad, textCol, subCol)
                    : _buildCollectionsTab(isDark, topPad, textCol, subCol),
              ),
            ),
          ),
          // Secret Gesture Circular Progress Indicator Pill
          if (_secretDir != null)
            Positioned(
              top: _secretDir == 'top' ? topPad + 76 : null,
              bottom: _secretDir == 'bottom' ? MediaQuery.of(context).padding.bottom + 88 : null,
              left: 0,
              right: 0,
              child: Center(
                child: _SoftFluidGlass(
                  isDark: isDark,
                  borderRadius: BorderRadius.circular(999),
                  padding: const EdgeInsets.fromLTRB(9, 7, 15, 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 26,
                        height: 26,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CircularProgressIndicator(
                              value: _secretProgress,
                              strokeWidth: 2.6,
                              backgroundColor: Colors.white24,
                              color: _secretDir == 'top' ? const Color(0xFFA78BFA) : const Color(0xFFFF4D6D),
                            ),
                            Icon(
                              _secretDir == 'top' ? Icons.lock_outline_rounded : Icons.delete_outline_rounded,
                              size: 13,
                              color: textCol,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 9),
                      Text(
                        _secretDir == 'top' ? 'Keep holding for Hidden Album...' : 'Keep holding for Trash Bin...',
                        style: TextStyle(color: textCol, fontSize: 12.0, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Top Header Scrim: Clean zero-blur gradient in Clean Theme, progressive feathered blur in Glass Theme!
          Positioned(
            top: 0, left: 0, right: 0, height: topPad + 84,
            child: IgnorePointer(
              child: widget.isGlass
                  ? ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black, Colors.black, Color(0x99000000), Colors.transparent],
                        stops: [0.0, 0.48, 0.74, 1.0],
                      ).createShader(rect),
                      child: ClipRect(
                        child: BackdropFilter(
                          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                          child: Container(
                            color: isDark ? const Color(0xCC0A0814) : const Color(0xCCF3F2F8),
                          ),
                        ),
                      ),
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: isDark
                              ? const [Color(0xFF0B0A12), Color(0xEB0B0A12), Color(0x000B0A12)]
                              : const [Color(0xFFF3F2F8), Color(0xEBF3F2F8), Color(0x00F3F2F8)],
                          stops: const [0.0, 0.62, 1.0],
                        ),
                      ),
                    ),
            ),
          ),
          // Floating Top Header Controls
          Positioned(
            top: 0, left: 0, right: 0,
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, topPad + 8, 18, 10),
              child: Row(
                children: [
                  Text(
                    (_tabIdx == 0 && _selectMode)
                        ? (_selectedIds.length == 1 ? '1 item selected' : '${_selectedIds.length} items selected')
                        : (_tabIdx == 0 ? 'Library' : 'Collections'),
                    style: TextStyle(
                      fontSize: (_tabIdx == 0 && _selectMode) ? 22 : 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: textCol,
                    ),
                  ),
                  const Spacer(),

                  _SoftFluidOrb(
                    size: 38,
                    isDark: isDark,
                    onTap: _showHeaderMoreMenu,
                    child: Icon(Icons.more_horiz_rounded, size: 20, color: textCol),
                  ),
                  const SizedBox(width: 8),
                  _SoftFluidOrb(
                    size: 38,
                    isDark: isDark,
                    onTap: () => _openAlbumDeck(category: 'all'),
                    child: Icon(Icons.layers_rounded, size: 19, color: textCol),
                  ),
                ],
              ),
            ),
          ),

          // Floating Soft Fluid Bottom Dock (Matches Reference Pill + Detached Search Orb!)
          if (!_selectMode)
            Positioned(
              left: 18, right: 18, bottom: MediaQuery.of(context).padding.bottom + 14,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 60,
                      child: _SoftFluidGlass(
                        isDark: isDark,
                        borderRadius: BorderRadius.circular(999),
                        padding: const EdgeInsets.all(4),
                        child: LayoutBuilder(
                          builder: (_, box) {
                            final slotW = box.maxWidth / 2;
                            return Stack(
                              children: [
                                AnimatedBuilder(
                                  animation: _navDropletSpring,
                                  builder: (_, __) {
                                    final x = (_navDropletSpring.value.clamp(0.0, 1.0)) * slotW;
                                    return Positioned(
                                      left: x, top: 0, bottom: 0, width: slotW,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(999),
                                          color: isDark ? const Color(0x2BFFFFFF) : const Color(0xA3FFFFFF),
                                          border: Border.all(color: Colors.white.withOpacity(0.38), width: 1.0),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _SquishyTap(
                                        onTap: () => _switchTab(0),
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(Icons.photo_library_outlined, size: 21, color: _tabIdx == 0 ? (isDark ? const Color(0xFF7DD3FC) : const Color(0xFF5B37E8)) : subCol),
                                            const SizedBox(height: 2),
                                            Text('Library', style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: _tabIdx == 0 ? (isDark ? const Color(0xFF7DD3FC) : const Color(0xFF5B37E8)) : subCol)),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: _SquishyTap(
                                        onTap: () => _switchTab(1),
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(Icons.collections_bookmark_outlined, size: 21, color: _tabIdx == 1 ? (isDark ? const Color(0xFF7DD3FC) : const Color(0xFF5B37E8)) : subCol),
                                            const SizedBox(height: 2),
                                            Text('Collections', style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: _tabIdx == 1 ? (isDark ? const Color(0xFF7DD3FC) : const Color(0xFF5B37E8)) : subCol)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _SoftFluidOrb(
                    size: 60,
                    isDark: isDark,
                    onTap: _openSearchSheet,
                    child: Icon(Icons.search_rounded, size: 25, color: textCol),
                  ),
                ],
              ),
            ),

          // V4 Multi-Select Soft Fluid Icon Dock (Exact Image 2: Share | Cancel | Add to album | Delete!)
          if (_selectMode)
            Positioned(
              left: 16, right: 16, bottom: MediaQuery.of(context).padding.bottom + 14,
              child: _SoftFluidGlass(
                isDark: isDark,
                borderRadius: BorderRadius.circular(999),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _selDockTab(Icons.ios_share_rounded, 'Share', textCol, () async {
                      final n = _selectedIds.length;
                      if (n == 0) { _toast('Select items first'); return; }
                      final uris = _items.where((m) => _selectedIds.contains(m.id) && m.contentUri != null).map((m) => m.contentUri!).toList();
                      setState(() { _selectMode = false; _selectedIds.clear(); });
                      if (uris.isNotEmpty) {
                        await NativeGalleryBridge.shareFiles(uris: uris);
                      } else {
                        _toast('Ready to share $n selected item${n == 1 ? '' : 's'}');
                      }
                    }),
                    _selDockTab(Icons.cancel_outlined, 'Cancel', textCol, () {
                      setState(() { _selectMode = false; _selectedIds.clear(); });
                    }),
                    _selDockTab(Icons.add_circle_outline_rounded, 'Add to album', textCol, () {
                      if (_selectedIds.isEmpty) { _toast('Select items first'); return; }
                      _showBatchAddToAlbumSheet(isDark, textCol, subCol);
                    }),
                    _selDockTab(Icons.delete_outline_rounded, 'Delete', const Color(0xFFFF5C7C), () {
                      final n = _selectedIds.length;
                      if (n == 0) { _toast('Select items first'); return; }
                      setState(() {
                        for (final m in _items) {
                          if (_selectedIds.contains(m.id)) {
                            m.isTrashed = true;
                            m.trashDaysLeft = 30;
                          }
                        }
                        _selectMode = false;
                        _selectedIds.clear();
                      });
                      _persistState();
                      _toast('Moved $n item${n == 1 ? '' : 's'} to Trash');
                    }),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _selDockTab(IconData ic, String lbl, Color col, VoidCallback onTap) => Expanded(
        child: _SquishyTap(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(ic, color: col, size: 21),
                const SizedBox(height: 3),
                Text(lbl, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: col, fontSize: 10.4, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      );

  Widget _albumThumbBox(GalleryItem? topItem) {
    if (topItem != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: SizedBox(width: 40, height: 40, child: _GalleryArtwork(item: topItem)),
      );
    }
    return Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        color: Colors.white.withOpacity(0.12),
        border: Border.all(color: Colors.white.withOpacity(0.22)),
      ),
      child: const Icon(Icons.photo_library_outlined, color: Colors.white70, size: 19),
    );
  }

  void _showBatchAddToAlbumSheet(bool isDark, Color textCol, Color subCol) {
    final n = _selectedIds.length;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 48, 12, 16),
        child: _SoftFluidGlass(
          isDark: isDark,
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: Text('Add $n item${n == 1 ? '' : 's'} to...', style: TextStyle(color: textCol, fontSize: 16.5, fontWeight: FontWeight.w800)),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 330),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final name in _customAlbums)
                        Builder(
                          builder: (_) {
                            final albItems = _visible.where((m) => m.album == name).toList();
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              leading: _albumThumbBox(albItems.isNotEmpty ? albItems.first : null),
                              title: Text(name, style: TextStyle(color: textCol, fontWeight: FontWeight.w700, fontSize: 14)),
                              subtitle: Text('Add $n selected item${n == 1 ? '' : 's'}', style: TextStyle(color: subCol, fontSize: 11.4)),
                              onTap: () {
                                setState(() {
                                  for (final m in _items) { if (_selectedIds.contains(m.id)) m.album = name; }
                                  _selectMode = false; _selectedIds.clear();
                                });
                                _persistState();
                                Navigator.pop(ctx);
                                _toast('Added $n item${n == 1 ? '' : 's'} to "$name"');
                              },
                            );
                          },
                        ),
                      Divider(height: 10, color: Colors.white.withOpacity(isDark ? 0.14 : 0.35)),
                      ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        leading: Container(
                          width: 40, height: 40,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(11),
                            gradient: const LinearGradient(colors: [Color(0xC28B5CF6), Color(0xC24F46E5)]),
                            border: Border.all(color: Colors.white.withOpacity(0.28)),
                          ),
                          child: const Icon(Icons.lock_outline_rounded, color: Colors.white, size: 19),
                        ),
                        title: Text('Hidden Vault (PIN Protected)', style: TextStyle(color: textCol, fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text('Hide $n selected item${n == 1 ? '' : 's'}', style: TextStyle(color: subCol, fontSize: 11.4)),
                        onTap: () async {
                          for (final m in _items) {
                            if (_selectedIds.contains(m.id)) {
                              m.isHidden = true;
                              if (m.contentUri != null) {
                                NativeGalleryBridge.hideToVault(m.contentUri!, m.id);
                              }
                            }
                          }
                          setState(() { _selectMode = false; _selectedIds.clear(); });
                          _persistState();
                          if (ctx.mounted) Navigator.pop(ctx);
                          _toast('Moved $n item${n == 1 ? '' : 's'} to Hidden Vault');
                        },
                      ),
                      ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        leading: Container(
                          width: 40, height: 40,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(11),
                            gradient: const LinearGradient(colors: [Color(0xC7FF4D79), Color(0xC2A855F7)]),
                            border: Border.all(color: Colors.white.withOpacity(0.28)),
                          ),
                          child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 19),
                        ),
                        title: Text('Favorites', style: TextStyle(color: textCol, fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text('Mark $n item${n == 1 ? '' : 's'} as favorite', style: TextStyle(color: subCol, fontSize: 11.4)),
                        onTap: () {
                          setState(() {
                            for (final m in _items) { if (_selectedIds.contains(m.id)) m.isFavorite = true; }
                            _selectMode = false; _selectedIds.clear();
                          });
                          _persistState();
                          Navigator.pop(ctx);
                          _toast('Favorited $n item${n == 1 ? '' : 's'}');
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCollectionsTab(bool isDark, double topPad, Color textCol, Color subCol) {
    final savableMb = [..._dupExtras, ..._clutter].fold<double>(0, (s, x) => s + x.sizeMb);
    return ListView(
      key: const ValueKey('tab_collections'),
      padding: EdgeInsets.fromLTRB(0, topPad + 64, 0, 108),
      physics: const BouncingScrollPhysics(),
      children: [
        if (NativeGalleryBridge.isSupported && !_hasDevicePerm)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _SoftFluidGlass(
              isDark: isDark,
              borderRadius: BorderRadius.circular(22),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.photo_library_rounded, color: Color(0xFF7DD3FC), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Connect Device Gallery', style: TextStyle(color: textCol, fontSize: 13.4, fontWeight: FontWeight.w800)),
                        Text('Load real photos, 4K videos & AI cleanup', style: TextStyle(color: subCol, fontSize: 11.2)),
                      ],
                    ),
                  ),
                  _SquishyTap(
                    onTap: () => _syncRealDeviceMedia(autoPrompt: true),
                    child: _SoftFluidGlass(
                      isDark: isDark,
                      nestedInGlass: true,
                      borderRadius: BorderRadius.circular(999),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      tintGradient: const LinearGradient(colors: [Color(0xD48B5CF6), Color(0xCC38BDF8)]),
                      child: const Text('Allow', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        // 1. V2 Futuristic AI Radar Scan Analysis Card
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: _SoftFluidGlass(
            isDark: isDark,
            borderRadius: BorderRadius.circular(26),
            child: Stack(
              children: [
                if (_analyzing)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _radarCtrl,
                        builder: (_, __) {
                          final x = -1.2 + _radarCtrl.value * 2.4;
                          return FractionalTranslation(
                            translation: Offset(x, 0),
                            child: Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [Colors.transparent, Color(0x45A855F7), Color(0x5E38BDF8), Color(0x40F472B6), Colors.transparent],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 44, height: 44,
                      child: _SoftFluidGlass(
                        isDark: isDark,
                        borderRadius: BorderRadius.circular(15),
                        nestedInGlass: true,
                        tintGradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xBD846CFE), Color(0xB338C6FC)],
                        ),
                        child: const Center(child: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 21)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_analyzing ? 'Analyzing Library...' : 'AI Analysis · ${savableMb.toStringAsFixed(1)} MB Reclaimable', style: TextStyle(color: textCol, fontSize: 13.6, fontWeight: FontWeight.w800)),
                          Text('${_dupExtras.length} duplicates · ${_clutter.length} cleanup · ${_work.length} work · ${_videos.length} videos', style: TextStyle(color: subCol, fontSize: 11.2)),
                        ],
                      ),
                    ),
                    _SquishyTap(
                      onTap: () => _runSmartAnalysis(),
                      child: _SoftFluidGlass(
                        isDark: isDark,
                        borderRadius: BorderRadius.circular(999),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Text('Scan', style: TextStyle(color: isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9), fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 2.35,
                  children: [
                    _aiBucketTile(isDark, textCol, subCol, 'Duplicates', '${_dupExtras.length} extra', Icons.copy_all_rounded, const Color(0xB8F59E0B), const Color(0xB3F472B6), () => _openAlbumKey('duplicates')),
                    _aiBucketTile(isDark, textCol, subCol, 'Suggested Clean', '${_clutter.length} items', Icons.cleaning_services_rounded, const Color(0xB8D668F6), const Color(0xB3F472B6), () => _openAlbumKey('clutter')),
                    _aiBucketTile(isDark, textCol, subCol, 'Work Files', '${_work.length} assets', Icons.work_outline_rounded, const Color(0xBD607EFE), const Color(0xB338C6FC), () => _openAlbumKey('work')),
                    _aiBucketTile(isDark, textCol, subCol, 'Videos', '${_videos.length} clips · 4K', Icons.play_arrow_rounded, const Color(0xBDA466FE), const Color(0xB8725CFE), () => _openAlbumKey('videos')),
                  ],
                ),
              ],
            ),
                ),
              ],
            ),
          ),
        ),

        // 2. Memories >
        _secHeader(isDark, textCol, subCol, 'Memories', collapsed: _memCollapsed, onToggle: () => setState(() => _memCollapsed = !_memCollapsed), onTapTitle: () => _openAlbumDeck(category: 'memories')),
        if (!_memCollapsed)
          SizedBox(
            height: 204,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _memoryCard(_items[9], 'Type to Create', 'AI MEMORY', isCreate: true, onTap: () => _openAlbumDeck(category: 'memories')),
                const SizedBox(width: 11),
                _memoryCard(_items[3], 'Reykjavik, Iceland', 'DEC 15, 2026', onTap: () => _openAlbumDeck(category: 'memories')),
                const SizedBox(width: 11),
                _memoryCard(_items[2], 'Apex Studio Reel', '4K HIGHLIGHTS', onTap: () => _openAlbumKey('work')),
              ],
            ),
          ),

        const SizedBox(height: 18),

        // 3. Pinned >
        _secHeader(
          isDark, textCol, subCol, 'Pinned',
          collapsed: _pinCollapsed,
          onToggle: () => setState(() => _pinCollapsed = !_pinCollapsed),
          onTapTitle: () => _openAlbumDeck(category: 'all'),
          extraAction: _SquishyTap(
            onTap: () => setState(() => _editPinned = !_editPinned),
            child: _SoftFluidGlass(
              isDark: isDark,
              borderRadius: BorderRadius.circular(999),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Text(_editPinned ? 'Done' : 'Edit', style: TextStyle(color: isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9), fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ),
        ),
        if (!_pinCollapsed)
          SizedBox(
            height: 114,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final entry in [
                  ('favorites', 'Favorites', _favs.length, _favs.isNotEmpty ? _favs.first : _items.first, false),
                  ('work', 'Work Files', _work.length, _work.isNotEmpty ? _work.first : _items[2], false),
                  ('videos', 'Videos', _videos.length, _videos.isNotEmpty ? _videos.first : _items[8], false),
                  ('duplicates', 'Duplicates', _dupExtras.length, _items.first, false),
                  ('clutter', 'Cleanup', _clutter.length, _clutter.isNotEmpty ? _clutter.first : _items[11], false),
                ])
                  if (_editPinned || _pinnedKeys.contains(entry.$1))
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: _squareCard(
                        item: entry.$4,
                        label: entry.$2,
                        badge: _editPinned ? (_pinnedKeys.contains(entry.$1) ? 'Pinned' : '+ Pin') : '${entry.$3}',
                        locked: entry.$5,
                        onTap: () {
                          if (_editPinned) {
                            setState(() {
                              if (_pinnedKeys.contains(entry.$1)) _pinnedKeys.remove(entry.$1);
                              else _pinnedKeys.add(entry.$1);
                            });
                          } else {
                            _openAlbumKey(entry.$1);
                          }
                        },
                      ),
                    ),
              ],
            ),
          ),

        const SizedBox(height: 18),

        // 4. Albums > (with 3D Deck switcher!)
        _secHeader(
          isDark, textCol, subCol, 'Albums',
          collapsed: _albCollapsed,
          onToggle: () => setState(() => _albCollapsed = !_albCollapsed),
          onTapTitle: () => _openAlbumDeck(category: 'all'),
          extraAction: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SquishyTap(
                onTap: _promptCreateAlbum,
                child: _SoftFluidGlass(
                  isDark: isDark,
                  borderRadius: BorderRadius.circular(999),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Text('+ Album', style: TextStyle(color: isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9), fontSize: 11.6, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 6),
              _SquishyTap(
                onTap: () => _openAlbumDeck(category: 'all'),
                child: _SoftFluidGlass(
                  isDark: isDark,
                  borderRadius: BorderRadius.circular(999),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  child: Text('3D Deck', style: TextStyle(color: isDark ? const Color(0xFF7DD3FC) : const Color(0xFF5B37E8), fontSize: 11.6, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
        if (!_albCollapsed)
          SizedBox(
            height: 114,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final name in _customAlbums)
                  Builder(
                    builder: (_) {
                      final albItems = _visible.where((m) => m.album == name).toList();
                      return Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _squareCard(
                          item: albItems.isNotEmpty ? albItems.first : null,
                          label: name,
                          badge: '${albItems.length}',
                          onTap: () => _openAlbumKey('album:$name'),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),

        const SizedBox(height: 18),

        // 6. Featured Photos >
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Text('Featured Photos', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: textCol)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.85,
            children: [
              for (final m in _favs.take(4))
                _SquishyTap(
                  onTap: () => _openLightbox(m),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: _GalleryArtwork(item: m),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _aiBucketTile(bool isDark, Color textCol, Color subCol, String title, String sub, IconData ic, Color gradA, Color gradB, VoidCallback onTap) {
    return _SquishyTap(
      onTap: onTap,
      child: _SoftFluidGlass(
        isDark: isDark,
        borderRadius: BorderRadius.circular(18),
        nestedInGlass: true,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: _SoftFluidGlass(
                isDark: isDark,
                borderRadius: BorderRadius.circular(13),
                nestedInGlass: true,
                tintGradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [gradA, gradB]),
                child: Center(child: Icon(ic, color: Colors.white, size: 18)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textCol, fontSize: 11.8, fontWeight: FontWeight.w700)),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: subCol, fontSize: 10.4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _secHeader(bool isDark, Color textCol, Color subCol, String title, {required bool collapsed, required VoidCallback onToggle, required VoidCallback onTapTitle, Widget? extraAction}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 9),
      child: Row(
        children: [
          GestureDetector(
            onTap: onTapTitle,
            child: Row(
              children: [
                Text(title, style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w800, letterSpacing: -0.35, color: textCol)),
                const SizedBox(width: 3),
                Icon(Icons.chevron_right_rounded, color: subCol, size: 21),
              ],
            ),
          ),
          const Spacer(),
          if (extraAction != null) ...[extraAction, const SizedBox(width: 7)],
          _SoftFluidOrb(
            size: 28,
            isDark: isDark,
            onTap: onToggle,
            child: AnimatedRotation(
              duration: const Duration(milliseconds: 240),
              turns: collapsed ? -0.25 : 0.0,
              child: Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: subCol),
            ),
          ),
        ],
      ),
    );
  }

  Widget _memoryCard(GalleryItem item, String title, String sub, {bool isCreate = false, required VoidCallback onTap}) {
    return _SquishyTap(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: SizedBox(
          width: 216,
          height: 204,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _GalleryArtwork(item: item),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xB8080614)], stops: [0.42, 1.0]),
                ),
              ),
              if (isCreate)
                Positioned(
                  left: 12, bottom: 12,
                  child: _SoftFluidGlass(
                    isDark: true,
                    borderRadius: BorderRadius.circular(999),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 14),
                        SizedBox(width: 6),
                        Text('Type to Create', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                )
              else
                Positioned(
                  left: 14, right: 14, bottom: 13,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(color: Colors.white, fontSize: 16.2, fontWeight: FontWeight.w800)),
                      Text(sub, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 10.6, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _squareCard({required GalleryItem? item, required String label, required String badge, bool locked = false, required VoidCallback onTap}) {
    return _SquishyTap(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          width: 112,
          height: 112,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (locked)
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF4C1D95), Color(0xFF1E1442), Color(0xFF0E1B3A)],
                    ),
                  ),
                  child: const Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: Icon(Icons.lock_outline_rounded, color: Colors.white, size: 30),
                    ),
                  ),
                )
              else if (item != null)
                _GalleryArtwork(item: item)
              else
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0x458B5CF6), Color(0x3838BDF8)],
                    ),
                  ),
                  child: const Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: Icon(Icons.photo_library_outlined, color: Color(0xCCFFFFFF), size: 28),
                    ),
                  ),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xBA080614)], stops: [0.38, 1.0]),
                ),
              ),
              Positioned(
                top: 8, right: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0x88100C24), borderRadius: BorderRadius.circular(999)),
                  child: Text(badge, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              ),
              Positioned(
                left: 10, right: 8, bottom: 9,
                child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.2, fontWeight: FontWeight.w700, height: 1.15)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryTab(bool isDark, double topPad, Color textCol, Color subCol) {
    List<GalleryItem> list = _visible;
    if (_libFilter == 'photo') list = list.where((m) => m.kind == GalleryMediaKind.photo).toList();
    if (_libFilter == 'video') list = list.where((m) => m.kind == GalleryMediaKind.video).toList();
    if (_libFilter == 'work') list = list.where((m) => m.isWork).toList();
    if (_libFilter == 'fav') list = list.where((m) => m.isFavorite).toList();

    final sorted = _sortMode == 'capture' ? list.reversed.toList() : list;
    final groups = <String, List<GalleryItem>>{};
    for (final m in sorted) {
      groups.putIfAbsent(_sortMode == 'capture' ? m.dateStr : m.dateGroup, () => []).add(m);
    }
    const filterKeys = ['all', 'photo', 'video', 'work', 'fav'];
    final curFilterIdx = math.max(0, filterKeys.indexOf(_libFilter));

    return ListView(
      key: const ValueKey('tab_library'),
      padding: EdgeInsets.fromLTRB(12, topPad + 64, 12, 108),
      physics: const BouncingScrollPhysics(),
      children: [
        Row(
          children: [
            Expanded(
              child: _SoftFluidSegmentedSwitch(
                isDark: isDark,
                labels: const ['All', 'Photos', 'Videos', 'Work', 'Favs'],
                selectedIndex: curFilterIdx,
                onChanged: (idx) => setState(() => _libFilter = filterKeys[idx]),
              ),
            ),
            const SizedBox(width: 6),
            _SoftFluidOrb(
              size: 32,
              isDark: isDark,
              onTap: () => setState(() => _gridCols = _gridCols == 3 ? 4 : (_gridCols == 4 ? 2 : 3)),
              child: Icon(Icons.grid_view_rounded, size: 16, color: textCol),
            ),
            const SizedBox(width: 6),
            _SoftFluidOrb(
              size: 32,
              isDark: isDark,
              onTap: () {
                if (!_selectMode) {
                  setState(() { _selectMode = true; _selectedIds.clear(); });
                } else {
                  final allSelected = sorted.isNotEmpty && sorted.every((m) => _selectedIds.contains(m.id));
                  setState(() {
                    if (allSelected) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds.addAll(sorted.map((m) => m.id));
                    }
                  });
                  _toast(allSelected ? 'Deselected all items' : 'Selected all ${sorted.length} items');
                }
              },
              child: Icon(
                _selectMode ? Icons.checklist_rounded : Icons.check_circle_outline_rounded,
                size: 16,
                color: (_selectMode && sorted.isNotEmpty && sorted.every((m) => _selectedIds.contains(m.id)))
                    ? const Color(0xFF60A5FA)
                    : textCol,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(entry.key, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: textCol)),
                Text('${entry.value.first.location} · ${entry.value.length}', style: TextStyle(fontSize: 11.4, color: subCol, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: entry.value.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _gridCols,
              crossAxisSpacing: _gridCols == 2 ? 8 : 3,
              mainAxisSpacing: _gridCols == 2 ? 8 : 3,
            ),
            itemBuilder: (_, i) {
              final m = entry.value[i];
              final sel = _selectedIds.contains(m.id);
              return _SquishyTap(
                onTap: () {
                  if (_selectMode) {
                    setState(() => sel ? _selectedIds.remove(m.id) : _selectedIds.add(m.id));
                  } else {
                    _openLightbox(m);
                  }
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(_gridCols == 2 ? 18 : 11),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(duration: const Duration(milliseconds: 180), scale: sel ? 0.88 : 1.0, child: _GalleryArtwork(item: m)),
                      if (m.isWork)
                        Positioned(
                          left: 6, top: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xCC3B82F6), borderRadius: BorderRadius.circular(999)),
                            child: const Text('WORK', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800)),
                          ),
                        ),
                      if (m.kind == GalleryMediaKind.video)
                        Positioned(
                          right: 6, bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xA60A0816), borderRadius: BorderRadius.circular(999)),
                            child: Text(m.duration, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      if (m.isFavorite)
                        const Positioned(left: 6, bottom: 6, child: Icon(Icons.favorite_rounded, color: Color(0xFFFF4D79), size: 14)),
                      if (_selectMode)
                        Positioned(
                          right: 6, top: 6,
                          child: Container(
                            width: 22, height: 22,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: sel ? const Color(0xFF8B5CF6) : const Color(0x660A0816),
                              border: Border.all(color: Colors.white, width: 1.8),
                            ),
                            child: sel ? const Icon(Icons.check_rounded, color: Colors.white, size: 13) : null,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

/// ============================================================================
/// 3D VERTICAL STACKED ALBUM DECK VIEW (EXACT MATCH TO video_1.mp4!)
/// ============================================================================
class _Album3DDeckScreen extends StatefulWidget {
  final bool isDark;
  final String initialCategory;
  final List<GalleryItem> items;
  final List<String> customAlbums;
  final String? overrideTitle;
  final ValueChanged<String> onOpenAlbum;
  final ValueChanged<GalleryItem> onOpenItem;

  const _Album3DDeckScreen({
    required this.isDark,
    required this.initialCategory,
    required this.items,
    required this.customAlbums,
    this.overrideTitle,
    required this.onOpenAlbum,
    required this.onOpenItem,
  });

  @override
  State<_Album3DDeckScreen> createState() => _Album3DDeckScreenState();
}

class _Album3DDeckScreenState extends State<_Album3DDeckScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _deckSpring;
  static const _deckDesc = SpringDescription(mass: 1.0, stiffness: 275.0, damping: 27.0);
  late String _cat = widget.initialCategory == 'memories' ? 'photos' : widget.initialCategory;
  double _dragStartVal = 0.0;
  double _dragAccumDy = 0.0;

  @override
  void initState() {
    super.initState();
    _deckSpring = AnimationController.unbounded(vsync: this, value: 0.0);
  }

  @override
  void dispose() {
    _deckSpring.dispose();
    super.dispose();
  }

  List<({String id, bool isItem, GalleryItem item, String title, String hdr, String b1, String b2, String sub})> _buildCards() {
    if (_cat == 'items') {
      return widget.items
          .take(24)
          .map((m) => (
                id: 'item_${m.id}',
                isItem: true,
                item: m,
                title: m.title,
                hdr: widget.overrideTitle?.toUpperCase() ?? m.dateGroup.toUpperCase(),
                b1: m.kind == GalleryMediaKind.video ? (m.duration.isEmpty ? 'Video' : m.duration) : '${m.sizeMb.toStringAsFixed(1)} MB',
                b2: m.isWork ? 'Work' : m.album,
                sub: '${m.dateStr} · ${m.location}',
              ))
          .toList();
    }

    if (_cat == 'photos') {
      return widget.items
          .take(20)
          .map((m) => (
                id: 'photo_${m.id}',
                isItem: true,
                item: m,
                title: m.title,
                hdr: m.dateStr.toUpperCase().replaceAll(', 2026', ''),
                b1: m.kind == GalleryMediaKind.video ? (m.duration.isEmpty ? 'Video' : m.duration) : '${m.sizeMb.toStringAsFixed(1)} MB',
                b2: m.album,
                sub: '${m.dateStr} · ${m.location}',
              ))
          .toList();
    }

    if (_cat == 'smart') {
      final smartList = widget.items.where((m) => m.isWork || m.kind == GalleryMediaKind.video).toList();
      final src = smartList.isNotEmpty ? smartList : widget.items;
      return src
          .take(16)
          .map((m) => (
                id: 'smart_${m.id}',
                isItem: true,
                item: m,
                title: m.title,
                hdr: m.kind == GalleryMediaKind.video ? 'VIDEO' : 'WORK',
                b1: m.kind == GalleryMediaKind.video ? (m.duration.isEmpty ? 'Video' : m.duration) : '${m.sizeMb.toStringAsFixed(1)} MB',
                b2: m.isWork ? 'Work Files' : 'Video Clip',
                sub: '${m.dateStr} · ${m.location}',
              ))
          .toList();
    }

    // 'all': All non-empty albums + smart collections + recent highlights fallback so deck is ALWAYS richly swipeable!
    final out = <({String id, bool isItem, GalleryItem item, String title, String hdr, String b1, String b2, String sub})>[];
    final usedAlbums = <String>{};
    for (final name in widget.customAlbums) {
      final list = widget.items.where((m) => m.album == name).toList();
      if (list.isEmpty) continue;
      usedAlbums.add(name);
      final top = list.first;
      out.add((
        id: 'album:$name',
        isItem: false,
        item: top,
        title: name,
        hdr: top.dateStr.toUpperCase().replaceAll(', 2026', ''),
        b1: '${list.length} Items',
        b2: top.isWork ? 'Work & Studio' : 'Album',
        sub: top.location,
      ));
    }
    // Also discover any real device album folders not yet in customAlbums
    for (final m in widget.items) {
      if (m.album.isNotEmpty && !usedAlbums.contains(m.album)) {
        usedAlbums.add(m.album);
        final cnt = widget.items.where((x) => x.album == m.album).length;
        out.add((
          id: 'album:${m.album}',
          isItem: false,
          item: m,
          title: m.album,
          hdr: m.dateStr.toUpperCase().replaceAll(', 2026', ''),
          b1: '$cnt Items',
          b2: 'Album',
          sub: m.location,
        ));
      }
    }
    final vids = widget.items.where((m) => m.kind == GalleryMediaKind.video).toList();
    if (vids.isNotEmpty) {
      out.add((
        id: 'videos',
        isItem: false,
        item: vids.first,
        title: 'Videos',
        hdr: 'VIDEOS',
        b1: '${vids.length} Clips',
        b2: 'Cinema',
        sub: 'All device videos',
      ));
    }
    final favs = widget.items.where((m) => m.isFavorite).toList();
    if (favs.isNotEmpty) {
      out.add((
        id: 'favorites',
        isItem: false,
        item: favs.first,
        title: 'Favorites',
        hdr: 'FAVORITES',
        b1: '${favs.length} Items',
        b2: 'Pinned',
        sub: 'Your favorite shots',
      ));
    }
    // If device only has 1-2 folders (e.g., Screenshots only), append recent photos so 3D Deck always has rich stack cards!
    if (out.length < 4) {
      for (final m in widget.items.take(8)) {
        out.add((
          id: 'recent_${m.id}',
          isItem: true,
          item: m,
          title: m.title,
          hdr: m.dateStr.toUpperCase().replaceAll(', 2026', ''),
          b1: m.kind == GalleryMediaKind.video ? (m.duration.isEmpty ? 'Video' : m.duration) : '${m.sizeMb.toStringAsFixed(1)} MB',
          b2: m.album,
          sub: m.location,
        ));
      }
    }
    return out;
  }

  void _animateTo(int target, int len, {double vel = 0.0}) {
    if (len <= 1) {
      _deckSpring.animateWith(SpringSimulation(_deckDesc, _deckSpring.value, 0.0, 0.0));
      return;
    }
    final clamped = target.clamp(0, len - 1).toDouble();
    _deckSpring.animateWith(SpringSimulation(_deckDesc, _deckSpring.value, clamped, vel));
  }

  @override
  Widget build(BuildContext context) {
    final cards = _buildCards();
    if (cards.isEmpty) {
      return Scaffold(
        backgroundColor: const Color(0xFF07070D),
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('No items for 3D Deck yet', style: TextStyle(color: Colors.white70, fontSize: 15)),
                const SizedBox(height: 12),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
              ],
            ),
          ),
        ),
      );
    }

    final topPad = MediaQuery.of(context).padding.top;
    const catKeys = ['all', 'photos', 'smart'];
    final catIdx = math.max(0, catKeys.indexOf(_cat));
    final maxIdx = math.max(0, cards.length - 1);

    return Scaffold(
      backgroundColor: const Color(0xFF07070D),
      body: AnimatedBuilder(
        animation: _deckSpring,
        builder: (_, __) {
          final fIdx = _deckSpring.value;
          final nearest = fIdx.round().clamp(0, maxIdx);
          final cur = cards[nearest];

          return Stack(
            children: [
              Positioned(
                top: topPad + 56, left: 40, right: 40,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 340),
                    height: 180,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: cur.item.colorB.withOpacity(0.32), blurRadius: 84, spreadRadius: 18)],
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                      child: Row(
                        children: [
                          _SoftFluidOrb(size: 36, isDark: true, onTap: () => Navigator.pop(context), child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 22)),
                          const SizedBox(width: 8),
                          if (widget.initialCategory != 'items')
                            Expanded(
                              child: _SoftFluidSegmentedSwitch(
                                isDark: true,
                                neutralDroplet: true,
                                labels: const ['All Albums', 'Photos', 'Work & Vid'],
                                selectedIndex: catIdx,
                                onChanged: (i) {
                                  setState(() => _cat = catKeys[i]);
                                  _deckSpring.stop();
                                  _deckSpring.value = 0.0;
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Text(
                        cur.hdr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: -0.8),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) {
                          _deckSpring.stop();
                          _dragStartVal = _deckSpring.value.round().clamp(0, maxIdx).toDouble();
                          _deckSpring.value = _dragStartVal;
                          _dragAccumDy = 0.0;
                        },
                        onVerticalDragUpdate: (d) {
                          _dragAccumDy += d.delta.dy;
                          final delta = (-_dragAccumDy / 250.0).clamp(-1.05, 1.05);
                          final raw = _dragStartVal + delta;
                          final maxF = maxIdx.toDouble();
                          _deckSpring.value = raw < 0 ? raw * 0.24 : (raw > maxF ? maxF + (raw - maxF) * 0.24 : raw);
                        },
                        onVerticalDragEnd: (d) {
                          final base = _dragStartVal.round();
                          final moved = _deckSpring.value - base;
                          final vel = -(d.primaryVelocity ?? 0.0) / 340.0;
                          int target = base;
                          if (moved > 0.18 || vel > 1.0) target = math.min(maxIdx, base + 1);
                          else if (moved < -0.18 || vel < -1.0) target = math.max(0, base - 1);
                          _animateTo(target, cards.length, vel: vel.clamp(-3.5, 3.5));
                        },
                        onVerticalDragCancel: () => _animateTo(_deckSpring.value.round(), cards.length),
                        child: ClipRect(
                          child: LayoutBuilder(
                            builder: (_, box) => Padding(
                              padding: const EdgeInsets.fromLTRB(18, 52, 18, 16),
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  for (int i = cards.length - 1; i >= 0; i--)
                                    Builder(
                                      key: ValueKey<String>(cards[i].id),
                                      builder: (_) {
                                        final rel = i - fIdx;
                                        if (rel <= -1.02 || rel > 3.2) return const SizedBox.shrink();
                                        final c = cards[i];
                                        final double p = -rel;
                                        final double ty = rel < 0 ? -p * (box.maxHeight + 48.0) : -rel * 17.0;
                                        final double sc = rel < 0 ? (1.0 - p * 0.05).clamp(0.90, 1.0) : (1.0 - rel * 0.062).clamp(0.78, 1.0);
                                        final double op = rel < 0 ? (p < 0.62 ? 1.0 : (1.0 - (p - 0.62) / 0.38).clamp(0.0, 1.0)) : (rel > 2.6 ? (1.0 - (rel - 2.6) / 0.6).clamp(0.0, 1.0) : 1.0);
                                        final bool isFront = rel.abs() < 0.22;
                                        return Positioned.fill(
                                          child: IgnorePointer(
                                            ignoring: !isFront,
                                            child: Opacity(
                                              opacity: op,
                                              child: Transform.translate(
                                                offset: Offset(0, ty),
                                                child: Transform.scale(
                                                  alignment: Alignment.topCenter,
                                                  scale: sc,
                                                  child: GestureDetector(
                                                    onTap: isFront ? () => c.isItem ? widget.onOpenItem(c.item) : widget.onOpenAlbum(c.id) : null,
                                                    child: Container(
                                                      decoration: BoxDecoration(
                                                        borderRadius: BorderRadius.circular(30),
                                                        border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.1),
                                                        boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 28, offset: Offset(0, 14))],
                                                      ),
                                                      child: ClipRRect(
                                                        borderRadius: BorderRadius.circular(29),
                                                        child: Stack(
                                                          fit: StackFit.expand,
                                                          children: [
                                                            _GalleryArtwork(item: c.item),
                                                            if (rel > 0.15)
                                                              DecoratedBox(
                                                                decoration: BoxDecoration(color: Colors.black.withOpacity((rel * 0.18).clamp(0.0, 0.48))),
                                                              ),
                                                            const DecoratedBox(
                                                              decoration: BoxDecoration(
                                                                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x2E000000), Colors.transparent, Color(0xD8000000)], stops: [0.0, 0.36, 1.0]),
                                                              ),
                                                            ),
                                                            Positioned(
                                                              top: 16, left: 16,
                                                              child: Column(
                                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                                children: [_deckBadge(c.b1), const SizedBox(height: 6), _deckBadge(c.b2)],
                                                              ),
                                                            ),
                                                            Positioned(
                                                              left: 18, right: 18, bottom: 20,
                                                              child: Row(
                                                                crossAxisAlignment: CrossAxisAlignment.end,
                                                                children: [
                                                                  Expanded(
                                                                    child: Column(
                                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                                      children: [
                                                                        Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
                                                                        Text(c.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 12.2, fontWeight: FontWeight.w500)),
                                                                      ],
                                                                    ),
                                                                  ),
                                                                  if (isFront)
                                                                    _SquishyTap(
                                                                      onTap: () => c.isItem ? widget.onOpenItem(c.item) : widget.onOpenAlbum(c.id),
                                                                      child: _SoftFluidGlass(
                                                                        isDark: true,
                                                                        borderRadius: BorderRadius.circular(999),
                                                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                                                                        child: const Text('Open', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.6)),
                                                                      ),
                                                                    ),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                      child: _SoftFluidGlass(
                        isDark: true,
                        borderRadius: BorderRadius.circular(999),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('${nearest + 1} / ${cards.length} · Swipe Up / Down', style: const TextStyle(color: Colors.white, fontSize: 12.2, fontWeight: FontWeight.w700)),
                            Row(
                              children: [
                                _SoftFluidOrb(size: 34, isDark: true, onTap: () => _animateTo((nearest - 1 + cards.length) % cards.length, cards.length, vel: -2.0), child: const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white)),
                                const SizedBox(width: 8),
                                _SoftFluidOrb(size: 34, isDark: true, onTap: () => _animateTo((nearest + 1) % cards.length, cards.length, vel: 2.0), child: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _deckBadge(String txt) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), color: const Color(0x9E0E0C18), border: Border.all(color: const Color(0x38FFFFFF))),
        child: Text(txt, style: const TextStyle(color: Colors.white, fontSize: 11.4, fontWeight: FontWeight.w700)),
      );
}

/// ============================================================================
/// ALBUM DETAIL SCREEN (DUPLICATES / CLEANUP / WORK / VIDEOS / VAULT / TRASH)
/// ============================================================================
class _AlbumDetailScreen extends StatefulWidget {
  final String albumKey;
  final bool isDark;
  final List<GalleryItem> Function() itemsProvider;
  final List<List<GalleryItem>> Function() dupGroupsProvider;
  final VoidCallback onMutate;
  final ValueChanged<GalleryItem> onOpenItem;
  final void Function(List<GalleryItem>, String) onOpenDeck;
  final VoidCallback onLockVault;

  const _AlbumDetailScreen({
    required this.albumKey,
    required this.isDark,
    required this.itemsProvider,
    required this.dupGroupsProvider,
    required this.onMutate,
    required this.onOpenItem,
    required this.onOpenDeck,
    required this.onLockVault,
  });

  @override
  State<_AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends State<_AlbumDetailScreen> {
  List<GalleryItem> _resolve() {
    final all = widget.itemsProvider();
    final vis = all.where((m) => !m.isHidden && !m.isTrashed).toList();
    if (widget.albumKey == 'favorites') return vis.where((m) => m.isFavorite).toList();
    if (widget.albumKey == 'work') return vis.where((m) => m.isWork).toList();
    if (widget.albumKey == 'videos') return vis.where((m) => m.kind == GalleryMediaKind.video).toList();
    if (widget.albumKey == 'clutter') return vis.where((m) => m.isClutter).toList();
    if (widget.albumKey == 'duplicates') return widget.dupGroupsProvider().expand((g) => g).toList();
    if (widget.albumKey == 'hidden') return all.where((m) => m.isHidden && !m.isTrashed).toList();
    if (widget.albumKey == 'trash') return all.where((m) => m.isTrashed).toList();
    if (widget.albumKey.startsWith('album:')) {
      final n = widget.albumKey.substring(6);
      return vis.where((m) => m.album == n).toList();
    }
    return vis;
  }

  String get _title => switch (widget.albumKey) {
        'favorites' => 'Favorites',
        'work' => 'Work Files (AI)',
        'videos' => 'Videos (4K)',
        'duplicates' => 'Duplicates (AI)',
        'clutter' => 'Suggested Cleanup',
        'hidden' => 'Hidden Vault',
        'trash' => 'Recently Deleted',
        _ => widget.albumKey.startsWith('album:') ? widget.albumKey.substring(6) : 'Album',
      };

  @override
  Widget build(BuildContext context) {
    final list = _resolve();
    final isDark = widget.isDark;
    final textCol = isDark ? const Color(0xFFF6F5FC) : const Color(0xFF161326);
    final subCol = isDark ? const Color(0xFFB8B0D2) : const Color(0xFF5D5676);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0A0814) : const Color(0xFFF3F2F8),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Row(
                children: [
                  _SoftFluidOrb(size: 36, isDark: isDark, onTap: () => Navigator.pop(context), child: Icon(Icons.chevron_left_rounded, color: textCol, size: 22)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: textCol)),
                        Text('${list.length} items · ${list.fold<double>(0, (s, x) => s + x.sizeMb).toStringAsFixed(1)} MB', style: TextStyle(fontSize: 11.4, color: subCol)),
                      ],
                    ),
                  ),
                  if (widget.albumKey == 'hidden')
                    _SquishyTap(
                      onTap: widget.onLockVault,
                      child: _SoftFluidGlass(isDark: isDark, borderRadius: BorderRadius.circular(999), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: Text('Lock', style: TextStyle(color: textCol, fontWeight: FontWeight.w700, fontSize: 12))),
                    )
                  else if (widget.albumKey == 'trash' && list.isNotEmpty)
                    _SquishyTap(
                      onTap: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Empty Trash Bin?'),
                            content: Text('All ${list.length} items in Trash will be permanently erased.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Empty Trash'),
                              ),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        widget.itemsProvider().removeWhere((m) => m.isTrashed);
                        widget.onMutate();
                        if (mounted) setState(() {});
                      },
                      child: _SoftFluidGlass(
                        isDark: isDark,
                        borderRadius: BorderRadius.circular(999),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        tintGradient: const LinearGradient(colors: [Color(0xDEFF4D6D), Color(0xDEE11D48)]),
                        child: const Text('Empty Trash', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                      ),
                    )
                  else
                    _SquishyTap(
                      onTap: () => widget.onOpenDeck(list, _title),
                      child: _SoftFluidGlass(isDark: isDark, borderRadius: BorderRadius.circular(999), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: Text('3D Deck', style: TextStyle(color: textCol, fontWeight: FontWeight.w700, fontSize: 12))),
                    ),
                ],
              ),
            ),
            if (widget.albumKey == 'duplicates' && widget.dupGroupsProvider().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: _SoftFluidGlass(
                  isDark: isDark,
                  borderRadius: BorderRadius.circular(20),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(child: Text('Keep sharpest originals & move duplicates safely to Trash.', style: TextStyle(fontSize: 12, color: subCol))),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          for (final g in widget.dupGroupsProvider()) {
                            for (final extra in g.skip(1)) { extra.isTrashed = true; extra.trashDaysLeft = 30; }
                          }
                          widget.onMutate();
                          setState(() {});
                        },
                        child: const Text('Clean All'),
                      ),
                    ],
                  ),
                ),
              ),
            if (widget.albumKey == 'clutter' && list.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: _SoftFluidGlass(
                  isDark: isDark,
                  borderRadius: BorderRadius.circular(20),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(child: Text('Blurry shots & old screenshots flagged by AI.', style: TextStyle(fontSize: 12, color: subCol))),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                        onPressed: () {
                          for (final m in list) { m.isTrashed = true; m.trashDaysLeft = 30; }
                          widget.onMutate();
                          setState(() {});
                        },
                        child: const Text('Move to Trash'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: list.isEmpty
                  ? Center(child: Text('No items here', style: TextStyle(color: subCol, fontSize: 14)))
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                      itemCount: list.length,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 4, mainAxisSpacing: 4),
                      itemBuilder: (_, i) {
                        final m = list[i];
                        return _SquishyTap(
                          onTap: () {
                            widget.onOpenItem(m);
                            setState(() {});
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _GalleryArtwork(item: m),
                                if (m.isTrashed)
                                  Positioned(
                                    right: 5, bottom: 5,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(color: const Color(0xB8000000), borderRadius: BorderRadius.circular(999)),
                                      child: Text('${m.trashDaysLeft}d', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// ============================================================================
/// PIN VAULT DIALOG (4-DIGIT SQUISHY KEYPAD FOR HIDDEN ALBUM)
/// ============================================================================
class _PinVaultDialog extends StatefulWidget {
  final String currentPin;
  final bool changeMode;
  final bool isDark;
  const _PinVaultDialog({required this.currentPin, required this.changeMode, required this.isDark});

  @override
  State<_PinVaultDialog> createState() => _PinVaultDialogState();
}

class _PinVaultDialogState extends State<_PinVaultDialog> {
  String _pin = '';
  String? _err;

  void _press(String k) {
    if (k == '⌫') {
      if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
      return;
    }
    if (_pin.length >= 4) return;
    setState(() { _pin += k; _err = null; });
    if (_pin.length == 4) {
      if (widget.changeMode || _pin == widget.currentPin) {
        Navigator.pop(context, _pin);
      } else {
        setState(() { _err = 'Incorrect PIN (default: ${widget.currentPin})'; _pin = ''; });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30),
        child: Material(
          color: Colors.transparent,
          child: _SoftFluidGlass(
            isDark: true,
            borderRadius: BorderRadius.circular(30),
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline_rounded, color: Color(0xFFC4B5FD), size: 32),
                const SizedBox(height: 8),
                Text(widget.changeMode ? 'Set New Vault PIN' : 'Hidden Vault Locked', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(_err ?? (widget.changeMode ? 'Enter new 4-digit password' : 'Enter 4-digit PIN (Default: ${widget.currentPin})'), style: TextStyle(color: _err != null ? const Color(0xFFFF6B8B) : Colors.white70, fontSize: 11.8)),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(4, (i) => Container(
                    width: 13, height: 13, margin: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _pin.length ? const Color(0xFFA78BFA) : Colors.transparent,
                      border: Border.all(color: Colors.white60, width: 1.8),
                    ),
                  )),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: 216,
                  child: GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 3,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    children: [
                      for (final k in const ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', '⌫'])
                        k.isEmpty
                            ? const SizedBox.shrink()
                            : _SoftFluidOrb(
                                size: 62,
                                isDark: true,
                                onTap: () => _press(k),
                                child: Text(k, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700)),
                              ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel', style: TextStyle(color: Colors.white70))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// ============================================================================
/// V2 LIGHTBOX VIEWER (IMAGE 2 DOCK + COMPLETE PHOTO MORE SUITE)
/// ============================================================================
class _LightboxScreen extends StatefulWidget {
  final GalleryItem item;
  final bool isDark;
  final List<String> customAlbums;
  final VoidCallback onMutate;
  final ValueChanged<GalleryItem> onSetWallpaper;
  final ValueChanged<GalleryItem> onAddCopy;
  final ValueChanged<String> onDeleteForever;

  const _LightboxScreen({
    required this.item,
    required this.isDark,
    required this.customAlbums,
    required this.onMutate,
    required this.onSetWallpaper,
    required this.onAddCopy,
    required this.onDeleteForever,
  });

  @override
  State<_LightboxScreen> createState() => _LightboxScreenState();
}

class _LightboxScreenState extends State<_LightboxScreen> {
  double _vidPos = 0.25;
  bool _playing = false;
  bool _vidMuted = false;

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating, duration: const Duration(milliseconds: 1900)));
  }

  void _showExifSheet() {
    final m = widget.item;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: _SoftFluidGlass(
          isDark: true,
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Details & EXIF Inspector', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              for (final (k, v) in [
                ('Title', m.title),
                ('Type', '${m.kind.name.toUpperCase()}${m.isWork ? ' · Work Asset' : ''}'),
                ('Resolution', m.resolution),
                ('Size', '${m.sizeMb.toStringAsFixed(1)} MB'),
                ('Device / Tool', m.camera),
                ('Date & Location', '${m.dateStr} · ${m.location}'),
                ('Album', m.album),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(k, style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
                      Text(v, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openEditor({bool documentEnhance = false}) async {
    final saved = await Navigator.of(context).push<PhotoEditParams>(
      _smoothRevealRoute<PhotoEditParams>(_PhotoEditorScreen(item: widget.item, documentEnhance: documentEnhance)),
    );
    if (saved != null) {
      setState(() => widget.item.edits = saved);
      widget.onMutate();
    }
  }

  void _showPhotoMorePopover() {
    final m = widget.item;
    showDialog<void>(
      context: context,
      barrierColor: const Color(0x42060410),
      builder: (ctx) => Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 40, 16, MediaQuery.of(ctx).padding.bottom + 84),
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 242,
              child: _SoftFluidGlass(
                isDark: true,
                borderRadius: BorderRadius.circular(26),
                padding: const EdgeInsets.all(6),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _popRow(ctx, Icons.add_circle_outline_rounded, 'Add to album', () => _showAddToAlbumSheet()),
                      _popRow(ctx, Icons.smartphone_rounded, 'Set as wallpaper', () async {
                        widget.onSetWallpaper(m);
                        if (m.contentUri != null) await NativeGalleryBridge.setWallpaper(uri: m.contentUri);
                      }),
                      _popRow(ctx, Icons.info_outline_rounded, 'Detail info', _showExifSheet),
                      Divider(height: 6, color: Colors.white.withOpacity(0.14)),
                      _popRow(ctx, Icons.document_scanner_outlined, 'Extract (OCR)', _showExtractOcrSheet, chevron: true),
                      _popRow(ctx, Icons.content_cut_rounded, 'Photo cutout', _showCutoutSheet),
                      _popRow(ctx, Icons.picture_as_pdf_outlined, 'Create PDF', () async {
                        final path = await NativeGalleryBridge.createPdf(uri: m.contentUri, title: m.title);
                        _snack(path != null ? 'Saved PDF: $path' : 'Created PDF: ${m.title}.pdf');
                      }),
                      _popRow(ctx, Icons.edit_document, 'Edit in document', () => _openEditor(documentEnhance: true)),
                      _popRow(ctx, Icons.verified_user_outlined, 'Protective watermark', _showWatermarkDialog),
                      _popRow(ctx, Icons.cast_rounded, 'Cast', () => _snack('Ready to cast "${m.title}" to nearby TV / Mac')),
                      Divider(height: 6, color: Colors.white.withOpacity(0.14)),
                      _popRow(ctx, Icons.copy_rounded, 'Copy', () {
                        final cp = GalleryItem(
                          id: 'cp_${DateTime.now().microsecondsSinceEpoch}',
                          title: '${m.title} (Copy)',
                          kind: m.kind,
                          duration: m.duration,
                          dateGroup: 'Today',
                          dateStr: m.dateStr,
                          location: m.location,
                          sizeMb: m.sizeMb,
                          resolution: m.resolution,
                          camera: m.camera,
                          album: m.album,
                          isWork: m.isWork,
                          dupGroup: m.dupGroup ?? 'dup_${m.id}',
                          colorA: m.colorA,
                          colorB: m.colorB,
                          colorC: m.colorC,
                          artKind: m.artKind,
                          edits: m.edits.copy(),
                        );
                        widget.onAddCopy(cp);
                        _snack('Saved duplicate copy to Library');
                      }),
                      _popRow(ctx, Icons.drive_file_rename_outline_rounded, 'Rename', _showRenameDialog),
                      _popRow(ctx, Icons.lock_outline_rounded, m.isHidden ? 'Unhide from Vault' : 'Hide to Vault', () {
                        m.isHidden = !m.isHidden;
                        widget.onMutate();
                        Navigator.pop(context);
                      }),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _popRow(BuildContext dlgCtx, IconData ic, String lbl, VoidCallback act, {bool chevron = false}) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.pop(dlgCtx);
          act();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Row(
            children: [
              Icon(ic, color: Colors.white.withOpacity(0.90), size: 18),
              const SizedBox(width: 11),
              Expanded(child: Text(lbl, style: const TextStyle(color: Colors.white, fontSize: 13.4, fontWeight: FontWeight.w600))),
              if (chevron) const Icon(Icons.chevron_right_rounded, color: Colors.white54, size: 17),
            ],
          ),
        ),
      );

  void _showAddToAlbumSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: _SoftFluidGlass(
          isDark: true,
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Add to Album', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              for (final name in widget.customAlbums)
                ListTile(
                  dense: true,
                  title: Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  trailing: widget.item.album == name ? const Icon(Icons.check_rounded, color: Color(0xFF7DD3FC)) : null,
                  onTap: () {
                    setState(() => widget.item.album = name);
                    widget.onMutate();
                    Navigator.pop(ctx);
                    _snack('Added to "$name"');
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showExtractOcrSheet() {
    final m = widget.item;
    final txt = '${m.title.toUpperCase()}\n${m.camera}\n${m.resolution}\n${m.location} · ${m.dateStr}';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: _SoftFluidGlass(
          isDark: true,
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('AI Extract Text (OCR)', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              Text(txt, style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.5)),
              const SizedBox(height: 12),
              SizedBox(width: double.infinity, child: FilledButton(onPressed: () { Navigator.pop(ctx); _snack('Extracted text copied'); }, child: const Text('Copy Extracted Text'))),
            ],
          ),
        ),
      ),
    );
  }

  void _showCutoutSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: _SoftFluidGlass(
          isDark: true,
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('AI Photo Cutout', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              Container(
                width: 150, height: 150,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2.4)),
                child: ClipOval(child: _GalleryArtwork(item: widget.item)),
              ),
              const SizedBox(height: 14),
              SizedBox(width: double.infinity, child: FilledButton(onPressed: () { Navigator.pop(ctx); _snack('Transparent cutout saved'); }, child: const Text('Save Cutout PNG'))),
            ],
          ),
        ),
      ),
    );
  }

  void _showWatermarkDialog() {
    final ctrl = TextEditingController(text: widget.item.watermarkText ?? 'Apex Studio · Protected');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Protective Watermark'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(hintText: 'Watermark text')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              setState(() => widget.item.watermarkText = ctrl.text.trim());
              widget.onMutate();
              Navigator.pop(ctx);
              _snack('Protective watermark applied');
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  void _showRenameDialog() {
    final ctrl = TextEditingController(text: widget.item.title);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Item'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isNotEmpty) {
                setState(() => widget.item.title = v);
                widget.onMutate();
              }
              Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item;
    return Scaffold(
      backgroundColor: const Color(0xFF06050E),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Row(
                children: [
                  _SoftFluidOrb(size: 36, isDark: true, onTap: () => Navigator.pop(context), child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 22)),
                  Expanded(
                    child: Column(
                      children: [
                        Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14.2, fontWeight: FontWeight.w700)),
                        Text('${m.dateStr} · ${m.sizeMb.toStringAsFixed(1)} MB', style: const TextStyle(color: Colors.white60, fontSize: 11)),
                      ],
                    ),
                  ),
                  _SoftFluidOrb(size: 36, isDark: true, onTap: _showExifSheet, child: const Icon(Icons.info_outline_rounded, color: Colors.white, size: 19)),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: InteractiveViewer(
                        maxScale: 3.5,
                        child: AspectRatio(
                          aspectRatio: 1.0,
                          child: ClipRRect(borderRadius: BorderRadius.circular(22), child: _GalleryArtwork(item: m, fullRes: true)),
                        ),
                      ),
                    ),
                  ),
                  if (m.kind == GalleryMediaKind.video)
                    Positioned(
                      left: 16, right: 16, bottom: 12,
                      child: SizedBox(
                        height: 46,
                        child: _SoftFluidGlass(
                          isDark: true,
                          borderRadius: BorderRadius.circular(999),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: () {
                                  if (m.contentUri != null) {
                                    NativeGalleryBridge.openVideo(m.contentUri!);
                                  } else {
                                    setState(() => _playing = !_playing);
                                  }
                                },
                                child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white.withOpacity(0.90), size: 22),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 5.0,
                                    thumbShape: SliderComponentShape.noThumb,
                                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                    activeTrackColor: Colors.white.withOpacity(0.86),
                                    inactiveTrackColor: Colors.white.withOpacity(0.22),
                                  ),
                                  child: Slider(value: _vidPos, onChanged: (v) => setState(() => _vidPos = v)),
                                ),
                              ),
                              const SizedBox(width: 12),
                              GestureDetector(
                                onTap: () {
                                  setState(() => _vidMuted = !_vidMuted);
                                  _snack(_vidMuted ? 'Video audio muted' : 'Video audio unmuted');
                                },
                                child: Icon(
                                  _vidMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                  color: _vidMuted ? Colors.white54 : Colors.white.withOpacity(0.90),
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
              child: _SoftFluidGlass(
                isDark: true,
                borderRadius: BorderRadius.circular(999),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: m.isTrashed
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _lbBtn(Icons.restore_rounded, 'Restore', const Color(0xFF34D399), () {
                            m.isTrashed = false; widget.onMutate(); Navigator.pop(context);
                          }),
                          _lbBtn(Icons.delete_forever_rounded, 'Delete Forever', const Color(0xFFFF6B8B), () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Delete Permanently?'),
                                content: Text('"${m.title}" will be permanently erased and cannot be recovered.'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                  FilledButton(
                                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Delete Forever'),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true && mounted) {
                              widget.onDeleteForever(m.id);
                              Navigator.pop(context);
                            }
                          }),
                        ],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _lbBtn(Icons.ios_share_rounded, 'Share', Colors.white, () async {
                            if (m.contentUri != null) {
                              await NativeGalleryBridge.shareFiles(uris: [m.contentUri!]);
                            } else {
                              _snack('Shared "${m.title}"');
                            }
                          }),
                          _lbBtn(Icons.edit_outlined, 'Edit', Colors.white, _openEditor),
                          _lbBtn(m.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded, 'Favorites', m.isFavorite ? const Color(0xFFFF4D79) : Colors.white, () {
                            setState(() => m.isFavorite = !m.isFavorite); widget.onMutate();
                          }),
                          _lbBtn(Icons.delete_outline_rounded, 'Delete', const Color(0xFFFF6B8B), () {
                            m.isTrashed = true; m.trashDaysLeft = 30; widget.onMutate(); Navigator.pop(context);
                          }),
                          _lbBtn(Icons.more_horiz_rounded, 'More', Colors.white, _showPhotoMorePopover),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lbBtn(IconData ic, String lbl, Color col, VoidCallback onTap) => _SquishyTap(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(ic, color: col, size: 20),
              const SizedBox(height: 2),
              Text(lbl, style: TextStyle(color: col, fontSize: 10.0, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
}

/// ============================================================================
/// V2 ULTRA-COMPACT PRO PHOTO STUDIO EDITOR
/// (70%+ Canvas · Single Precision Slider + Tool Strip · Glass Gliding Switch)
/// ============================================================================
class _PhotoEditorScreen extends StatefulWidget {
  final GalleryItem item;
  final bool documentEnhance;
  const _PhotoEditorScreen({required this.item, this.documentEnhance = false});

  @override
  State<_PhotoEditorScreen> createState() => _PhotoEditorScreenState();
}

class _PhotoEditorScreenState extends State<_PhotoEditorScreen> {
  late PhotoEditParams _e;
  int _tab = 0; // 0: Adjust, 1: Filters, 2: Transform, 3: Markup
  int _adjTool = 0; // 0: Exposure, 1: Contrast, 2: Saturation, 3: Warmth, 4: Vignette
  bool _comparing = false;
  Color _penCol = const Color(0xFFA855F7);
  final GlobalKey _exportKey = GlobalKey();
  bool _saving = false;

  Future<void> _saveAndExport() async {
    if (_saving) return;
    setState(() { _saving = true; _comparing = false; });
    try {
      if (NativeGalleryBridge.isSupported) {
        await Future<void>.delayed(const Duration(milliseconds: 24));
        final boundary = _exportKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
        if (boundary != null) {
          final img = await boundary.toImage(pixelRatio: 2.0);
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          if (data != null) {
            final safe = widget.item.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
            await NativeGalleryBridge.saveEditedImage(
              data.buffer.asUint8List(),
              '${safe}_edit_${DateTime.now().millisecondsSinceEpoch}.png',
            );
          }
        }
      }
    } catch (_) {}
    if (mounted) Navigator.pop(context, _e);
  }

  static const _filters = [
    ('Original', 0.0, 1.0, 1.0, 0.0, 0.0),
    ('Vivid', 0.06, 1.15, 1.38, 0.05, 0.10),
    ('Moody', -0.06, 1.24, 0.80, -0.08, 0.38),
    ('Warm 90s', 0.04, 1.08, 1.12, 0.30, 0.20),
    ('Pastel', 0.12, 0.92, 1.18, 0.08, 0.0),
    ('Noir', 0.02, 1.28, 0.0, 0.0, 0.34),
    ('Cyber', 0.04, 1.20, 1.50, -0.20, 0.24),
  ];

  @override
  void initState() {
    super.initState();
    _e = widget.item.edits.copy();
    if (widget.documentEnhance) {
      _e.saturation = 0.0;
      _e.contrast = 1.52;
      _e.brightness = 0.12;
      _e.vignette = 0.0;
    }
  }

  double get _aspect => switch (_e.cropRatio) { '4:5' => 4 / 5, '16:9' => 16 / 9, '9:16' => 9 / 16, _ => 1.0 };

  (String, double, double, double, ValueChanged<double>) _curAdjustSpec() => switch (_adjTool) {
        1 => ('Contrast', _e.contrast, 0.5, 1.7, (v) => setState(() => _e.contrast = v)),
        2 => ('Saturation', _e.saturation, 0.0, 2.0, (v) => setState(() => _e.saturation = v)),
        3 => ('Warmth', _e.warmth, -0.4, 0.5, (v) => setState(() => _e.warmth = v)),
        4 => ('Vignette', _e.vignette, 0.0, 1.0, (v) => setState(() => _e.vignette = v)),
        _ => ('Exposure', _e.brightness, -0.45, 0.55, (v) => setState(() => _e.brightness = v)),
      };

  @override
  Widget build(BuildContext context) {
    final adj = _curAdjustSpec();
    return Scaffold(
      backgroundColor: const Color(0xFF06050E),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
              child: Row(
                children: [
                  _SquishyTap(
                    onTap: () => Navigator.pop(context),
                    child: _SoftFluidGlass(isDark: true, borderRadius: BorderRadius.circular(999), padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7), child: const Text('Cancel', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12))),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        const Text('Photo Studio', style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
                        Text(_comparing ? 'ORIGINAL' : 'Compact Pro · Hold to compare', style: const TextStyle(color: Colors.white60, fontSize: 10.6)),
                      ],
                    ),
                  ),
                  _SoftFluidOrb(size: 32, isDark: true, onTap: () => setState(() => _e = PhotoEditParams()), child: const Icon(Icons.restore_rounded, color: Colors.white, size: 17)),
                  const SizedBox(width: 6),
                  _SquishyTap(
                    onTap: _saveAndExport,
                    child: _SoftFluidGlass(
                      isDark: true,
                      borderRadius: BorderRadius.circular(999),
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
                      tintGradient: const LinearGradient(colors: [Color(0xD68B5CF6), Color(0xD638BDF8)]),
                      child: const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: AspectRatio(
                    aspectRatio: _aspect,
                    child: LayoutBuilder(
                      builder: (_, box) => GestureDetector(
                        onLongPressStart: _tab != 3 ? (_) => setState(() => _comparing = true) : null,
                        onLongPressEnd: _tab != 3 ? (_) => setState(() => _comparing = false) : null,
                        onPanStart: _tab == 3 ? (d) => setState(() => _e.strokes.add(DrawStroke(_penCol, [Offset(d.localPosition.dx / box.maxWidth, d.localPosition.dy / box.maxHeight)]))) : null,
                        onPanUpdate: _tab == 3 ? (d) => setState(() { if (_e.strokes.isNotEmpty) _e.strokes.last.points.add(Offset(d.localPosition.dx / box.maxWidth, d.localPosition.dy / box.maxHeight)); }) : null,
                        child: RepaintBoundary(
                          key: _exportKey,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: _GalleryArtwork(item: widget.item, overrideEdits: _e, ignoreEdits: _comparing, fullRes: true),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Ultra-Compact Bottom Soft Fluid Control Capsule
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: _SoftFluidGlass(
                isDark: true,
                borderRadius: BorderRadius.circular(26),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 82,
                      child: _tab == 0
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  children: [
                                    SizedBox(width: 66, child: Text(adj.$1, style: const TextStyle(color: Colors.white, fontSize: 11.4, fontWeight: FontWeight.w700))),
                                    Expanded(child: Slider(value: adj.$2.clamp(adj.$3, adj.$4), min: adj.$3, max: adj.$4, activeColor: const Color(0xFF7DD3FC), onChanged: adj.$5)),
                                  ],
                                ),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      for (final (i, name) in const [(0, 'Exposure'), (1, 'Contrast'), (2, 'Saturation'), (3, 'Warmth'), (4, 'Vignette')])
                                        Padding(
                                          padding: const EdgeInsets.only(right: 6),
                                          child: _pill(name, () => setState(() => _adjTool = i), active: _adjTool == i),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : _tab == 1
                              ? SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      for (final f in _filters)
                                        Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: GestureDetector(
                                            onTap: () => setState(() { _e.brightness = f.$2; _e.contrast = f.$3; _e.saturation = f.$4; _e.warmth = f.$5; _e.vignette = f.$6; }),
                                            child: Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                ClipRRect(
                                                  borderRadius: BorderRadius.circular(11),
                                                  child: SizedBox(
                                                    width: 52, height: 42,
                                                    child: _GalleryArtwork(item: widget.item, overrideEdits: PhotoEditParams(brightness: f.$2, contrast: f.$3, saturation: f.$4, warmth: f.$5, vignette: f.$6)),
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(f.$1, style: const TextStyle(color: Colors.white70, fontSize: 10.2, fontWeight: FontWeight.w700)),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                )
                              : _tab == 2
                                  ? Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            _SoftFluidOrb(size: 36, isDark: true, onTap: () => setState(() => _e.quarterTurns = (_e.quarterTurns - 1) % 4), child: const Icon(Icons.rotate_left_rounded, color: Colors.white, size: 18)),
                                            const SizedBox(width: 10),
                                            _SoftFluidOrb(size: 36, isDark: true, onTap: () => setState(() => _e.quarterTurns = (_e.quarterTurns + 1) % 4), child: const Icon(Icons.rotate_right_rounded, color: Colors.white, size: 18)),
                                            const SizedBox(width: 10),
                                            _SoftFluidOrb(size: 36, isDark: true, onTap: () => setState(() => _e.flipH = !_e.flipH), child: const Icon(Icons.flip_rounded, color: Colors.white, size: 18)),
                                            const SizedBox(width: 10),
                                            _SoftFluidOrb(size: 36, isDark: true, onTap: () => setState(() => _e.flipV = !_e.flipV), child: const Icon(Icons.swap_vert_rounded, color: Colors.white, size: 18)),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            for (final r in const ['free', '1:1', '4:5', '16:9'])
                                              Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: _pill(r.toUpperCase(), () => setState(() => _e.cropRatio = r), active: _e.cropRatio == r)),
                                          ],
                                        ),
                                      ],
                                    )
                                  : Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          children: [
                                            for (final col in const [Color(0xFFA855F7), Color(0xFF38BDF8), Color(0xFFF472B6), Color(0xFFFACC15), Colors.white])
                                              GestureDetector(
                                                onTap: () => setState(() => _penCol = col),
                                                child: Container(
                                                  width: 26, height: 26, margin: const EdgeInsets.only(right: 8),
                                                  decoration: BoxDecoration(shape: BoxShape.circle, color: col, border: Border.all(color: _penCol == col ? Colors.white : Colors.transparent, width: 2.2)),
                                                ),
                                              ),
                                          ],
                                        ),
                                        Row(
                                          children: [
                                            _pill('Undo', () => setState(() { if (_e.strokes.isNotEmpty) _e.strokes.removeLast(); })),
                                            const SizedBox(width: 6),
                                            _pill('Clear', () => setState(() => _e.strokes.clear())),
                                          ],
                                        ),
                                      ],
                                    ),
                    ),
                    const SizedBox(height: 8),
                    _SoftFluidSegmentedSwitch(
                      isDark: true,
                      labels: const ['Adjust', 'Filters', 'Transform', 'Markup'],
                      selectedIndex: _tab,
                      onChanged: (i) => setState(() => _tab = i),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String lbl, VoidCallback onTap, {bool active = false}) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: active ? const Color(0x387DD3FC) : const Color(0x16FFFFFF),
            border: Border.all(color: active ? const Color(0xB87DD3FC) : Colors.white24),
          ),
          child: Text(lbl, style: const TextStyle(color: Colors.white, fontSize: 11.2, fontWeight: FontWeight.w700)),
        ),
      );
}
