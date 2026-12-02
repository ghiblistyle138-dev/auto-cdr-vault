import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:call_log/call_log.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:intl/intl.dart';

void main() => runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: VaultScreen()));

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});
  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  List<Map<String, dynamic>> all = [], shown = [];
  bool loading = false, allowed = false;
  String msg = "Tap below to allow Call Logs & Auto-Encrypt";

  @override
  void initState() {
    super.initState();
    Permission.phone.status.then((s) { if (s.isGranted) syncNow(); });
  }

  Future<void> syncNow() async {
    try {
      setState(() { loading = true; allowed = true; });
      final entries = await CallLog.get();
      final list = entries.map((e) => {"name": e.name ?? "Unknown", "num": e.number ?? "Unknown", "type": e.callType.toString().split('.').last, "dur": e.duration ?? 0, "ts": e.timestamp ?? 0}).toList();
      final dir = await getApplicationDocumentsDirectory();
      final kf = File('${dir.path}/aes.key');
      final key = await kf.exists() ? enc.Key.fromBase64((await kf.readAsString()).trim()) : enc.Key.fromSecureRandom(32);
      if (!await kf.exists()) await kf.writeAsString(base64Encode(key.bytes));
      final iv = enc.IV.fromLength(16);
      final encrypted = enc.Encrypter(enc.AES(key)).encrypt(jsonEncode(list), iv: iv);
      await File('${dir.path}/auto_cdr.crypt').writeAsString("${iv.base64}:${encrypted.base64}");
      setState(() { all = list; shown = list; loading = false; });
    } catch (e) {
      setState(() { loading = false; msg = "Error: $e"; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mins = (all.fold<int>(0, (s, i) => s + (i['dur'] as int)) / 60).toStringAsFixed(1);
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(title: const Text("Auto CDR Vault"), backgroundColor: Colors.black, actions: [IconButton(icon: const Icon(Icons.sync), onPressed: syncNow)]),
      body: loading ? const Center(child: CircularProgressIndicator()) : !allowed ? Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Text(msg, style: const TextStyle(color: Colors.white)), const SizedBox(height: 16), ElevatedButton(onPressed: () async { if ((await Permission.phone.request()).isGranted) syncNow(); }, child: const Text("Allow & Sync Call Logs"))])) : Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [Text("Calls: ${all.length}", style: const TextStyle(color: Colors.blueAccent, fontWeight: FontWeight.bold)), Text("Talk: $mins m", style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold))])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: TextField(style: const TextStyle(color: Colors.white), decoration: const InputDecoration(hintText: "Search number or name...", hintStyle: TextStyle(color: Colors.grey), prefixIcon: Icon(Icons.search)), onChanged: (q) => setState(() => shown = all.where((i) => i['num'].toString().contains(q) || i['name'].toString().toLowerCase().contains(q.toLowerCase())).toList()))),
        Expanded(child: ListView.builder(itemCount: shown.length, itemBuilder: (c, i) { final item = shown[i]; final d = DateFormat('dd MMM, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(item['ts'])); return ListTile(title: Text("${item['name']} (${item['num']})", style: const TextStyle(color: Colors.white)), subtitle: Text("$d • ${item['dur']}s • ${item['type']}", style: const TextStyle(color: Colors.grey))); }))
      ]),
    );
  }
}
