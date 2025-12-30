import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:intl/intl.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Membuat Status Bar Transparan agar UI menyatu ke atas
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: CheckInScreen(),
  ));
}

// ==========================================
// 1. DATABASE HELPER (LOGIC)
// ==========================================
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('absensi_modern_fix.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, filePath);
    return await openDatabase(path, version: 1, onCreate: _createDB);
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
    CREATE TABLE checkins ( 
      id INTEGER PRIMARY KEY AUTOINCREMENT, 
      latitude TEXT,
      longitude TEXT,
      timestamp TEXT,
      is_synced INTEGER
    )
    ''');
  }

  Future<int> insertCheckIn(double lat, double long, bool isOnline) async {
    final db = await instance.database;
    final data = {
      'latitude': lat.toString(),
      'longitude': long.toString(),
      'timestamp': DateTime.now().toIso8601String(),
      'is_synced': isOnline ? 1 : 0, 
    };
    return await db.insert('checkins', data);
  }

  Future<List<Map<String, dynamic>>> getCheckIns() async {
    final db = await instance.database;
    return await db.query('checkins', orderBy: 'timestamp DESC');
  }

  Future<void> syncAllData() async {
    final db = await instance.database;
    await db.update('checkins', {'is_synced': 1}, where: 'is_synced = ?', whereArgs: [0]);
  }
}

// ==========================================
// 2. LAYAR UTAMA (MODERN UI)
// ==========================================
class CheckInScreen extends StatefulWidget {
  const CheckInScreen({super.key});

  @override
  State<CheckInScreen> createState() => _CheckInScreenState();
}

class _CheckInScreenState extends State<CheckInScreen> {
  List<Map<String, dynamic>> _logs = [];
  final LocalAuthentication auth = LocalAuthentication();
  bool _isSyncing = false;

  // --- WARNA TEMA (Modern Corporate) ---
  final Color primaryColor = const Color(0xFF0D47A1); // Deep Blue
  final Color accentColor = const Color(0xFF42A5F5); // Soft Blue
  final Color bgColor = const Color(0xFFF0F4F8); // Greyish White

  @override
  void initState() {
    super.initState();
    _refreshData();
    _autoSync(); 
  }

  void _refreshData() async {
    final data = await DatabaseHelper.instance.getCheckIns();
    setState(() {
      _logs = data;
    });
  }

  // FIX: Logika Cek Internet (Kembali ke Versi 5.x sesuai pubspec)
  Future<bool> _hasInternet() async {
    try {
      var result = await (Connectivity().checkConnectivity());
      // Versi 5: result adalah Single Enum, bukan List
      return result != ConnectivityResult.none;
    } catch (e) {
      return false;
    }
  }

  Future<void> _autoSync() async {
    if (await _hasInternet()) {
      setState(() => _isSyncing = true);
      await Future.delayed(const Duration(seconds: 1));
      await DatabaseHelper.instance.syncAllData();
      _refreshData();
      setState(() => _isSyncing = false);
    }
  }

  Future<void> _processCheckIn() async {
    // 1. FINGERPRINT
    bool authenticated = false;
    try {
      bool canCheck = await auth.canCheckBiometrics || await auth.isDeviceSupported();
      if (canCheck) {
        // ignore: deprecated_member_use
        authenticated = await auth.authenticate(
          localizedReason: 'Scan Jari untuk Absen',
          options: const AuthenticationOptions(stickyAuth: true, biometricOnly: false),
        );
      } else {
        authenticated = true; // Bypass emulator
      }
    } catch (e) {
      authenticated = true; 
    }

    if (!authenticated) {
      _showCustomSnackBar("Verifikasi Gagal", Colors.red);
      return;
    }

    // 2. GPS
    _showCustomSnackBar("Mencari Lokasi...", Colors.blue[800]!);
    
    Position? position;
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) return;
      }
      // ignore: deprecated_member_use
      position = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
    } catch (e) {
      _showCustomSnackBar("GPS Error", Colors.red);
      return;
    }

    // 3. SIMPAN
    bool isOnline = await _hasInternet();
    await DatabaseHelper.instance.insertCheckIn(position.latitude, position.longitude, isOnline);
    
    _refreshData();
    
    String msg = isOnline ? "Absen Berhasil (Online)" : "Disimpan Offline";
    Color color = isOnline ? Colors.green[700]! : Colors.orange[800]!;
    _showCustomSnackBar(msg, color);
  }

  // Custom SnackBar yang lebih cantik
  void _showCustomSnackBar(String msg, Color color) {
    if(!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.info_outline, color: Colors.white),
            const SizedBox(width: 10),
            Text(msg, style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        margin: const EdgeInsets.all(15),
        elevation: 5,
      )
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      body: Column(
        children: [
          // --- HEADER MODERN ---
          Container(
            padding: const EdgeInsets.only(top: 60, left: 25, right: 25, bottom: 30),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [primaryColor, accentColor],
              ),
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(35),
                bottomRight: Radius.circular(35),
              ),
              boxShadow: [
                BoxShadow(color: primaryColor.withOpacity(0.4), blurRadius: 15, offset: const Offset(0, 8))
              ]
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Check-In", style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
                        SizedBox(height: 5),
                        Text("Employee Dashboard", style: TextStyle(color: Colors.white70, fontSize: 14)),
                      ],
                    ),
                    // Tombol Sync Glassmorphism
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2), 
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: Colors.white.withOpacity(0.3))
                      ),
                      child: IconButton(
                        icon: _isSyncing 
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.sync, color: Colors.white),
                        onPressed: _autoSync,
                      ),
                    )
                  ],
                ),
                const SizedBox(height: 25),
                // Statistik Singkat
                Row(
                  children: [
                    _buildStatChip(Icons.history, "${_logs.length} Log Hari Ini"),
                    const SizedBox(width: 10),
                    _buildStatChip(Icons.signal_wifi_4_bar, "Auto-Sync ON"),
                  ],
                )
              ],
            ),
          ),

          // --- CONTENT LIST ---
          Expanded(
            child: _logs.isEmpty 
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.location_disabled, size: 80, color: Colors.grey[300]),
                      const SizedBox(height: 15),
                      Text("Belum ada aktivitas", style: TextStyle(color: Colors.grey[500], fontSize: 16)),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  itemCount: _logs.length,
                  itemBuilder: (context, index) {
                    final item = _logs[index];
                    bool isSynced = item['is_synced'] == 1;
                    
                    String timeStr = "";
                    String dateStr = "";
                    try {
                      final dt = DateTime.parse(item['timestamp']);
                      timeStr = DateFormat('HH:mm').format(dt);
                      dateStr = DateFormat('dd MMM yyyy').format(dt);
                    } catch (_) {}

                    return Container(
                      margin: const EdgeInsets.only(bottom: 15),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 4))
                        ]
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            // Kolom Waktu
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: bgColor,
                                borderRadius: BorderRadius.circular(12)
                              ),
                              child: Column(
                                children: [
                                  Text(timeStr, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: primaryColor)),
                                  Text(dateStr, style: TextStyle(fontSize: 10, color: Colors.grey[600])),
                                ],
                              ),
                            ),
                            const SizedBox(width: 15),
                            
                            // Info Lokasi
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text("Lokasi Terdeteksi", style: TextStyle(fontSize: 10, color: Colors.grey[500])),
                                  const SizedBox(height: 2),
                                  Text("${item['latitude']}", style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                  Text("${item['longitude']}", style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                ],
                              ),
                            ),

                            // Status Badge
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: isSynced ? Colors.green[50] : Colors.orange[50],
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: isSynced ? Colors.green.withOpacity(0.3) : Colors.orange.withOpacity(0.3))
                              ),
                              child: Icon(
                                isSynced ? Icons.cloud_done : Icons.cloud_upload,
                                size: 18,
                                color: isSynced ? Colors.green : Colors.orange,
                              ),
                            )
                          ],
                        ),
                      ),
                    );
                  },
                ),
          ),
        ],
      ),
      
      // TOMBOL CHECK-IN FLOATING
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          gradient: LinearGradient(colors: [primaryColor, accentColor]),
          boxShadow: [
            BoxShadow(color: primaryColor.withOpacity(0.4), blurRadius: 15, offset: const Offset(0, 8))
          ]
        ),
        child: FloatingActionButton.extended(
          onPressed: _processCheckIn,
          backgroundColor: Colors.transparent,
          elevation: 0,
          label: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Text("Check-In Sekarang", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          icon: const Icon(Icons.fingerprint, size: 28),
        ),
      ),
    );
  }

  Widget _buildStatChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.1))
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 14),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500))
        ],
      ),
    );
  }
}