// Aufstellungen (Zielpositionen) und Zuweisung Person -> Platz.

import 'dart:math';

import 'positioning.dart';

class Formation {
  final String name;
  final List<Vec2> slots;
  /// Richtung, in die alle am Ende schauen sollen (Radiant, Spielfeld), null = egal.
  final double? facing;
  const Formation(this.name, this.slots, {this.facing});

  /// Reihe nebeneinander. [center] = Mitte der Reihe, [facing] = Blickrichtung.
  factory Formation.line(int n, {required Vec2 center, double spacing = 1.5, double facing = pi / 2}) {
    final along = Vec2(cos(facing - pi / 2), sin(facing - pi / 2)); // quer zur Blickrichtung
    final slots = List.generate(n, (i) => center + along * ((i - (n - 1) / 2) * spacing));
    return Formation('Reihe', slots, facing: facing);
  }

  /// Kolonne hintereinander. [front] = Platz der ersten Person.
  factory Formation.column(int n, {required Vec2 front, double spacing = 1.5, double facing = 0}) {
    final back = Vec2(-cos(facing), -sin(facing));
    return Formation('Kolonne', List.generate(n, (i) => front + back * (i * spacing)), facing: facing);
  }

  /// Kreis, alle schauen zur Mitte.
  factory Formation.circle(int n, {required Vec2 center, double radius = 2.0}) {
    final slots = List.generate(n, (i) {
      final a = 2 * pi * i / n;
      return center + Vec2(cos(a), sin(a)) * radius;
    });
    return Formation('Kreis', slots); // Blickrichtung je Platz: zur Mitte (siehe facingFor)
  }

  /// Raster (z. B. für Aufwärmübungen).
  factory Formation.grid(int rows, int cols, {required Vec2 origin, double spacing = 2.0, double facing = 0}) {
    final slots = <Vec2>[];
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        slots.add(origin + Vec2(c * spacing, r * spacing));
      }
    }
    return Formation('Raster', slots, facing: facing);
  }

  /// Blickrichtung für einen Platz (Kreis: zur Mitte).
  double? facingFor(int slot) {
    if (facing != null) return facing;
    if (name == 'Kreis') {
      final c = slots.fold<Vec2>(const Vec2(0, 0), (a, b) => a + b) * (1 / slots.length);
      return (c - slots[slot]).angle;
    }
    return null;
  }

  Map<String, dynamic> toJson() =>
      {'name': name, 'facing': facing, 'slots': slots.map((s) => s.toJson()).toList()};
  factory Formation.fromJson(Map m) => Formation(
        m['name'] as String,
        (m['slots'] as List).map((s) => Vec2.fromJson(s as Map)).toList(),
        facing: (m['facing'] as num?)?.toDouble(),
      );
}

/// Ordnet Personen den Plätzen so zu, dass die längste Einzelstrecke und die
/// Gesamtstrecke möglichst klein sind (niemand muss quer durch alle anderen).
/// Exakt (alle Permutationen), solange das ≤ 50 000 Varianten sind (z. B. 8 Personen
/// auf 8 Plätze), sonst greedy.
/// Rückgabe: personId -> Platzindex.
Map<String, int> assignSlots(Map<String, Vec2> persons, List<Vec2> slots) {
  final ids = persons.keys.toList();
  if (ids.length > slots.length) {
    throw ArgumentError('Mehr Personen (${ids.length}) als Plätze (${slots.length})');
  }

  double cost(List<int> perm) {
    var sum = 0.0, worst = 0.0;
    for (var i = 0; i < ids.length; i++) {
      final d = persons[ids[i]]!.distanceTo(slots[perm[i]]);
      sum += d;
      worst = max(worst, d);
    }
    return worst * 2 + sum;
  }

  var perms = 1;
  for (var k = 0; k < ids.length && perms <= 50000; k++) {
    perms *= slots.length - k;
  }

  if (perms <= 50000) {
    List<int>? best;
    var bestCost = double.infinity;
    void permute(List<int> current, List<bool> used) {
      if (current.length == ids.length) {
        final c = cost(current);
        if (c < bestCost) { bestCost = c; best = List.of(current); }
        return;
      }
      for (var s = 0; s < slots.length; s++) {
        if (used[s]) continue;
        used[s] = true; current.add(s);
        permute(current, used);
        current.removeLast(); used[s] = false;
      }
    }
    permute([], List.filled(slots.length, false));
    return {for (var i = 0; i < ids.length; i++) ids[i]: best![i]};
  }

  // Greedy: immer das global kürzeste noch freie Paar nehmen
  final result = <String, int>{};
  final freeSlots = List.generate(slots.length, (i) => i).toSet();
  final freeIds = ids.toSet();
  while (freeIds.isNotEmpty) {
    String? bi; int? bs; var bd = double.infinity;
    for (final id in freeIds) {
      for (final s in freeSlots) {
        final d = persons[id]!.distanceTo(slots[s]);
        if (d < bd) { bd = d; bi = id; bs = s; }
      }
    }
    result[bi!] = bs!;
    freeIds.remove(bi);
    freeSlots.remove(bs);
  }
  return result;
}
