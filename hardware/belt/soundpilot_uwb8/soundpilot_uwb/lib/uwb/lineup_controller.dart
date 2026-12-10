// Verbindet alles: Gurt -> UWB-Distanzen -> Position -> Session -> Führung per Gurt.
// In der SoundPilot-App z. B. im State des Aufstell-Screens halten.

import 'dart:async';

import 'belt.dart';
import 'heading.dart';
import 'lineup_guide.dart';
import 'positioning.dart';
import 'session_sync.dart';

class LineUpController {
  final HapticBelt belt;
  final LineUpSession session;
  final HeadingEstimator heading = HeadingEstimator();
  final PositionFilter filter = PositionFilter();
  late final LineUpGuide guide;

  Vec2? position;
  StreamSubscription? _sub;
  Vec2? _lastTarget;

  LineUpController(this.belt, this.session, {void Function(String)? announce}) {
    guide = LineUpGuide(belt, announce: announce);
  }

  void start() {
    heading.start();
    session.listen();
    _sub = belt.readings.listen(_onReading);
  }

  void _onReading(UwbReading r) {
    final layout = session.anchors;
    if (layout == null) return;

    final raw = trilaterate(layout, r.distances, initialGuess: position);
    if (raw == null) return; // < 3 Anker sichtbar
    position = filter.add(raw, r.time);
    heading.onPosition(position!, r.time);
    session.publishPosition(position!, heading.fieldHeading);

    final target = session.myTarget;
    if (target == null) {
      belt.stopAll();
      return;
    }
    if (_lastTarget == null || _lastTarget!.distanceTo(target) > 0.01) {
      guide.reset(); // neue Formation / neuer Platz
      _lastTarget = target;
    }
    guide.update(
      me: position!,
      heading: heading.fieldHeading,
      target: target,
      targetFacing: session.myTargetFacing,
      others: session.others,
    );
  }

  Future<void> stop() async {
    await _sub?.cancel();
    heading.dispose();
    belt.stopAll();
    await session.leave();
  }
}

/// Einmessen der Base-Stations mit einem Gurt (statt Maßband):
///  1. Gurt direkt an A1 halten  -> measureAtA1()
///  2. Gurt direkt an A2 halten  -> measureAtA2()
///  3. build() -> AnchorLayout, dann session.setAnchors(...)
class AnchorCalibrator {
  final HapticBelt belt;
  double? d01, d02, d12;
  AnchorCalibrator(this.belt);

  Future<List<double>> _average(List<int> anchorIds, {int samples = 20}) async {
    final sums = List.filled(anchorIds.length, 0.0);
    final counts = List.filled(anchorIds.length, 0);
    var n = 0;
    await for (final r in belt.readings.timeout(const Duration(seconds: 10))) {
      for (var i = 0; i < anchorIds.length; i++) {
        final id = anchorIds[i];
        final d = id < r.distances.length ? r.distances[id] : null;
        if (d != null) { sums[i] += d; counts[i]++; }
      }
      if (++n >= samples) break;
    }
    for (final c in counts) {
      if (c == 0) throw StateError('Ein Anker liefert keine Werte – eingeschaltet und in Sichtlinie?');
    }
    return [for (var i = 0; i < sums.length; i++) sums[i] / counts[i]];
  }

  Future<void> measureAtA1() async => d01 = (await _average([0]))[0];

  Future<void> measureAtA2() async {
    final v = await _average([0, 1]);
    d02 = v[0];
    d12 = v[1];
  }

  AnchorLayout build() => AnchorLayout.fromDistances(d01: d01!, d02: d02!, d12: d12!);
}
