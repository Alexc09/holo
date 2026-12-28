import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app.dart';
import 'config_files.dart';
import 'core/config/app_tuning.dart';
import 'core/config/custom_models.dart';
import 'core/config/phone_model_facts.dart';
import 'core/database/app_database.dart' show AppDatabase;
import 'core/services/document_picker.dart';
import 'core/services/foreground_clipboard.dart';
import 'core/services/local_llm_channel.dart';
import 'core/theme/holo_theme_ext.dart';
import 'core/widgets/in_place_reload.dart';
import 'features/backup/services/backup_service.dart';
import 'features/local_ai/providers/ai_place.dart' show AiPlace, primeAiPlace, primedAiPlaceProvider;
import 'features/local_ai/services/common_english_words.dart' show scowlLicense;
import 'features/local_ai/services/local_ai_lane.dart';
import 'features/recording/services/recording_notification.dart';
import 'features/settings/providers/ai_place_settings.dart' show aiPlaceSettingsOverrides;
import 'features/settings/providers/settings_provider.dart' show forgetKeysOfDeletedInstall, recordInstalledBefore112;
import 'features/transcription/services/audio_share.dart';

/// FFmpeg is LGPL-3.0 and is linked dynamically as separate .so files. The
/// licence itself is picked up automatically, but the LGPL also requires
/// telling users where to obtain the source, which `showLicensePage` cannot
/// know, and including the GPL-3.0 text (section 4(b)), which no dependency
/// supplies. Hence these extra entries.
void _registerFfmpegLicense() {
  LicenseRegistry.addLicense(() async* {
    // The text and its links: `ffmpeg.licence` in assets/config/app.json.
    yield LicenseEntryWithLineBreaks(['FFmpeg', 'ffmpeg-kit'], appTuning.ffmpegLicence);
    yield LicenseEntryWithLineBreaks(
      ['FFmpeg', 'ffmpeg-kit'],
      await rootBundle.loadString('assets/licenses/GPL-3.0.txt'),
    );
  });
}

/// The settings gear (assets/icons/ui/gear.svg) is Lucide's `settings` icon,
/// whose ISC licence asks for its notice to travel with copies.
void _registerLucideLicense() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['Lucide'],
      await rootBundle.loadString('assets/icons/LICENSE-lucide.txt'),
    );
  });
}

/// Bundled fonts (SIL OFL 1.1) must ship their licence text.
void _registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['Inter'],
      await rootBundle.loadString('assets/fonts/OFL-Inter.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['Figtree'],
      await rootBundle.loadString('assets/fonts/OFL-Figtree.txt'),
    );
  });
}

/// Phone AI (1.1.8). Two libraries ship inside the APK: onnxruntime
/// (`libonnxruntime.so` inside sherpa_onnx, whose own licence doesn't carry
/// Microsoft's MIT notice) and LiteRT-LM (an Android AAR, so Flutter doesn't
/// list it; its file holds Apache-2.0 and the notices it bundles). The
/// models are downloaded, not shipped, but their licences ask for credit
/// (SenseVoice's FunASR licence §2.2 requires it): one entry per model, from
/// assets/config/phone_models.json. Both libraries'
/// full third-party notices ship too (Apache-2.0 §4(d) asks for NOTICE
/// files): onnxruntime's from the 1.28.0 PyPI wheel (no 1.28.2 is published;
/// sherpa_onnx 2.0.1 bundles 1.28.2), LiteRT-LM's from the 0.19.1 AAR. The
/// SCOWL word list (the language check) asks for its notice as well.
void _registerPhoneAiLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['onnxruntime'],
      await rootBundle.loadString('assets/licenses/MIT-onnxruntime.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['LiteRT-LM'],
      await rootBundle.loadString('assets/licenses/LiteRT-LM-LICENSE.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['onnxruntime'],
      await rootBundle.loadString('assets/licenses/onnxruntime-ThirdPartyNotices.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['LiteRT-LM'],
      await rootBundle.loadString('assets/licenses/LiteRT-LM-THIRD_PARTY_NOTICE.txt'),
    );
    yield const LicenseEntryWithLineBreaks(['SCOWL'], scowlLicense);
    for (final pack in phoneModelFacts.packs) {
      yield LicenseEntryWithLineBreaks(
        [pack.name],
        [pack.credit, '${pack.licence.name}: ${pack.licence.url}', pack.modelPage].join('\n\n'),
      );
    }
  });
}

