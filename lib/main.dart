import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

// ================================================================
// DRONE GCS - Flutter App - LANDSCAPE MODE
// ================================================================

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const DroneApp());
}

// ── COLORS ──────────────────────────────────────────────────────
const kBg = Color(0xFF080A0D);
const kOverlay = Color(0xBB000000);
const kCard = Color(0x99111318);
const kBorder = Color(0xFF21262D);
const kAccent = Color(0xFF00FF88);
const kAccentDim = Color(0x2200FF88);
const kRed = Color(0xFFFF3B3B);
const kRedDim = Color(0x22FF3B3B);
const kAmber = Color(0xFFFFB800);
const kBlue = Color(0xFF58A6FF);
const kText = Color(0xFFE6EDF3);
const kSub = Color(0xFF8B949E);

// ── TELEMETRY ───────────────────────────────────────────────────
class Telem {
  double roll = 0, pitch = 0, volt = 0, amp = 0;
  int hdg = 0, rssi = 0, alt = 0, vs = 0, thr = 1000, aux = 1000;
  bool armed = false, failsafe = false;
  int gpsFix = 0,
      gpsSats = 0,
      gpsAlt = 0,
      gpsSpd = 0,
      gpsHomeDist = 0,
      gpsHomeDir = 0;
  double gpsLat = 0, gpsLon = 0;

  void update(Map<String, dynamic> d) {
    roll = (d['roll'] ?? 0).toDouble();
    pitch = (d['pitch'] ?? 0).toDouble();
    volt = (d['volt'] ?? 0).toDouble();
    amp = (d['amp'] ?? 0).toDouble();
    hdg = (d['hdg'] ?? 0).toInt();
    rssi = (d['rssi'] ?? 0).toInt();
    alt = (d['alt'] ?? 0).toInt();
    vs = (d['vs'] ?? 0).toInt();
    thr = (d['thr'] ?? 1000).toInt();
    aux = (d['aux'] ?? 1000).toInt();
    armed = d['armed'] == true;
    failsafe = d['failsafe'] == true;
    gpsFix = (d['gps_fix'] ?? 0).toInt();
    gpsSats = (d['gps_sats'] ?? 0).toInt();
    gpsLat = (d['gps_lat'] ?? 0).toDouble();
    gpsLon = (d['gps_lon'] ?? 0).toDouble();
    gpsAlt = (d['gps_alt'] ?? 0).toInt();
    gpsSpd = (d['gps_spd'] ?? 0).toInt();
    gpsHomeDist = (d['gps_home_dist'] ?? 0).toInt();
    gpsHomeDir = (d['gps_home_dir'] ?? 0).toInt();
  }
}

class DroneApp extends StatelessWidget {
  const DroneApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Drone GCS',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: kBg),
    home: const DroneScreen(),
  );
}

// ================================================================
// MAIN SCREEN
// ================================================================
class DroneScreen extends StatefulWidget {
  const DroneScreen({super.key});
  @override
  State<DroneScreen> createState() => _DroneScreenState();
}

