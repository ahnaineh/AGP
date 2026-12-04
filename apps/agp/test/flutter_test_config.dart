import 'dart:async';

import 'package:agp/workspace_resources.dart';

/// Every test names the workspace open or close step, or the SQLite
/// statement, that takes a second or more. A Windows CI timeout then shows
/// where the time went.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  WorkspaceResources.traceSlowSteps = true;
  await testMain();
}
