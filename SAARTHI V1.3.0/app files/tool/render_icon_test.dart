// Renders the app icon from Enzo himself, so the icon always matches the
// avatar. Run from saarthi/, then regenerate the platform icons:
//   OUT=assets/icon flutter test tool/render_icon_test.dart
//   dart run flutter_launcher_icons
// Kept out of test/ so the normal test run skips it.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi/features/avatar/saarthi_avatar.dart';

const s = 1024.0;

/// Deep navy, with a soft diagonal band of light across the lower right.
Widget background() => Stack(children: [
  const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
    begin: Alignment.topLeft, end: Alignment.bottomRight,
    colors: [Color(0xFF020F2B), Color(0xFF0A2E5F), Color(0xFF0D427F)], stops: [0, 0.55, 1])))),
  // The band: a stretched, tilted glow.
  Positioned(left: s * 0.13, top: s * 0.15, width: s * 1.1, height: s * 1.1,
    child: Transform.rotate(angle: -0.62, child: Transform.scale(scaleX: 1.9, scaleY: 0.72,
      child: const DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(
        colors: [Color(0xF02D8BCB), Color(0x801C68A8), Color(0x000D427F)], stops: [0, 0.42, 1])))))),
  // Darker toward the bottom-right corner, as in the reference.
  const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(
    center: Alignment(1.15, 1.15), radius: 0.55,
    colors: [Color(0xB0041633), Color(0x00041633)])))),
  const Positioned.fill(child: CustomPaint(painter: Grain())),
]);

class Grain extends CustomPainter {
  const Grain();
  @override
  void paint(Canvas canvas, Size size) {
    final r = math.Random(7);
    final light = <Offset>[], dark = <Offset>[];
    for (var i = 0; i < 90000; i++) {
      (r.nextBool() ? light : dark).add(Offset(r.nextDouble() * size.width, r.nextDouble() * size.height));
    }
    canvas.drawPoints(ui.PointMode.points, light, Paint()..color = const Color(0x0DFFFFFF)..strokeWidth = 1.4);
    canvas.drawPoints(ui.PointMode.points, dark, Paint()..color = const Color(0x12000000)..strokeWidth = 1.4);
  }
  @override
  bool shouldRepaint(_) => false;
}

Widget enzo(AvatarController c, double width) => SaarthiAvatar(size: width, controller: c, semanticLabel: '');

Widget gloss() => Positioned(left: -s * 0.25, right: -s * 0.25, top: -s * 0.66, height: s * 1.1,
  child: DecoratedBox(decoration: BoxDecoration(
    borderRadius: BorderRadius.all(Radius.elliptical(s, s * 0.55)),
    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0)]))));

Future<void> shoot(WidgetTester tester, Widget w, String name, {bool clear = false}) async {
  final key = GlobalKey();
  final c = AvatarController()..gaze = const Offset(0.85, -0.75);
  await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false,
    home: Material(type: MaterialType.transparency, child: Align(alignment: Alignment.topLeft,
      child: RepaintBoundary(key: key, child: SizedBox(width: s, height: s, child: _Scope(c, w)))))));
  // Long enough for the turn, before the first blink (2.5 s).
  for (var i = 0; i < 15; i++) { await tester.pump(const Duration(milliseconds: 100)); }
  await tester.runAsync(() async {
    final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await b.toImage();
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('${Platform.environment['OUT']}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

class _Scope extends InheritedWidget {
  const _Scope(this.c, Widget child) : super(child: child);
  final AvatarController c;
  static AvatarController of(BuildContext ctx) => ctx.dependOnInheritedWidgetOfExactType<_Scope>()!.c;
  @override
  bool updateShouldNotify(_) => false;
}

Widget withEnzo(double width, {double dx = 0, double dy = 0}) => Builder(builder: (ctx) =>
  Center(child: Transform.translate(offset: Offset(dx, dy), child: enzo(_Scope.of(ctx), width))));

void main() {
  testWidgets('icon', (tester) async {
    tester.view.physicalSize = const Size(s, s);
    tester.view.devicePixelRatio = 1;
    // The full icon (iOS, and older Android).
    await shoot(tester, Stack(children: [
      Positioned.fill(child: background()),
      Positioned.fill(child: withEnzo(s * 0.62, dx: s * 0.02, dy: -s * 0.04)),
      gloss(),
    ]), 'icon_full');
    // Android adaptive layers: background, and Enzo alone. The icon tool insets
    // the foreground by 16%, so Enzo is drawn as big as on the full icon.
    await shoot(tester, background(), 'icon_bg');
    await shoot(tester, withEnzo(s * 0.61, dx: s * 0.02, dy: -s * 0.039), 'icon_fg');
    await tester.pumpWidget(const SizedBox());
  });
}
