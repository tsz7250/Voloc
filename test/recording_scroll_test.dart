import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_test/flutter_test.dart';

/// Regression test for the recording-page auto-follow: engine updates stream
/// in many times per second and each one schedules a post-frame jump to the
/// bottom. A jump executing mid-drag kills the drag (jumpTo → goIdle →
/// _currentDrag.dispose()) and its idle notification re-arms follow — the
/// view pins to the bottom forever. The jump must re-check the follow flag
/// at execution time and cancel itself once the user has grabbed the list.
void main() {
  testWidgets('upward drag stops auto-follow while content streams',
      (tester) async {
    final controller = ScrollController();
    var follow = true;
    final lines = List<String>.generate(40, (i) => 'line $i');
    var tick = 0;

    Widget page() => MaterialApp(
          home: Scaffold(
            body: NotificationListener<UserScrollNotification>(
              onNotification: (n) {
                if (n.direction == ScrollDirection.forward) {
                  follow = false;
                } else {
                  final pos = controller.position;
                  follow = pos.maxScrollExtent - pos.pixels < 60;
                }
                return false;
              },
              child: ListView.builder(
                controller: controller,
                itemCount: lines.length,
                itemBuilder: (context, i) =>
                    Text(lines[i], style: const TextStyle(fontSize: 17)),
              ),
            ),
          ),
        );

    // One engine tick: append a line, then schedule the bottom jump exactly
    // like TranscriptScreen._onEngineUpdate → _scrollToEnd.
    void engineTick() {
      lines.add('new $tick');
      tick++;
      if (follow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!follow || !controller.hasClients) return;
          final pos = controller.position;
          if (pos.maxScrollExtent - pos.pixels < 1) return;
          controller.jumpTo(pos.maxScrollExtent);
        });
      }
    }

    await tester.pumpWidget(page());
    for (var i = 0; i < 10; i++) {
      engineTick();
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Pinned to the bottom while nobody is touching the list.
    expect(controller.offset,
        moreOrLessEquals(controller.position.maxScrollExtent));

    // The user grabs the list and drags toward earlier content (finger
    // down = ScrollDirection.forward = "swipe up to read") while the engine
    // keeps ticking.
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(ListView)));
    for (var i = 0; i < 30; i++) {
      engineTick();
      await gesture.moveBy(const Offset(0, 4));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();

    // The drag must survive: follow off, view no longer pinned.
    expect(follow, isFalse);
    expect(controller.offset,
        lessThan(controller.position.maxScrollExtent));
  });
}
