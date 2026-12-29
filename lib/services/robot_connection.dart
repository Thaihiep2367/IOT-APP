import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ConnectionMode { ble, wifi }
enum DriveUiMode { dpad, joystick, tilt }

class RobotTelemetry {
  final double distanceCm;
  final double rpm;
  final double speedCms;
  final double totalDistM;
  final double bat1Volt;
  final int bat1Pct;
  final double bat2Volt;
  final int bat2Pct;

  const RobotTelemetry({
    this.distanceCm = 0,
    this.rpm = 0,
    this.speedCms = 0,
    this.totalDistM = 0,
    this.bat1Volt = 0,
    this.bat1Pct = 0,
    this.bat2Volt = 0,
    this.bat2Pct = 0,
  });
}

class RobotConnection extends ChangeNotifier {
  static const String bleDeviceName = 'RobotCar_BLE';
  static final Guid nusServiceUuid = Guid('6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
  static final Guid nusRxUuid = Guid('6E400002-B5A3-F393-E0A9-E50E24DCCA9E');
  static final Guid nusTxUuid = Guid('6E400003-B5A3-F393-E0A9-E50E24DCCA9E');

  ConnectionMode mode = ConnectionMode.ble;
  DriveUiMode driveUi = DriveUiMode.dpad;
  String wifiBaseUrl = 'http://192.168.4.1';

  bool isConnected = false;
  bool isConnecting = false;
  bool autoReconnectEnabled = true;
  bool _manualDisconnect = false;
  String statusMessage = 'Chưa kết nối';
  String alertBanner = '';

  RobotTelemetry telemetry = const RobotTelemetry();
  int speedPwm = 180;
  int servoAngle = 90;
  String activeMode = 'MANUAL'; // MANUAL, AUTO, FOLLOW, RADAR
  bool isRecording = false;
  bool isLocked = false;
  String savedBlePin = '0000';

  // Dữ liệu Radar 180°: góc -> khoảng cách (cm)
  final Map<int, double> radarPoints = {};
  int radarSweepAngle = 90;

  BluetoothDevice? _bleDevice;
  BluetoothCharacteristic? _rxChar;
  BluetoothCharacteristic? _txChar;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _txSub;
  Timer? _pollTimer;
  Timer? _reconnectTimer;
  DateTime _lastMixSent = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastVibrate = DateTime.fromMillisecondsSinceEpoch(0);

  RobotConnection() {
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    savedBlePin = p.getString('ble_pin') ?? '0000';
    notifyListeners();
  }

  Future<void> saveLocalPin(String pin) async {
    savedBlePin = pin;
    final p = await SharedPreferences.getInstance();
    await p.setString('ble_pin', pin);
    if (isConnected && mode == ConnectionMode.ble) {
      await _sendBleRaw('PIN:$pin');
    }
    notifyListeners();
  }

  void setDriveUi(DriveUiMode ui) {
    if (driveUi == ui) return;
    driveUi = ui;
    sendMove('S');
    notifyListeners();
  }

  void switchMode(ConnectionMode newMode) {
    if (mode == newMode) return;
    disconnect(manual: true);
    mode = newMode;
    statusMessage = newMode == ConnectionMode.ble
        ? 'Sẵn sàng kết nối BLE ($bleDeviceName)'
        : 'Sẵn sàng kết nối WiFi ($wifiBaseUrl)';
    notifyListeners();
  }

  Future<void> connect() async {
    if (isConnecting) return;
    _manualDisconnect = false;
    _reconnectTimer?.cancel();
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

  void _scheduleAutoReconnect() {
    if (!autoReconnectEnabled || _manualDisconnect || mode != ConnectionMode.ble) return;
    _reconnectTimer?.cancel();
    statusMessage = 'Mất BLE — tự kết nối lại sau 3s...';
    notifyListeners();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (!isConnected && !isConnecting && !_manualDisconnect) {
        connect();
      }
    });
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
            ? 'Không quét thấy thiết bị BLE nào (bật GPS + quyền Thiết bị ở gần)'
            : 'Đã thấy ${seenIds.length} thiết bị BLE nhưng không thấy $bleDeviceName';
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
        _pollTimer?.cancel();
        if (!_manualDisconnect) {
          _scheduleAutoReconnect();
        } else {
          statusMessage = 'Đã ngắt kết nối BLE';
          notifyListeners();
        }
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
    isLocked = false;
    alertBanner = '';
    statusMessage = 'Đã kết nối BLE: $bleDeviceName';

    // Tự động gửi mã PIN mở khóa nếu có
    if (savedBlePin.length == 4 && savedBlePin != '0000') {
      await _sendBleRaw('PIN:$savedBlePin');
    }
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
        if (activeMode != 'RADAR') {
          await _sendBleRaw('I');
        }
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

  void _checkCollisionVibrate(double distCm) {
    if (distCm > 2.0 && distCm < 25.0) {
      final now = DateTime.now();
      if (now.difference(_lastVibrate).inMilliseconds >= 700) {
        _lastVibrate = now;
        HapticFeedback.heavyImpact();
      }
    }
  }

  void _onBleData(List<int> bytes) {
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    if (text.isEmpty) return;

    if (text.startsWith('RADAR:')) {
      final parts = text.substring(6).split(',');
      if (parts.length == 2) {
        final ang = int.tryParse(parts[0].trim());
        final dst = double.tryParse(parts[1].trim());
        if (ang != null && dst != null) {
          radarSweepAngle = ang;
          radarPoints[ang] = dst;
          telemetry = RobotTelemetry(
            distanceCm: dst,
            rpm: telemetry.rpm,
            speedCms: telemetry.speedCms,
            totalDistM: telemetry.totalDistM,
            bat1Volt: telemetry.bat1Volt,
            bat1Pct: telemetry.bat1Pct,
            bat2Volt: telemetry.bat2Volt,
            bat2Pct: telemetry.bat2Pct,
          );
          notifyListeners();
        }
      }
      return;
    }

    if (text.contains('LOCKED')) {
      isLocked = true;
      alertBanner = 'Xe đang khóa PIN — vào Cài đặt nhập đúng mã PIN 4 số!';
      notifyListeners();
      return;
    }
    if (text.contains('UNLOCKED')) {
      isLocked = false;
      alertBanner = '';
      notifyListeners();
      return;
    }
    if (text.contains('ALERT:LOW_BAT')) {
      alertBanner = 'CẢNH BÁO: Pin yếu (< 6.6V), xe đã tự dừng!';
      HapticFeedback.heavyImpact();
      notifyListeners();
      return;
    }
    if (text.contains('ALERT:STALL')) {
      alertBanner = 'CẢNH BÁO: Phát hiện kẹt bánh xe!';
      HapticFeedback.heavyImpact();
      notifyListeners();
      return;
    }
    if (text.startsWith('REC:ON')) {
      isRecording = true;
      notifyListeners();
      return;
    }
    if (text.startsWith('REC:OFF')) {
      isRecording = false;
      notifyListeners();
      return;
    }

    final distM = RegExp(r'Dist:([\d.]+)').firstMatch(text);
    final rpmM  = RegExp(r'RPM:([\d.]+)').firstMatch(text);
    final spdM  = RegExp(r'Speed:([\d.]+)').firstMatch(text);
    final b1M   = RegExp(r'B1:([\d.]+)V\((\d+)%\)').firstMatch(text);
    final b2M   = RegExp(r'B2:([\d.]+)V\((\d+)%\)').firstMatch(text);
    final totM  = RegExp(r'M:([\d.]+)m').firstMatch(text);

    if (distM != null || rpmM != null || b1M != null) {
      final newDist = double.tryParse(distM?.group(1) ?? '') ?? telemetry.distanceCm;
      telemetry = RobotTelemetry(
        distanceCm: newDist,
        rpm: double.tryParse(rpmM?.group(1) ?? '') ?? telemetry.rpm,
        speedCms: double.tryParse(spdM?.group(1) ?? '') ?? telemetry.speedCms,
        totalDistM: double.tryParse(totM?.group(1) ?? '') ?? telemetry.totalDistM,
        bat1Volt: double.tryParse(b1M?.group(1) ?? '') ?? telemetry.bat1Volt,
        bat1Pct: int.tryParse(b1M?.group(2) ?? '') ?? telemetry.bat1Pct,
        bat2Volt: double.tryParse(b2M?.group(1) ?? '') ?? telemetry.bat2Volt,
        bat2Pct: int.tryParse(b2M?.group(2) ?? '') ?? telemetry.bat2Pct,
      );
      _checkCollisionVibrate(newDist);
      notifyListeners();
    }
  }

  void _parseWifiStatus(String body) {
    final data = jsonDecode(body) as Map<String, dynamic>;
    final newDist = (data['dist'] as num?)?.toDouble() ?? 0;
    telemetry = RobotTelemetry(
      distanceCm: newDist,
      rpm: (data['rpm'] as num?)?.toDouble() ?? 0,
      speedCms: (data['cms'] as num?)?.toDouble() ?? 0,
    );
    _checkCollisionVibrate(newDist);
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
    activeMode = 'MANUAL';
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw(dir);
    } else {
      try { await http.get(Uri.parse('$wifiBaseUrl/cmd?c=$dir')); } catch (_) {}
    }
  }

