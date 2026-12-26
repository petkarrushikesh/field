import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const FieldVisitsApp());

enum SyncState { pending, synced, failed }

class Visit {
  const Visit({
    required this.id,
    required this.shop,
    required this.outcome,
    required this.note,
    required this.createdAt,
    this.syncState = SyncState.pending,
  });

  final String id;
  final String shop;
  final String outcome;
  final String note;
  final DateTime createdAt;
  final SyncState syncState;

  Visit withSyncState(SyncState state) => Visit(
    id: id,
    shop: shop,
    outcome: outcome,
    note: note,
    createdAt: createdAt,
    syncState: state,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'shop': shop,
    'outcome': outcome,
    'note': note,
    'createdAt': createdAt.toIso8601String(),
    'syncState': syncState.name,
  };

  factory Visit.fromJson(Map<String, dynamic> json) => Visit(
    id: json['id'] as String,
    shop: json['shop'] as String,
    outcome: json['outcome'] as String,
    note: json['note'] as String? ?? '',
    createdAt: DateTime.parse(json['createdAt'] as String),
    syncState: SyncState.values.firstWhere(
      (state) => state.name == json['syncState'],
      orElse: () => SyncState.pending,
    ),
  );
}

/// A local stand-in for a server. Set [online] to false to exercise retries.
class FakeVisitEndpoint {
  bool online;
  final Set<String> receivedIds = {};

  FakeVisitEndpoint({this.online = true});

  Future<void> send(Visit visit) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!online) throw const FakeNetworkException();
    // IDs make retries safe: sending the same visit twice is idempotent.
    receivedIds.add(visit.id);
  }
}

class FakeNetworkException implements Exception {
  const FakeNetworkException();
}

class VisitStore {
  static const _key = 'field_visits_v1';

  Future<List<Visit>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((item) => Visit.fromJson(item as Map<String, dynamic>))
          .toList();
    } on FormatException {
      return [];
    }
  }

  Future<void> save(List<Visit> visits) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(visits.map((visit) => visit.toJson()).toList()),
    );
  }
}

class FieldVisitsApp extends StatelessWidget {
  const FieldVisitsApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Field Notes',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff176b57),
        surface: const Color(0xfff7f8f5),
      ),
      scaffoldBackgroundColor: const Color(0xfff7f8f5),
      useMaterial3: true,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    home: const VisitsHome(),
  );
}

class VisitsHome extends StatefulWidget {
  const VisitsHome({super.key});

  @override
  State<VisitsHome> createState() => _VisitsHomeState();
}

class _VisitsHomeState extends State<VisitsHome> {
  final _store = VisitStore();
  final _endpoint = FakeVisitEndpoint();
  List<Visit> _visits = [];
  bool _loading = true;
  bool _syncing = false;
  String? _loadError;

  List<Visit> get _todayVisits {
    final now = DateTime.now();
    return _visits
        .where(
          (visit) =>
              visit.createdAt.year == now.year &&
              visit.createdAt.month == now.month &&
              visit.createdAt.day == now.day,
        )
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  int get _pendingCount =>
      _visits.where((visit) => visit.syncState != SyncState.synced).length;

  @override
  void initState() {
    super.initState();
    _loadVisits();
  }

  Future<void> _loadVisits() async {
    try {
      final loaded = await _store.load();
      if (!mounted) return;
      setState(() {
        _visits = loaded;
        _loading = false;
        _loadError = null;
      });
      await _syncPending();
    } catch (_) {
      if (mounted)
        setState(() {
          _loading = false;
          _loadError = 'Could not load visits from this device.';
        });
    }
  }

  Future<void> _addVisit(String shop, String outcome, String note) async {
    final visit = Visit(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      shop: shop,
      outcome: outcome,
      note: note,
      createdAt: DateTime.now(),
    );
    final updated = [visit, ..._visits];
    // Persist first. A failed sync must never prevent a visit being recorded.
    await _store.save(updated);
    if (!mounted) return;
    setState(() => _visits = updated);
    await _syncPending();
  }

  Future<void> _setOnline(bool value) async {
    setState(() => _endpoint.online = value);
    if (value) await _syncPending();
  }

  Future<void> _syncPending() async {
    if (_syncing || !_endpoint.online) return;
    _syncing = true;
    try {
      for (var i = 0; i < _visits.length; i++) {
        final visit = _visits[i];
        if (visit.syncState == SyncState.synced) continue;
        try {
          await _endpoint.send(visit);
          _visits[i] = visit.withSyncState(SyncState.synced);
        } catch (_) {
          _visits[i] = visit.withSyncState(SyncState.failed);
        }
        await _store.save(_visits);
        if (mounted) setState(() {});
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _openForm() async {
    final data = await Navigator.of(context).push<VisitDraft>(
      MaterialPageRoute(builder: (_) => const VisitFormScreen()),
    );
    if (data != null) await _addVisit(data.shop, data.outcome, data.note);
  }

  @override
  Widget build(BuildContext context) {
    final today = _todayVisits;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Field Notes',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: _endpoint.online ? 'Switch to offline' : 'Switch online',
            onPressed: () => _setOnline(!_endpoint.online),
            icon: Icon(_endpoint.online ? Icons.wifi : Icons.wifi_off),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
          ? _ErrorState(message: _loadError!, onRetry: _loadVisits)
          : RefreshIndicator(
              onRefresh: _loadVisits,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
                children: [
                  _HeaderCard(
                    count: today.length,
                    online: _endpoint.online,
                    pending: _pendingCount,
                    onRetry: _syncPending,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          "Today's visits",
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        '${today.length} logged',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (today.isEmpty)
                    const _EmptyState()
                  else
                    ...today.map((visit) => _VisitCard(visit: visit)),
                ],
              ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _openForm,
        icon: const Icon(Icons.add),
        label: const Text('Log a visit'),
      ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.count,
    required this.online,
    required this.pending,
    required this.onRetry,
  });

  final int count;
  final bool online;
  final int pending;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xffe4f1e8),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ON THE GROUND',
          style: TextStyle(
            letterSpacing: 1.4,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Colors.green.shade900,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '$count ${count == 1 ? 'shop' : 'shops'} visited today',
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Icon(
              online ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
              size: 18,
              color: online ? Colors.green.shade800 : Colors.orange.shade900,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                online
                    ? (pending == 0
                          ? 'All visits are up to date'
                          : '$pending waiting to sync')
                    : '$pending saved on this device',
              ),
            ),
            if (pending > 0 && online)
              TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ],
    ),
  );
}

class _VisitCard extends StatelessWidget {
  const _VisitCard({required this.visit});
  final Visit visit;

