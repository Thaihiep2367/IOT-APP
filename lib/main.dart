import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'services/robot_connection.dart';
import 'widgets/advanced_widgets.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const RobotCarApp());
}

class RobotCarApp extends StatelessWidget {
  const RobotCarApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Robot 4WD Control',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFF10B981),
        ),
      ),
      home: const ControllerScreen(),
    );
  }
}

class ControllerScreen extends StatefulWidget {
  const ControllerScreen({super.key});

  @override
  State<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends State<ControllerScreen> {
  final RobotConnection robot = RobotConnection();
  final SpeechToText _speech = SpeechToText();
  StreamSubscription<AccelerometerEvent>? _accelSub;
  bool _speechReady = false;
  bool _isListening = false;
  String _lastVoiceText = '';

  @override
  void initState() {
    super.initState();
    _initSpeech();
  }

  Future<void> _initSpeech() async {
    try {
      _speechReady = await _speech.initialize();
    } catch (_) {
      _speechReady = false;
    }
  }

  void _toggleTiltSensor(bool enable) {
    _accelSub?.cancel();
    if (!enable) return;
    _accelSub = accelerometerEventStream().listen((e) {
      if (robot.driveUi != DriveUiMode.tilt || !robot.isConnected) return;
      // Khi cầm ngang máy: e.z ~ nghiêng trước/sau, e.y ~ nghiêng trái/phải
      double fwd = ((e.z - 5.0) / 4.5).clamp(-1.0, 1.0);
      double turn = (e.y / 4.5).clamp(-1.0, 1.0);
      if (fwd.abs() < 0.22) fwd = 0;
      if (turn.abs() < 0.22) turn = 0;
      final left = ((fwd + turn) * robot.speedPwm).round().clamp(-255, 255);
      final right = ((fwd - turn) * robot.speedPwm).round().clamp(-255, 255);
      robot.sendMixedDrive(left, right);
    });
  }

  Future<void> _toggleVoice() async {
    if (!_speechReady) {
      _speechReady = await _speech.initialize();
    }
    if (!_speechReady) return;

    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }

    setState(() {
      _isListening = true;
      _lastVoiceText = 'Đang nghe...';
    });

    await _speech.listen(
      localeId: 'vi_VN',
      listenFor: const Duration(seconds: 5),
      onResult: (res) {
        final txt = res.recognizedWords.toLowerCase();
        setState(() => _lastVoiceText = txt);
        if (txt.contains('tiến') || txt.contains('tới')) {
          robot.sendMove('F');
        } else if (txt.contains('lùi')) {
          robot.sendMove('B');
        } else if (txt.contains('trái')) {
          robot.sendMove('L');
        } else if (txt.contains('phải')) {
          robot.sendMove('R');
        } else if (txt.contains('dừng') || txt.contains('stop')) {
          robot.sendMove('S');
        } else if (txt.contains('tự động') || txt.contains('auto')) {
          robot.setRobotMode('AUTO');
        } else if (txt.contains('bám') || txt.contains('theo')) {
          robot.setRobotMode('FOLLOW');
        } else if (txt.contains('còi')) {
          robot.beep();
        }
        if (res.finalResult) {
          setState(() => _isListening = false);
        }
      },
    );
  }