  // Trộn tốc độ 2 bánh mượt cho Joystick 360° & Nghiêng điện thoại (throttle 90 ms)
  Future<void> sendMixedDrive(int left, int right, {bool force = false}) async {
    final now = DateTime.now();
    if (!force && now.difference(_lastMixSent).inMilliseconds < 90) return;
    _lastMixSent = now;
    activeMode = 'MANUAL';
    if (!isConnected || mode != ConnectionMode.ble) return;
    await _sendBleRaw('M:${left.clamp(-255, 255)},${right.clamp(-255, 255)}');
  }

  Future<void> setRobotMode(String m) async {
    activeMode = m;
    if (m == 'RADAR') radarPoints.clear();
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw('MODE:$m');
    } else {
      try { await http.get(Uri.parse('$wifiBaseUrl/mode?auto=${m == 'AUTO' ? 1 : 0}')); } catch (_) {}
    }
  }

  Future<void> runDistanceCm(int cm) async {
    if (!isConnected || mode != ConnectionMode.ble) return;
    await _sendBleRaw('DIST:$cm');
  }

  Future<void> toggleRecord() async {
    if (!isConnected || mode != ConnectionMode.ble) return;
    isRecording = !isRecording;
    notifyListeners();
    await _sendBleRaw(isRecording ? 'REC:1' : 'REC:0');
  }

  Future<void> replayPath() async {
    if (!isConnected || mode != ConnectionMode.ble) return;
    isRecording = false;
    notifyListeners();
    await _sendBleRaw('PLAY');
  }

  Future<void> setSpeed(int pwm) async {
    speedPwm = pwm.clamp(80, 255);
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      final level = ((speedPwm - 80) * 9 / (255 - 80)).round().clamp(0, 9);
      await _sendBleRaw('$level');
    } else {
      try { await http.get(Uri.parse('$wifiBaseUrl/speed?v=$speedPwm')); } catch (_) {}
    }
  }

  Future<void> setServo(int angle) async {
    servoAngle = angle.clamp(30, 150);
    notifyListeners();
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw('V$servoAngle');
    } else {
      try { await http.get(Uri.parse('$wifiBaseUrl/servo?a=$servoAngle')); } catch (_) {}
    }
  }

  Future<void> beep() async {
    if (!isConnected) return;
    if (mode == ConnectionMode.ble) {
      await _sendBleRaw('H');
    } else {
      try { await http.get(Uri.parse('$wifiBaseUrl/beep')); } catch (_) {}
    }
  }

  Future<void> sendConfigWifi(String ssid, String pass) async {
    await _sendBleRaw('CFG:WIFI=$ssid|$pass');
  }

  Future<void> sendConfigServoCenter(int center) async {
    await _sendBleRaw('CFG:SRV=$center');
  }

  Future<void> sendConfigTrim(double l, double r) async {
    await _sendBleRaw('CFG:TRIM=${l.toStringAsFixed(2)},${r.toStringAsFixed(2)}');
  }

  Future<void> sendConfigPin(String newPin) async {
    await _sendBleRaw('CFG:PIN=$newPin');
    await saveLocalPin(newPin);
  }

  Future<void> disconnect({bool manual = true}) async {
    _manualDisconnect = manual;
    _reconnectTimer?.cancel();
    _pollTimer?.cancel();
    await _txSub?.cancel();
    await _connSub?.cancel();
    try { await _bleDevice?.disconnect(); } catch (_) {}
    _bleDevice = null;
    _rxChar = null;
    _txChar = null;
    isConnected = false;
    statusMessage = 'Đã ngắt kết nối';
    notifyListeners();
  }

  @override
  void dispose() {
    disconnect(manual: true);
    super.dispose();
  }
}