void main() async {
  // Flutter's binding, but no clipboard reads while holo isn't in front.
  HoloBinding.ensureInitialized();
  try {
    HomeWidget.setAppGroupId('HomeWidgetPreferences');
  } catch (_) {
    // Only iOS widgets use an app group; where the plugin has no such call it
    // can throw, and the home-screen widget works without it.
  }
  // Full-bleed: content draws behind the status and gesture bars (Samsung
  // edge-to-edge fix; content keeps SafeArea). Icon ink follows the theme
  // through AnnotatedRegions (app.dart, HoloScreenBackground, AppBarTheme);
  // this is the pre-first-frame default for the default light theme.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(HoloTheme.overlayStyleFor(dark: false));
  FlutterForegroundTask.initCommunicationPort();
  initRecordingForegroundTask();
  _registerFfmpegLicense();
  _registerFontLicenses();
  _registerLucideLicense();
  _registerPhoneAiLicenses();

  // Before anything reads the settings or the database: a restore that was
  // cut off leaves the library as it was.
  await BackupService.finishInterruptedRestore();

  // Every editable file (assets/config/, assets/text/), read while prefs load.
  final configFiles = loadConfigFiles();
  bool onboardingComplete = false;
  for (int i = 0; i < 3; i++) {
    try {
      final prefs = await SharedPreferences.getInstance();
      onboardingComplete = prefs.getBool(PrefKeys.onboardingComplete) ?? false;
      if (Platform.isIOS) {
        await forgetKeysOfDeletedInstall(prefs, databaseExists: await File(await AppDatabase.databasePath()).exists());
      }
      // Before any screen can finish onboarding: was holo in use before 1.1.2?
      await recordInstalledBefore112(prefs);
      // Custom models must be in memory before any cost lookup or model
      // picker. They read the model catalog (which ids are holo's own).
      await configFiles;
      await CustomModelStore.loadAtStart();
      break;
    } on PlatformException {
      await Future.delayed(Duration(milliseconds: 200 * (i + 1)));
    }
  }

  await configFiles;

  // Phone AI (1.1.8): one phone job at a time, LLM calls included (core
  // can't import the lane), and Where AI runs known from the first frame.
  // Cloud for anyone upgrading from 1.1.7 (nothing saved yet) and on a phone
  // that can't run phone AI: holo behaves exactly as before.
  LocalLlm.instance = LocalLlm(lane: LocalAiLane.instance.run);
  var aiPlace = AiPlace.cloud;
  try {
    aiPlace = await primeAiPlace();
  } on PlatformException catch (e) {
    // Prefs or the SDK level unreadable: start in the cloud; the notifier
    // reads the saved place again.
    debugPrint('Where AI runs not read at start: $e');
  }

  if (Platform.isIOS) {
    // iPhone can't relaunch holo after a restore: it reloads in place
    // (AppRestart), reading again what was read above.
    runApp(InPlaceReload(
      prepare: () async {
        await BackupService.finishInterruptedRestore();
        final prefs = await SharedPreferences.getInstance();
        onboardingComplete = prefs.getBool(PrefKeys.onboardingComplete) ?? false;
        await CustomModelStore.loadAtStart();
        aiPlace = await primeAiPlace();
      },
      builder: (_) => ProviderScope(
        overrides: [primedAiPlaceProvider.overrideWithValue(aiPlace), ...aiPlaceSettingsOverrides],
        child: HoloApp(showOnboarding: !onboardingComplete),
      ),
    ));
  } else {
    runApp(
      ProviderScope(
        overrides: [primedAiPlaceProvider.overrideWithValue(aiPlace), ...aiPlaceSettingsOverrides],
        child: HoloApp(showOnboarding: !onboardingComplete),
      ),
    );
  }

  // Custom-model keys: read after the first frame is queued (E13), not
  // before it. The settings load, which the first screen starts, reads them
  // again along with the provider keys.
  unawaited(CustomModelKeys.load());

  // Unsaved or shared backup zips from earlier runs (hundreds of MB each).
  unawaited(BackupService.deleteStaleBackups());
  // Copies file_picker left behind before holo had its own picker.
  unawaited(DocumentPicker.deleteLegacyCache());
  // Shared audio copies (cache/share_plus) older than an hour.
  unawaited(sweepShareCaches());
}