  @override
  void dispose() {
    _accelSub?.cancel();
    _speech.stop();
    robot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: robot,
      builder: (context, _) {
        return Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                children: [
                  _buildTopBar(),
                  if (robot.alertBanner.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF991B1B),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber, size: 16, color: Colors.amber),
                          const SizedBox(width: 6),
                          Expanded(child: Text(robot.alertBanner, style: const TextStyle(fontSize: 12))),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(flex: 5, child: _buildLeftDrivePanel()),
                        const SizedBox(width: 10),
                        Expanded(flex: 5, child: _buildCenterTelemetryPanel()),
                        const SizedBox(width: 10),
                        Expanded(flex: 4, child: _buildRightToolsPanel()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar() {
    final t = robot.telemetry;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Row(
        children: [
          const Icon(Icons.smart_toy, color: Color(0xFF38BDF8), size: 22),
          const SizedBox(width: 6),
          SegmentedButton<ConnectionMode>(
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: ConnectionMode.ble, label: Text('BLE', style: TextStyle(fontSize: 11))),
              ButtonSegment(value: ConnectionMode.wifi, label: Text('WiFi', style: TextStyle(fontSize: 11))),
            ],
            selected: {robot.mode},
            onSelectionChanged: (s) => robot.switchMode(s.first),
          ),
          const SizedBox(width: 8),
          _batChip('P1', t.bat1Pct, t.bat1Volt),
          const SizedBox(width: 6),
          _batChip('P2', t.bat2Pct, t.bat2Volt),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _isListening ? '🎤 $_lastVoiceText' : robot.statusMessage,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: robot.isConnected ? const Color(0xFF34D399) : const Color(0xFF94A3B8),
                fontSize: 12,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Giọng nói',
            onPressed: _toggleVoice,
            icon: Icon(_isListening ? Icons.mic : Icons.mic_none,
                color: _isListening ? Colors.redAccent : Colors.white70),
          ),
          IconButton(
            tooltip: 'Cài đặt NVS / WiFi / PIN',
            onPressed: _openSettingsDialog,
            icon: const Icon(Icons.settings, color: Colors.white70),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: robot.isConnected ? const Color(0xFFDC2626) : const Color(0xFF2563EB),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: robot.isConnecting
                ? null
                : () => robot.isConnected ? robot.disconnect(manual: true) : robot.connect(),
            child: Text(robot.isConnecting ? '...' : (robot.isConnected ? 'Ngắt' : 'Kết nối')),
          ),
        ],
      ),
    );
  }

  Widget _batChip(String lbl, int pct, double volt) {
    final color = (volt > 1.5 && volt < 6.8)
        ? const Color(0xFFEF4444)
        : (pct >= 50 ? const Color(0xFF34D399) : const Color(0xFFF59E0B));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(
        '$lbl: $pct% (${volt.toStringAsFixed(1)}V)',
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }

  Widget _buildLeftDrivePanel() {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        children: [
          SegmentedButton<DriveUiMode>(
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: DriveUiMode.dpad, label: Text('Nút', style: TextStyle(fontSize: 11))),
              ButtonSegment(value: DriveUiMode.joystick, label: Text('360°', style: TextStyle(fontSize: 11))),
              ButtonSegment(value: DriveUiMode.tilt, label: Text('Nghiêng', style: TextStyle(fontSize: 11))),
            ],
            selected: {robot.driveUi},
            onSelectionChanged: (s) {
              robot.setDriveUi(s.first);
              _toggleTiltSensor(s.first == DriveUiMode.tilt);
            },
          ),
          Expanded(
            child: Center(
              child: robot.driveUi == DriveUiMode.dpad
                  ? _buildDpad()
                  : robot.driveUi == DriveUiMode.joystick
                      ? Joystick360(
                          size: 158,
                          onChanged: (x, y) {
                            final l = ((y + x) * robot.speedPwm).round();
                            final r = ((y - x) * robot.speedPwm).round();
                            robot.sendMixedDrive(l, r);
                          },
                          onReleased: () => robot.sendMixedDrive(0, 0, force: true),
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.screen_rotation, size: 46, color: Color(0xFF38BDF8)),
                            const SizedBox(height: 6),
                            const Text('Nghiêng điện thoại để lái', style: TextStyle(fontSize: 12)),
                            const SizedBox(height: 8),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                              onPressed: () => robot.sendMove('S'),
                              child: const Text('DỪNG KHẨN CẤP'),
                            ),
                          ],
                        ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDpad() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _holdBtn('TIẾN', Icons.arrow_upward, 'F'),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _holdBtn('TRÁI', Icons.arrow_back, 'L'),
            const SizedBox(width: 6),
            SizedBox(
              width: 68,
              height: 54,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => robot.sendMove('S'),
                child: const Icon(Icons.stop, color: Colors.white),
              ),
            ),
            const SizedBox(width: 6),
            _holdBtn('PHẢI', Icons.arrow_forward, 'R'),
          ],
        ),
        const SizedBox(height: 6),
        _holdBtn('LÙI', Icons.arrow_downward, 'B'),
      ],
    );
  }

  Widget _holdBtn(String label, IconData icon, String cmd) {
    return Listener(
      onPointerDown: (_) {
        HapticFeedback.lightImpact();
        robot.sendMove(cmd);
      },
      onPointerUp: (_) => robot.sendMove('S'),
      onPointerCancel: (_) => robot.sendMove('S'),
      child: Container(
        width: 68,
        height: 54,
        decoration: BoxDecoration(
          color: const Color(0xFF2563EB),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 20),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildCenterTelemetryPanel() {
    final t = robot.telemetry;
    final near = t.distanceCm > 0 && t.distanceCm < 25;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        children: [
          // Chọn 4 chế độ chạy
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              _modeChip('Thủ công', 'MANUAL'),
              _modeChip('Auto', 'AUTO'),
              _modeChip('Follow Me', 'FOLLOW'),
              _modeChip('Radar 180°', 'RADAR'),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: robot.activeMode == 'RADAR'
                ? Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: RadarView(
                      points: robot.radarPoints,
                      sweepAngle: robot.radarSweepAngle,
                    ),
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _metric('Khoảng cách HC-SR04', '${t.distanceCm.toStringAsFixed(1)} cm',
                          near ? const Color(0xFFEF4444) : const Color(0xFF34D399)),
                      Row(
                        children: [
                          Expanded(child: _metric('Tốc độ', '${t.rpm.toStringAsFixed(0)} RPM', const Color(0xFF38BDF8))),
                          const SizedBox(width: 6),
                          Expanded(child: _metric('Vận tốc', '${t.speedCms.toStringAsFixed(1)} cm/s', const Color(0xFFA78BFA))),
                          const SizedBox(width: 6),
                          Expanded(child: _metric('Quãng đường', '${t.totalDistM.toStringAsFixed(1)} m', const Color(0xFFFACC15))),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _modeChip(String label, String modeKey) {
    final active = robot.activeMode == modeKey;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: active,
      selectedColor: const Color(0xFF059669),
      visualDensity: VisualDensity.compact,
      onSelected: (_) => robot.setRobotMode(modeKey),
    );
  }

  Widget _metric(String title, String val, Color c) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Text(title, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
          Text(val, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: c)),
        ],
      ),
    );
  }

  Widget _buildRightToolsPanel() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Tốc độ PWM', style: TextStyle(fontSize: 12)),
                  Text('${robot.speedPwm}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                ],
              ),
              Slider(
                min: 80,
                max: 255,
                divisions: 17,
                value: robot.speedPwm.toDouble(),
                onChanged: (v) => robot.setSpeed(v.round()),
              ),
            ],
          ),
          Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Servo SG90', style: TextStyle(fontSize: 12)),
                  Text('${robot.servoAngle}°', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFACC15))),
                ],
              ),
              Slider(
                min: 30,
                max: 150,
                divisions: 24,
                activeColor: const Color(0xFFFACC15),
                value: robot.servoAngle.toDouble(),
                onChanged: (v) => robot.setServo(v.round()),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97706), padding: EdgeInsets.zero),
                  onPressed: robot.beep,
                  child: const Text('CÒI', style: TextStyle(fontSize: 11)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED), padding: EdgeInsets.zero),
                  onPressed: _openDistanceDialog,
                  child: const Text('Đi cm', style: TextStyle(fontSize: 11)),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: robot.isRecording ? const Color(0xFFDC2626) : const Color(0xFF334155),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: robot.toggleRecord,
                  child: Text(robot.isRecording ? 'Dừng ghi' : 'Ghi đường', style: const TextStyle(fontSize: 11)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669), padding: EdgeInsets.zero),
                  onPressed: robot.replayPath,
                  child: const Text('Phát lại', style: TextStyle(fontSize: 11)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openDistanceDialog() {
    final ctrl = TextEditingController(text: '50');
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Chạy theo quãng đường (LM393)'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Quãng đường (cm, từ 5 đến 500)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Hủy')),
          FilledButton(
            onPressed: () {
              final cm = int.tryParse(ctrl.text) ?? 50;
              robot.runDistanceCm(cm);
              Navigator.pop(context);
            },
            child: const Text('Chạy ngay'),
          ),
        ],
      ),
    );
  }

  void _openSettingsDialog() {
    final ssidCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final srvCtrl  = TextEditingController(text: '90');
    final lTrimCtrl = TextEditingController(text: '1.00');
    final rTrimCtrl = TextEditingController(text: '1.00');
    final pinCtrl  = TextEditingController(text: robot.savedBlePin);

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Cài đặt ESP32 (Lưu NVS)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: ssidCtrl, decoration: const InputDecoration(labelText: 'WiFi SSID mới')),
              TextField(controller: passCtrl, decoration: const InputDecoration(labelText: 'Mật khẩu WiFi mới')),
              Row(
                children: [
                  Expanded(child: TextField(controller: srvCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Góc Servo thẳng'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: pinCtrl, keyboardType: TextInputType.number, maxLength: 4, decoration: const InputDecoration(labelText: 'Mã PIN BLE (0000=tắt)'))),
                ],
              ),
              Row(
                children: [
                  Expanded(child: TextField(controller: lTrimCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Trim Trái (0.5-1.0)'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: rTrimCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Trim Phải (0.5-1.0)'))),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Đóng')),
          FilledButton(
            onPressed: () async {
              if (ssidCtrl.text.trim().isNotEmpty) {
                await robot.sendConfigWifi(ssidCtrl.text.trim(), passCtrl.text);
              }
              final sc = int.tryParse(srvCtrl.text);
              if (sc != null) await robot.sendConfigServoCenter(sc);
              final lt = double.tryParse(lTrimCtrl.text);
              final rt = double.tryParse(rTrimCtrl.text);
              if (lt != null && rt != null) await robot.sendConfigTrim(lt, rt);
              if (pinCtrl.text.trim().length == 4) {
                await robot.sendConfigPin(pinCtrl.text.trim());
              }
              if (mounted) Navigator.pop(context);
            },
            child: const Text('Lưu vào xe'),
          ),
        ],
      ),
    );
  }
}
