import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_package.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_web_content_server.dart';

import 'dashboard_package_test.dart' show makePackage;

void main() {
  test('serves only validated package files from loopback with restrictive CSP',
      () async {
    final package = DashboardPackage.decode(makePackage());
    final server = DashboardWebContentServer(package);
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.close();
    });
    await server.start();

    final entry = Uri.parse(server.entryUri);
    expect(server.isAllowedUrl(entry), isTrue);
    expect(server.isAllowedUrl(Uri.parse('https://example.com/')), isFalse);
    expect(server.isAllowedUrl(entry.replace(port: entry.port + 1)), isFalse);

    final request = await client.getUrl(entry);
    final response = await request.close();
    final html = await utf8.decodeStream(response);
    expect(response.statusCode, HttpStatus.ok);
    expect(html, contains('<title>Demo</title>'));
    expect(response.headers.value('content-security-policy'),
        contains("connect-src 'none'"));
    expect(response.headers.value('x-content-type-options'), 'nosniff');

    final undeclared =
        await client.getUrl(entry.replace(path: '${entry.path}missing.js'));
    expect((await undeclared.close()).statusCode, HttpStatus.notFound);

    final post = await client.postUrl(entry);
    expect((await post.close()).statusCode, HttpStatus.methodNotAllowed);
  });

  test('stops accepting requests when a dashboard session closes', () async {
    final server =
        DashboardWebContentServer(DashboardPackage.decode(makePackage()));
    final client = HttpClient();
    await server.start();
    final entry = Uri.parse(server.entryUri);
    await server.close();
    expect(server.isAllowedUrl(entry), isFalse);
    client.close(force: true);
  });
}
