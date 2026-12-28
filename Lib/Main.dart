
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:csv/csv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openvpn_flutter/openvpn_flutter.dart';

void main() {
  runApp(const AVVPN());
}

const bg = Color(0xFF071A2A);
const panel = Color(0xFF142D43);
const mint = Color(0xFF55D8AC);

class AVVPN extends StatelessWidget {
  const AVVPN({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'AV VPN',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(primary: mint),
      ),
      home: const HomePage(),
    );
  }
}

class Server {
  final String country;
  final String code;
  final String host;
  final String config;

  Server(this.country, this.code, this.host, this.config);

  String get flag {
    if (code.length != 2) return '🌐';
    return String.fromCharCodes(
      code.toUpperCase().codeUnits.map((c) => 127397 + c),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late OpenVPN vpn;

  List<Server> servers = [];
  Server? selected;

  VPNStage stage = VPNStage.disconnected;

  int page = 0;
  bool loading = false;
  String search = '';
  String status = 'Unprotected';

  final Set<String> favourites = {};
  final List<Server> recent = [];

  @override
  void initState() {
    super.initState();

    vpn = OpenVPN(
      onVpnStageChanged: (value, raw) {
        if (!mounted) return;
        setState(() {
          stage = value;
          status = value == VPNStage.connected
              ? 'Protected'
              : value == VPNStage.disconnected
                  ? 'Unprotected'
                  : value.name;
        });
      },
      onVpnStatusChanged: (value) {},
    );

    vpn.initialize(localizedDescription: 'AV VPN');
    loadSaved();
    loadServers();
  }

  bool get connected => stage == VPNStage.connected;

  Future<void> loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;

    setState(() {
      favourites.addAll(
        prefs.getStringList('favourites') ?? [],
      );
    });
  }

  Future<void> saveFavourites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'favourites',
      favourites.toList(),
    );
  }

  Future<void> loadServers() async {
    setState(() => loading = true);

    try {
      final response = await http.get(
        Uri.parse('https://www.vpngate.net/api/iphone/'),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode != 200) {
        throw Exception('Server unavailable');
      }

      final data = utf8.decode(
        response.bodyBytes,
        allowMalformed: true,
      );

      final lines = data
          .split(RegExp(r'\r?\n'))
          .where((line) => !line.startsWith('*'))
          .join('\n');

      final rows = const CsvToListConverter(
        shouldParseNumbers: false,
      ).convert(lines);

      final result = <Server>[];

      for (final row in rows.skip(1)) {
        if (row.length < 15) continue;

        final config = row[14].toString().trim();

        if (config.isEmpty) continue;

        try {
          base64Decode(config);

          result.add(Server(
            row[5].toString(),
            row[6].toString(),
            row[0].toString(),
            config,
          ));
        } catch (_) {}
      }

      if (!mounted) return;

      setState(() {
        servers = result;
        if (selected == null && result.isNotEmpty) {
          selected = result.first;
        }
      });
    } catch (e) {
      showMessage('Unable to load free servers. Try again.');
    }

    if (mounted) setState(() => loading = false);
  }

  Future<void> connectVPN(Server server) async {
    try {
      final config = utf8.decode(base64Decode(server.config));

      setState(() {
        selected = server;
        status = 'Connecting...';
      });

      final started = await vpn.connect(
        config,
        'AV VPN - ${server.country}',
        username: 'vpn',
        password: 'vpn',
      );

      if (!started) {
        showMessage('VPN permission not granted');
      } else {
        recent.removeWhere((s) => s.host == server.host);
        recent.insert(0, server);
      }
    } catch (e) {
      showMessage('Connection failed. Try another server.');
    }
  }

  Future<void> toggleVPN() async {
    if (connected) {
      await vpn.disconnect();
      return;
    }

    if (servers.isEmpty) {
      showMessage('No free servers available');
      return;
    }

    await connectVPN(selected ?? servers.first);
  }

  void showMessage(String text) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  @override
  void dispose() {
    vpn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: IndexedStack(
          index: page,
          children: [
            connectPage(),
            locationsPage(),
            settingsPage(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        selectedIndex: page,
        indicatorColor: mint.withOpacity(.2),
        onDestinationSelected: (v) {
          setState(() => page = v);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.wifi),
            label: 'Connect',
          ),
          NavigationDestination(
            icon: Icon(Icons.public),
            label: 'Locations',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget connectPage() {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.all(18),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Icon(
                connected ? Icons.shield : Icons.shield_outlined,
                color: mint,
                size: 30,
              ),
              const SizedBox(width: 15),
              Text(
                status,
                style: const TextStyle(fontSize: 21),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            width: double.infinity,
            color: const Color(0xFF203746),
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Icon(
                  Icons.public,
                  size: 220,
                  color: Color(0xFF244E75),
                ),
                GestureDetector(
                  onTap: toggleVPN,
                  child: Container(
                    width: 190,
                    height: 190,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF1C578D),
                      border: Border.all(
                        color: Colors.white24,
                        width: 9,
                      ),
                    ),
                    child: const Icon(
                      Icons.power_settings_new,
                      size: 85,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ListTile(
          tileColor: panel,
          contentPadding: const EdgeInsets.all(15),
          leading: Text(
            selected?.flag ?? '🌐',
            style: const TextStyle(fontSize: 28),
          ),
          title: Text(
            selected == null
                ? 'Automatic'
                : selected!.country,
          ),
          subtitle: const Text('Selected VPN Location'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => page = 1),
        ),
        const SizedBox(height: 15),
        const Text(
          'AV VPN • All Available Servers Free',
          style: TextStyle(color: mint),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget locationsPage() {
    final filtered = servers.where((s) {
      return s.country.toLowerCase().contains(
            search.toLowerCase(),
          ) ||
          s.host.toLowerCase().contains(search.toLowerCase());
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(18),
          child: TextField(
            onChanged: (v) => setState(() => search = v),
            decoration: InputDecoration(
              hintText: 'Search country',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: const Color(0xFF354555),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(30),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('ALL LOCATIONS'),
              Text(
                '${servers.length} FREE SERVERS',
                style: const TextStyle(color: mint),
              ),
              IconButton(
                onPressed: loadServers,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (loading) const LinearProgressIndicator(color: mint),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: TextButton(
                    onPressed: loadServers,
                    child: const Text('Refresh Servers'),
                  ),
                )
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final server = filtered[index];
                    final key = '${server.host}|${server.country}';

                    return ListTile(
                      leading: Text(
                        server.flag,
                        style: const TextStyle(fontSize: 27),
                      ),
                      title: Text(server.country),
                      subtitle: Text(server.host),
                      trailing: IconButton(
                        icon: Icon(
                          favourites.contains(key)
                              ? Icons.star
                              : Icons.star_border,
                          color: Colors.amber,
                        ),
                        onPressed: () {
                          setState(() {
                            if (!favourites.add(key)) {
                              favourites.remove(key);
                            }
                          });
                          saveFavourites();
                        },
                      ),
                      onTap: () {
                        setState(() {
                          selected = server;
                          page = 0;
                        });
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget settingsPage() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'AV VPN Settings',
          style: TextStyle(
            fontSize: 27,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 20),
        ListTile(
          tileColor: panel,
          leading: const Icon(Icons.refresh, color: mint),
          title: const Text('Refresh Free Servers'),
          onTap: loadServers,
        ),
        const SizedBox(height: 12),
        ListTile(
          tileColor: panel,
          leading: const Icon(Icons.star, color: mint),
          title: const Text('Favourite Servers'),
          subtitle: Text('${favourites.length} saved'),
        ),
        const SizedBox(height: 25),
        const Text(
          'About AV VPN',
          style: TextStyle(fontSize: 20),
        ),
        const SizedBox(height: 10),
        const Text(
          'AV VPN uses volunteer-operated public VPN Gate servers. '
          'Server availability and speed are not guaranteed. '
          'Avoid using public servers for banking or sensitive activity.',
          style: TextStyle(color: Colors.white70, height: 1.5),
        ),
        const SizedBox(height: 15),
        const Text(
          'NO VIP • NO SUBSCRIPTION • FREE SERVERS',
          style: TextStyle(color: mint),
        ),
      ],
    );
  }
}
