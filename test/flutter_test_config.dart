// Every test sees the real model catalog (assets/config/models.json) and
// "How to use holo" pages (assets/help/help_en.json), read once before the
// tests run, as main() does in the app.

import 'dart:async';
import 'dart:io';

import 'package:holo/core/utils/model_catalog.dart';
import 'package:holo/features/tutorial/help_pages.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  readModelCatalog(File(modelsAsset).readAsStringSync());
  readHelpPages(File(helpAsset).readAsStringSync());
  await testMain();
}
