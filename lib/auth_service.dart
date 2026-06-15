// ================================================================
// auth_service.dart - handles all Django auth API calls
// ================================================================
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AuthService {
  static const String base = 'https://api.chandus7.in/api/drone4g';

  static String? token;
  static Map<String, dynamic>? currentUser;

  static bool get isAdmin => currentUser?['is_admin'] == true;

  // ── REGISTER ──────────────────────────────────────────────
  static Future<Map<String, dynamic>> register(
    String name,
    String email,
    String password,
  ) async {
    try {
      final r = await http.post(
        Uri.parse('$base/auth/register/'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'name': name, 'email': email, 'password': password}),
      );
      return json.decode(r.body);
    } catch (e) {
      return {'ok': false, 'error': 'Network error'};
    }
  }

  // ── LOGIN ─────────────────────────────────────────────────
  static Future<Map<String, dynamic>> login(
    String email,
    String password,
    double lat,
    double lon,
  ) async {
    try {
      final r = await http.post(
        Uri.parse('$base/auth/login/'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'email': email,
          'password': password,
          'lat': lat,
          'lon': lon,
        }),
      );
      final data = json.decode(r.body);
      if (data['ok'] == true) {
        token = data['token'];
        currentUser = data['user'];
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('token', token!);
        await prefs.setString('user', json.encode(currentUser));
      }
      return data;
    } catch (e) {
      return {'ok': false, 'error': 'Network error'};
    }
  }

  // ── HEARTBEAT ─────────────────────────────────────────────
  static Future<Map<String, dynamic>> heartbeat(double lat, double lon) async {
    if (token == null) return {'ok': false};
    try {
      final r = await http.post(
        Uri.parse('$base/auth/heartbeat/'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode({'lat': lat, 'lon': lon}),
      );
      return json.decode(r.body);
    } catch (e) {
      return {'ok': false};
    }
  }

  static Future<bool> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final t = prefs.getString('token');
    final u = prefs.getString('user');
    if (t != null && u != null) {
      token = t;
      currentUser = json.decode(u);
      return true;
    }
    return false;
  }

  // ── LOGOUT ────────────────────────────────────────────────
  static Future<void> logout() async {
    if (token == null) return;
    try {
      await http.post(
        Uri.parse('$base/auth/logout/'),
        headers: {'Authorization': 'Bearer $token'},
      );
    } catch (_) {}
    token = null;
    currentUser = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    await prefs.remove('user');
  }

  // ── ADMIN: list users ─────────────────────────────────────
  static Future<List<dynamic>> adminListUsers() async {
    if (token == null) return [];
    try {
      final r = await http.get(
        Uri.parse('$base/admin/users/'),
        headers: {'Authorization': 'Bearer $token'},
      );
      final data = json.decode(r.body);
      if (data['ok'] == true) return data['users'];
    } catch (_) {}
    return [];
  }

  // ── ADMIN: action ─────────────────────────────────────────
  static Future<bool> adminAction(int userId, String action) async {
    if (token == null) return false;
    try {
      final r = await http.post(
        Uri.parse('$base/admin/action/'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode({'user_id': userId, 'action': action}),
      );
      final data = json.decode(r.body);
      return data['ok'] == true;
    } catch (_) {
      return false;
    }
  }
}
