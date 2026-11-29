import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as hash;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/datasources/local_datasource.dart';

/// Cofre exclusivo do SlideFlow, compatível com o formato de pasta segura do
/// Gestor-UFU. A pasta pode ficar em OneDrive, Google Drive ou rede local.
class SlideFlowSharedFolderService {
  SlideFlowSharedFolderService._();

  static final instance = SlideFlowSharedFolderService._();
  static const _folderKey = '__lasec_slide_flow_shared_folder';
  static const _passwordKey = '__lasec_slide_flow_shared_password';
  static const _manifest = 'gestor-ufu.manifesto.json';
  static const _dataFile = 'lasec-slide-flow.gdb';
  static const _check = 'gestor-ufu-pasta-ok';
  static const _iterations = 210000;
  static const _storage = FlutterSecureStorage();
  static final _aes = AesGcm.with256bits();

  LocalDatasource? _datasource;
  List<int>? _key;
  String? _folder;
  Timer? _timer;
  bool _busy = false;

  bool get isConnected => _folder != null && _key != null;
  String? get folder => _folder;

  Future<void> initialize(LocalDatasource datasource) async {
    _datasource = datasource;
    final prefs = await SharedPreferences.getInstance();
    final folder = prefs.getString(_folderKey);
    final password = await _storage.read(key: _passwordKey);
    if (folder == null ||
        folder.isEmpty ||
        password == null ||
        password.isEmpty) {
      return;
    }
    try {
      await _open(folder, password, create: false);
      await sync(adoptWhenUntracked: true);
      _startTimer();
    } catch (_) {
      // A tela de configuração mostra a reconexão; o banco local continua seguro.
      _key = null;
      _folder = null;
    }
  }

  Future<void> connect({
    required String folder,
    required String password,
    required bool useExistingData,
  }) async {
    if (password.trim().length < 8) {
      throw const FormatException('Use uma senha de ao menos 8 caracteres.');
    }
    final exists = await File(p.join(folder, _manifest)).exists();
    await _open(folder, password, create: !exists);
    final data = _requireDatasource();
    final remote = await _readRemote();
    if (exists && useExistingData && remote != null) {
      await data.importDocument(remote);
      await _writeBaseline(remote);
    } else {
      final local = await data.exportDocument();
      await _writeRemote(local);
      await _writeBaseline(local);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_folderKey, folder);
    await _storage.write(key: _passwordKey, value: password);
    _startTimer();
  }

  Future<void> disconnect() async {
    _timer?.cancel();
    _timer = null;
    _key = null;
    _folder = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_folderKey);
    await _storage.delete(key: _passwordKey);
  }

  Future<void> sync({bool adoptWhenUntracked = false}) async {
    if (_busy || !isConnected) return;
    _busy = true;
    try {
      final local = await _requireDatasource().exportDocument();
      final remote = await _readRemote();
      final baseline = await _readBaseline();
      if (remote == null) {
        await _writeRemote(local);
        await _writeBaseline(local);
      } else if (baseline == null && adoptWhenUntracked) {
        await _requireDatasource().importDocument(remote);
        await _writeBaseline(remote);
      } else if (baseline == null || remote == baseline) {
        await _writeRemote(local);
        await _writeBaseline(local);
      } else if (local == baseline) {
        await _requireDatasource().importDocument(remote);
        await _writeBaseline(remote);
      } else if (local == remote) {
        await _writeBaseline(local);
      } else {
        throw StateError(
            'Há alterações diferentes nesta máquina e na pasta compartilhada. Escolha qual cópia deve prevalecer nas configurações.');
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _open(String folder, String password,
      {required bool create}) async {
    final manifest = File(p.join(folder, _manifest));
    if (!await manifest.exists()) {
      if (!create) {
        throw const FormatException(
            'A pasta não contém um banco do SlideFlow.');
      }
      await Directory(folder).create(recursive: true);
      final salt = _random(16);
      _key = await _derive(password, salt);
      _folder = folder;
      await _writeAtomic(
          manifest.path,
          utf8.encode(const JsonEncoder.withIndent('  ').convert({
            'format': 'gestor_ufu_shared_folder',
            'version': 2,
            'kdf': 'pbkdf2-sha256',
            'iterations': _iterations,
            'salt': base64Encode(salt),
            'check': await _encrypt(_check),
            'createdAt': DateTime.now().toUtc().toIso8601String(),
          })));
      return;
    }
    final json = jsonDecode(await manifest.readAsString());
    if (json is! Map ||
        json['format'] != 'gestor_ufu_shared_folder' ||
        json['version'] != 2) {
      throw const FormatException('Manifesto da pasta compartilhada inválido.');
    }
    _key = await _derive(password, base64Decode('${json['salt']}'));
    _folder = folder;
    if (await _decrypt(json['check']) != _check) {
      throw const FormatException(
          'Senha incorreta para a pasta compartilhada.');
    }
  }

  Future<List<int>> _derive(String password, List<int> salt) async =>
      (await Pbkdf2(
                  macAlgorithm: Hmac.sha256(),
                  iterations: _iterations,
                  bits: 256)
              .deriveKey(
                  secretKey: SecretKey(utf8.encode(password)), nonce: salt))
          .extractBytes();
  List<int> _random(int length) =>
      List.generate(length, (_) => Random.secure().nextInt(256));
  LocalDatasource _requireDatasource() =>
      _datasource ?? (throw StateError('Serviço ainda não inicializado.'));
  String get _dataPath => p.join(_folder!, 'dados', _dataFile);
  String get _statePath => p.join(
      Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path,
      'LasecSlideFlow',
      'banco-compartilhado',
      hash.sha256.convert(utf8.encode(_folder!)).toString(),
      'base.json');

  Future<Map<String, String>> _encrypt(String text) async {
    final box = await _aes.encrypt(utf8.encode(text),
        secretKey: SecretKey(_key!), nonce: _random(12));
    return {
      'nonce': base64Encode(box.nonce),
      'cipherText': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes)
    };
  }

  Future<String> _decrypt(Object? value) async {
    if (value is! Map) {
      throw const FormatException('Conteúdo cifrado inválido.');
    }
    final box = SecretBox(base64Decode('${value['cipherText']}'),
        nonce: base64Decode('${value['nonce']}'),
        mac: Mac(base64Decode('${value['mac']}')));
    return utf8.decode(await _aes.decrypt(box, secretKey: SecretKey(_key!)));
  }

  Future<String?> _readRemote() async {
    final file = File(_dataPath);
    if (!await file.exists()) {
      return null;
    }
    final outer = jsonDecode(await file.readAsString());
    if (outer is! Map ||
        outer['format'] != 'gestor_ufu_shared_group' ||
        outer['group'] != 'lasec-slide-flow') {
      throw const FormatException('Banco compartilhado do SlideFlow inválido.');
    }
    return _decrypt(outer['data']);
  }

  Future<void> _writeRemote(String raw) async {
    await _writeAtomic(
        _dataPath,
        utf8.encode(jsonEncode({
          'format': 'gestor_ufu_shared_group',
          'version': 2,
          'group': 'lasec-slide-flow',
          'machine': Platform.localHostname,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
          'data': await _encrypt(raw)
        })));
  }

  Future<String?> _readBaseline() async {
    final file = File(_statePath);
    return await file.exists() ? file.readAsString() : null;
  }

  Future<void> _writeBaseline(String raw) async {
    final file = File(_statePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(raw, flush: true);
  }

  Future<void> _writeAtomic(String target, List<int> bytes) async {
    final file = File(target);
    await file.parent.create(recursive: true);
    final temp =
        File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(sync());
    });
  }
}
