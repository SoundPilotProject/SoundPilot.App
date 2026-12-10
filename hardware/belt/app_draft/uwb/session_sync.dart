// Gemeinsame Aufstell-Session über Firebase Realtime Database
// (gleicher Ansatz wie ClearVision, dort gemessen: ~67 ms Latenz im Schnitt).
// pubspec: firebase_core, firebase_database
//
// Datenstruktur:
// lineups/<sessionId>/
//    anchors:     { anchors: [ {x,y}, ... ] }
//    formation:   { name, facing, slots: [ {x,y}, ... ] }
//    assignment:  { <userId>: <slotIndex>, ... }
//    players/<userId>: { x, y, heading, t }

import 'dart:async';

import 'package:firebase_database/firebase_database.dart';

import 'formation.dart';
import 'positioning.dart';

class LineUpSession {
  final String sessionId;
  final String userId;
  late final DatabaseReference _root;

  AnchorLayout? anchors;
  Formation? formation;
  Map<String, int> assignment = {};
  final Map<String, Vec2> players = {};
  final _changes = StreamController<void>.broadcast();
  final _subs = <StreamSubscription>[];

  Stream<void> get changes => _changes.stream;
  int? get mySlot => assignment[userId];
  Vec2? get myTarget => (formation != null && mySlot != null) ? formation!.slots[mySlot!] : null;
  double? get myTargetFacing => (formation != null && mySlot != null) ? formation!.facingFor(mySlot!) : null;
  List<Vec2> get others => [for (final e in players.entries) if (e.key != userId) e.value];

  LineUpSession(this.sessionId, this.userId) {
    _root = FirebaseDatabase.instance.ref('lineups/$sessionId');
  }

  void listen() {
    _subs.add(_root.child('anchors').onValue.listen((e) {
      final v = e.snapshot.value;
      anchors = v is Map ? AnchorLayout.fromJson(v) : null;
      _changes.add(null);
    }));
    _subs.add(_root.child('formation').onValue.listen((e) {
      final v = e.snapshot.value;
      formation = v is Map ? Formation.fromJson(v) : null;
      _changes.add(null);
    }));
    _subs.add(_root.child('assignment').onValue.listen((e) {
      final v = e.snapshot.value;
      assignment = v is Map ? v.map((k, s) => MapEntry(k as String, (s as num).toInt())) : {};
      _changes.add(null);
    }));
    _subs.add(_root.child('players').onValue.listen((e) {
      players.clear();
      final v = e.snapshot.value;
      if (v is Map) {
        v.forEach((k, p) {
          if (p is Map) {
            final t = (p['t'] as num?)?.toInt() ?? 0;
            // Veraltete Positionen (> 3 s) ignorieren -> Person gilt als nicht erfasst
            if (DateTime.now().millisecondsSinceEpoch - t < 3000) players[k as String] = Vec2.fromJson(p);
          }
        });
      }
      _changes.add(null);
    }));
  }

  // ---- Spieler ----
  DateTime _lastPublish = DateTime.fromMillisecondsSinceEpoch(0);

  /// Eigene Position veröffentlichen (max. 5x pro Sekunde).
  Future<void> publishPosition(Vec2 p, double? heading) async {
    final now = DateTime.now();
    if (now.difference(_lastPublish).inMilliseconds < 200) return;
    _lastPublish = now;
    await _root.child('players/$userId').set({
      'x': p.x, 'y': p.y, 'heading': heading, 't': now.millisecondsSinceEpoch,
    });
  }

  Future<void> leave() async {
    await _root.child('players/$userId').remove();
    for (final s in _subs) {
      await s.cancel();
    }
  }

  // ---- Trainer / Admin ----
  Future<void> setAnchors(AnchorLayout layout) => _root.child('anchors').set(layout.toJson());

  /// Formation setzen und alle aktuell erfassten Personen optimal zuweisen.
  Future<void> startFormation(Formation f) async {
    final assign = assignSlots(Map.of(players), f.slots);
    await _root.update({'formation': f.toJson(), 'assignment': assign});
  }

  Future<void> stopFormation() => _root.update({'formation': null, 'assignment': null});
}
