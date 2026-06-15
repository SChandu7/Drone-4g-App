import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'auth_service.dart';
import 'login_screen.dart';
import 'admin_panel.dart';

// ================================================================
// DRONE GCS - main entry -> Login first, then Controls
// ================================================================
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final loggedIn = await AuthService.loadSession();
  runApp(DroneApp(loggedIn: loggedIn));
}

const kBg = Color(0xFFF5F5F5);
const kOverlay = Color(0xCCFFFFFF);
const kCard = Color(0xF2FFFFFF);
const kBorder = Color(0xFFBBBBBB);
const kAccent = Color(0xFF008A3E);
const kAccentDim = Color(0x33008A3E);
const kRed = Color(0xFFD00000);
const kRedDim = Color(0x33D00000);
const kAmber = Color(0xFFB36B00);
const kBlue = Color(0xFF0052CC);
const kText = Color(0xFF111111);
const kSub = Color(0xFF444444);

// Logs API (same backend the website uses)
const kLogsApi = 'https://api.chandus7.in/api/drone4g/logs';

class DroneApp extends StatelessWidget {
  final bool loggedIn;
  const DroneApp({super.key, this.loggedIn = false});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Drone GCS',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: kBg),
    home: loggedIn ? const DroneScreen() : const LoginScreen(),
  );
}

// ── TELEMETRY ───────────────────────────────────────────────────
class Telem {
  double roll = 0, pitch = 0, volt = 0, amp = 0;
  int hdg = 0, rssi = 0, alt = 0, vs = 0, thr = 1000, aux = 1000;
  bool armed = false, failsafe = false;
  int gpsFix = 0, gpsSats = 0, gpsAlt = 0, gpsSpd = 0,
      gpsHomeDist = 0, gpsHomeDir = 0;
  double gpsLat = 0, gpsLon = 0;
  String mode = '';   // <-- NEW: current flight mode from FC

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
    mode = (d['mode'] ?? '').toString();
  }

  // FIXED GPS: ArduPilot fix_type 3 = 3D fix (was wrongly checked == 1)
  bool get hasFix => gpsFix >= 3;
}

// ================================================================
// CONTROLS SCREEN
// ================================================================
class DroneScreen extends StatefulWidget {
  const DroneScreen({super.key});
  @override
  State<DroneScreen> createState() => _DroneScreenState();
}

