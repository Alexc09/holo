// Every test sees the real editable files (assets/config/, assets/text/),
// read once before the tests run, as main() does in the app
// (lib/config_files.dart).

import 'dart:async';

import 'package:holo/config_files.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  readConfigFilesFromDisk();
  await testMain();
}
