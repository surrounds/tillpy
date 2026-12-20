// Draws the app icon (option A, "check and clock") and writes the PNGs.
// Run: flutter test tool/generate_icons_test.dart
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const ink = Color(0xFF1F2A44);
const paper = Color(0xFFF7F6F2);
const amber = Color(0xFFE8A33D);

/// Draws the symbol in a [size] square. [scale] shrinks it around the
/// center (Android adaptive icons need the drawing inside a safe zone).
void paintSymbol(Canvas c, double size, {double scale = 1}) {
  c.save();
  c.translate(size / 2, size / 2);
  c.scale(scale);
  c.translate(-size / 2, -size / 2);
  final u = size / 160; // drawn on a 160 grid, like the approved sketch
  final ring = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 12 * u
    ..strokeCap = StrokeCap.round;
  final center = Offset(80 * u, 80 * u);
  final rect = Rect.fromCircle(center: center, radius: 46 * u);
  c.drawCircle(center, 46 * u, ring..color = paper.withValues(alpha: 0.18));
  c.drawArc(rect, -pi / 2, pi / 2, false, ring..color = amber);
  final check = Path()
    ..moveTo(58 * u, 82 * u)
    ..lineTo(74 * u, 98 * u)
    ..lineTo(104 * u, 64 * u);
  c.drawPath(
    check,
    Paint()
      ..color = paper
      ..style = PaintingStyle.stroke
      ..strokeWidth = 13 * u
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round,
  );
  c.restore();
}

Future<void> write(String path, int size, void Function(Canvas c, double s) draw) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  draw(canvas, size.toDouble());
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  test('generate icons', () async {
    // Full-bleed square: iOS applies its own mask and rejects transparency.
    void full(Canvas c, double s) {
      c.drawRect(Offset.zero & Size(s, s), Paint()..color = ink);
      paintSymbol(c, s);
    }

    // Rounded square for old Android launchers and store listings.
    void rounded(Canvas c, double s) {
      c.drawRRect(RRect.fromRectAndRadius(Offset.zero & Size(s, s), Radius.circular(s * 0.22)), Paint()..color = ink);
      paintSymbol(c, s);
    }

    // Adaptive foreground: transparent, symbol inside the 66/108 safe zone.
    void foreground(Canvas c, double s) => paintSymbol(c, s, scale: 0.62);

    await write('assets/icon/icon_1024.png', 1024, full);
    await write('ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-1024.png', 1024, full);
    const android = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
    for (final MapEntry(key: d, value: px) in android.entries) {
      await write('android/app/src/main/res/mipmap-$d/ic_launcher.png', px, rounded);
      await write('android/app/src/main/res/mipmap-$d/ic_launcher_foreground.png', (px * 108 / 48).round(), foreground);
    }
  });
}
