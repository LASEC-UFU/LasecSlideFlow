import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_core_compatibility.dart';

void main() {
  group('DashboardCoreCompatibility', () {
    test('accepts only the protocol and Core pair covered by integration tests',
        () {
      expect(
        DashboardCoreCompatibility.supports(protocol: 2, coreVersion: '0.1.0'),
        isTrue,
      );
    });

    test('rejects unknown Core versions even when the IPC protocol matches',
        () {
      expect(
        DashboardCoreCompatibility.supports(protocol: 2, coreVersion: '0.1.1'),
        isFalse,
      );
      expect(
        DashboardCoreCompatibility.supports(protocol: 2, coreVersion: '1.0.0'),
        isFalse,
      );
    });

    test('rejects protocol versions outside the tested pair', () {
      expect(
        DashboardCoreCompatibility.supports(protocol: 3, coreVersion: '0.1.0'),
        isFalse,
      );
    });
  });
}
