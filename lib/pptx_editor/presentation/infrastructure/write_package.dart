export 'write_package_stub.dart'
    if (dart.library.js_interop) 'write_package_web.dart'
    if (dart.library.io) 'write_package_io.dart';
