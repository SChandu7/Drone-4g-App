// ================================================================
// login_screen.dart - Login + Register, FPV dark theme
// ================================================================
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'auth_service.dart';
import 'main.dart';

const kBg = Color(0xFF080A0D);
const kCard = Color(0xFF111318);
const kBorder = Color(0xFF21262D);
const kAccent = Color(0xFF00FF88);
const kRed = Color(0xFFFF3B3B);
const kText = Color(0xFFE6EDF3);
const kSub = Color(0xFF8B949E);

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _isLogin = true;
  bool _loading = false;
  String _msg = '';
  bool _msgError = false;

  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  Future<(double, double)> _getLocation() async {
    try {
      bool service = await Geolocator.isLocationServiceEnabled();
      if (!service) return (0.0, 0.0);
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return (0.0, 0.0);
      }
      final pos = await Geolocator.getCurrentPosition();
      return (pos.latitude, pos.longitude);
    } catch (_) {
      return (0.0, 0.0);
    }
  }

  Future<void> _submit() async {
    setState(() { _loading = true; _msg = ''; });

    if (_isLogin) {
      final (lat, lon) = await _getLocation();
      final res = await AuthService.login(
        _email.text.trim(), _pass.text, lat, lon);
      setState(() => _loading = false);
      if (res['ok'] == true) {
        if (!mounted) return;
        Navigator.pushReplacement(context,
          MaterialPageRoute(builder: (_) => const DroneScreen()));
      } else {
        setState(() { _msg = res['error'] ?? 'Login failed'; _msgError = true; });
      }
    } else {
      final res = await AuthService.register(
        _name.text.trim(), _email.text.trim(), _pass.text);
      setState(() => _loading = false);
      if (res['ok'] == true) {
        setState(() {
          _msg = res['message'] ?? 'Registered! Waiting for approval.';
          _msgError = false;
          _isLogin = true;
        });
      } else {
        setState(() { _msg = res['error'] ?? 'Register failed'; _msgError = true; });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Logo
              Container(
                width: 70, height: 70,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: kAccent.withOpacity(0.1),
                  border: Border.all(color: kAccent, width: 2),
                ),
                child: const Icon(Icons.flight, color: kAccent, size: 34),
              ),
              const SizedBox(height: 16),
              const Text('DRONE 4G GCS',
                style: TextStyle(
                  color: kAccent, fontSize: 22,
                  fontWeight: FontWeight.w900, letterSpacing: 4)),
              const SizedBox(height: 4),
              Text(_isLogin ? 'SECURE LOGIN' : 'REQUEST ACCESS',
                style: const TextStyle(
                  color: kSub, fontSize: 11,
                  fontWeight: FontWeight.w600, letterSpacing: 2)),
              const SizedBox(height: 32),

              // Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: kCard,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: kBorder),
                ),
                child: Column(children: [
                  if (!_isLogin) ...[
                    _field(_name, 'Full Name', Icons.person_outline),
                    const SizedBox(height: 14),
                  ],
                  _field(_email, 'Email', Icons.email_outlined,
                    keyboard: TextInputType.emailAddress),
                  const SizedBox(height: 14),
                  _field(_pass, 'Password', Icons.lock_outline, obscure: true),
                  const SizedBox(height: 20),

                  // Message
                  if (_msg.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: (_msgError ? kRed : kAccent).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: (_msgError ? kRed : kAccent).withOpacity(0.5)),
                      ),
                      child: Text(_msg,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _msgError ? kRed : kAccent,
                          fontSize: 12, fontWeight: FontWeight.w600)),
                    ),

                  // Submit
                  SizedBox(
                    width: double.infinity, height: 48,
                    child: ElevatedButton(
                      onPressed: _loading ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kAccent,
                        foregroundColor: kBg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      ),
                      child: _loading
                        ? const SizedBox(width: 20, height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2, color: kBg))
                        : Text(_isLogin ? 'LOGIN' : 'REGISTER',
                            style: const TextStyle(
                              fontWeight: FontWeight.w900, letterSpacing: 2)),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 18),

              // Toggle
              TextButton(
                onPressed: () => setState(() {
                  _isLogin = !_isLogin; _msg = '';
                }),
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(fontSize: 13, color: kSub),
                    children: [
                      TextSpan(text: _isLogin
                        ? "New user?  " : "Have an account?  "),
                      TextSpan(
                        text: _isLogin ? "Request Access" : "Login",
                        style: const TextStyle(
                          color: kAccent, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String hint, IconData icon,
      {bool obscure = false, TextInputType? keyboard}) {
    return TextField(
      controller: c,
      obscureText: obscure,
      keyboardType: keyboard,
      style: const TextStyle(color: kText),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: kSub),
        prefixIcon: Icon(icon, color: kSub, size: 20),
        filled: true,
        fillColor: kBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: kBorder)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: kBorder)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: kAccent)),
      ),
    );
  }
}
