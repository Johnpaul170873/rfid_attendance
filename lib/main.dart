import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';

void main() => runApp(const RfidApp());

class RfidApp extends StatelessWidget {
  const RfidApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
    home: const HomePage(),
  );
}

class AttendanceRecord {
  final String uid, name, timestamp;
  AttendanceRecord({
    required this.uid,
    required this.name,
    required this.timestamp,
  });

  Map<String, dynamic> toMap() => {
    'uid': uid,
    'name': name,
    'timestamp': timestamp,
  };
  factory AttendanceRecord.fromMap(Map<String, dynamic> m) => AttendanceRecord(
    uid: m['uid'],
    name: m['name'],
    timestamp: m['timestamp'],
  );
}

class LocalStorage {
  static const _recKey = 'records';
  static const _stuKey = 'students';
  static const _ipKey = 'ip_addr';

  static Future<List<AttendanceRecord>> getRecords() async {
    final p = await SharedPreferences.getInstance();
    return (p.getStringList(_recKey) ?? [])
        .map((e) => AttendanceRecord.fromMap(jsonDecode(e)))
        .toList();
  }

  static Future<void> addRecord(AttendanceRecord r) async {
    final p = await SharedPreferences.getInstance();
    final list = p.getStringList(_recKey) ?? [];
    list.insert(0, jsonEncode(r.toMap()));
    await p.setStringList(_recKey, list);
  }

  static Future<Map<String, String>> getStudents() async {
    final p = await SharedPreferences.getInstance();
    return Map<String, String>.from(jsonDecode(p.getString(_stuKey) ?? '{}'));
  }

  static Future<void> saveStudent(String uid, String name) async {
    final p = await SharedPreferences.getInstance();
    final s = await getStudents();
    s[uid] = name;
    await p.setString(_stuKey, jsonEncode(s));
  }

  static Future<void> deleteStudent(String uid) async {
    final p = await SharedPreferences.getInstance();
    final s = await getStudents();
    s.remove(uid);
    await p.setString(_stuKey, jsonEncode(s));
  }

  static Future<void> saveIP(String ip) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_ipKey, ip);
  }

  static Future<String> getIP() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_ipKey) ?? '';
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<AttendanceRecord> _records = [];
  Map<String, String> _students = {};
  String _ip = '', _status = 'Disconnected';
  bool _connected = false;
  Timer? _pollTimer;
  final _ipCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initData();
  }

  void _initData() async {
    _ip = await LocalStorage.getIP();
    _ipCtrl.text = _ip;
    _students = await LocalStorage.getStudents();
    _records = await LocalStorage.getRecords();
    setState(() {});
    if (_ip.isNotEmpty) _startPolling();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_ip.isEmpty) {
        setState(() {
          _status = 'No IP Saved';
          _connected = false;
        });
        return;
      }
      try {
        final res = await http
            .get(Uri.parse('http://$_ip/latest'))
            .timeout(const Duration(seconds: 2));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          setState(() {
            _connected = true;
            _status = 'Connected';
          });

          if (data['new'] == true) {
            final uid = data['uid'] as String;
            final name = _students[uid] ?? 'Unknown';
            final status = _students.containsKey(uid)
                ? 'Present'
                : 'Unregistered';
            final now = DateFormat(
              'yyyy-MM-dd HH:mm:ss',
            ).format(DateTime.now());

            await LocalStorage.addRecord(
              AttendanceRecord(uid: uid, name: name, timestamp: now),
            );
            try {
              await http
                  .post(
                    Uri.parse('http://$_ip/display'),
                    headers: {'Content-Type': 'application/json'},
                    body: jsonEncode({
                      'name': name,
                      'uid': uid,
                      'status': status,
                    }),
                  )
                  .timeout(const Duration(seconds: 2));
            } catch (_) {}
            _initData();
          }
        }
      } catch (_) {
        setState(() {
          _connected = false;
          _status = 'Connection lost...';
        });
      }
    });
  }

  void _showQuickEdit(String uid, [String? oldName]) {
    final nCtrl = TextEditingController(text: oldName);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(oldName == null ? 'Register Tag' : 'Edit Tag'),
        content: TextField(
          controller: nCtrl,
          decoration: InputDecoration(labelText: 'Name for $uid'),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (nCtrl.text.isNotEmpty) {
                await LocalStorage.saveStudent(uid, nCtrl.text.trim());
                _initData();
                Navigator.pop(context);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('RFID Attendance'),
        actions: [
          IconButton(
            icon: const Icon(Icons.people),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ManageStudents()),
              );
              _initData();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: TextField(
              controller: _ipCtrl,
              decoration: InputDecoration(
                labelText: 'ESP32 IP Address',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.save),
                  onPressed: () {
                    LocalStorage.saveIP(_ipCtrl.text);
                    setState(() {
                      _ip = _ipCtrl.text;
                      _status = 'Connecting...';
                    });
                    _startPolling();
                  },
                ),
              ),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
            color: _connected
                ? Colors.green.withOpacity(0.1)
                : Colors.red.withOpacity(0.1),
            child: Row(
              children: [
                Icon(
                  Icons.circle,
                  color: _connected ? Colors.green : Colors.red,
                  size: 12,
                ),
                const SizedBox(width: 10),
                Text(
                  _status,
                  style: TextStyle(
                    color: _connected
                        ? Colors.green.shade700
                        : Colors.red.shade700,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _records.length,
              itemBuilder: (_, i) {
                final r = _records[i];
                final isUnknown = r.name == 'Unknown';
                return ListTile(
                  title: Text(
                    r.name,
                    style: TextStyle(
                      fontWeight: isUnknown
                          ? FontWeight.normal
                          : FontWeight.bold,
                    ),
                  ),
                  subtitle: Text('${r.uid}\n${r.timestamp}'),
                  leading: Icon(
                    isUnknown ? Icons.help_outline : Icons.person,
                    color: isUnknown ? Colors.orange : Colors.blue,
                  ),
                  trailing: IconButton(
                    icon: Icon(
                      isUnknown ? Icons.app_registration : Icons.edit,
                      color: Colors.blue,
                    ),
                    onPressed: () =>
                        _showQuickEdit(r.uid, isUnknown ? null : r.name),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class ManageStudents extends StatefulWidget {
  const ManageStudents({super.key});
  @override
  State<ManageStudents> createState() => _ManageStudentsState();
}

class _ManageStudentsState extends State<ManageStudents> {
  Map<String, String> _students = {};
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() async {
    final s = await LocalStorage.getStudents();
    setState(() => _students = s);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Manage Students')),
      body: ListView(
        children: _students.entries
            .map(
              (e) => ListTile(
                title: Text(e.value),
                subtitle: Text(e.key),
                trailing: IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red),
                  onPressed: () async {
                    await LocalStorage.deleteStudent(e.key);
                    _load();
                  },
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}
