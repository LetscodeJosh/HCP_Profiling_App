import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Splits flat `Offset.infinite`-delimited point buffers into discrete strokes.
List<List<Offset>> splitSignatureStrokes(List<Offset> points) {
  final List<List<Offset>> strokes = [];
  List<Offset> current = [];
  for (final pt in points) {
    if (!pt.dx.isFinite || !pt.dy.isFinite) {
      if (current.isNotEmpty) {
        strokes.add(current);
        current = [];
      }
    } else {
      current.add(pt);
    }
  }
  if (current.isNotEmpty) {
    strokes.add(current);
  }
  return strokes;
}

/// Removes only the most recent stroke from [pointsNotifier], allowing users
/// to undo a slip without erasing their entire signature.
void undoLastSignatureStroke(ValueNotifier<List<Offset>> pointsNotifier) {
  final strokes = splitSignatureStrokes(pointsNotifier.value);
  if (strokes.isEmpty) {
    pointsNotifier.value = [];
    return;
  }
  strokes.removeLast();
  final List<Offset> rebuilt = [];
  for (final stroke in strokes) {
    rebuilt.addAll(stroke);
    rebuilt.add(Offset.infinite);
  }
  pointsNotifier.value = rebuilt;
}

/// Builds a smooth quadratic Bézier [Path] from a single [stroke] of points.
Path buildSmoothBezierPath(List<Offset> stroke) {
  final path = Path();
  if (stroke.isEmpty) return path;
  path.moveTo(stroke.first.dx, stroke.first.dy);
  if (stroke.length == 1) {
    return path;
  }
  if (stroke.length == 2) {
    path.lineTo(stroke.last.dx, stroke.last.dy);
    return path;
  }
  for (int i = 1; i < stroke.length - 1; i++) {
    final p0 = stroke[i];
    final p1 = stroke[i + 1];
    final midX = (p0.dx + p1.dx) / 2.0;
    final midY = (p0.dy + p1.dy) / 2.0;
    path.quadraticBezierTo(p0.dx, p0.dy, midX, midY);
  }
  path.lineTo(stroke.last.dx, stroke.last.dy);
  return path;
}

/// Renders [points] into a crisp white-background PNG data URI using the same
/// quadratic Bézier curve smoothing as the interactive pad, with generous padding
/// so strokes are never clipped at the edges.
Future<String> renderSmoothSignatureToPngDataUri(
  List<Offset> points, {
  int width = 720,
  int height = 280,
}) async {
  final strokes = splitSignatureStrokes(points);
  if (strokes.isEmpty) return '';

  double minX = double.infinity;
  double minY = double.infinity;
  double maxX = double.negativeInfinity;
  double maxY = double.negativeInfinity;

  for (final stroke in strokes) {
    for (final pt in stroke) {
      if (pt.dx < minX) minX = pt.dx;
      if (pt.dy < minY) minY = pt.dy;
      if (pt.dx > maxX) maxX = pt.dx;
      if (pt.dy > maxY) maxY = pt.dy;
    }
  }
  if (!minX.isFinite || !minY.isFinite) return '';

  const double padding = 24.0;
  final double spanX = math.max(maxX - minX, 1.0);
  final double spanY = math.max(maxY - minY, 1.0);
  final double scale = math.min(
    (width - padding * 2) / spanX,
    (height - padding * 2) / spanY,
  );
  final double offsetX = (width - spanX * scale) / 2 - minX * scale;
  final double offsetY = (height - spanY * scale) / 2 - minY * scale;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );

  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFFFFFFFF),
  );

  final strokePaint = Paint()
    ..color = const Color(0xFF0F172A)
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = 4.2
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke;

  final dotPaint = Paint()
    ..color = const Color(0xFF0F172A)
    ..isAntiAlias = true
    ..style = PaintingStyle.fill;

  for (final stroke in strokes) {
    final transformed = stroke
        .map((p) => Offset(p.dx * scale + offsetX, p.dy * scale + offsetY))
        .toList(growable: false);
    if (transformed.length == 1) {
      canvas.drawCircle(transformed.first, 2.6, dotPaint);
    } else {
      canvas.drawPath(buildSmoothBezierPath(transformed), strokePaint);
    }
  }

  final picture = recorder.endRecording();
  final img = await picture.toImage(width, height);
  try {
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return '';
    return 'data:image/png;base64,${base64Encode(byteData.buffer.asUint8List())}';
  } finally {
    img.dispose();
  }
}

/// Immediately claims the gesture arena on pointer-down so parent scroll views
/// (`SingleChildScrollView`, `ListView`, `PageView`) NEVER steal vertical or
/// diagonal signature strokes mid-letter.
class _EagerSignatureDragRecognizer extends OneSequenceGestureRecognizer {
  final ValueChanged<Offset> onDown;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;

  int? _activePointer;

  _EagerSignatureDragRecognizer({
    required this.onDown,
    required this.onMove,
    required this.onEnd,
  });

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onDown(event.position);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (event is PointerMoveEvent) {
      onMove(event.position);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
      _activePointer = null;
      onEnd();
    }
  }

  @override
  String get debugDescription => 'eager_signature_drag';

  @override
  void didStopTrackingLastPointer(int pointer) {
    if (_activePointer == pointer) {
      _activePointer = null;
    }
  }
}

