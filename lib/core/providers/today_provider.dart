import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Today's date (local midnight). Emits again when the day changes, either
/// while the app is open or when it comes back to the foreground on a new day
/// (timers don't run while iOS has the app suspended).
final todayProvider = StreamProvider<DateTime>((ref) {
  final controller = StreamController<DateTime>();
  DateTime? last;
  Timer? timer;

  void emitIfNewDay() {
    final today = dateOnly(DateTime.now());
    if (today == last) return;
    last = today;
    controller.add(today);
  }

  void scheduleMidnight() {
    timer?.cancel();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    timer = Timer(tomorrow.difference(now) + const Duration(seconds: 1), () {
      emitIfNewDay();
      scheduleMidnight();
    });
  }

  final lifecycle = AppLifecycleListener(
    onResume: () {
      emitIfNewDay();
      scheduleMidnight();
    },
  );

  emitIfNewDay();
  scheduleMidnight();
  ref.onDispose(() {
    timer?.cancel();
    lifecycle.dispose();
    controller.close();
  });
  return controller.stream;
});

DateTime dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);
