// Speech models their provider switches off on a set day (models.json
// `endsOn`): whether that day has come, and what the menus and a
// transcription then say.
import 'package:intl/intl.dart';

import '../config/api_provider.dart';
import '../config/app_text.dart';
import 'constants.dart';
import 'model_catalog.dart';
import 'pricing.dart';

/// Whether speech model [modelId]'s provider has switched it off: true from
/// the start of its `endsOn` day, by the phone's own date ([ApiPricing.now],
/// the clock of every dated model fact).
bool speechModelEnded(String modelId) {
  final ends = modelCatalog.speechModelEnds[modelId];
  return ends != null && !ApiPricing.now().toLocal().isBefore(ends);
}

/// The warning that leads [model]'s line in a menu: its notice ("Ends Feb
/// 2027"), then "Ended Feb 2027" once it has ended; null for none.
String? modelNotice(AIModel model) => speechModelEnded(model.id)
    ? AppText.modelEnded(DateFormat('MMM yyyy', 'en_US').format(modelCatalog.speechModelEnds[model.id]!))
    : model.notice;

/// Why a transcription with an ended model of the provider called
/// [providerLabel] didn't run: "OpenAI ended this model. Pick another speech
/// model."
String speechModelEndedMessage(String providerLabel) =>
    '${AppText.speechModelEnded(providerLabel)}. ${AppText.speechModelEndedPick}';

/// Whether a failed transcription's saved [reason] is
/// [speechModelEndedMessage]: Retry can't help, another model can.
bool isSpeechModelEndedReason(String reason) =>
    ApiProvider.speechProviders.any((p) => reason == speechModelEndedMessage(p.label));
