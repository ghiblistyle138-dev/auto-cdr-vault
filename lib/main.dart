import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:call_log/call_log.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:workmanager/workmanager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:intl/intl.dart';

const String autoBackupTask = "autoCdrBackupTask";

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == autoBackupTask) {
      await AutoVaultEngine.performAutoBackup();
    }
    return Future.value(true);
  });
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Workmanager().initialize(callbackDispatcher, isInDebugMode: false);
  await Workmanager().registerPeriodicTask(
    "1",
    autoBackupTask,
    frequency: const Duration(hours: 6),
  );
  runApp(const AutoCDRVaultApp());
}

class AutoVaultEngine {
  static const _storage = FlutterSecureStorage();
  static const _keyName = "auto_aes_256_key";

  static Future<enc.Key> getOrCreateKey() async {
    String? savedKey = await _storage.read(key: _keyName);
    if (savedKey == null) {
      final newKey = enc.Key.fromSecureRandom(32);
      await _storage.write(key: _keyName, value: base64Encode(newKey.bytes));
      return newKey;
    }
    return enc.Key.fromBase64(savedKey);
  }

  static Future<List<Map<String, dynamic>>> performAutoBackup() async {
    final Iterable<CallLogEntry> entries = await CallLog.get();
    List<Map<String, dynamic>> records = entries.map((e) {
      return {
        "name": e.name ?? "Unknown",
        "number": e.number ?? "Unknown",
        "type": e.callType.toString().split('.').last,
        "duration": e.duration ?? 0,
        "timestamp": e.timestamp ?? 0,
      };
    }).toList();

    final key = await getOrCreateKey();
    final iv = enc.IV.fromLength(16);
    final encrypter = enc.Encrypter(enc.AES(key));
    final encrypted = encrypter.encrypt(jsonEncode(records), iv: iv);

    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/auto_cdr_backup.crypt');
    await file.writeAsString("${iv.base64}:${encrypted.base64}");

    return records;
  }
}

class AutoCDRVaultApp extends StatelessWidget {
  const AutoCDRVaultApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        primaryColor: Colors.blueAccent,
        scaffoldBackgroundColor: const Color(0xFF121212),
      ),
      home: const VaultHomeScreen(),
    );
  }
}

class VaultHomeScreen extends StatefulWidget {
  const VaultHomeScreen({super.key});

  @override
  State<VaultHomeScreen> createState() => _VaultHomeScreenState();
}

class _VaultHomeScreenState extends State<VaultHomeScreen> {
  List<Map<String, dynamic>> allRecords = [];
  List<Map<String, dynamic>> filteredRecords = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    initAutoVault();
  }

  Future<void> initAutoVault() async {
    setState(() => isLoading = true);
    var status = await Permission.phone.request();
    if (status.isGranted) {
      final data = await AutoVaultEngine.performAutoBackup();
      setState(() {
        allRecords = data;
        filteredRecords = data;
        isLoading = false;
      });
    } else {
      setState(() => isLoading = false);
    }
  }

  void filterSearch(String query) {
    setState(() {
      filteredRecords = allRecords.where((item) {
        final num = item['number'].toString().toLowerCase();
        final name = item['name'].toString().toLowerCase();
        return num.contains(query.toLowerCase()) || name.contains(query.toLowerCase());
      }).toList();
    });
  }

  String getTopNumber() {
    if (allRecords.isEmpty) return "N/A";
    Map<String, int> counts = {};
    for (var r in allRecords) {
      String n = r['number'];
      counts[n] = (counts[n] ?? 0) + 1;
    }
    return counts.entries.reduce((a, b) => a.value > b.value ? a : b).key;
  }

  @override
  Widget build(BuildContext context) {
    int totalSeconds = allRecords.fold(0, (sum, item) => sum + (item['duration'] as int));
    double totalMinutes = totalSeconds / 60;

    return Scaffold(
      appBar: AppBar(
        title: const Text("🔐 Auto CDR Vault"),
        actions: [
          IconButton(
            icon: const Icon(Icons.sync),
            tooltip: "Sync Now",
            onPressed: initAutoVault,
          )
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E1E),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _statBox("Total Calls", "${allRecords.length}"),
                      _statBox("Talk Time", "${totalMinutes.toStringAsFixed(1)} m"),
                      _statBox("Top Number", getTopNumber()),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    onChanged: filterSearch,
                    decoration: InputDecoration(
                      hintText: "Search number or name...",
                      prefixIcon: const Icon(Icons.search),
                      filled: true,
                      fillColor: const Color(0xFF1E1E1E),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    itemCount: filteredRecords.length,
                    itemBuilder: (context, index) {
                      final item = filteredRecords[index];
                      final date = DateTime.fromMillisecondsSinceEpoch(item['timestamp']);
                      final formattedDate = DateFormat('dd MMM, hh:mm a').format(date);
                      return ListTile(
                        leading: Icon(
                          item['type'] == 'incoming'
                              ? Icons.call_received
                              : item['type'] == 'outgoing'
                                  ? Icons.call_made
                                  : Icons.call_missed,
                          color: item['type'] == 'missed' ? Colors.redAccent : Colors.greenAccent,
                        ),
                        title: Text("${item['name']} (${item['number']})"),
                        subtitle: Text("$formattedDate • ${item['duration']} sec"),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _statBox(String label, String value) {
    return Column(
      children: [
        Text(value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
      ],
    );
  }
}
