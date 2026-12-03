import 'dart:io';

import 'package:flutter/foundation.dart';

/// Interface IPv4 candidata para servir a rede de alunos.
typedef LocalIpCandidate = ({String name, String ip});

/// Descobre o IP local que os alunos devem usar para acessar este computador.
///
/// Prioridade:
/// 1. IP da interface que possui a rota padrão do sistema operacional (é a
///    placa realmente ligada à rede da sala: Wi-Fi ou cabo).
/// 2. Heurística sobre as interfaces físicas, descartando adaptadores virtuais
///    (Hyper-V/WSL `vEthernet`, VirtualBox, VMware, TAP/TUN, VPN, Docker,
///    Bluetooth) e endereços link-local `169.254.x.x`.
///
/// Em plataforma web não se aplica — retorna null.
Future<String?> getLocalIp() async {
  if (kIsWeb) return null;
  try {
    final candidates = await getAllLocalIps();
    final routeIp = await _defaultRouteIp();
    return selectLanIp(candidates, defaultRouteIp: routeIp);
  } catch (_) {
    return null;
  }
}

/// Escolhe o IP para o QR Code a partir das interfaces disponíveis.
///
/// Função pura para permitir teste sem depender da rede da máquina.
@visibleForTesting
String? selectLanIp(
  List<LocalIpCandidate> candidates, {
  String? defaultRouteIp,
}) {
  final usable = candidates
      .where((c) => !_isLoopback(c.ip) && !_isLinkLocal(c.ip))
      .toList();
  if (usable.isEmpty) return null;

  // 1. A interface da rota padrão é a que está de fato na rede da sala.
  if (defaultRouteIp != null && usable.any((c) => c.ip == defaultRouteIp)) {
    return defaultRouteIp;
  }

  final physical = usable.where((c) => !_isVirtualAdapter(c.name)).toList();

  // 2. Cabo (Ethernet / adaptador USB) físico.
  for (final c in physical) {
    final name = c.name.toLowerCase();
    if (name.contains('eth') ||
        name.contains('usb') ||
        name.contains('rndis') ||
        RegExp(r'^(en|eno|enp|ens)\d').hasMatch(name)) {
      return c.ip;
    }
  }

  // 3. Wi-Fi.
  for (final c in physical) {
    final name = c.name.toLowerCase();
    if (name.contains('wlan') ||
        name.contains('wifi') ||
        name.contains('wi-fi') ||
        name.contains('wireless') ||
        name.startsWith('wl')) {
      return c.ip;
    }
  }

  // 4. Qualquer interface física; só então uma virtual.
  if (physical.isNotEmpty) return physical.first.ip;
  return usable.first.ip;
}

const _virtualAdapterMarkers = [
  'vethernet',
  'hyper-v',
  'wsl',
  'virtualbox',
  'vbox',
  'vmware',
  'vmnet',
  'docker',
  'br-',
  'virbr',
  'veth',
  'tap',
  'tun',
  'utun',
  'vpn',
  'wireguard',
  'tailscale',
  'zerotier',
  'hamachi',
  'openvpn',
  'npcap',
  'loopback',
  'bluetooth',
  'pseudo',
  'lasecsimul',
];

bool _isVirtualAdapter(String name) {
  final lower = name.toLowerCase();
  return _virtualAdapterMarkers.any(lower.contains);
}

bool _isLoopback(String ip) => ip.startsWith('127.');

bool _isLinkLocal(String ip) => ip.startsWith('169.254.');

/// IP local da interface usada pela rota padrão, consultado no sistema.
Future<String?> _defaultRouteIp() async {
  try {
    if (Platform.isWindows) {
      final result = await Process.run(
        'route',
        ['print', '-4', '0.0.0.0'],
        runInShell: false,
      ).timeout(const Duration(seconds: 3));
      if (result.exitCode != 0) return null;
      return parseWindowsDefaultRouteIp(result.stdout.toString());
    }
    if (Platform.isLinux || Platform.isAndroid) {
      final result = await Process.run('ip', ['-4', 'route', 'get', '1.1.1.1'])
          .timeout(const Duration(seconds: 3));
      if (result.exitCode != 0) return null;
      return RegExp(r'\bsrc\s+(\d+\.\d+\.\d+\.\d+)')
          .firstMatch(result.stdout.toString())
          ?.group(1);
    }
  } catch (_) {}
  return null;
}

/// Lê a saída de `route print -4 0.0.0.0` e devolve o IP da interface com a
/// rota padrão de menor métrica.
@visibleForTesting
String? parseWindowsDefaultRouteIp(String output) {
  final row = RegExp(
    r'^\s*0\.0\.0\.0\s+0\.0\.0\.0\s+(\S+)\s+(\d+\.\d+\.\d+\.\d+)\s+(\d+)\s*$',
    multiLine: true,
  );
  String? bestIp;
  int? bestMetric;
  for (final match in row.allMatches(output)) {
    final ip = match.group(2)!;
    final metric = int.parse(match.group(3)!);
    if (_isLoopback(ip) || _isLinkLocal(ip)) continue;
    if (bestMetric == null || metric < bestMetric) {
      bestIp = ip;
      bestMetric = metric;
    }
  }
  return bestIp;
}

/// Retorna todos os IPs locais disponíveis (para debug / listagem na UI).
Future<List<LocalIpCandidate>> getAllLocalIps() async {
  if (kIsWeb) return [];
  final result = <LocalIpCandidate>[];
  try {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (!addr.isLoopback) {
          result.add((name: iface.name, ip: addr.address));
        }
      }
    }
  } catch (_) {}
  return result;
}

/// Detecta se o app web está rodando num IP de rede local.
/// Usado pelo Flutter Web para ativar o LocalStateClient automaticamente.
bool isLocalNetworkHost(String hostname) {
  if (hostname == 'localhost' || hostname == '127.0.0.1') return true;
  if (hostname.startsWith('192.168.')) return true;
  if (hostname.startsWith('10.')) return true;
  final parts = hostname.split('.');
  if (parts.length == 4) {
    final second = int.tryParse(parts[1]) ?? 256;
    if (parts[0] == '172' && second >= 16 && second <= 31) return true;
  }
  return false;
}
