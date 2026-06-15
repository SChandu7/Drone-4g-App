// ================================================================
// admin_panel.dart - Admin panel (users, pending, active, block)
// ================================================================
import 'package:flutter/material.dart';
import 'auth_service.dart';

const kBg = Color(0xFF080A0D);
const kCard = Color(0xFF111318);
const kBorder = Color(0xFF21262D);
const kAccent = Color(0xFF00FF88);
const kRed = Color(0xFFFF3B3B);
const kAmber = Color(0xFFFFB800);
const kBlue = Color(0xFF58A6FF);
const kText = Color(0xFFE6EDF3);
const kSub = Color(0xFF8B949E);

class AdminPanel extends StatefulWidget {
  const AdminPanel({super.key});
  @override
  State<AdminPanel> createState() => _AdminPanelState();
}

class _AdminPanelState extends State<AdminPanel>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  List<dynamic> _users = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final users = await AuthService.adminListUsers();
    setState(() { _users = users; _loading = false; });
  }

  Future<void> _action(int id, String action) async {
    final ok = await AuthService.adminAction(id, action);
    if (ok) {
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$action successful',
            style: const TextStyle(color: kBg)),
          backgroundColor: kAccent,
          duration: const Duration(seconds: 1)));
      }
    }
  }

  List<dynamic> get _pending =>
      _users.where((u) => u['status'] == 'pending').toList();
  List<dynamic> get _active =>
      _users.where((u) => u['online'] == true).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kCard,
        elevation: 0,
        title: const Text('ADMIN PANEL',
          style: TextStyle(
            color: kAccent, fontSize: 15,
            fontWeight: FontWeight.w900, letterSpacing: 2)),
        iconTheme: const IconThemeData(color: kText),
        actions: [
          IconButton(icon: const Icon(Icons.refresh, color: kAccent),
            onPressed: _load),
        ],
        bottom: TabBar(
          controller: _tab,
          labelColor: kAccent,
          unselectedLabelColor: kSub,
          indicatorColor: kAccent,
          labelStyle: const TextStyle(
            fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1),
          tabs: [
            Tab(text: 'ALL (${_users.length})'),
            Tab(text: 'PENDING (${_pending.length})'),
            Tab(text: 'ACTIVE (${_active.length})'),
          ],
        ),
      ),
      body: _loading
        ? const Center(child: CircularProgressIndicator(color: kAccent))
        : TabBarView(
            controller: _tab,
            children: [
              _userList(_users),
              _userList(_pending),
              _userList(_active),
            ],
          ),
    );
  }

  Widget _userList(List<dynamic> list) {
    if (list.isEmpty) {
      return const Center(child: Text('No users',
        style: TextStyle(color: kSub)));
    }
    return RefreshIndicator(
      onRefresh: _load,
      color: kAccent,
      backgroundColor: kCard,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: list.length,
        itemBuilder: (_, i) => _userCard(list[i]),
      ),
    );
  }

  Widget _userCard(Map<String, dynamic> u) {
    final status = u['status'];
    final online = u['online'] == true;
    final isAdmin = u['is_admin'] == true;
    Color sColor = status == 'approved' ? kAccent
        : status == 'pending' ? kAmber : kRed;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            // Online dot
            Container(width: 8, height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: online ? kAccent : kSub)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Text(u['name'] ?? '',
                      style: const TextStyle(
                        color: kText, fontSize: 14,
                        fontWeight: FontWeight.w700)),
                    if (isAdmin) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: kBlue.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4)),
                        child: const Text('ADMIN',
                          style: TextStyle(color: kBlue, fontSize: 8,
                            fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ]),
                  Text(u['email'] ?? '',
                    style: const TextStyle(color: kSub, fontSize: 11)),
                ]),
            ),
            // Status badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: sColor.withOpacity(0.15),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: sColor.withOpacity(0.5))),
              child: Text(status.toUpperCase(),
                style: TextStyle(color: sColor, fontSize: 9,
                  fontWeight: FontWeight.w900)),
            ),
          ]),

          // Details
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 4, children: [
            _detail('IP', u['ip'] ?? '-'),
            _detail('LAT', (u['lat'] ?? 0).toStringAsFixed(4)),
            _detail('LON', (u['lon'] ?? 0).toStringAsFixed(4)),
            _detail('ONLINE', online ? 'YES' : 'NO'),
          ]),

          // Map link if has location
          if ((u['lat'] ?? 0) != 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Location: ${u['lat'].toStringAsFixed(5)}, ${u['lon'].toStringAsFixed(5)}',
                style: const TextStyle(color: kBlue, fontSize: 10)),
            ),

          // Actions
          if (!isAdmin) ...[
            const SizedBox(height: 12),
            Row(children: [
              if (status == 'pending')
                _btn('APPROVE', kAccent,
                  () => _action(u['id'], 'approve')),
              if (status == 'approved')
                _btn('BLOCK', kRed,
                  () => _action(u['id'], 'block')),
              if (status == 'blocked')
                _btn('UNBLOCK', kAccent,
                  () => _action(u['id'], 'unblock')),
              const SizedBox(width: 8),
              _btn('DELETE', kSub,
                () => _action(u['id'], 'delete')),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _detail(String k, String v) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text('$k ', style: const TextStyle(
        color: kSub, fontSize: 9, fontWeight: FontWeight.w700)),
      Text(v, style: const TextStyle(
        color: kText, fontSize: 10, fontWeight: FontWeight.w600)),
    ]);
  }

  Widget _btn(String label, Color c, VoidCallback onTap) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: c.withOpacity(0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.withOpacity(0.5))),
            child: Center(child: Text(label,
              style: TextStyle(color: c, fontSize: 10,
                fontWeight: FontWeight.w900, letterSpacing: 1))),
          ),
        ),
      ),
    );
  }
}