class _DroneScreenState extends State<DroneScreen>
    with TickerProviderStateMixin {
  MqttServerClient? _client;
  bool _connected = false;
  final _t = Telem();
  Offset _joy = Offset.zero;
  bool _joyActive = false;
  int _camTs = 0;
  Timer? _camTimer;
  Timer? _heartbeatTimer;
  late AnimationController _blink;

  // Map
  GoogleMapController? _mapCtrl;
  final List<LatLng> _trail = [];
  String _pendingMode = '';   // mode we asked for, waiting FC confirm

  static const _broker = 'api.chandus7.in';
  static const _port = 1883;
  static const _topicCtrl = 'drone/control';
  static const _topicTelem = 'drone/telemetry';
  static const _videoUrl = 'https://api.chandus7.in/api/4gdrone/video/frame/';

  // mode label -> command for drone.py
  static const Map<String, String> _modeCmds = {
    'LOITER': 'loiter',
    'STABILIZE': 'stab',
    'POSHOLD': 'poshold',
    'ALT_HOLD': 'althold',
    'RTL': 'rtl',
    'LAND': 'land',
  };

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _camTs = DateTime.now().millisecondsSinceEpoch;
    _blink = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
    _connectMqtt();
    _camTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (mounted) setState(() => _camTs = DateTime.now().millisecondsSinceEpoch);
    });
    _startHeartbeat();
  }

  @override
  void dispose() {
    _blink.dispose();
    _camTimer?.cancel();
    _heartbeatTimer?.cancel();
    _client?.disconnect();
    _mapCtrl?.dispose();
    super.dispose();
  }

  void _startHeartbeat() {
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      double lat = 0, lon = 0;
      try {
        final pos = await Geolocator.getCurrentPosition()
            .timeout(const Duration(seconds: 3));
        lat = pos.latitude; lon = pos.longitude;
      } catch (_) {}
      final res = await AuthService.heartbeat(lat, lon);
      if (res['ok'] != true && res['error'] == 'revoked') {
        _kickOut('Access revoked by admin');
      }
    });
  }

  void _kickOut(String msg) {
    _heartbeatTimer?.cancel();
    _client?.disconnect();
    AuthService.logout();
    if (!mounted) return;
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    Navigator.pushReplacement(context,
      MaterialPageRoute(builder: (_) => const LoginScreen()));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: kRed));
  }

  // ── MQTT (UNCHANGED logic) ──────────────────────────────────
  Future<void> _connectMqtt() async {
    final id = 'gcs_${Random().nextInt(9999)}';
    _client = MqttServerClient.withPort(_broker, id, _port);
    _client!.secure = false;
    _client!.keepAlivePeriod = 30;
    _client!.logging(on: false);
    _client!.onConnected = () => setState(() => _connected = true);
    _client!.onDisconnected = () {
      setState(() => _connected = false);
      Future.delayed(const Duration(seconds: 5), _connectMqtt);
    };
    _client!.connectionMessage =
        MqttConnectMessage().withClientIdentifier(id).startClean();
    try {
      await _client!.connect();
      if (_client!.connectionStatus?.state == MqttConnectionState.connected) {
        _client!.subscribe(_topicTelem, MqttQos.atLeastOnce);
        _client!.updates!.listen((messages) {
          final rec = messages[0].payload as MqttPublishMessage;
          final payload =
              MqttPublishPayload.bytesToStringAsString(rec.payload.message);
          try {
            setState(() {
              _t.update(jsonDecode(payload));
              _onTelemUpdate();
            });
          } catch (_) {}
        });
      } else {
        _client!.disconnect();
      }
    } catch (e) {
      Future.delayed(const Duration(seconds: 5), _connectMqtt);
    }
  }

  // called after each telemetry update
  void _onTelemUpdate() {
    // mode confirmed by FC -> clear pending
    if (_pendingMode.isNotEmpty && _t.mode.toUpperCase() == _pendingMode) {
      _pendingMode = '';
    }
    // update map trail + camera follow
    if (_t.hasFix && _t.gpsLat != 0) {
      final pos = LatLng(_t.gpsLat, _t.gpsLon);
      if (_trail.isEmpty ||
          _trail.last.latitude != pos.latitude ||
          _trail.last.longitude != pos.longitude) {
        _trail.add(pos);
        if (_trail.length > 200) _trail.removeAt(0);
      }
      _mapCtrl?.animateCamera(CameraUpdate.newLatLng(pos));
    }
  }

  void _pub(String cmd, {int? value}) {
    if (!_connected) return;
    final obj = {'cmd': cmd, if (value != null) 'value': value};
    final b = MqttClientPayloadBuilder()..addString(json.encode(obj));
    _client!.publishMessage(_topicCtrl, MqttQos.atLeastOnce, b.payload!);
    HapticFeedback.lightImpact();
  }

  // send a mode change (and mark pending until FC confirms)
  void _setMode(String label) {
    final cmd = _modeCmds[label];
    if (cmd == null) return;
    setState(() => _pendingMode = label);
    _pub(cmd);
  }

  // ── SETTINGS PANEL (fixed width, centered) ──────────────────
  void _openSettings() {
    showDialog(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: Center(
          child: Container(
            width: 420,                     // fixed width, not full
            constraints: const BoxConstraints(maxHeight: 380),
            decoration: BoxDecoration(
              color: kCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: kBorder),
            ),
            child: _SettingsPanel(
              onLogout: () { Navigator.pop(context); _kickOut('Logged out'); },
              onAdmin: () {
                Navigator.pop(context);
                Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const AdminPanel()));
              },
              onCommandLogs: () {
                Navigator.pop(context);
                Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const CommandLogsPage()));
              },
            ),
          ),
        ),
      ),
    );
  }

  // ── BUILD ────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final sz = MediaQuery.of(context).size;
    final w = sz.width;
    final h = sz.height;
    return Scaffold(
      backgroundColor: kBg,
      body: Stack(children: [
        Positioned.fill(child: Image.network(
          '$_videoUrl?t=$_camTs', fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => Container(color: kBg))),
        Positioned.fill(child: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(
            colors: [Color(0xCCFFFFFF), Color(0x44FFFFFF),
                     Color(0x44FFFFFF), Color(0xCCFFFFFF)],
            stops: [0, 0.3, 0.7, 1])))),

        Positioned(top: 0, left: 0, right: 0, child: _topBar()),

        // MINI MAP top-left + gps info below it
        Positioned(top: 40, left: 8, child: _miniMapBlock()),

        Positioned(left: 0, top: 36, bottom: 0, width: w * 0.28,
          child: _leftPanel(h)),
        Positioned(right: 0, top: 36, bottom: 0, width: w * 0.28,
          child: _rightPanel(h)),
        Positioned(left: w * 0.28, right: w * 0.28, top: 150, bottom: 0,
          child: _centerTelem(w, h)),

        if (_t.failsafe)
          Positioned(top: 40, left: w * 0.35, right: w * 0.35,
            child: _failsafeBanner()),
      ]),
    );
  }

  // ── TOP BAR (with MODE selector) ────────────────────────────
  Widget _topBar() {
    return Container(
      height: 34, color: kOverlay,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        const Text('DRONE GCS', style: TextStyle(
          color: kAccent, fontSize: 11,
          fontWeight: FontWeight.w900, letterSpacing: 3)),
        const SizedBox(width: 12),

        // MODE selector
        _modeSelector(),

        const Spacer(),
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: _t.armed ? kAccentDim : kRedDim,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: _t.armed ? kAccent : kRed, width: 0.8)),
          child: Text(_t.armed ? '● ARMED' : '○ DISARMED',
            style: TextStyle(color: _t.armed ? kAccent : kRed,
              fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.5))),
        const SizedBox(width: 8),
        _pill('${_t.volt.toStringAsFixed(1)}V',
          _t.volt < 10.5 ? kRed : _t.volt < 11.2 ? kAmber : kAccent,
          icon: Icons.battery_charging_full),
        const SizedBox(width: 8),
        AnimatedBuilder(animation: _blink, builder: (_, __) => _pill(
          _connected ? 'LIVE' : 'NO SIG',
          _connected ? kAccent : kRed, icon: Icons.wifi,
          opacity: _connected ? 1.0 : _blink.value)),
        const SizedBox(width: 8),
        GestureDetector(
          onTap: _openSettings,
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: kCard, borderRadius: BorderRadius.circular(6),
              border: Border.all(color: kBorder)),
            child: const Icon(Icons.settings, color: kText, size: 16))),
      ]),
    );
  }

  Widget _modeSelector() {
    final current = _t.mode.isEmpty ? '---' : _t.mode.toUpperCase();
    final pending = _pendingMode.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: kBlue.withOpacity(0.1),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: kBlue.withOpacity(0.5))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('MODE: ', style: TextStyle(
          color: kSub, fontSize: 9, fontWeight: FontWeight.w700)),
        Text(pending ? '$_pendingMode…' : current,
          style: TextStyle(
            color: pending ? kAmber : kBlue,
            fontSize: 10, fontWeight: FontWeight.w900)),
        const SizedBox(width: 4),
        // dropdown
        PopupMenuButton<String>(
          padding: EdgeInsets.zero,
          iconSize: 14,
          icon: const Icon(Icons.arrow_drop_down, color: kBlue, size: 16),
          color: kCard,
          onSelected: _setMode,
          itemBuilder: (_) => _modeCmds.keys.map((m) =>
            PopupMenuItem(value: m, height: 36,
              child: Text(m, style: const TextStyle(
                color: kText, fontSize: 12, fontWeight: FontWeight.w700)))
          ).toList(),
        ),
      ]),
    );
  }

  // ── MINI MAP + GPS INFO ─────────────────────────────────────
  Widget _miniMapBlock() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // square map
      GestureDetector(
        onTap: _openFullMap,
        child: Container(
          width: 150, height: 150,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: kAccent, width: 1.5),
            boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 6)],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            (_t.hasFix && _t.gpsLat != 0)
              ? GoogleMap(
                  initialCameraPosition: CameraPosition(
                    target: LatLng(_t.gpsLat, _t.gpsLon), zoom: 17),
                  onMapCreated: (c) => _mapCtrl = c,
                  mapType: MapType.hybrid,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  compassEnabled: false,
                  markers: _markers(),
                  polylines: _polylines(),
                  liteModeEnabled: true,  // lightweight for mini view
                )
              : Container(
                  color: const Color(0xFFE0E0E0),
                  child: const Center(child: Text('WAITING GPS',
                    style: TextStyle(color: kSub, fontSize: 10,
                      fontWeight: FontWeight.w700)))),
            // expand icon
            Positioned(top: 4, right: 4, child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.white70, borderRadius: BorderRadius.circular(4)),
              child: const Icon(Icons.fullscreen, size: 14, color: kText))),
          ]),
        ),
      ),
      const SizedBox(height: 6),
      // GPS info below map
      Container(
        width: 150,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(8),
          border: Border.all(color: kBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.gps_fixed, size: 10,
              color: _t.hasFix ? kAccent : kRed),
            const SizedBox(width: 4),
            Text(_t.hasFix ? 'GPS FIX' : 'NO FIX',
              style: TextStyle(color: _t.hasFix ? kAccent : kRed,
                fontSize: 9, fontWeight: FontWeight.w900)),
            const Spacer(),
            Text('${_t.gpsSats}🛰', style: const TextStyle(
              color: kText, fontSize: 9, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 3),
          _gpsRow('HOME', '${_t.gpsHomeDist}m  ${_t.gpsHomeDir}°'),
          _gpsRow('ALT', '${_t.alt}cm'),
          _gpsRow('POS', '${_t.gpsLat.toStringAsFixed(5)},${_t.gpsLon.toStringAsFixed(5)}'),
        ]),
      ),
    ]);
  }

  Widget _gpsRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: [
        Text('$k ', style: const TextStyle(
          color: kSub, fontSize: 8, fontWeight: FontWeight.w700)),
        Expanded(child: Text(v, style: const TextStyle(
          color: kText, fontSize: 9, fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis)),
      ]),
    );
  }

  Set<Marker> _markers() {
    final m = <Marker>{};
    if (_t.gpsLat != 0) {
      m.add(Marker(
        markerId: const MarkerId('drone'),
        position: LatLng(_t.gpsLat, _t.gpsLon),
        rotation: _t.hdg.toDouble(),
        flat: true,
        anchor: const Offset(0.5, 0.5),
        icon: BitmapDescriptor.defaultMarkerWithHue(
          BitmapDescriptor.hueGreen),
      ));
    }
    return m;
  }

  Set<Polyline> _polylines() {
    if (_trail.length < 2) return {};
    return {Polyline(
      polylineId: const PolylineId('trail'),
      points: _trail,
      color: kAccent.withOpacity(0.7),
      width: 3,
    )};
  }

  void _openFullMap() {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => FullMapPage(
        lat: _t.gpsLat, lon: _t.gpsLon, hdg: _t.hdg, trail: List.from(_trail),
        homeDist: _t.gpsHomeDist, sats: _t.gpsSats,
      )));
  }

  Widget _pill(String txt, Color c, {IconData? icon, double opacity = 1.0}) {
    return Opacity(opacity: opacity, child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.withOpacity(0.12), borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c.withOpacity(0.6), width: 0.5)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) Icon(icon, size: 9, color: c),
        if (icon != null) const SizedBox(width: 4),
        Text(txt, style: TextStyle(fontSize: 9, color: c,
          fontWeight: FontWeight.w700, letterSpacing: 0.8)),
      ])));
  }

  // ── LEFT PANEL (smaller arm/disarm) ─────────────────────────
  Widget _leftPanel(double h) {
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        // smaller arm/disarm row
        Row(children: [
          Expanded(child: _smallBtn('ARM', kAccent,
            Icons.play_arrow_rounded, () => _pub('arm'))),
          const SizedBox(width: 6),
          Expanded(child: _smallBtn('DISARM', kRed,
            Icons.stop_rounded, () => _pub('disarm'))),
        ]),
        Column(children: [
          _label('THROTTLE'),
          const SizedBox(height: 4),
          Container(width: 20, height: 50,
            margin: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: kBorder, borderRadius: BorderRadius.circular(3)),
            child: Align(alignment: Alignment.bottomCenter,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 50 * ((_t.thr - 1000) / 600).clamp(0, 1),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [kAccent, Color(0xFF00CC66)],
                    begin: Alignment.bottomCenter, end: Alignment.topCenter),
                  borderRadius: BorderRadius.circular(3))))),
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _sqBtn(Icons.keyboard_arrow_up_rounded, kAccent, () => _pub('up')),
            const SizedBox(width: 6),
            _sqBtn(Icons.keyboard_arrow_down_rounded, kRed, () => _pub('down')),
          ]),
        ]),
        Column(children: [
          _label('YAW'),
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _sqBtn(Icons.rotate_left, kAmber, () => _pub('yaw_left')),
            const SizedBox(width: 6),
            _sqBtn(Icons.rotate_right, kAmber, () => _pub('yaw_right')),
          ]),
        ]),
      ]),
    );
  }

  Widget _centerTelem(double w, double h) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      child: Column(mainAxisAlignment: MainAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _tTile('ROLL', '${_t.roll.toStringAsFixed(1)}°'),
          _tTile('PITCH', '${_t.pitch.toStringAsFixed(1)}°'),
          _tTile('ALT', '${_t.alt}cm'),
          _tTile('HDG', '${_t.hdg}°'),
        ]),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _tTile('V-SPD', '${_t.vs}cm/s'),
          _tTile('RSSI', '${_t.rssi}'),
          _tTile('AMP', '${_t.amp.toStringAsFixed(1)}A'),
          _tTile('SPD', '${_t.gpsSpd}cm/s'),
        ]),
      ]),
    );
  }

  Widget _tTile(String label, String val) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: kCard, borderRadius: BorderRadius.circular(6),
        border: Border.all(color: kBorder.withOpacity(0.6), width: 0.5)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(fontSize: 7, color: kSub,
          fontWeight: FontWeight.w700, letterSpacing: 1.5)),
        const SizedBox(height: 2),
        Text(val, style: const TextStyle(fontSize: 14, color: kText,
          fontWeight: FontWeight.w800)),
      ]),
    );
  }

  Widget _rightPanel(double h) {
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _label('DIRECTION'),
        _buildJoystick(),
        GestureDetector(
          onTap: () => _pub('center'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            decoration: BoxDecoration(
              color: kBlue.withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: kBlue.withOpacity(0.6), width: 0.8)),
            child: const Text('CENTER', style: TextStyle(color: kBlue,
              fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 2)))),
      ]),
    );
  }

  Widget _buildJoystick() {
    const jSize = 110.0;
    const knob = 34.0;
    const maxD = (jSize - knob) / 2;
    return GestureDetector(
      onPanStart: (_) => setState(() => _joyActive = true),
      onPanUpdate: (d) {
        var np = _joy + d.delta;
        final dist = np.distance;
        if (dist > maxD) np = np / dist * maxD;
        setState(() => _joy = np);
        final dx = _joy.dx / maxD;
        final dy = _joy.dy / maxD;
        if (dy < -0.4) _pub('forward');
        else if (dy > 0.4) _pub('back');
        else if (dx < -0.4) _pub('left');
        else if (dx > 0.4) _pub('right');
      },
      onPanEnd: (_) {
        setState(() { _joy = Offset.zero; _joyActive = false; });
        _pub('center');
      },
      child: Container(
        width: jSize, height: jSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle, color: kCard,
          border: Border.all(color: _joyActive ? kAccent : kBorder,
            width: _joyActive ? 1.5 : 1),
          boxShadow: _joyActive ? [BoxShadow(
            color: kAccent.withOpacity(0.2), blurRadius: 20, spreadRadius: 4)]
            : null),
        child: Stack(alignment: Alignment.center, children: [
          Container(width: jSize, height: 0.5, color: kBorder.withOpacity(0.4)),
          Container(width: 0.5, height: jSize, color: kBorder.withOpacity(0.4)),
          const Positioned(top: 6, child: Text('FWD', style: TextStyle(
            fontSize: 7, color: kSub, letterSpacing: 1, fontWeight: FontWeight.w700))),
          const Positioned(bottom: 6, child: Text('BACK', style: TextStyle(
            fontSize: 7, color: kSub, letterSpacing: 1, fontWeight: FontWeight.w700))),
          const Positioned(left: 5, child: Text('L', style: TextStyle(
            fontSize: 7, color: kSub, fontWeight: FontWeight.w700))),
          const Positioned(right: 5, child: Text('R', style: TextStyle(
            fontSize: 7, color: kSub, fontWeight: FontWeight.w700))),
          Transform.translate(offset: _joy, child: Container(
            width: knob, height: knob,
            decoration: BoxDecoration(
              shape: BoxShape.circle, color: kAccentDim,
              border: Border.all(color: kAccent, width: 2),
              boxShadow: [BoxShadow(
                color: kAccent.withOpacity(_joyActive ? 0.5 : 0.2),
                blurRadius: _joyActive ? 16 : 8,
                spreadRadius: _joyActive ? 3 : 1)]),
            child: const Icon(Icons.control_camera, color: kAccent, size: 18))),
        ]),
      ),
    );
  }

  Widget _failsafeBanner() {
    return AnimatedBuilder(animation: _blink, builder: (_, __) => Opacity(
      opacity: _blink.value,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: kAmber.withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: kAmber, width: 1)),
        child: const Center(child: Text('⚠  FAILSAFE ACTIVE',
          style: TextStyle(color: kAmber, fontSize: 11,
            fontWeight: FontWeight.w900, letterSpacing: 3))))));
  }

  // smaller arm/disarm button
  Widget _smallBtn(String label, Color c, IconData icon, VoidCallback onTap) {
    return GestureDetector(onTap: onTap, child: Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        color: c.withOpacity(0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.withOpacity(0.7), width: 1)),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, color: c, size: 14),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(color: c, fontSize: 9,
          fontWeight: FontWeight.w900, letterSpacing: 1)),
      ])));
  }

  Widget _sqBtn(IconData icon, Color c, VoidCallback onTap) {
    return GestureDetector(onTap: onTap, child: Container(
      width: 44, height: 44,
      decoration: BoxDecoration(
        color: c.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.withOpacity(0.6), width: 1)),
      child: Icon(icon, color: c, size: 22)));
  }

  Widget _label(String txt) {
    return Text(txt, style: const TextStyle(fontSize: 8, color: kSub,
      fontWeight: FontWeight.w700, letterSpacing: 2));
  }
}