/// Smooth, scroll-proof interactive signature pad with quadratic Bézier stroke
/// interpolation, boundary clamping, jitter filtering, and optional signing
/// baseline watermark.
class SmoothSignaturePad extends StatefulWidget {
  final ValueNotifier<List<Offset>> pointsNotifier;
  final ValueChanged<bool>? onSigningChanged;
  final String placeholderText;

  const SmoothSignaturePad({
    Key? key,
    required this.pointsNotifier,
    this.onSigningChanged,
    this.placeholderText = 'Sign smoothly above the line',
  }) : super(key: key);

  @override
  State<SmoothSignaturePad> createState() => _SmoothSignaturePadState();
}

class _SmoothSignaturePadState extends State<SmoothSignaturePad> {
  static const double _minPointDistanceSquared = 1.44; // 1.2px micro-jitter filter
  static const double _edgePadding = 2.0;

  bool _isSigning = false;
  Offset? _lastAddedPoint;

  Offset? _toClampedLocal(Offset globalPosition) {
    final renderObj = context.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) return null;
    final size = renderObj.size;
    if (size.width <= 0 || size.height <= 0) return null;
    final local = renderObj.globalToLocal(globalPosition);
    final maxX = math.max(_edgePadding, size.width - _edgePadding);
    final maxY = math.max(_edgePadding, size.height - _edgePadding);
    return Offset(
      local.dx.clamp(_edgePadding, maxX).toDouble(),
      local.dy.clamp(_edgePadding, maxY).toDouble(),
    );
  }

  void _handlePointerDown(Offset globalPosition) {
    final local = _toClampedLocal(globalPosition);
    if (local == null) return;
    if (!_isSigning) {
      setState(() => _isSigning = true);
      widget.onSigningChanged?.call(true);
    }
    _lastAddedPoint = local;
    final updated = List<Offset>.of(widget.pointsNotifier.value)..add(local);
    widget.pointsNotifier.value = updated;
  }

  void _handlePointerMove(Offset globalPosition) {
    final local = _toClampedLocal(globalPosition);
    if (local == null) return;
    final prev = _lastAddedPoint;
    if (prev != null) {
      final dx = local.dx - prev.dx;
      final dy = local.dy - prev.dy;
      if ((dx * dx + dy * dy) < _minPointDistanceSquared) return;
    }
    _lastAddedPoint = local;
    final updated = List<Offset>.of(widget.pointsNotifier.value)..add(local);
    widget.pointsNotifier.value = updated;
  }

  void _handlePointerEnd() {
    _lastAddedPoint = null;
    final current = widget.pointsNotifier.value;
    if (current.isNotEmpty && current.last.dx.isFinite && current.last.dy.isFinite) {
      widget.pointsNotifier.value = List<Offset>.of(current)..add(Offset.infinite);
    }
    if (_isSigning && mounted) {
      setState(() => _isSigning = false);
      widget.onSigningChanged?.call(false);
    }
  }

  @override
  void dispose() {
    if (_isSigning) {
      widget.onSigningChanged?.call(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        _EagerSignatureDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_EagerSignatureDragRecognizer>(
          () => _EagerSignatureDragRecognizer(
            onDown: _handlePointerDown,
            onMove: _handlePointerMove,
            onEnd: _handlePointerEnd,
          ),
          (_EagerSignatureDragRecognizer instance) {},
        ),
      },
      child: ValueListenableBuilder<List<Offset>>(
        valueListenable: widget.pointsNotifier,
        builder: (context, points, _) {
          final hasInk = points.any((p) => p.dx.isFinite && p.dy.isFinite);
          return Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: SmoothSignaturePainter(
                  points: points,
                  showBaseline: true,
                ),
                size: Size.infinite,
              ),
              if (!hasInk)
                IgnorePointer(
                  child: Align(
                    alignment: const Alignment(0, 0.25),
                    child: Text(
                      widget.placeholderText,
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 12.5,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Custom painter rendering quadratic Bézier smoothed signature strokes.
class SmoothSignaturePainter extends CustomPainter {
  final List<Offset> points;
  final bool showBaseline;

  SmoothSignaturePainter({
    required this.points,
    this.showBaseline = true,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (showBaseline && size.width > 0 && size.height > 0) {
      final baselineY = size.height * 0.78;
      final guidePaint = Paint()
        ..color = const Color(0xFFE2E8F0)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
        Offset(16, baselineY),
        Offset(math.max(16, size.width - 16), baselineY),
        guidePaint,
      );
    }

    final strokes = splitSignatureStrokes(points);
    if (strokes.isEmpty) return;

    final strokePaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.8
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    final dotPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..isAntiAlias = true
      ..style = PaintingStyle.fill;

    for (final stroke in strokes) {
      if (stroke.length == 1) {
        canvas.drawCircle(stroke.first, 1.9, dotPaint);
      } else {
        canvas.drawPath(buildSmoothBezierPath(stroke), strokePaint);
      }
    }
  }

  @override
  bool shouldRepaint(SmoothSignaturePainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.showBaseline != showBaseline;
}
