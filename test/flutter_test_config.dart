// Every test sees the real "How to use holo" pages (assets/help/help_en.json),
// read once before the tests run, as main() does in the app.

import 'dart:async';
import 'dart:io';

import 'package:holo/features/tutorial/help_pages.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  readHelpPages(File(helpAsset).readAsStringSync());
  await testMain();
}