// ================================================================
// SETTINGS PANEL CONTENT
// ================================================================
class _SettingsPanel extends StatelessWidget {
  final VoidCallback onLogout, onAdmin, onCommandLogs;
  const _SettingsPanel({
    required this.onLogout, required this.onAdmin, required this.onCommandLogs});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const Icon(Icons.settings, color: kText, size: 18),
          const SizedBox(width: 8),
          const Text('SETTINGS', style: TextStyle(
            color: kText, fontSize: 15,
            fontWeight: FontWeight.w900, letterSpacing: 1)),
          const Spacer(),
          GestureDetector(
            onTap: () => Navigator.pop(context),
            child: const Icon(Icons.close, color: kSub, size: 20)),
        ]),
        const SizedBox(height: 4),
        Text(AuthService.currentUser?['name'] ?? 'User',
          style: const TextStyle(color: kText, fontSize: 13,
            fontWeight: FontWeight.w700)),
        Text(AuthService.currentUser?['email'] ?? '',
          style: const TextStyle(color: kSub, fontSize: 11)),
        const SizedBox(height: 16),

        _tile(Icons.list_alt, 'COMMAND LOGS', kBlue, onCommandLogs),
        if (AuthService.isAdmin)
          _tile(Icons.admin_panel_settings, 'ADMIN PANEL', kAccent, onAdmin),
        _tile(Icons.logout, 'LOGOUT', kRed, onLogout),
      ]),
    );
  }

  Widget _tile(IconData icon, String label, Color c, VoidCallback onTap) {
    return GestureDetector(onTap: onTap, child: Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
      decoration: BoxDecoration(
        color: c.withOpacity(0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withOpacity(0.4))),
      child: Row(children: [
        Icon(icon, color: c, size: 18),
        const SizedBox(width: 12),
        Text(label, style: TextStyle(color: c, fontSize: 12,
          fontWeight: FontWeight.w800, letterSpacing: 1)),
      ])));
  }
}

