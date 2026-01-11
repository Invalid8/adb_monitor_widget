import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  WindowOptions windowOptions = WindowOptions(
    size: const Size(500, 700),
    center: true,
    backgroundColor: Colors.transparent,
    titleBarStyle: TitleBarStyle.hidden,
    alwaysOnTop: true,
    skipTaskbar: true,
  );

  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.setAsFrameless();
    await windowManager.setResizable(false);
  });

  runApp(const MyApp());
}

class Device {
  final String name;
  bool connected;
  int battery;
  String ip;

  Device({
    required this.name,
    this.connected = false,
    this.battery = 0,
    this.ip = '',
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(child: ADBMonitorWidget()),
      ),
    );
  }
}

class ADBMonitorWidget extends StatefulWidget {
  const ADBMonitorWidget({super.key});

  @override
  State<ADBMonitorWidget> createState() => _ADBMonitorWidgetState();
}

class _ADBMonitorWidgetState extends State<ADBMonitorWidget> {
  List<Device> devices = [];
  final List<String> commandLog = [];
  bool showQR = false;
  String qrString = '';
  final adbPath = '/usr/bin/adb'; // Adjust as needed

  @override
  void initState() {
    super.initState();
    _refreshDevices();
  }

  Future<String> runAdb(List<String> args) async {
    try {
      final result = await Process.run(adbPath, args);
      return result.stdout.toString().trim();
    } catch (e) {
      return 'Error: $e';
    }
  }

  void _addLog(String message) {
    setState(() {
      commandLog.insert(0, message);
      if (commandLog.length > 50) commandLog.removeLast();
    });
  }

