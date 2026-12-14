import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:stickers/src/sound/sound_service.dart';

const double _barWidth = 3;
const double _barGap = 2;

/// Draws the part of [waveform] between the levels [start] and [end] as bars filling [rect].
///
/// The bars after [progress], a fraction of [rect], have the color [upcomingColor].
void paintWaveform(
  Canvas canvas,
  Rect rect,
  SoundWaveform waveform, {
  required double start,
  required double end,
  required Color color,
  Color? upcomingColor,
  double progress = 1,
}) {
  final levelsPerBar = (end - start) / rect.width * (_barWidth + _barGap);
  if (levelsPerBar <= 0) return;
  final paint = Paint();
  // Bars keep their content when the part moves, or they would flicker.
  for (var bar = (start / levelsPerBar).floor(); bar * levelsPerBar < end; bar++) {
    final left = rect.left + (bar * levelsPerBar - start) / levelsPerBar * (_barWidth + _barGap) + _barGap / 2;
    final level = waveform.peakBetween(bar * levelsPerBar, (bar + 1) * levelsPerBar);
    final height = math.max(_barWidth, (level ?? 0) * rect.height);
    final isUpcoming = left + _barWidth / 2 > rect.left + rect.width * progress;
    final barColor = isUpcoming ? upcomingColor ?? color : color;
    paint.color = level == null ? barColor.withValues(alpha: barColor.a * .4) : barColor;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left, rect.center.dy - height / 2, _barWidth, height),
        const Radius.circular(_barWidth / 2),
      ),
      paint,
    );
  }
}

/// Paints the whole [waveform] of a sound lasting [duration].
class WaveformPainter extends CustomPainter {
  const WaveformPainter(
    this.waveform, {
    required this.duration,
    required this.color,
    this.upcomingColor,
    this.progress = 1,
  });

  final SoundWaveform waveform;
  final Duration duration;
  final Color color;
  final Color? upcomingColor;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    paintWaveform(
      canvas,
      Offset.zero & size,
      waveform,
      start: 0,
      end: SoundWaveform.levelsIn(duration),
      color: color,
      upcomingColor: upcomingColor,
      progress: progress,
    );
  }

  @override
  bool shouldRepaint(WaveformPainter oldDelegate) =>
      oldDelegate.waveform != waveform ||
      oldDelegate.duration != duration ||
      oldDelegate.color != color ||
      oldDelegate.upcomingColor != upcomingColor ||
      oldDelegate.progress != progress;
}
