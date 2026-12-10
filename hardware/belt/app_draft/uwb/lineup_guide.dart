// Führt eine Person per Gurt (und optional Ton) zu ihrem Platz in der Aufstellung.
//
// Gurt-Sprache:
//   links / rechts vibriert   -> in diese Richtung drehen
//   Mitte vibriert            -> geradeaus gehen (schneller pulsierend = näher am Ziel)
//   links+rechts abwechselnd  -> Ziel liegt hinter dir, umdrehen
//   alle 2x kurz              -> Platz erreicht
//   danach links/rechts       -> auf dem Platz in die Zielrichtung drehen
//   alle 3x kurz              -> Ausrichtung passt, fertig
//   kurzer harter Stoß seitlich -> jemand steht sehr nah auf dieser Seite

import 'dart:math';

import 'belt.dart';
import 'positioning.dart';

enum GuideState { navigating, rotating, done }

class LineUpGuide {
  final HapticBelt belt;
  final double arriveRadius;   // m
  final double leaveRadius;    // m (Hysterese, damit es nicht flattert)
  final double straightCone;   // rad: innerhalb davon "geradeaus"
  final double collisionDist;  // m

  GuideState state = GuideState.navigating;
  DateTime _lastPulse = DateTime.fromMillisecondsSinceEpoch(0);
  bool _pulseOn = false;

  /// Optionaler Hook für SoundPilot-Audio (z. B. TTS / Spatial Audio).
  void Function(String message)? announce;

  LineUpGuide(
    this.belt, {
    this.arriveRadius = 0.25,
    this.leaveRadius = 0.45,
    this.straightCone = 20 * pi / 180,
    this.collisionDist = 0.7,
    this.announce,
  });

  /// Regelmäßig aufrufen (z. B. bei jeder neuen Position, ~5–10 Hz).
  /// [me] = eigene Position, [heading] = Blickrichtung (rad, Spielfeld),
  /// [target] = Zielplatz, [targetFacing] = gewünschte Endblickrichtung (oder null),
  /// [others] = Positionen der anderen Teilnehmer.
  void update({
    required Vec2 me,
    required double? heading,
    required Vec2 target,
    double? targetFacing,
    List<Vec2> others = const [],
  }) {
    _collisionWarning(me, heading, others);

    if (heading == null) {
      belt.stopAll(); // ohne Richtung keine sinnvolle Führung
      return;
    }

    final toTarget = target - me;
    final dist = toTarget.length;

    switch (state) {
      case GuideState.navigating:
        if (dist <= arriveRadius) {
          state = targetFacing == null ? GuideState.done : GuideState.rotating;
          belt.stopAll();
          belt.pulse(BeltMotor.all, 0.8, ms: 120, times: 2);
          announce?.call('Platz erreicht');
          return;
        }
        _steer(normalizeAngle(toTarget.angle - heading), dist);
        break;

      case GuideState.rotating:
        if (dist > leaveRadius) { state = GuideState.navigating; return; }
        final err = normalizeAngle(targetFacing! - heading);
        if (err.abs() < 15 * pi / 180) {
          state = GuideState.done;
          belt.stopAll();
          belt.pulse(BeltMotor.all, 0.8, ms: 100, times: 3);
          announce?.call('Ausrichtung passt');
        } else {
          belt.vibrate(BeltMotor.middle, 0);
          belt.vibrate(BeltMotor.left, err > 0 ? 0.5 : 0);
          belt.vibrate(BeltMotor.right, err < 0 ? 0.5 : 0);
        }
        break;

      case GuideState.done:
        if (dist > leaveRadius) {
          state = GuideState.navigating;
          announce?.call('Du hast deinen Platz verlassen');
        }
        break;
    }
  }

  /// [rel] = Winkel zum Ziel relativ zur Blickrichtung (positiv = links).
  void _steer(double rel, double dist) {
    final now = DateTime.now();

    if (rel.abs() > 120 * pi / 180) {
      // Ziel hinter mir: links/rechts abwechselnd
      belt.vibrate(BeltMotor.middle, 0);
      if (now.difference(_lastPulse).inMilliseconds > 300) {
        _lastPulse = now;
        _pulseOn = !_pulseOn;
        belt.vibrate(BeltMotor.left, _pulseOn ? 0.6 : 0);
        belt.vibrate(BeltMotor.right, _pulseOn ? 0 : 0.6);
      }
      return;
    }

    if (rel.abs() > straightCone) {
      // Drehen: Stärke wächst mit dem Winkel
      final s = 0.35 + 0.65 * ((rel.abs() - straightCone) / (pi / 2)).clamp(0.0, 1.0);
      belt.vibrate(BeltMotor.middle, 0);
      belt.vibrate(BeltMotor.left, rel > 0 ? s : 0);
      belt.vibrate(BeltMotor.right, rel < 0 ? s : 0);
      return;
    }

    // Geradeaus: Mitte pulsiert, je näher desto schneller (wie Einparkhilfe)
    belt.vibrate(BeltMotor.left, 0);
    belt.vibrate(BeltMotor.right, 0);
    final periodMs = (150 + 650 * (dist / 4).clamp(0.0, 1.0)).round();
    if (now.difference(_lastPulse).inMilliseconds > periodMs ~/ 2) {
      _lastPulse = now;
      _pulseOn = !_pulseOn;
      belt.vibrate(BeltMotor.middle, _pulseOn ? 0.6 : 0);
    }
  }

  DateTime _lastWarn = DateTime.fromMillisecondsSinceEpoch(0);

  void _collisionWarning(Vec2 me, double? heading, List<Vec2> others) {
    if (heading == null) return;
    final now = DateTime.now();
    if (now.difference(_lastWarn).inMilliseconds < 800) return;
    for (final o in others) {
      final d = o - me;
      if (d.length < collisionDist) {
        _lastWarn = now;
        final rel = normalizeAngle(d.angle - heading);
        final m = rel.abs() < 30 * pi / 180
            ? BeltMotor.middle
            : (rel > 0 ? BeltMotor.left : BeltMotor.right);
        belt.pulse(m, 1.0, ms: 80, times: 2);
        announce?.call('Achtung, Person sehr nah');
        return;
      }
    }
  }

  void reset() {
    state = GuideState.navigating;
    belt.stopAll();
  }
}
