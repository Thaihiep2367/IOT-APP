import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';

enum ConnectionMode { ble, wifi }

class RobotTelemetry {
  final double distanceCm;
  final double rpm;
  final double speedCms;
  final bool autoMode;
  final String state;

  const RobotTelemetry({
    this.distanceCm = 0,
    this.rpm = 0,
    this.speedCms = 0,
    this.autoMode = false,
    this.state = 'STOP',
  });
}

class RobotConnection extends ChangeNotifier {
  // Khớp 100% UUID trong esp32s3_robot_car.ino (Nordic UART Service)
  static const String bleDeviceName = 'RobotCar_BLE';
  static final Guid nusServiceUuid = Guid('6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
  static final Guid nusRxUuid = Guid('6E400002-B5A3-F393-E0A9-E50E24DCCA9E');
  static final Guid nusTxUuid = Guid('6E400003-B5A3-F393-E0A9-E50E24DCCA9E');

  ConnectionMode mode = ConnectionMode.ble;
  String wifiBaseUrl = 'http://192.168.4.1';

  bool isConnected = false;
  bool isConnecting = false;
  String statusMessage = 'Chưa kết nối';

  RobotTelemetry telemetry = const RobotTelemetry();
  int speedPwm = 180;
  int servoAngle = 90;
  bool autoMode = false;

  BluetoothDevice? _bleDevice;
  BluetoothCharacteristic? _rxChar;
  BluetoothCharacteristic? _txChar;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _txSub;
  Timer? _pollTimer;

  void switchMode(ConnectionMode newMode) {
    if (mode == newMode) return;
    disconnect();
    mode = newMode;
    statusMessage = newMode == ConnectionMode.ble
        ? 'Sẵn sàng kết nối Bluetooth BLE ($bleDeviceName)'
        : 'Sẵn sàng kết nối WiFi ($wifiBaseUrl)';
    notifyListeners();
  }

  Future<void> connect() async {
    if (isConnecting) return;
    isConnecting = true;
    statusMessage = mode == ConnectionMode.ble
        ? 'Đang quét $bleDeviceName...'
        : 'Đang kiểm tra $wifiBaseUrl...';
    notifyListeners();

    try {
      if (mode == ConnectionMode.ble) {
        await _connectBle();
      } else {
        await _connectWifi();
      }
    } catch (e) {
      isConnected = false;
      statusMessage = 'Lỗi: $e';
    } finally {
      isConnecting = false;
      notifyListeners();
    }
  }

  Future<void> _connectBle() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    if (await FlutterBluePlus.adapterState.first != BluetoothAdapterState.on) {
      throw 'Hãy bật Bluetooth trên điện thoại';
    }

    // Kiểm tra xem thiết bị đã kết nối sẵn trước đó chưa
    BluetoothDevice? device;
    for (final d in FlutterBluePlus.connectedDevices) {
      if (d.platformName == bleDeviceName) {
        device = d;
        break;
      }
    }

    if (device == null) {
      final completer = Completer<BluetoothDevice?>();
      final seenIds = <String>{};

      final scanSub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          seenIds.add(r.device.remoteId.str);
          final name = r.device.platformName;
          final advName = r.advertisementData.advName;
          final hasNus = r.advertisementData.serviceUuids.contains(nusServiceUuid);
          if (name == bleDeviceName || advName == bleDeviceName || hasNus) {
            if (!completer.isCompleted) completer.complete(r.device);
            break;
          }
        }
      });

      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 8));
      device = await completer.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => null,
      );
      await FlutterBluePlus.stopScan();
      await scanSub.cancel();

      if (device == null) {
        throw seenIds.isEmpty
            ? 'Không quét được thiết bị BLE nào (hãy bật GPS/Vị trí + cấp quyền Thiết bị ở gần)'
            : 'Đã thấy ${seenIds.length} thiết bị BLE nhưng không thấy $bleDeviceName (kiểm tra nguồn/code ESP32)';
      }
    }

    statusMessage = 'Đang kết nối $bleDeviceName...';
    notifyListeners();

    await device.connect(timeout: const Duration(seconds: 8));
    _bleDevice = device;

    _connSub?.cancel();
    _connSub = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected) {
        isConnected = false;
        statusMessage = 'Đã ngắt kết nối BLE';
        _pollTimer?.cancel();
        notifyListeners();
      }
    });

    final services = await device.discoverServices();
    for (final s in services) {
      if (s.uuid == nusServiceUuid) {
        for (final c in s.characteristics) {
          if (c.uuid == nusRxUuid) _rxChar = c;
          if (c.uuid == nusTxUuid) _txChar = c;
        }
      }
    }

    if (_rxChar == null) {
      await device.disconnect();
      throw 'Không thấy dịch vụ BLE UART trên xe';
    }

    if (_txChar != null) {
      await _txChar!.setNotifyValue(true);
      _txSub?.cancel();
      _txSub = _txChar!.onValueReceived.listen(_onBleData);
    }

    isConnected = true;
    statusMessage = 'Đã kết nối BLE: $bleDeviceName';
    _startPolling();
  }

  Future<void> _connectWifi() async {
    final resp = await http
        .get(Uri.parse('$wifiBaseUrl/status'))
        .timeout(const Duration(seconds: 3));
    if (resp.statusCode != 200) {
      throw 'Không phản hồi từ $wifiBaseUrl';
    }
    _parseWifiStatus(resp.body);
    isConnected = true;
    statusMessage = 'Đã kết nối WiFi: $wifiBaseUrl';
    _startPolling();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      if (!isConnected) return;
      if (mode == ConnectionMode.ble) {
        await _sendBleRaw('I');
      } else {
        try {
          final resp = await http
              .get(Uri.parse('$wifiBaseUrl/status'))
              .timeout(const Duration(milliseconds: 900));
          if (resp.statusCode == 200) {
            _parseWifiStatus(resp.body);
          }
        } catch (_) {}
      }
    });
  }

  void _onBleData(List<int> bytes) {
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    // Định dạng từ ESP32: "Dist:35.2cm | RPM:120 | Speed:40.8cm/s"
    final distM = RegExp(r'Dist:([\d.]+)').firstMatch(text);
    final rpmM = RegExp(r'RPM:([\d.]+)').firstMatch(text);
    final spdM = RegExp(r'Speed:([\d.]+)').firstMatch(text);
    if (distM != null || rpmM != null || spdM != null) {
      telemetry = RobotTelemetry(
        distanceCm: double.tryParse(distM?.group(1) ?? '') ?? telemetry.distanceCm,
        rpm: double.tryParse(rpmM?.group(1) ?? '') ?? telemetry.rpm,
        speedCms: double.tryParse(spdM?.group(1) ?? '') ?? telemetry.speedCms,
        autoMode: autoMode,
        state: telemetry.state,
      );
      notifyListeners();
    } else if (text.contains('MODE: AUTO')) {
      autoMode = true;
      notifyListeners();
    } else if (text.contains('MODE: MANUAL')) {
      autoMode = false;
      notifyListeners();
    }
  }

  void _parseWifiStatus(String body) {
    final data = jsonDecode(body) as Map<String, dynamic>;
    telemetry = RobotTelemetry(
      distanceCm: (data['dist'] as num?)?.toDouble() ?? 0,
      rpm: (data['rpm'] as num?)?.toDouble() ?? 0,
      speedCms: (data['cms'] as num?)?.toDouble() ?? 0,
      autoMode: (data['auto'] as bool?) ?? false,
      state: (data['state'] as String?) ?? 'STOP',
    );
    autoMode = telemetry.autoMode;
    notifyListeners();
  }

  Future<void> _sendBleRaw(String cmd) async {
    if (_rxChar == null || !isConnected) return;
    try {
      await _rxChar!.write(
        utf8.encode(cmd),
        withoutResponse: _rxChar!.properties.writeWithoutResponse,
      );
    } catch (_) {}
  }

  Future<void> sendMove(String dir) async {
    autoMode = false;
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw(dir);
    } else {
      try {
        await http.get(Uri.parse('$wifiBaseUrl/cmd?c=$dir'));
      } catch (_) {}
    }
  }

  Future<void> setSpeed(int pwm) async {
    speedPwm = pwm.clamp(80, 255);
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      final level = ((speedPwm - 80) * 9 / (255 - 80)).round().clamp(0, 9);
      await _sendBleRaw('$level');
    } else {
      try {
        await http.get(Uri.parse('$wifiBaseUrl/speed?v=$speedPwm'));
      } catch (_) {}
    }
  }

  Future<void> setServo(int angle) async {
    servoAngle = angle.clamp(30, 150);
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw('V$servoAngle');
    } else {
      try {
        await http.get(Uri.parse('$wifiBaseUrl/servo?a=$servoAngle'));
      } catch (_) {}
    }
  }

  Future<void> toggleAuto() async {
    autoMode = !autoMode;
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw('A');
    } else {
      try {
        await http.get(Uri.parse('$wifiBaseUrl/mode?auto=${autoMode ? 1 : 0}'));
      } catch (_) {}
    }
  }

  Future<void> beep() async {
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw('H');
    } else {
      try {
        await http.get(Uri.parse('$wifiBaseUrl/beep'));
      } catch (_) {}
    }
  }

  Future<void> disconnect() async {
    _pollTimer?.cancel();
    await _txSub?.cancel();
    await _connSub?.cancel();
    try {
      await _bleDevice?.disconnect();
    } catch (_) {}
    _bleDevice = null;
    _rxChar = null;
    _txChar = null;
    isConnected = false;
    statusMessage = 'Đã ngắt kết nối';
    notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }
}