  Future<void> _refreshDevices() async {
    String output = await runAdb(['devices', '-l']);
    final List<Device> newDevices = [];
    for (var line in output.split('\n')) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('List')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.isNotEmpty) {
        final name = parts[0];
        final status = parts.length > 1 ? parts[1] : 'unknown';
        newDevices.add(Device(
          name: name,
          connected: status == 'device',
          battery: 100,
        ));
      }
    }
    setState(() {
      devices = newDevices;
    });
  }

  Future<void> _connectByIP() async {
    final controller = TextEditingController();
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E2C),
        title: const Text('Connect by IP', style: TextStyle(color: Colors.white)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: TextField(
            controller: controller,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: '192.168.1.12:5555',
              hintStyle: TextStyle(color: Colors.white38),
              filled: true,
              fillColor: Color(0xFF2C2C3C),
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel', style: TextStyle(color: Colors.white)),
          ),
          TextButton(
            onPressed: () async {
              final ip = controller.text.trim();
              if (ip.isNotEmpty) {
                _addLog('> adb connect $ip');
                final out = await runAdb(['connect', ip]);
                _addLog(out.isEmpty ? 'Done.' : out);
                await _refreshDevices();
              }
              Navigator.pop(context);
            },
            child: const Text('Connect', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  /// Automatic QR generation by scanning local subnet for devices
  Future<void> _generateQR() async {
    setState(() {
      qrString = '';
      showQR = false;
    });

    _addLog('Scanning local network for devices...');

    final subnet = _getLocalSubnet();
    if (subnet == null) {
      _addLog('Unable to detect local subnet.');
      return;
    }

    String? deviceIpPort;

    // Try connecting to typical 5555 port
    for (var i = 1; i <= 254; i++) {
      final ip = '$subnet.$i';
      try {
        final socket = await Socket.connect(ip, 5555, timeout: const Duration(milliseconds: 150));
        deviceIpPort = '$ip:5555';
        socket.destroy();
        break;
      } catch (_) {}
    }

    if (deviceIpPort == null) {
      _addLog('No devices found on network for QR generation.');
      return;
    }

    // Generate QR string (for adb pair)
    final qrData = 'adb connect $deviceIpPort';
    setState(() {
      qrString = qrData;
      showQR = true;
    });
    _addLog('QR generated: $qrData');
  }

  Future<String?> _getLocalSubnet() async {
    try {
      String output = '';
      if (Platform.isLinux || Platform.isMacOS) {
        final result = await Process.run('ip', ['addr']);
        output = result.stdout.toString();
        final match = RegExp(r'inet (\d+\.\d+\.\d+)\.\d+\/').firstMatch(output);
        if (match != null) return match.group(1);
      } else if (Platform.isWindows) {
        final result = await Process.run('ipconfig', []);
        output = result.stdout.toString();
        final match = RegExp(r'IPv4 Address[. ]+: (\d+\.\d+\.\d+)\.\d+').firstMatch(output);
        if (match != null) return match.group(1);
      }
    } catch (e) {
      _addLog('Error getting local subnet: $e');
    }
    return null;
  }

  void _handleAction(String action, Device device) async {
    _addLog('> $action on ${device.name}');
    if (action == 'LOGCAT') {
      await Process.start(adbPath, ['-s', device.name, 'logcat'],
          mode: ProcessStartMode.inheritStdio);
    } else if (action == 'WIFI CONNECT') {
      if (device.ip.isNotEmpty) {
        await runAdb(['connect', device.ip]);
      } else {
        _addLog('No IP assigned to ${device.name}');
      }
    } else if (action == 'UNINSTALL') {
      await runAdb(['-s', device.name, 'uninstall', 'com.example.app']);
    } else if (action == 'RESTART') {
      await runAdb(['-s', device.name, 'reboot']);
    } else if (action == 'CAST') {
      await Process.start('scrcpy', ['-s', device.name],
          mode: ProcessStartMode.inheritStdio);
    }
    await _refreshDevices();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (_) async {
        await windowManager.startDragging();
      },
      child: Center(
        child: Container(
          width: 500,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E2C),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.5),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Bar Titles with Icons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton.icon(
                    onPressed: _refreshDevices,
                    icon: const Icon(Icons.refresh, color: Colors.white),
                    label: const Text('Scan Devices',
                        style: TextStyle(color: Colors.white)),
                  ),
                  TextButton.icon(
                    onPressed: _connectByIP,
                    icon: const Icon(Icons.wifi, color: Colors.white),
                    label: const Text('Connect by IP',
                        style: TextStyle(color: Colors.white)),
                  ),
                  TextButton.icon(
                    onPressed: _generateQR,
                    icon: const Icon(Icons.qr_code, color: Colors.white),
                    label: const Text('Scan QR',
                        style: TextStyle(color: Colors.white)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (showQR && qrString.isNotEmpty)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2C2C3C),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: QrImage(
                      data: qrString,
                      version: QrVersions.auto,
                      size: 180.0,
                      backgroundColor: const Color(0xFF2C2C3C),
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              if (showQR) const SizedBox(height: 16),

              Expanded(
                child: devices.isEmpty
                    ? Center(
                        child: Text(
                          'No devices found.\nUse wireless connect or scan QR.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      )
                    : ListView.builder(
                        itemCount: devices.length,
                        itemBuilder: (context, index) {
                          final device = devices[index];
                          return Container(
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2C2C3C),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.circle,
                                      color:
                                          device.connected ? Colors.green : Colors.red,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        device.name,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      'Battery: ${device.battery}%',
                                      style: const TextStyle(color: Colors.white70),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                                  children: [
                                    _deviceIconButton(Icons.list_alt, 'LOGCAT', device),
                                    _deviceIconButton(Icons.wifi, 'WIFI CONNECT', device),
                                    _deviceIconButton(Icons.delete, 'UNINSTALL', device),
                                    _deviceIconButton(Icons.restart_alt, 'RESTART', device),
                                    _deviceIconButton(Icons.cast, 'CAST', device),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),

              const SizedBox(height: 16),
              Container(
                height: 120,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2C),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ListView.builder(
                  reverse: true,
                  itemCount: commandLog.length,
                  itemBuilder: (context, index) {
                    final text = commandLog[index];
                    final isError = text.toLowerCase().contains('error');
                    return Text(
                      text,
                      style: TextStyle(
                        color: isError ? Colors.redAccent : Colors.white,
                        fontSize: 12,
                        fontFamily: 'JetBrains Mono',
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _deviceIconButton(IconData icon, String action, Device device) {
    return IconButton(
      icon: Icon(icon, color: Colors.white),
      tooltip: action,
      onPressed: () => _handleAction(action, device),
    );
  }
}
