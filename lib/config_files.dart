// Every editable file (CODING_BEST_PRACTICES §1): assets/config/ holds what
// the app runs on, assets/text/ the words people read. main() reads them all
// before the first frame; tests read them from disk in
// test/flutter_test_config.dart. Each part lists its own files, so adding a
// file never needs this one changed.
//
// It sits next to main.dart, not in core/, because Help's reader is a
// feature and core/ never imports features (architecture_layering_test).

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'core/config/app_text.dart';
import 'core/config/app_tuning.dart';
import 'core/config/config_file.dart';
import 'core/config/phone_model_facts.dart';
import 'core/config/prompt_texts.dart';
import 'core/config/provider_facts.dart';
import 'core/utils/model_catalog.dart';
import 'features/tutorial/help_pages.dart';

/// Every editable file, in no particular order: each reads on its own.
List<ConfigFile> get configFiles => [
      (asset: modelsAsset, read: readModelCatalog),
      (asset: helpAsset, read: readHelpPages),
      ...providerConfigFiles,
      ...appTuningConfigFiles,
      ...promptConfigFiles,
      ...phoneModelConfigFiles,
      ...appTextConfigFiles,
    ];

/// Reads every file from the app bundle at once. A missing file is logged
/// and leaves that part's previous values, so holo still starts.
Future<void> loadConfigFiles() => Future.wait([
      for (final file in configFiles)
        rootBundle.loadString(file.asset, cache: false).then(
              file.read,
              onError: (Object e) => debugPrint('Config: ${file.asset} is missing: $e'),
            ),
    ]);

/// Tests: reads every file from disk (the test runner's working directory
/// is the project root).
void readConfigFilesFromDisk() {
  for (final file in configFiles) {
    file.read(File(file.asset).readAsStringSync());
  }
}
