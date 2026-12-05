import 'package:flutter/foundation.dart' show compute;

import 'dashboard_packer.dart';
import 'dashboard_project_io.dart';

/// Packs the project at [path] (its index.html or folder, a .zip or a
/// .lazecdashboard) off the UI thread: a Flutter build has megabytes.
Future<DashboardPackResult?> packDashboardProjectAt(String path) =>
    compute(packDashboardProject, path);