class _DroneScreenState extends State<DroneScreen>
    with TickerProviderStateMixin {
  // MQTT
  MqttServerClient? _client;
  bool _connected = false;

  // Telem
  final _t = Telem();

  // Right joystick (roll/pitch)
  Offset _joy = Offset.zero;
  bool _joyActive = false;

  // Camera
  int _camTs = 0;
  Timer? _camTimer;

  // Blink
  late AnimationController _blink;

  static const _broker = 'api.chandus7.in';
  static const _port = 1883;
  static const _topicCtrl = 'drone/control';
  static const _topicTelem = 'drone/telemetry';
  static const _videoUrl = 'https://api.chandus7.in/api/4gdrone/video/frame/';

  @override
  void initState() {
    super.initState();
    _camTs = DateTime.now().millisecondsSinceEpoch;
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
    _connectMqtt();
    _camTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (mounted)
        setState(() => _camTs = DateTime.now().millisecondsSinceEpoch);
    });
  }

  @override
  void dispose() {
    _blink.dispose();
    _camTimer?.cancel();
    _client?.disconnect();
    super.dispose();
  }

  // ── MQTT ────────────────────────────────────────────────────
  Future<void> _connectMqtt() async {
    final id = 'gcs_${Random().nextInt(9999)}';
    _client = MqttServerClient.withPort(_broker, id, _port);
    _client!.secure = false;
    _client!.keepAlivePeriod = 30;
    _client!.logging(on: true);

    _client!.onConnected = () {
      setState(() => _connected = true);
    };
    _client!.onDisconnected = () {
      setState(() => _connected = false);
      Future.delayed(const Duration(seconds: 5), _connectMqtt);
    };
    _client!.connectionMessage = MqttConnectMessage()
        .withClientIdentifier(id)
        .startClean();
    try {
      print("MQTT CONNECTING...");
      print("Broker: $_broker");
      print("Port: $_port");

      await _client!.connect();

      print("MQTT STATUS:");
      print(_client!.connectionStatus);

      if (_client!.connectionStatus?.state == MqttConnectionState.connected) {
        print("MQTT CONNECTED SUCCESS");

        _client!.subscribe(_topicTelem, MqttQos.atLeastOnce);
        _client!.updates!.listen((messages) {
          final recMess = messages[0].payload as MqttPublishMessage;

          final payload = MqttPublishPayload.bytesToStringAsString(
            recMess.payload.message,
          );

          final data = jsonDecode(payload);

          setState(() {
            _t.update(data);
          });
        });
      } else {
        print("MQTT FAILED");
        print(_client!.connectionStatus?.state);
        print(_client!.connectionStatus?.returnCode);

        _client!.disconnect();
      }
    } catch (e) {
      print("MQTT EXCEPTION:");
      print(e);

      Future.delayed(const Duration(seconds: 5), _connectMqtt);
    }
  }

  void _pub(String cmd, {int? value}) {
    if (!_connected) return;
    final obj = {'cmd': cmd, if (value != null) 'value': value};
    final b = MqttClientPayloadBuilder()..addString(json.encode(obj));
    _client!.publishMessage(_topicCtrl, MqttQos.atLeastOnce, b.payload!);
    HapticFeedback.lightImpact();
  }

  // ── BUILD ────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final sz = MediaQuery.of(context).size;
    final w = sz.width;
    final h = sz.height;

    return Scaffold(
      backgroundColor: kBg,
      body: Stack(
        children: [
          // ── CAMERA BACKGROUND ──────────────────────────────
          Positioned.fill(
            child: Image.network(
              '$_videoUrl?t=$_camTs',
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => Container(color: kBg),
            ),
          ),

          // ── GRADIENT OVERLAY ───────────────────────────────
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0xEE000000),
                    Color(0x33000000),
                    Color(0x33000000),
                    Color(0xEE000000),
                  ],
                  stops: [0, 0.3, 0.7, 1],
                ),
              ),
            ),
          ),

          // ── TOP STATUS BAR ─────────────────────────────────
          Positioned(top: 0, left: 0, right: 0, child: _topBar()),

          // ── LEFT PANEL (Throttle + Yaw + Arm) ──────────────
          Positioned(
            left: 0,
            top: 36,
            bottom: 0,
            width: w * 0.28,
            child: _leftPanel(h),
          ),

          // ── RIGHT PANEL (Joystick) ──────────────────────────
          Positioned(
            right: 0,
            top: 36,
            bottom: 0,
            width: w * 0.28,
            child: _rightPanel(h),
          ),

          // ── CENTER TELEM OVERLAY ───────────────────────────
          Positioned(
            left: w * 0.28,
            right: w * 0.28,
            top: 36,
            bottom: 0,
            child: _centerTelem(w, h),
          ),

          // ── FAILSAFE ───────────────────────────────────────
          if (_t.failsafe)
            Positioned(
              top: 40,
              left: w * 0.3,
              right: w * 0.3,
              child: _failsafeBanner(),
            ),
        ],
      ),
    );
  }

  // ── TOP BAR ─────────────────────────────────────────────────
  Widget _topBar() {
    final fix = _t.gpsFix == 1;
    return Container(
      height: 34,
      color: kOverlay,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          // Logo
          const Text(
            'DRONE GCS',
            style: TextStyle(
              color: kAccent,
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(width: 12),
          // GPS
          _pill(
            fix
                ? 'GPS ${_t.gpsSats}SAT  ${_t.gpsLat.toStringAsFixed(4)},${_t.gpsLon.toStringAsFixed(4)}'
                : 'NO GPS FIX',
            fix ? kAccent : kRed,
            icon: Icons.gps_fixed,
          ),
          const Spacer(),
          // Armed status
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: _t.armed ? kAccentDim : kRedDim,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: _t.armed ? kAccent : kRed, width: 0.8),
            ),
            child: Text(
              _t.armed ? '● ARMED' : '○ DISARMED',
              style: TextStyle(
                color: _t.armed ? kAccent : kRed,
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.5,
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Battery
          _pill(
            '${_t.volt.toStringAsFixed(1)}V',
            _t.volt < 10.5
                ? kRed
                : _t.volt < 11.2
                ? kAmber
                : kAccent,
            icon: Icons.battery_charging_full,
          ),
          const SizedBox(width: 8),
          // MQTT
          AnimatedBuilder(
            animation: _blink,
            builder: (_, __) => _pill(
              _connected ? 'CONNECTED' : 'NO SIGNAL',
              _connected ? kAccent : kRed,
              icon: Icons.wifi,
              opacity: _connected ? 1.0 : _blink.value,
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(String txt, Color c, {IconData? icon, double opacity = 1.0}) {
    return Opacity(
      opacity: opacity,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: c.withOpacity(0.12),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: c.withOpacity(0.6), width: 0.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) Icon(icon, size: 9, color: c),
            if (icon != null) const SizedBox(width: 4),
            Text(
              txt,
              style: TextStyle(
                fontSize: 9,
                color: c,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── LEFT PANEL ───────────────────────────────────────────────
  Widget _leftPanel(double h) {
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          // ARM + DISARM in one row
          Row(
            children: [
              Expanded(
                flex: 1,
                child: _bigBtn('ARM', kAccent, Icons.play_arrow_rounded, () {
                  _pub('arm');
                }),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 1,
                child: _bigBtn('DISARM', kRed, Icons.stop_rounded, () {
                  _pub('disarm');
                }),
              ),
            ],
          ),

          // Throttle bar + up/down
          Column(
            children: [
              _label('THROTTLE'),
              const SizedBox(height: 4),
              Container(
                width: 20,
                height: 50,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: kBorder,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 50 * ((_t.thr - 1000) / 600).clamp(0, 1),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [kAccent, Color(0xFF00CC66)],
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                      ),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _sqBtn(Icons.keyboard_arrow_up_rounded, kAccent, () {
                    _pub('up');
                  }),
                  const SizedBox(width: 6),
                  _sqBtn(Icons.keyboard_arrow_down_rounded, kRed, () {
                    _pub('down');
                  }),
                ],
              ),
            ],
          ),

          // Yaw
          Column(
            children: [
              _label('YAW'),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _sqBtn(Icons.rotate_left, kAmber, () {
                    _pub('yaw_left');
                  }),
                  const SizedBox(width: 6),
                  _sqBtn(Icons.rotate_right, kAmber, () {
                    _pub('yaw_right');
                  }),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── CENTER TELEM ─────────────────────────────────────────────
  Widget _centerTelem(double w, double h) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _tTile('ROLL', '${_t.roll.toStringAsFixed(1)}°'),
              _tTile('PITCH', '${_t.pitch.toStringAsFixed(1)}°'),
              _tTile('ALT', '${_t.alt}cm'),
              _tTile('HDG', '${_t.hdg}°'),
            ],
          ),
          // Bottom row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _tTile('V-SPD', '${_t.vs}cm/s'),
              _tTile('RSSI', '${_t.rssi}'),
              _tTile('AMP', '${_t.amp.toStringAsFixed(1)}A'),
              _tTile('HOME', '${_t.gpsHomeDist}m'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tTile(String label, String val) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: kBorder.withOpacity(0.6), width: 0.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 7,
              color: kSub,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            val,
            style: const TextStyle(
              fontSize: 14,
              color: kText,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  // ── RIGHT PANEL (Joystick) ───────────────────────────────────
  Widget _rightPanel(double h) {
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _label('DIRECTION'),
          _buildJoystick(),
          // Center button
          GestureDetector(
            onTap: () {
              _pub('center');
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: kBlue.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: kBlue.withOpacity(0.6), width: 0.8),
              ),
              child: const Text(
                'CENTER',
                style: TextStyle(
                  color: kBlue,
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildJoystick() {
    const jSize = 110.0;
    const knob = 34.0;
    const maxD = (jSize - knob) / 2;

    return GestureDetector(
      onPanStart: (_) {
        setState(() => _joyActive = true);
      },
      onPanUpdate: (d) {
        var np = _joy + d.delta;
        final dist = np.distance;
        if (dist > maxD) np = np / dist * maxD;
        setState(() => _joy = np);
        // publish direction based on position
        final dx = _joy.dx / maxD;
        final dy = _joy.dy / maxD;
        if (dy < -0.4)
          _pub('forward');
        else if (dy > 0.4)
          _pub('back');
        else if (dx < -0.4)
          _pub('left');
        else if (dx > 0.4)
          _pub('right');
      },
      onPanEnd: (_) {
        setState(() {
          _joy = Offset.zero;
          _joyActive = false;
        });
        _pub('center');
      },
      child: Container(
        width: jSize,
        height: jSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: kCard,
          border: Border.all(
            color: _joyActive ? kAccent : kBorder,
            width: _joyActive ? 1.5 : 1,
          ),
          boxShadow: _joyActive
              ? [
                  BoxShadow(
                    color: kAccent.withOpacity(0.2),
                    blurRadius: 20,
                    spreadRadius: 4,
                  ),
                ]
              : null,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Grid lines
            Container(
              width: jSize,
              height: 0.5,
              color: kBorder.withOpacity(0.4),
            ),
            Container(
              width: 0.5,
              height: jSize,
              color: kBorder.withOpacity(0.4),
            ),
            // Labels
            const Positioned(
              top: 6,
              child: Text(
                'FWD',
                style: TextStyle(
                  fontSize: 7,
                  color: kSub,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Positioned(
              bottom: 6,
              child: Text(
                'BACK',
                style: TextStyle(
                  fontSize: 7,
                  color: kSub,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Positioned(
              left: 5,
              child: Text(
                'L',
                style: TextStyle(
                  fontSize: 7,
                  color: kSub,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Positioned(
              right: 5,
              child: Text(
                'R',
                style: TextStyle(
                  fontSize: 7,
                  color: kSub,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            // Knob
            Transform.translate(
              offset: _joy,
              child: Container(
                width: knob,
                height: knob,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: kAccentDim,
                  border: Border.all(color: kAccent, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: kAccent.withOpacity(_joyActive ? 0.5 : 0.2),
                      blurRadius: _joyActive ? 16 : 8,
                      spreadRadius: _joyActive ? 3 : 1,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.control_camera,
                  color: kAccent,
                  size: 18,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _failsafeBanner() {
    return AnimatedBuilder(
      animation: _blink,
      builder: (_, __) => Opacity(
        opacity: _blink.value,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: kAmber.withOpacity(0.2),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: kAmber, width: 1),
          ),
          child: const Center(
            child: Text(
              '⚠  FAILSAFE ACTIVE',
              style: TextStyle(
                color: kAmber,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 3,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bigBtn(String label, Color c, IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: c.withOpacity(0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.withOpacity(0.7), width: 1.2),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: c, size: 22),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: c,
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sqBtn(IconData icon, Color c, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: c.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.withOpacity(0.6), width: 1),
        ),
        child: Icon(icon, color: c, size: 22),
      ),
    );
  }

  Widget _label(String txt) {
    return Text(
      txt,
      style: const TextStyle(
        fontSize: 8,
        color: kSub,
        fontWeight: FontWeight.w700,
        letterSpacing: 2,
      ),
    );
  }
}
