// Blickrichtung des Nutzers im Spielfeld.
// UWB liefert nur die Position, nicht die Richtung. Deshalb:
//  - Kompass des Handys (Brusthalterung) für die Richtung im Stand
//  - Korrektur über die Gehrichtung (UWB-Positionen), weil Kompasse in
//    Sporthallen durch Stahl oft mehrere Zehn Grad danebenliegen.
//
// pubspec: flutter_compass: ^0.8.1

import 'dart:async';
import 'dart:math';

import 'package:flutter_compass/flutter_compass.dart';

import 'positioning.dart';

class HeadingEstimator {
  double? _compassDeg;      // 0 = Norden, im Uhrzeigersinn
  double _offsetDeg = 0;    // Kompasswert, wenn man Richtung A0→A1 schaut
  bool calibrated = false;
  StreamSubscription? _sub;

  // für die Gehrichtungs-Korrektur
  Vec2? _segStart;
  DateTime? _segStartTime;
  final double correctionGain;

  HeadingEstimator({this.correctionGain = 0.3});

  void start() {
    _sub = FlutterCompass.events?.listen((e) {
      if (e.heading != null) _compassDeg = e.heading;
    });
  }

  void dispose() => _sub?.cancel();

  /// Kalibrierung: Nutzer steht (ungefähr) bei A0 und schaut zu A1 -> Taste drücken.
  void calibrateFacingA1() {
    if (_compassDeg == null) return;
    _offsetDeg = _compassDeg!;
    calibrated = true;
  }

  /// Blickrichtung im Spielfeld (Radiant, gegen Uhrzeigersinn, 0 = Richtung A1).
  double? get fieldHeading {
    if (_compassDeg == null || !calibrated) return null;
    return normalizeAngle(-(_compassDeg! - _offsetDeg) * pi / 180);
  }

  /// Bei jeder neuen (gefilterten) Position aufrufen.
  /// Wenn der Nutzer ~1 m geradeaus gegangen ist, wird der Kompass-Offset nachgezogen.
  void onPosition(Vec2 p, DateTime t) {
    if (_segStart == null) {
      _segStart = p;
      _segStartTime = t;
      return;
    }
    final moved = p - _segStart!;
    final secs = t.difference(_segStartTime!).inMilliseconds / 1000;
    if (secs > 5) {               // zu langsam / stand herum -> neu beginnen
      _segStart = p; _segStartTime = t;
      return;
    }
    if (moved.length >= 1.0) {
      final h = fieldHeading;
      if (h != null) {
        final err = normalizeAngle(moved.angle - h);
        // Nur korrigieren, wenn ungefähr vorwärts gegangen wurde (nicht seitlich/rückwärts)
        if (err.abs() < 50 * pi / 180) {
          _offsetDeg += err * 180 / pi * correctionGain;
        }
      }
      _segStart = p; _segStartTime = t;
    }
  }
}
