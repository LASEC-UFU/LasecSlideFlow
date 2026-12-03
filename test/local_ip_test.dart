import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lasec_slide_flow/core/utils/local_ip.dart';
import 'package:lasec_slide_flow/data/datasources/offline_local_server.dart';

void main() {
  group('selectLanIp', () {
    test('prefers the interface that owns the default route', () {
      expect(
        selectLanIp([
          (name: 'vEthernet (WSL)', ip: '172.28.16.1'),
          (name: 'LasecSimul TAP', ip: '10.42.0.1'),
          (name: 'Wi-Fi', ip: '192.168.0.42'),
        ], defaultRouteIp: '192.168.0.42'),
        '192.168.0.42',
      );
    });

    test('ignores Hyper-V/WSL vEthernet even though its name contains eth', () {
      expect(
        selectLanIp([
          (name: 'vEthernet (Default Switch)', ip: '172.17.64.1'),
          (name: 'vEthernet (WSL)', ip: '172.28.16.1'),
          (name: 'Wi-Fi', ip: '192.168.0.42'),
        ]),
        '192.168.0.42',
      );
    });

    test('ignores TAP, VPN, VirtualBox and link-local adapters', () {
      expect(
        selectLanIp([
          (name: 'LasecSimul TAP', ip: '10.42.0.1'),
          (name: 'VirtualBox Host-Only Network', ip: '192.168.56.1'),
          (name: 'Ethernet 3', ip: '169.254.10.20'),
          (name: 'Ethernet', ip: '200.19.148.219'),
        ]),
        '200.19.148.219',
      );
    });

    test('falls back to a virtual adapter only when nothing else exists', () {
      expect(
        selectLanIp([(name: 'vEthernet (WSL)', ip: '172.28.16.1')]),
        '172.28.16.1',
      );
      expect(selectLanIp([]), isNull);
    });

    test('ignores a default route IP that is not a local interface', () {
      expect(
        selectLanIp([(name: 'Wi-Fi', ip: '192.168.0.42')],
            defaultRouteIp: '10.0.0.9'),
        '192.168.0.42',
      );
    });
  });

  test('parses the lowest-metric active route from Windows route print', () {
    const output = '''
Tabela de rotas IPv4
===========================================================================
Rotas ativas:
Endereço de rede          Máscara   Ender. gateway       Interface   Custo
          0.0.0.0          0.0.0.0   192.168.0.1      192.168.0.42     55
          0.0.0.0          0.0.0.0   200.19.148.254   200.19.148.219    281
===========================================================================
Rotas persistentes:
  Endereço de rede         Máscara  Ender. gateway    Custo
          0.0.0.0          0.0.0.0   200.19.148.254  Padrão
''';
    expect(parseWindowsDefaultRouteIp(output), '192.168.0.42');
    expect(parseWindowsDefaultRouteIp('sem rotas'), isNull);
  });

  test('server refreshes the QR URL when the machine IP changes', () async {
    var ip = '192.168.0.10';
    final server = OfflineLocalServer(port: 0, resolveLocalIp: () async => ip);
    final changes = <String>[];
    server.onServerUrlChanged = changes.add;

    // start() binds port 0; serverUrl reports the configured port.
    await server.start();
    addTearDown(server.stop);
    expect(server.serverUrl, 'http://192.168.0.10:0');

    expect(await server.refreshLocalIp(), isFalse);
    expect(changes, isEmpty);

    ip = '10.1.2.3';
    expect(await server.refreshLocalIp(), isTrue);
    expect(server.serverUrl, 'http://10.1.2.3:0');
    expect(changes, ['http://10.1.2.3:0']);
  });

  test('address endpoint reports the current student URL', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    var ip = '192.168.0.10';
    final server =
        OfflineLocalServer(port: port, resolveLocalIp: () async => ip);
    await server.start();
    addTearDown(server.stop);

    Future<Map> address() async => jsonDecode((await http
            .get(Uri.parse('http://127.0.0.1:$port/api/address')))
        .body) as Map;

    expect((await address())['serverUrl'], 'http://192.168.0.10:$port');
    ip = '10.1.2.3';
    await server.refreshLocalIp();
    expect((await address())['serverUrl'], 'http://10.1.2.3:$port');
  });

  test('reset is a host-only action: refused from the LAN, allowed on loopback',
      () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    final server = OfflineLocalServer(
        port: port, resolveLocalIp: () async => '192.168.0.10');
    var resets = 0;
    server.onReset = () async => resets++;
    await server.start();
    addTearDown(server.stop);

    final lan = (await NetworkInterface.list(type: InternetAddressType.IPv4))
        .expand((i) => i.addresses)
        .where((a) => !a.isLoopback && !a.isLinkLocal)
        .toList();
    if (lan.isNotEmpty) {
      final refused = await http
          .post(Uri.parse('http://${lan.first.address}:$port/api/reset'));
      expect(refused.statusCode, 403);
      expect(resets, 0);
    }

    final allowed =
        await http.post(Uri.parse('http://127.0.0.1:$port/api/reset'));
    expect(allowed.statusCode, 200);
    expect(resets, 1);
  });
}