  @override
  Widget build(BuildContext context) {
    final synced = visit.syncState == SyncState.synced;
    final failed = visit.syncState == SyncState.failed;
    final color = synced
        ? Colors.green.shade800
        : (failed ? Colors.red.shade700 : Colors.orange.shade900);
    final label = synced
        ? 'Synced'
        : (failed ? 'Retry needed' : 'Waiting to sync');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    visit.shop,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  _timeLabel(visit.createdAt),
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(visit.outcome, style: TextStyle(color: Colors.grey.shade700)),
            if (visit.note.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(visit.note, style: const TextStyle(height: 1.35)),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  synced ? Icons.check_circle : Icons.schedule,
                  size: 15,
                  color: color,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _timeLabel(DateTime date) {
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  return '$hour:${date.minute.toString().padLeft(2, '0')} ${date.hour < 12 ? 'AM' : 'PM'}';
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 24),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      children: [
        Icon(Icons.storefront_outlined, size: 38, color: Colors.green.shade700),
        const SizedBox(height: 12),
        const Text(
          'No visits yet',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        const SizedBox(height: 6),
        Text(
          'Log your first shop visit and it will be saved here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey.shade600),
        ),
      ],
    ),
  );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 40),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

class VisitDraft {
  const VisitDraft(this.shop, this.outcome, this.note);
  final String shop;
  final String outcome;
  final String note;
}

class VisitFormScreen extends StatefulWidget {
  const VisitFormScreen({super.key});
  @override
  State<VisitFormScreen> createState() => _VisitFormScreenState();
}

class _VisitFormScreenState extends State<VisitFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _shop = TextEditingController();
  final _note = TextEditingController();
  String? _outcome;

  @override
  void dispose() {
    _shop.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      VisitDraft(_shop.text.trim(), _outcome!, _note.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Log a visit')),
    body: SafeArea(
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Capture the details',
              style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              'Your visit is saved on this phone first.',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            const SizedBox(height: 26),
            const Text('SHOP NAME', style: _FieldLabel.style),
            const SizedBox(height: 8),
            TextFormField(
              controller: _shop,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                hintText: 'e.g. Green Leaf Market',
                prefixIcon: Icon(Icons.storefront_outlined),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a shop name'
                  : null,
            ),
            const SizedBox(height: 20),
            const Text('OUTCOME', style: _FieldLabel.style),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _outcome,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.assignment_turned_in_outlined),
                hintText: 'Choose an outcome',
              ),
              items:
                  const [
                        'Order placed',
                        'Follow-up needed',
                        'No order today',
                        'Shop closed',
                      ]
                      .map(
                        (item) =>
                            DropdownMenuItem(value: item, child: Text(item)),
                      )
                      .toList(),
              onChanged: (value) => setState(() => _outcome = value),
              validator: (value) => value == null ? 'Choose an outcome' : null,
            ),
            const SizedBox(height: 20),
            const Text('NOTE (OPTIONAL)', style: _FieldLabel.style),
            const SizedBox(height: 8),
            TextFormField(
              controller: _note,
              minLines: 3,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'Anything to remember for next time?',
              ),
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save_outlined),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('Save visit'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _FieldLabel {
  static const style = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w800,
    letterSpacing: 1.1,
    color: Color(0xff52615a),
  );
}
