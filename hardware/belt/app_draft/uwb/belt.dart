// BLE-Verbindung zum Haptikgurt (SoundPilot-Firmware mit UWB-Tag).
// pubspec: flutter_blue_plus: ^2.3.15
//
// Vibrationsprotokoll (wie ClearVision): <L|M|R|A><0|1><000-255>

import 'dart:async';
import 'dart:convert';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'positioning.dart';

enum BeltMotor { left, middle, right, all }

class HapticBelt {
  static final serviceUuid = Guid('4fafc201-1fb5-459e-8fcc-c5c9c331914b');
  static final vibrationUuid = Guid('beb5483e-36e1-4688-b7f5-ea07361b26a8');
  static final uwbUuid = Guid('beb54840-36e3-468a-b7f7-ea07361b26aa');

  BluetoothDevice? _device;
  BluetoothCharacteristic? _vib;
  final _readings = StreamController<UwbReading>.broadcast();
  final Map<BeltMotor, int> _state = {BeltMotor.left: 0, BeltMotor.middle: 0, BeltMotor.right: 0};
  final Map<BeltMotor, int> _sent = {};
  Timer? _keepAlive;
  bool _writing = false;

  Stream<UwbReading> get readings => _readings.stream;
  bool get isConnected => _vib != null;
  String? get name => _device?.platformName;

  /// Sucht einen Gurt. Mit [tagId] gezielt den Gurt `SoundPilot Gurt T<tagId>`.
  Future<void> connect({int? tagId, Duration timeout = const Duration(seconds: 10)}) async {
    final found = Completer<BluetoothDevice>();
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        final n = r.device.platformName;
        if (tagId == null || n == 'SoundPilot Gurt T$tagId') {
          if (!found.isCompleted) found.complete(r.device);
        }
      }
    });
    await FlutterBluePlus.startScan(withServices: [serviceUuid], timeout: timeout);
    try {
      _device = await found.future.timeout(timeout);
    } finally {
      await sub.cancel();
      await FlutterBluePlus.stopScan();
    }

    // flutter_blue_plus 2.x verlangt eine Lizenzangabe; HTL = Bildungseinrichtung.
    await _device!.connect(license: License.nonprofit, autoConnect: false);
    final services = await _device!.discoverServices();
    final service = services.firstWhere((s) => s.uuid == serviceUuid);
    for (final c in service.characteristics) {
      if (c.uuid == vibrationUuid) _vib = c;
      if (c.uuid == uwbUuid) {
        await c.setNotifyValue(true);
        c.onValueReceived.listen((bytes) {
          final r = UwbReading.parse(utf8.decode(bytes));
          if (r != null) _readings.add(r);
        });
      }
    }

    // Firmware schaltet Motoren nach 1,5 s ohne Befehl ab (Failsafe) ->
    // laufende Vibrationen regelmäßig erneuern.
    _keepAlive = Timer.periodic(const Duration(milliseconds: 500), (_) {
      for (final m in _state.keys) {
        if (_state[m]! > 0) _sent.remove(m);
      }
      _flush();
    });
  }

  /// strength 0..1 (0 = aus).
  void vibrate(BeltMotor m, double strength) {
    final v = (strength.clamp(0.0, 1.0) * 255).round();
    if (m == BeltMotor.all) {
      for (final k in _state.keys) {
        _state[k] = v;
      }
    } else {
      _state[m] = v;
    }
    _flush();
  }

  void stopAll() => vibrate(BeltMotor.all, 0);

  Future<void> pulse(BeltMotor m, double strength, {int ms = 150, int times = 1}) async {
    for (var i = 0; i < times; i++) {
      vibrate(m, strength);
      await Future.delayed(Duration(milliseconds: ms));
      vibrate(m, 0);
      await Future.delayed(Duration(milliseconds: ms));
    }
  }

  // Schickt nur geänderte Werte, eine BLE-Schreiboperation nach der anderen.
  Future<void> _flush() async {
    if (_vib == null || _writing) return;
    _writing = true;
    try {
      for (final m in _state.keys) {
        final v = _state[m]!;
        if (_sent[m] == v) continue;
        _sent[m] = v;
        final code = const {BeltMotor.left: 'L', BeltMotor.middle: 'M', BeltMotor.right: 'R'}[m]!;
        final cmd = v == 0 ? '${code}0' : '${code}1${v.toString().padLeft(3, '0')}';
        await _vib!.write(utf8.encode(cmd), withoutResponse: true);
      }
    } finally {
      _writing = false;
    }
    // Falls während des Schreibens neue Werte kamen
    if (_state.entries.any((e) => _sent[e.key] != e.value)) _flush();
  }

  Future<void> disconnect() async {
    _keepAlive?.cancel();
    stopAll();
    await Future.delayed(const Duration(milliseconds: 100));
    await _device?.disconnect();
    _vib = null;
  }
}