// ================================================================
// COMMAND LOGS PAGE (reads Django logs API — like the website)
// ================================================================
class CommandLogsPage extends StatefulWidget {
  const CommandLogsPage({super.key});
  @override
  State<CommandLogsPage> createState() => _CommandLogsPageState();
}

class _CommandLogsPageState extends State<CommandLogsPage> {
  List<dynamic> _logs = [];
  bool _loading = true;
  Timer? _live;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    _load();
  }

  @override
  void dispose() { _live?.cancel(); super.dispose(); }

  Future<void> _load() async {
    try {
      final r = await http.get(Uri.parse('$kLogsApi/list/?limit=200&hours=24'));
      final d = json.decode(r.body);
      if (d['ok'] == true) setState(() { _logs = d['logs']; _loading = false; });
      else setState(() => _loading = false);
    } catch (_) { setState(() => _loading = false); }
  }

  void _toggleLive() {
    if (_live != null) { _live!.cancel(); setState(() => _live = null); }
    else { setState(() => _live = Timer.periodic(
      const Duration(seconds: 3), (_) => _load())); }
  }

  Color _evColor(String ev, String cat) {
    if (ev.contains('rtl') || ev.contains('failsafe') ||
        ev.contains('rejected') || ev.contains('land')) return kRed;
    if (ev.contains('arm') || ev == 'drone_online') return kAccent;
    if (ev.contains('mode') || ev.contains('loiter')) return kBlue;
    if (cat == 'status') return kAmber;
    return kText;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kCard, elevation: 0,
        iconTheme: const IconThemeData(color: kText),
        title: const Text('COMMAND LOGS', style: TextStyle(
          color: kText, fontSize: 15, fontWeight: FontWeight.w900)),
        actions: [
          IconButton(icon: Icon(_live != null ? Icons.pause : Icons.play_arrow,
            color: kAccent), onPressed: _toggleLive),
          IconButton(icon: const Icon(Icons.refresh, color: kBlue),
            onPressed: _load),
        ],
      ),
      body: _loading
        ? const Center(child: CircularProgressIndicator(color: kAccent))
        : _logs.isEmpty
          ? const Center(child: Text('No logs', style: TextStyle(color: kSub)))
          : ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: _logs.length,
              itemBuilder: (_, i) {
                final x = _logs[i];
                final ev = (x['event'] ?? '').toString();
                final cat = (x['category'] ?? '').toString();
                final time = DateTime.tryParse(x['time'] ?? '');
                final ts = time != null
                  ? '${time.hour.toString().padLeft(2,'0')}:${time.minute.toString().padLeft(2,'0')}:${time.second.toString().padLeft(2,'0')}'
                  : '';
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: kCard, borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: kBorder)),
                  child: Row(children: [
                    Text(ts, style: const TextStyle(
                      color: kSub, fontSize: 10, fontFamily: 'monospace')),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _evColor(ev, cat).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(4)),
                      child: Text(ev, style: TextStyle(
                        color: _evColor(ev, cat), fontSize: 10,
                        fontWeight: FontWeight.w800))),
                    const SizedBox(width: 8),
                    Expanded(child: Text(x['detail'] ?? '',
                      style: const TextStyle(color: kText, fontSize: 11),
                      overflow: TextOverflow.ellipsis)),
                    if (x['mode'] != null && x['mode'] != '')
                      Text(x['mode'], style: const TextStyle(
                        color: kBlue, fontSize: 9, fontWeight: FontWeight.w700)),
                  ]),
                );
              },
            ),
    );
  }
}

