import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/widgets/crop_view.dart';

void main() {
  const size = Size(1000, 500);
  const whole = Rect.fromLTRB(0, 0, 1, 1);

  Matcher near(Rect expected, [double tolerance = .01]) => predicate<Rect>(
    (rect) =>
        (rect.left - expected.left).abs() < tolerance &&
        (rect.top - expected.top).abs() < tolerance &&
        (rect.right - expected.right).abs() < tolerance &&
        (rect.bottom - expected.bottom).abs() < tolerance,
    "is near $expected",
  );

  group("geometry", () {
    test("zooms out to the whole content without a ratio", () {
      const geometry = CropGeometry(size, null);
      var crop = const Rect.fromLTWH(900, 400, 50, 80);
      for (var i = 0; i < 100; i++) {
        crop = geometry.zoom(crop, 1.1, crop.center);
      }
      expect(crop, near(Offset.zero & size));
    });

    test("keeps the ratio and stays inside for any handle", () {
      for (final ratio in [16 / 9, 1.0, 2 / 3]) {
        final geometry = CropGeometry(size, ratio);
        final start = geometry.applyRatio(const Rect.fromLTWH(300, 100, 200, 200));
        for (final x in [-1, 0, 1]) {
          for (final y in [-1, 0, 1]) {
            if (x == 0 && y == 0) continue;
            for (final target in const [Offset(-900, -900), Offset(5000, 5000), Offset(400, 200), Offset(10, 480)]) {
              final crop = geometry.resize(start, (x, y), target);
              expect(crop.width / crop.height, closeTo(ratio, .001));
              expect(crop.width, greaterThan(0));
              expect((Offset.zero & size).inflate(.001).intersect(crop), near(crop, .001));
              // The opposite side doesn't move.
              if (x < 0) expect(crop.right, closeTo(start.right, .001));
              if (x > 0) expect(crop.left, closeTo(start.left, .001));
              if (y < 0) expect(crop.bottom, closeTo(start.bottom, .001));
              if (y > 0) expect(crop.top, closeTo(start.top, .001));
            }
          }
        }
      }
    });

    test("works for content of a few pixels", () {
      const geometry = CropGeometry(Size(3, 2), null);
      final crop = geometry.resize(const Rect.fromLTWH(0, 0, 3, 2), (1, 1), Offset.zero);
      expect(crop, const Rect.fromLTWH(0, 0, 3, 2));
    });

    test("rotates with the content", () {
      const geometry = CropGeometry(size, null);
      const crop = Rect.fromLTWH(0, 0, 100, 50);
      // The top left goes to the top right.
      expect(geometry.rotate(crop, 1), const Rect.fromLTWH(450, 0, 50, 100));
      expect(geometry.rotate(crop, -1), const Rect.fromLTWH(0, 900, 50, 100));
      expect(geometry.rotate(crop, 4), crop);
    });
  });

  group("view", () {
    late Rect crop;
    late int taps;

    // The crop is 400 x 200 in the center of the view at first.
    Future<void> pump(WidgetTester tester, {double? ratio, int quarterTurns = 0}) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(464, 464);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: CropView(
            contentSize: size,
            aspectRatio: ratio,
            quarterTurns: quarterTurns,
            onCropChanged: (rect) => crop = rect,
            onTap: () => taps++,
            child: const ColoredBox(color: Colors.red),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> pinch(WidgetTester tester, double from, double to) async {
      const center = Offset(232, 232);
      final a = await tester.startGesture(center - Offset(from / 2, 0), pointer: 1);
      final b = await tester.startGesture(center + Offset(from / 2, 0), pointer: 2);
      for (var i = 1; i <= 10; i++) {
        final offset = Offset((from + (to - from) * i / 10) / 2, 0);
        await a.moveTo(center - offset);
        await b.moveTo(center + offset);
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
    }

    setUp(() => taps = 0);

    testWidgets("pinching zooms in, and out to everything again", (tester) async {
      await pump(tester);
      expect(crop, whole);
      await pinch(tester, 100, 200);
      expect(crop, near(const Rect.fromLTRB(.25, .25, .75, .75)));
      await pinch(tester, 300, 50);
      expect(crop, near(whole));
      expect(taps, 0);
    });

    testWidgets("a pinch starting on two corners zooms too", (tester) async {
      await pump(tester);
      await pinch(tester, 200, 400);
      await pinch(tester, 400, 50);
      expect(crop, near(whole));
    });

    testWidgets("sides can be dragged, and back out over the border", (tester) async {
      await pump(tester);
      await tester.dragFrom(const Offset(32, 232), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(crop, near(const Rect.fromLTRB(.5, 0, 1, 1), .02));

      // The crop is now a square of 400. Holding the side at the border brings back the rest.
      final gesture = await tester.startGesture(const Offset(32, 232));
      await gesture.moveBy(const Offset(-7, 0));
      await gesture.moveBy(const Offset(-20, 0));
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(crop, near(whole));
    });

    testWidgets("dragging moves the content", (tester) async {
      await pump(tester, ratio: 1);
      expect(crop, near(const Rect.fromLTRB(.25, 0, .75, 1)));
      await tester.dragFrom(const Offset(232, 232), const Offset(100, 0));
      await tester.pumpAndSettle();
      expect(crop.left, inExclusiveRange(.1, .15));
      expect(crop.width, closeTo(.5, .001));
      await tester.dragFrom(const Offset(232, 232), const Offset(-400, 300));
      await tester.pumpAndSettle();
      expect(crop, near(const Rect.fromLTRB(.5, 0, 1, 1)));
    });

    testWidgets("trying out ratios doesn't shrink the crop", (tester) async {
      await pump(tester);
      await pump(tester, ratio: 16 / 9);
      await pump(tester, ratio: 9 / 16);
      await pump(tester, ratio: 1);
      expect(crop, near(const Rect.fromLTRB(.25, 0, .75, 1)));
      await pump(tester);
      expect(crop, near(whole));
    });

    testWidgets("rotating keeps the crop on the same content", (tester) async {
      await pump(tester, ratio: 2);
      await pinch(tester, 100, 200);
      await tester.dragFrom(const Offset(232, 232), const Offset(400, 400));
      await tester.pumpAndSettle();
      expect(crop, near(const Rect.fromLTRB(0, 0, .5, .5)));
      await pump(tester, ratio: .5, quarterTurns: 1);
      expect(crop, near(const Rect.fromLTRB(.5, 0, 1, .5)));
      await pump(tester, ratio: 2, quarterTurns: 0);
      expect(crop, near(const Rect.fromLTRB(0, 0, .5, .5)));
    });

    testWidgets("taps aren't drags", (tester) async {
      await pump(tester);
      await tester.tapAt(const Offset(232, 232));
      expect(taps, 1);
      await tester.dragFrom(const Offset(232, 232), const Offset(40, 0));
      expect(taps, 1);
    });

    testWidgets("keeps the crop when the view is resized", (tester) async {
      await pump(tester);
      await pinch(tester, 100, 200);
      final before = crop;
      tester.view.physicalSize = const Size(300, 600);
      await tester.pumpAndSettle();
      expect(crop, before);
      expect(tester.takeException(), isNull);
    });
  });
}
