import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'dashboard_package.dart';

/// Serves only files from a previously validated dashboard package, on loopback.
/// No package content is extracted to disk and no request can escape the ZIP map.
class DashboardWebContentServer {
  DashboardWebContentServer(this.package);

  final DashboardPackage package;
  HttpServer? _server;
  late final String _token = _randomToken();

  String get origin => 'http://127.0.0.1:${_server!.port}';
  String get entryUri => '$origin/d/$_token/${_encodePath(package.entryPoint)}';

  /// Strict profile: scripts and assets from the package only, no network,
  /// no WebAssembly, no workers. WebAssembly profile: same, plus
  /// `wasm-unsafe-eval` (compile WebAssembly, never JS `eval`), `fetch` of
  /// this origin (the loopback server answers only the package's files under
  /// the session token) and `blob:` images. Workers stay blocked in both
  /// profiles. Nothing reaches the network.
  String get contentSecurityPolicy {
    final wasm = package.allowsWebAssembly;
    return [
      "default-src 'none'",
      wasm ? "script-src 'self' 'wasm-unsafe-eval'" : "script-src 'self'",
      "style-src 'self' 'unsafe-inline'",
      wasm ? "img-src 'self' data: blob:" : "img-src 'self' data:",
      "font-src 'self'",
      "media-src 'self'",
      wasm ? "connect-src 'self'" : "connect-src 'none'",
      "object-src 'none'",
      "base-uri 'none'",
      "form-action 'none'",
      "frame-src 'none'",
      "worker-src 'none'",
      "manifest-src 'none'",
      "frame-ancestors 'none'",
    ].join('; ');
  }

  bool isAllowedUrl(Uri url) =>
      _server != null &&
      url.scheme == 'http' &&
      url.host == '127.0.0.1' &&
      url.port == _server!.port &&
      url.userInfo.isEmpty &&
      url.path.startsWith('/d/$_token/') &&
      !url.hasQuery &&
      !url.hasFragment;

  Future<void> start() async {
    if (_server != null) return;
    final server =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    _server = server;
    unawaited(server.forEach(_handle).catchError((Object _) {}));
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('Cache-Control', 'no-store');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set('Cross-Origin-Resource-Policy', 'same-origin');
    response.headers.set('X-Frame-Options', 'DENY');
    response.headers.set('Permissions-Policy',
        'camera=(), microphone=(), geolocation=(), clipboard-read=(), clipboard-write=()');
    response.headers.set('Content-Security-Policy', contentSecurityPolicy);
    // No cross-origin isolation on purpose: without it Flutter runs the
    // single-threaded skwasm renderer, so the page needs no workers at all
    // (the multi-threaded one spawns a blob: worker). worker-src stays 'none'.

    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      await response.close();
      return;
    }

    final segments = request.uri.pathSegments;
    if (segments.length < 3 || segments[0] != 'd' || segments[1] != _token) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final path = segments.skip(2).join('/');
    if (segments.skip(2).any((segment) =>
            segment.isEmpty ||
            segment == '.' ||
            segment == '..' ||
            segment.contains('\\') ||
            segment.contains(':')) ||
        request.uri.hasQuery ||
        request.uri.hasFragment) {
      response.statusCode = HttpStatus.badRequest;
      await response.close();
      return;
    }

    final file = package.readFile(path);
    final mediaType = _mediaType(path);
    if (file == null || mediaType == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    response.headers.contentType = ContentType.parse(mediaType);
    response.contentLength = file.length;
    if (request.method == 'GET') response.add(file);
    await response.close();
  }

  static String _randomToken() {
    final random = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  static String _encodePath(String path) =>
      path.split('/').map(Uri.encodeComponent).join('/');

  String? _mediaType(String path) {
    final rawFiles = package.manifest['files'];
    if (rawFiles is! List) return null;
    for (final raw in rawFiles) {
      if (raw is! Map || raw['path'] != path || raw['mediaType'] is! String) {
        continue;
      }
      final mediaType = raw['mediaType'] as String;
      if (!RegExp(r'^[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+$').hasMatch(mediaType)) {
        return null;
      }
      return mediaType;
    }
    return null;
  }
}
