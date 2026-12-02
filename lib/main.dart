import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:call_log/call_log.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:intl/intl.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AutoCDRVaultApp());
}

class AutoVaultEngine {
  static Future<enc.Key> getOrCreateKey() async {
    final dir = await getApplicationDocumentsDirectory();
    final keyFile = File('${dir.path}/secret_aes.key');
    if (await keyFile.exists()) {
      final saved = await keyFile.readAsString();
      return enc.Key.fromBase64(saved.trim());
    } else {
      final newKey = enc.Key.fromSecureRandom(32);
      await keyFile.writeAsString(base64Encode(newKey.bytes));
      return newKey;
    }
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
  bool isLoading = false;
  bool hasPermission = false;
  String statusMessage = "Tap button below to allow Call Logs & start Auto-Vault";
  Timer? autoTimer;

  @override
  void initState() {
    super.initState();
    checkInitialPermission();
  }

  @override
  void dispose() {
    autoTimer?.cancel();
    super.dispose();
  }

  Future<void> checkInitialPermission() async {
    try {
      final status = await Permission.phone.status;
      if (status.isGranted) {
        setState(() => hasPermission = true);
        await syncData();
        autoTimer = Timer.periodic(const Duration(minutes: 30), (_) => syncData());
      }
    } catch (e) {
      setState(() => statusMessage = "Ready: Tap button to start");
    }
  }

  Future<void> requestAndSync() async {
    try {
      setState(() {
        isLoading = true;
        statusMessage = "Requesting permission...";
      });
      final status = await Permission.phone.request();
      if (status.isGranted) {
        setState(() => hasPermission = true);
        await syncData();
        autoTimer?.cancel();
        autoTimer = Timer.periodic(const Duration(minutes: 30), (_) => syncData());
      } else {
        setState(() {
          isLoading = false;
          statusMessage = "Permission denied! Please allow Phone/Call Logs in Settings.";
        });
      }
    } catch (e) {
      setState(() {
        isLoading = false;
        statusMessage = "Error: $e";
      });
    }
  }

  Future<void> syncData() async {
    try {
      setState(() => isLoading = true);
      final data = await AutoVaultEngine.performAutoBackup();
      setState(() {
        allRecords = data;
        filteredRecords = data;
        isLoading = false;
        statusMessage = data.isEmpty ? "No call logs found on device." : "";
      });
    } catch (e) {
      setState(() {
        isLoading = false;
        statusMessage = "Sync error: $e";
      });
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
        title: const Text("Auto CDR Vault"),
        actions: [
          IconButton(
            icon: const Icon(Icons.sync),
            onPressed: requestAndSync,
          )
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : !hasPermission
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.security, size: 70, color: Colors.blueAccent),
                        const SizedBox(height: 20),
                        Text(
                          statusMessage,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16),
                        ),
                        const SizedBox(height: 24),
                        ElevatedButton.icon(
                          onPressed: requestAndSync,
                          icon: const Icon(Icons.lock_open),
                          label: const Text("Allow & Sync Call Logs"),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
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
                      child: filteredRecords.isEmpty
                          ? Center(child: Text(statusMessage.isEmpty ? "No records" : statusMessage))
                          : ListView.builder(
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