// ================================================================
// FULL SCREEN MAP
// ================================================================
class FullMapPage extends StatelessWidget {
  final double lat, lon;
  final int hdg, homeDist, sats;
  final List<LatLng> trail;
  const FullMapPage({super.key, required this.lat, required this.lon,
    required this.hdg, required this.trail,
    required this.homeDist, required this.sats});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Stack(children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(
            target: LatLng(lat, lon), zoom: 18),
          mapType: MapType.hybrid,
          markers: {
            if (lat != 0) Marker(
              markerId: const MarkerId('drone'),
              position: LatLng(lat, lon),
              rotation: hdg.toDouble(), flat: true,
              anchor: const Offset(0.5, 0.5),
              icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueGreen)),
          },
          polylines: {
            if (trail.length >= 2) Polyline(
              polylineId: const PolylineId('trail'),
              points: trail, color: kAccent, width: 4),
          },
        ),
        Positioned(top: 40, left: 12, child: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: kCard, borderRadius: BorderRadius.circular(8),
              border: Border.all(color: kBorder)),
            child: const Icon(Icons.close, color: kText)))),
        Positioned(top: 40, right: 12, child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: kCard, borderRadius: BorderRadius.circular(8),
            border: Border.all(color: kBorder)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('HOME DIST: ${homeDist}m', style: const TextStyle(
              color: kText, fontSize: 12, fontWeight: FontWeight.w700)),
            Text('SATS: $sats', style: const TextStyle(
              color: kText, fontSize: 12, fontWeight: FontWeight.w700)),
            Text('HDG: $hdg°', style: const TextStyle(
              color: kText, fontSize: 12, fontWeight: FontWeight.w700)),
          ]))),
      ]),
    );
  }
}