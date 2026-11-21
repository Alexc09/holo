// Report an AI reply or summary (Google Play's AI-generated content policy).
// holo has no server: a report is an email draft in the user's own email
// app, to [aiReportEmail], which they choose to send or not. The draft holds
// only the reason, the user's note, the model, the reported text (cut at
// [aiReportMaxChars]) and the holo and Android versions. Never API keys, the
// transcript or anything else.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../config/app_tuning.dart';

/// `links.aiReportEmail` in assets/config/app.json.
String get aiReportEmail => appTuning.link('aiReportEmail');

/// The reported text is cut after this many characters (app.json `aiReport`).
int get aiReportMaxChars => appTuning.aiReportMaxChars;

enum AiReportReason {
  offensive('Offensive or hateful'),
  harmful('Harmful or dangerous'),
  other('Something else');

  const AiReportReason(this.label);
  final String label;
}

/// [text] cut to [max] characters (never inside a surrogate pair), with a
/// line saying how much was left out.
String truncateForReport(String text, {int? max}) {
  max ??= aiReportMaxChars;
  if (text.length <= max) return text;
  var end = max;
  final last = text.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--; // a high surrogate: keep the pair whole
  return '${text.substring(0, end)}\n[… cut: ${text.length - end} more characters]';
}

@immutable
class AiReport {
  const AiReport({
    required this.reason,
    required this.note,
    required this.provider,
    required this.model,
    required this.text,
    required this.appVersion,
    required this.androidVersion,
  });

  final AiReportReason reason;
  final String note;

  /// "OpenAI", "Google Gemini", …
  final String provider;

  /// The model's name, with its id when they differ: "GPT-6 Luna (gpt-6-luna)".
  final String model;
  final String text;

  /// "1.1.2 (4)".
  final String appVersion;

  /// "16 (API 36)".
  final String androidVersion;

  String get subject => 'holo AI report: ${reason.label}';

  String get body {
    final n = note.trim();
    return [
      'Reason: ${reason.label}',
      'Note: ${n.isEmpty ? '(none)' : n}',
      'Model: $provider · $model',
      'holo version: $appVersion',
      'Android version: $androidVersion',
      '',
      'Reported text:',
      truncateForReport(text.trim()),
    ].join('\n');
  }

  /// `mailto:` with the subject and body percent-encoded (spaces as %20, not
  /// "+", which some email apps show literally).
  Uri get mailto => Uri.parse(
      'mailto:$aiReportEmail?subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}');

  /// What goes on the clipboard when there is no email app.
  String get clipboardText => 'To: $aiReportEmail\nSubject: $subject\n\n$body';
}

/// The native side (MainActivity, channel `holo/hotkey`).
class AiReportSender {
  AiReportSender._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Opens the email app with [r] as a draft (ACTION_SENDTO). False when no
  /// email app is installed. Replaced in tests.
  static Future<bool> Function(AiReport r) openEmail = (r) async {
    try {
      return await _channel.invokeMethod<bool>('sendEmail', {
            'uri': r.mailto.toString(),
            'to': aiReportEmail,
            'subject': r.subject,
            'body': r.body,
          }) ??
          false;
    } catch (e) {
      if (kDebugMode) debugPrint('[AiReport] $e');
      return false;
    }
  };

  /// "1.1.2 (4)". Replaced in tests.
  static Future<String> Function() appVersion = () async {
    try {
      final p = await PackageInfo.fromPlatform();
      return '${p.version} (${p.buildNumber})';
    } catch (_) {
      return 'unknown';
    }
  };

  /// "16 (API 36)". Replaced in tests.
  static Future<String> Function() androidVersion = () async {
    try {
      return await _channel.invokeMethod<String>('androidVersion') ?? 'unknown';
    } catch (_) {
      return 'unknown';
    }
  };
}
