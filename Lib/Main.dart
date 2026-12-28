import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:openvpn_flutter/openvpn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyVpnApp());
}

class MyVpnApp extends StatelessWidget {
  const MyVpnApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'My VPN',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0D1B2A),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF52D1A0),
          secondary: Color(0xFF1B3A57),
          surface: Color(0xFF132436),
        ),
      ),
      home: const MainHomeScreen(),
    );
  }
}

class VpnServer {
  final String hostname;
  final String ip;
  final int speed; // bps
  final int ping;
  final String countryLong;
  final String countryShort;
  final String ovpnBase64;

  VpnServer({
    required this.hostname,
    required this.ip,
    required this.speed,
    required this.ping,
    required this.countryLong,
    required this.countryShort,
    required this.ovpnBase64,
  });

  String get speedMbps => (speed / 1000000).toStringAsFixed(1);
  String get configText => utf8.decode(base64Decode(ovpnBase64));

  String get flagEmoji {
    if (countryShort.length != 2) return '🌐';
    final int first = countryShort.toUpperCase().codeUnitAt(0) - 0x41 + 0x1F1E6;
    final int second = countryShort.toUpperCase().codeUnitAt(1) - 0x41 + 0x1F1E6;
    return String.fromCharCode(first) + String.fromCharCode(second);
  }
}

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen> {
  int _tabIndex = 0;
  late OpenVPN _openVpn;
  VPNStage? _stage = VPNStage.disconnected;
  VpnStatus? _status;

  List<VpnServer> _allServers = [];
  List<VpnServer> _recentServers = [];
  Set<String> _favorites = {};
  VpnServer? _selectedServer;
  bool _loadingServers = true;
  String _searchQuery = '';
  int _locationFilter = 0; // 0 = All, 1 = Fast, 2 = Favorites

  @override
  void initState() {
    super.initState();
    _initVpn();
    _loadFavorites();
    _fetchVpnGateServers();
  }

  void _initVpn() {
    _openVpn = OpenVPN(
      onVpnStatusChanged: (data) => setState(() => _status = data),
      onVpnStageChanged: (stage, raw) => setState(() => _stage = stage),
    );
    _openVpn.initialize(
      groupIdentifier: 'group.com.myvpn.personal',
      providerBundleIdentifier: 'com.myvpn.personal.VPNExtension',
      localizedDescription: 'My Personal VPN',
    );
  }

  Future<void> _loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _favorites = (prefs.getStringList('favorites') ?? []).toSet();
    });
  }

  Future<void> _toggleFavorite(String ip) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (_favorites.contains(ip)) {
        _favorites.remove(ip);
      } else {
        _favorites.add(ip);
      }
    });
    await prefs.setStringList('favorites', _favorites.toList());
  }

  Future<void> _fetchVpnGateServers() async {
    setState(() => _loadingServers = true);
    try {
      final res = await http.get(
        Uri.parse('https://www.vpngate.net/api/iphone/'),
      );
      if (res.statusCode == 200) {
        final lines = const LineSplitter().convert(res.body);
        final List<VpnServer> parsed = [];

        for (final line in lines) {
          if (line.startsWith('*') || line.startsWith('#') || line.trim().isEmpty) {
            continue;
          }
          final cols = line.split(',');
          if (cols.length >= 15 && cols[14].trim().isNotEmpty) {
            parsed.add(
              VpnServer(
                hostname: cols[0],
                ip: cols[1],
                ping: int.tryParse(cols[3]) ?? 999,
                speed: int.tryParse(cols[4]) ?? 0,
                countryLong: cols[5],
                countryShort: cols[6],
                ovpnBase64: cols[14].trim(),
              ),
            );
          }
        }

        // Highest speed first
        parsed.sort((a, b) => b.speed.compareTo(a.speed));

        setState(() {
          _allServers = parsed;
          if (_selectedServer == null && parsed.isNotEmpty) {
            _selectedServer = parsed.first;
          }
          _loadingServers = false;
        });
      } else {
        setState(() => _loadingServers = false);
      }
    } catch (_) {
      setState(() => _loadingServers = false);
    }
  }

  Future<void> _toggleConnect() async {
    if (_stage == VPNStage.connected || _stage == VPNStage.connecting) {
      _openVpn.disconnect();
      return;
    }
    if (_selectedServer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pehla koi server select karo.')),
      );
      return;
    }
    _addToRecent(_selectedServer!);
    _openVpn.connect(
      _selectedServer!.configText,
      _selectedServer!.countryLong,
      username: 'vpn',
      password: 'vpn',
      certIsRequired: false,
    );
  }

  void _addToRecent(VpnServer server) {
    setState(() {
      _recentServers.removeWhere((s) => s.ip == server.ip);
      _recentServers.insert(0, server);
      if (_recentServers.length > 5) {
        _recentServers = _recentServers.sublist(0, 5);
      }
    });
  }

  bool get _isConnected => _stage == VPNStage.connected;
  bool get _isConnecting =>
      _stage == VPNStage.connecting ||
      _stage == VPNStage.authenticating ||
      _stage == VPNStage.wait_connection;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: _tabIndex == 0
            ? _buildConnectScreen()
            : _tabIndex == 1
                ? _buildLocationsScreen()
                : _buildSettingsScreen(),
      ),
      bottomNavigationBar: BottomNavigationBar(
        backgroundColor: const Color(0xFF0B1622),
        selectedItemColor: const Color(0xFF52D1A0),
        unselectedItemColor: Colors.grey,
        currentIndex: _tabIndex,
        onTap: (i) => setState(() => _tabIndex = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.wifi), label: 'Connect'),
          BottomNavigationBarItem(icon: Icon(Icons.public), label: 'Locations'),
          BottomNavigationBarItem(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }

  Widget _buildConnectScreen() {
    final statusColor = _isConnected
        ? const Color(0xFF52D1A0)
        : _isConnecting
            ? Colors.amber
            : Colors.white70;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Column(
        children: [
          // Top status pill
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF132436),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _isConnected ? const Color(0xFF52D1A0) : Colors.white24,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _isConnected ? Icons.shield : Icons.shield_outlined,
                  color: statusColor,
                ),
                const SizedBox(width: 8),
                Text(
                  _isConnected
                      ? 'Protected'
                      : _isConnecting
                          ? 'Connecting...'
                          : 'Unprotected',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),

          const Spacer(),

          // Minimal status card
          if (_isConnected && _status != null)
            Text(
              'Duration: ${_status!.duration ?? "00:00:00"}',
              style: const TextStyle(color: Color(0xFF52D1A0), fontSize: 15),
            )
          else
            Text(
              _loadingServers
                  ? 'Fetching live servers...'
                  : '${_allServers.length} live servers ready',
              style: const TextStyle(color: Colors.white54, fontSize: 14),
            ),

          const SizedBox(height: 28),

          // Big Power Button
          GestureDetector(
            onTap: _toggleConnect,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 170,
              height: 170,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _isConnected
                    ? const Color(0xFF1E5F4E)
                    : _isConnecting
                        ? const Color(0xFF4A3E1D)
                        : const Color(0xFF163A5F),
                border: Border.all(
                  color: _isConnected
                      ? const Color(0xFF52D1A0)
                      : _isConnecting
                          ? Colors.amber
                          : const Color(0xFF28598A),
                  width: 3,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (_isConnected
                            ? const Color(0xFF52D1A0)
                            : const Color(0xFF28598A))
                        .withOpacity(0.28),
                    blurRadius: 24,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: const Icon(
                Icons.power_settings_new,
                size: 72,
                color: Colors.white,
              ),
            ),
          ),

          const Spacer(),

          // Selected server selector
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => setState(() => _tabIndex = 1),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF132436),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                children: [
                  Text(
                    _selectedServer?.flagEmoji ?? '🌐',
                    style: const TextStyle(fontSize: 26),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _selectedServer?.countryLong ?? 'Select Server',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_selectedServer != null)
                          Text(
                            '${_selectedServer!.speedMbps} Mbps • Ping ${_selectedServer!.ping} ms',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white60,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: Colors.white70),
                ],
              ),
            ),
          ),

          const SizedBox(height: 18),

          // Recent connections
          if (_recentServers.isNotEmpty) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Recent connections',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _recentServers.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final s = _recentServers[index];
                  return ActionChip(
                    backgroundColor: const Color(0xFF132436),
                    side: const BorderSide(color: Colors.white24),
                    avatar: Text(s.flagEmoji, style: const TextStyle(fontSize: 16)),
                    label: Text(s.countryLong),
                    onPressed: () {
                      setState(() => _selectedServer = s);
                      _toggleConnect();
                    },
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLocationsScreen() {
    List<VpnServer> filtered = _allServers.where((s) {
      final matchesSearch = s.countryLong
          .toLowerCase()
          .contains(_searchQuery.toLowerCase());
      if (!matchesSearch) return false;
      if (_locationFilter == 1) return s.speed >= 50000000; // 50+ Mbps fast
      if (_locationFilter == 2) return _favorites.contains(s.ip);
      return true;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            onChanged: (v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              hintText: 'Search country...',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: const Color(0xFF132436),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(28),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _filterPill('All', 0),
              const SizedBox(width: 8),
              _filterPill('Fast', 1),
              const SizedBox(width: 8),
              _filterPill('Favorites', 2),
              const Spacer(),
              IconButton(
                onPressed: _fetchVpnGateServers,
                icon: const Icon(Icons.refresh, color: Color(0xFF52D1A0)),
                tooltip: 'Refresh servers',
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _loadingServers
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
                  ? const Center(child: Text('Koi server nathi madyo.'))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final s = filtered[index];
                        final isFav = _favorites.contains(s.ip);
                        final isSelected = _selectedServer?.ip == s.ip;
                        return ListTile(
                          leading: Text(
                            s.flagEmoji,
                            style: const TextStyle(fontSize: 26),
                          ),
                          title: Text(
                            s.countryLong,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? const Color(0xFF52D1A0)
                                  : Colors.white,
                            ),
                          ),
                          subtitle: Text(
                            '${s.speedMbps} Mbps • Ping ${s.ping} ms',
                            style: const TextStyle(color: Colors.white60),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              isFav ? Icons.star : Icons.star_border,
                              color: isFav ? Colors.amber : Colors.white54,
                            ),
                            onPressed: () => _toggleFavorite(s.ip),
                          ),
                          onTap: () {
                            setState(() {
                              _selectedServer = s;
                              _tabIndex = 0;
                            });
                          },
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _filterPill(String label, int value) {
    final active = _locationFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      selectedColor: const Color(0xFF1F4E46),
      backgroundColor: const Color(0xFF132436),
      onSelected: (_) => setState(() => _locationFilter = value),
    );
  }

  Widget _buildSettingsScreen() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Settings',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        ListTile(
          tileColor: const Color(0xFF132436),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          leading: const Icon(Icons.refresh, color: Color(0xFF52D1A0)),
          title: const Text('Refresh Server List'),
          subtitle: Text('${_allServers.length} servers loaded from VPN Gate'),
          onTap: () {
            _fetchVpnGateServers();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Servers refresh thai rahya che...')),
            );
          },
        ),
      ],
    );
  }
}
