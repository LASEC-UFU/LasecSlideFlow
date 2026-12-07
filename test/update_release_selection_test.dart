import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/update/windows_update_service_io.dart';

Map<String, dynamic> _release(String tag, List<String> names) => {
      'tag_name': tag,
      'body': 'Novidades',
      'assets': [
        for (final name in names)
          {
            'name': name,
            'browser_download_url':
                'https://github.com/LASEC-UFU/LasecSlideFlow/releases/download/$tag/$name',
          },
      ],
    };

void main() {
  final assets = [
    for (final file in [
      'LasecSlideFlow-2.2.45-windows.msi',
      'LasecSlideFlow-2.2.45-android-arm64.apk',
      'LasecSlideFlow-2.2.45-android-x64.apk',
    ]) ...[file, '$file.sha256'],
  ];

  WindowsUpdateRelease? pick(String suffix,
          {String current = '2.2.44',
          List<String>? names,
          bool checksum = true}) =>
      WindowsUpdateService.releaseFrom(
        _release('v2.2.45', names ?? assets),
        currentVersion: current,
        assetSuffix: suffix,
        requireChecksum: checksum,
      );

  test('each platform gets its own installer and checksum', () {
    expect(pick('.msi')!.assetName, 'LasecSlideFlow-2.2.45-windows.msi');
    final arm = pick('-android-arm64.apk')!;
    expect(arm.assetName, 'LasecSlideFlow-2.2.45-android-arm64.apk');
    expect(arm.sha256Uri.toString(), endsWith('android-arm64.apk.sha256'));
    expect(pick('-android-x64.apk')!.assetName,
        'LasecSlideFlow-2.2.45-android-x64.apk');
    expect(arm.version, '2.2.45');
  });

  test('no update when the installed version is current or newer', () {
    expect(pick('-android-arm64.apk', current: '2.2.45'), isNull);
    expect(pick('-android-arm64.apk', current: '2.3.0'), isNull);
  });

  test('an APK without a published checksum is never offered', () {
    final names = ['LasecSlideFlow-2.2.45-android-arm64.apk'];
    expect(pick('-android-arm64.apk', names: names), isNull);
    expect(pick('-android-arm64.apk', names: names, checksum: false),
        isNotNull);
  });
}
