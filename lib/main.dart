import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'services/robot_connection.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Khóa ngang màn hình kiểu tay cầm Gamepad chuyên nghiệp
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

  @override
  void dispose() {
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
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                children: [
                  _buildTopBar(),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Row(
                      children: [
                        // Cụm trái: Điều hướng Tiến / Lùi / Trái / Phải
                        Expanded(flex: 5, child: _buildDpadPanel()),
                        const SizedBox(width: 12),
                        // Cụm giữa: Thông số cảm biến + Còi + Auto
                        Expanded(flex: 4, child: _buildTelemetryPanel()),
                        const SizedBox(width: 12),
                        // Cụm phải: Thanh trượt tốc độ + Servo SG90
                        Expanded(flex: 4, child: _buildSlidersPanel()),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Row(
        children: [
          const Icon(Icons.smart_toy, color: Color(0xFF38BDF8), size: 24),
          const SizedBox(width: 8),
          const Text(
            'ESP32-S3 4WD',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(width: 12),
          // Chuyển đổi BLE / WiFi
          SegmentedButton<ConnectionMode>(
            segments: const [
              ButtonSegment(
                value: ConnectionMode.ble,
                icon: Icon(Icons.bluetooth, size: 16),
                label: Text('BLE'),
              ),
              ButtonSegment(
                value: ConnectionMode.wifi,
                icon: Icon(Icons.wifi, size: 16),
                label: Text('WiFi'),
              ),
            ],
            selected: {robot.mode},
            onSelectionChanged: (s) => robot.switchMode(s.first),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              robot.statusMessage,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: robot.isConnected
                    ? const Color(0xFF34D399)
                    : const Color(0xFF94A3B8),
                fontSize: 13,
              ),
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: robot.isConnected
                  ? const Color(0xFFDC2626)
                  : const Color(0xFF2563EB),
            ),
            onPressed: robot.isConnecting
                ? null
                : () => robot.isConnected ? robot.disconnect() : robot.connect(),
            icon: Icon(
              robot.isConnected ? Icons.link_off : Icons.link,
              size: 18,
            ),
            label: Text(
              robot.isConnecting
                  ? 'Đang nối...'
                  : (robot.isConnected ? 'Ngắt' : 'Kết nối'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDpadPanel() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _holdButton('TIẾN', Icons.arrow_upward, 'F'),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _holdButton('TRÁI', Icons.arrow_back, 'L'),
              const SizedBox(width: 10),
              SizedBox(
                width: 78,
                height: 66,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () {
                    HapticFeedback.mediumImpact();
                    robot.sendMove('S');
                  },
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.stop, color: Colors.white),
                      Text('DỪNG', style: TextStyle(fontSize: 11, color: Colors.white)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _holdButton('PHẢI', Icons.arrow_forward, 'R'),
            ],
          ),
          const SizedBox(height: 10),
          _holdButton('LÙI', Icons.arrow_downward, 'B'),
        ],
      ),
    );
  }

  Widget _holdButton(String label, IconData icon, String cmd) {
    return Listener(
      onPointerDown: (_) {
        HapticFeedback.lightImpact();
        robot.sendMove(cmd);
      },
      onPointerUp: (_) => robot.sendMove('S'),
      onPointerCancel: (_) => robot.sendMove('S'),
      child: Container(
        width: 82,
        height: 66,
        decoration: BoxDecoration(
          color: const Color(0xFF2563EB),
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 3)),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 24),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetryPanel() {
    final t = robot.telemetry;
    final nearObstacle = t.distanceCm > 0 && t.distanceCm < 25;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        children: [
          _metricTile(
            'Khoảng cách HC-SR04',
            '${t.distanceCm.toStringAsFixed(1)} cm',
            nearObstacle ? const Color(0xFFEF4444) : const Color(0xFF34D399),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _metricTile('Tốc độ', '${t.rpm.toStringAsFixed(0)} RPM', const Color(0xFF38BDF8)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metricTile('Vận tốc', '${t.speedCms.toStringAsFixed(1)} cm/s', const Color(0xFFA78BFA)),
              ),
            ],
          ),
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: robot.autoMode
                        ? const Color(0xFF059669)
                        : const Color(0xFF334155),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    robot.toggleAuto();
                  },
                  icon: const Icon(Icons.radar, size: 18),
                  label: Text(robot.autoMode ? 'AUTO: BẬT' : 'AUTO: TẮT'),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFD97706),
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
                ),
                onPressed: () {
                  HapticFeedback.lightImpact();
                  robot.beep();
                },
                icon: const Icon(Icons.volume_up, size: 18),
                label: const Text('CÒI'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metricTile(String title, String value, Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(title, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: accent),
          ),
        ],
      ),
    );
  }

  Widget _buildSlidersPanel() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Tốc độ PWM', style: TextStyle(fontSize: 13)),
                  Text(
                    '${robot.speedPwm}',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8)),
                  ),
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
                  const Text('Servo SG90', style: TextStyle(fontSize: 13)),
                  Text(
                    '${robot.servoAngle}°',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFACC15)),
                  ),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  OutlinedButton(onPressed: () => robot.setServo(150), child: const Text('Trái')),
                  OutlinedButton(onPressed: () => robot.setServo(90), child: const Text('Giữa')),
                  OutlinedButton(onPressed: () => robot.setServo(30), child: const Text('Phải')),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
