// Positionsbestimmung aus UWB-Distanzen (reines Dart, ohne Flutter testbar).
//
// Koordinatensystem "Spielfeld":
//   A0 = Ursprung (0,0)
//   A1 liegt auf der x-Achse
//   A2 liegt LINKS, wenn man bei A0 steht und Richtung A1 schaut (y > 0)
// Einheit: Meter. Winkel: Radiant, gegen den Uhrzeigersinn, 0 = Richtung A0→A1.

import 'dart:math';

class Vec2 {
  final double x, y;
  const Vec2(this.x, this.y);
  Vec2 operator +(Vec2 o) => Vec2(x + o.x, y + o.y);
  Vec2 operator -(Vec2 o) => Vec2(x - o.x, y - o.y);
  Vec2 operator *(double s) => Vec2(x * s, y * s);
  double get length => sqrt(x * x + y * y);
  double distanceTo(Vec2 o) => (this - o).length;
  double get angle => atan2(y, x);
  Map<String, double> toJson() => {'x': x, 'y': y};
  factory Vec2.fromJson(Map m) => Vec2((m['x'] as num).toDouble(), (m['y'] as num).toDouble());
  @override
  String toString() => '(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})';
}

/// Positionen der Base-Stations im Spielfeld.
class AnchorLayout {
  final List<Vec2> anchors; // Index = Anker-ID
  const AnchorLayout(this.anchors);

  /// Aus drei gemessenen Abständen (Maßband oder Gurt-Kalibrierung, in m).
  factory AnchorLayout.fromDistances({required double d01, required double d02, required double d12}) {
    final a2 = _thirdPoint(d01, d02, d12);
    return AnchorLayout([const Vec2(0, 0), Vec2(d01, 0), a2]);
  }

  /// Optionaler 4. Anker: Abstände zu A0, A1 und A2.
  AnchorLayout withFourth({required double d03, required double d13, required double d23}) {
    final up = _thirdPoint(anchors[1].x, d03, d13);
    final down = Vec2(up.x, -up.y);
    // Die Variante wählen, die besser zum Abstand A2–A3 passt
    final a3 = (up.distanceTo(anchors[2]) - d23).abs() <= (down.distanceTo(anchors[2]) - d23).abs() ? up : down;
    return AnchorLayout([...anchors.take(3), a3]);
  }

  static Vec2 _thirdPoint(double d01, double d02, double d12) {
    final x = (d01 * d01 + d02 * d02 - d12 * d12) / (2 * d01);
    final y2 = d02 * d02 - x * x;
    return Vec2(x, sqrt(max(0, y2)));
  }

  Map<String, dynamic> toJson() => {'anchors': anchors.map((a) => a.toJson()).toList()};
  factory AnchorLayout.fromJson(Map m) =>
      AnchorLayout((m['anchors'] as List).map((a) => Vec2.fromJson(a as Map)).toList());
}

/// Zerlegt die BLE-Nachricht des Gurts: `<tagId>;<d0>,<d1>,...,<d7>` (cm).
/// Liefert Distanzen in Metern, null = Anker nicht erreichbar.
class UwbReading {
  final int tagId;
  final List<double?> distances;
  final DateTime time;
  UwbReading(this.tagId, this.distances, this.time);

  static UwbReading? parse(String msg) {
    final parts = msg.trim().split(';');
    if (parts.length != 2) return null;
    final id = int.tryParse(parts[0]);
    if (id == null) return null;
    final d = parts[1].split(',').map((s) {
      final cm = int.tryParse(s.trim());
      return (cm == null || cm <= 0) ? null : cm / 100.0;
    }).toList();
    return UwbReading(id, d, DateTime.now());
  }
}

/// Trilateration (lineare Kleinste-Quadrate + Gauss-Newton-Verfeinerung).
/// Gibt null zurück, wenn weniger als 3 Anker Werte liefern.
Vec2? trilaterate(AnchorLayout layout, List<double?> distances, {Vec2? initialGuess}) {
  final pts = <Vec2>[];
  final ds = <double>[];
  for (var i = 0; i < layout.anchors.length && i < distances.length; i++) {
    final d = distances[i];
    if (d != null) {
      pts.add(layout.anchors[i]);
      ds.add(d);
    }
  }
  if (pts.length < 3) return null;

  // 1) Linearisiert: Gleichung i minus Gleichung 0
  double a11 = 0, a12 = 0, a22 = 0, b1 = 0, b2 = 0;
  final p0 = pts[0], d0 = ds[0];
  for (var i = 1; i < pts.length; i++) {
    final ax = 2 * (pts[i].x - p0.x);
    final ay = 2 * (pts[i].y - p0.y);
    final b = d0 * d0 - ds[i] * ds[i] +
        pts[i].x * pts[i].x - p0.x * p0.x + pts[i].y * pts[i].y - p0.y * p0.y;
    a11 += ax * ax; a12 += ax * ay; a22 += ay * ay;
    b1 += ax * b; b2 += ay * b;
  }
  final det = a11 * a22 - a12 * a12;
  var p = det.abs() < 1e-9
      ? (initialGuess ?? p0)
      : Vec2((a22 * b1 - a12 * b2) / det, (a11 * b2 - a12 * b1) / det);

  // 2) Gauss-Newton auf die echten Kreisgleichungen (robuster bei Messrauschen)
  for (var iter = 0; iter < 10; iter++) {
    double h11 = 0, h12 = 0, h22 = 0, g1 = 0, g2 = 0;
    for (var i = 0; i < pts.length; i++) {
      final diff = p - pts[i];
      final r = max(diff.length, 1e-6);
      final res = r - ds[i];
      final jx = diff.x / r, jy = diff.y / r;
      h11 += jx * jx; h12 += jx * jy; h22 += jy * jy;
      g1 += jx * res; g2 += jy * res;
    }
    final dt = h11 * h22 - h12 * h12;
    if (dt.abs() < 1e-12) break;
    final dx = (h22 * g1 - h12 * g2) / dt;
    final dy = (h11 * g2 - h12 * g1) / dt;
    p = Vec2(p.x - dx, p.y - dy);
    if (dx * dx + dy * dy < 1e-8) break;
  }
  return p;
}

/// Glättet die Position: Median über die letzten Werte + Ausreißer-Sperre.
class PositionFilter {
  final int window;
  final double maxSpeed; // m/s – schneller kann niemand gehen
  final _xs = <double>[], _ys = <double>[];
  Vec2? _last;
  DateTime? _lastTime;

  PositionFilter({this.window = 5, this.maxSpeed = 3.0});

  Vec2? get current => _last;

  Vec2 add(Vec2 p, DateTime t) {
    if (_last != null && _lastTime != null) {
      final dt = max(0.05, t.difference(_lastTime!).inMilliseconds / 1000);
      if (p.distanceTo(_last!) > maxSpeed * dt + 0.3) return _last!; // Sprung -> ignorieren
    }
    _xs.add(p.x); _ys.add(p.y);
    if (_xs.length > window) { _xs.removeAt(0); _ys.removeAt(0); }
    final sx = [..._xs]..sort(), sy = [..._ys]..sort();
    _last = Vec2(sx[sx.length ~/ 2], sy[sy.length ~/ 2]);
    _lastTime = t;
    return _last!;
  }

  void reset() { _xs.clear(); _ys.clear(); _last = null; _lastTime = null; }
}

/// Winkel auf (-pi, pi] normieren.
double normalizeAngle(double a) {
  while (a > pi) {
    a -= 2 * pi;
  }
  while (a <= -pi) {
    a += 2 * pi;
  }
  return a;
}
