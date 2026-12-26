import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/model_end.dart' show isSpeechModelEndedReason, speechModelEndedMessage;
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/phone_glyph.dart';

/// Formats a job/summary date.
String formatDay(DateTime d, {bool withTime = true}) {
  final now = DateTime.now();
  final sameDay = d.year == now.year && d.month == now.month && d.day == now.day;
  if (sameDay) return withTime ? 'Today, ${DateFormat.jm().format(d)}' : 'Today';
  final yesterday = now.subtract(const Duration(days: 1));
  if (d.year == yesterday.year && d.month == yesterday.month && d.day == yesterday.day) {
    return withTime ? 'Yesterday, ${DateFormat.jm().format(d)}' : 'Yesterday';
  }
  return d.year == now.year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);
}

/// Speaker id → colour, in order of first appearance (design: the first
/// speaker is blue, the second red, the third green…). Shared by the
/// transcript rows and legend, the summary owners and the chat sources.
Map<String, Color> orderedSpeakerColors(BuildContext context, Iterable<TranscriptSegment> segments) =>
    orderedSpeakerColorsFor(context, segments.map((s) => s.speakerId));

/// The one speaker-colour rule, over speaker ids in reading order: the first
/// speaker to appear is blue, the next red, then green… (F1). The saved
/// transcript, legend, summary, chat sources and the live "COMING IN" rows
/// all go through here, so a change (e.g. D3's cross-chunk speaker
/// unification) flows through everywhere.
Map<String, Color> orderedSpeakerColorsFor(BuildContext context, Iterable<String> speakerIds) {
  final holo = context.holo;
  final order = HoloTheme.speakerOrder(speakerIds);
  return {for (final e in order.entries) e.key: holo.speakerColorAt(e.value)};
}

/// The Voice-bars mark as a button's leading glyph.
class HoloLogoLeading extends StatelessWidget {
  const HoloLogoLeading({super.key, required this.color, this.thinking = false});
  final Color color;
  final bool thinking;
  @override
  Widget build(BuildContext context) => HoloLogo(size: 20, color: color, thinking: thinking);
}

/// Primary accent-gradient button with an optional leading icon.
class HoloPrimaryButton extends StatelessWidget {
  const HoloPrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.expand = false,
    this.enabled = true,
    this.focusNode,
    this.onLongPress,
    this.semanticHint,
  });

  final String label;
  final VoidCallback? onTap;
  final HoloIcons? icon;
  final Widget? leading;
  final bool expand;
  final bool enabled;

  /// A hold (Transcribe's model menu) and what a screen reader says for it.
  final VoidCallback? onLongPress;
  final String? semanticHint;

  /// To move focus here (Transcribe after Change model, D3 note 18).
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final ink = holo.onGradient;
    final child = Container(
      constraints: const BoxConstraints(minHeight: HoloSpace.touchTarget),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5, vertical: HoloSpace.s3),
      decoration: BoxDecoration(
        gradient: holo.accentGradient,
        borderRadius: BorderRadius.circular(HoloRadius.pill),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: HoloSpace.s2)]
          else if (icon != null) ...[HoloIcon(icon!, size: 20, color: ink), const SizedBox(width: HoloSpace.s2)],
          Flexible(
            child: Text(
              label,
              style: holo.textStyles.button.copyWith(color: ink),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
    return Opacity(
      opacity: enabled && onTap != null ? 1 : .45,
      child: HoloPressable(
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
        semanticHint: onLongPress == null ? null : semanticHint,
        semanticLabel: label,
        focusNode: focusNode,
        focusRadius: HoloRadius.pill,
        child: child,
      ),
    );
  }
}

/// Quiet tonal button (surface fill).
class HoloTonalButton extends StatelessWidget {
  const HoloTonalButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.danger = false,
    this.expand = false,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onTap;
  final HoloIcons? icon;
  final bool danger;
  final bool expand;

  /// Takes focus when shown, so Escape and Enter work at once (the "Why
  /// Gemini Flash?" step's Back).
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final ink = danger ? holo.danger : holo.text;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      autofocus: autofocus,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s2),
        decoration: BoxDecoration(
          color: holo.surface,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[HoloIcon(icon!, size: 18, color: ink), const SizedBox(width: HoloSpace.s2)],
            // Wraps instead of overflowing at large text on a narrow phone.
            Flexible(
              child: Text(label,
                  textAlign: TextAlign.center, style: holo.textStyles.chip.copyWith(fontWeight: FontWeight.w600, color: ink)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Text-only button (accent ink): `.btn.btn-text`, a 14/600 label and a
/// 20 dp icon, 12 dp side padding, 44 dp tall.
class HoloTextButton extends StatelessWidget {
  const HoloTextButton({super.key, required this.label, required this.onTap, this.icon, this.color});

  final String label;
  final VoidCallback? onTap;
  final HoloIcons? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final ink = color ?? holo.accentInk;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[HoloIcon(icon!, size: 20, color: ink), const SizedBox(width: HoloSpace.s2)],
            // Wraps instead of overflowing at large text on a narrow phone.
            Flexible(
              child: Text(label,
                  textAlign: TextAlign.center,
                  style: holo.textStyles.secondary.copyWith(fontWeight: FontWeight.w600, height: 1.2, color: ink)),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Nothing to read yet" + Transcribe.
class TranscribeCta extends StatelessWidget {
  const TranscribeCta({
    super.key,
    required this.providerLabel,
    required this.modelLabel,
    required this.estimate,
    required this.onTranscribe,
    this.phoneModel,
    this.phoneSpeakers = true,
    this.hasEnded = false,
    this.onPickModel,
  });

  final String providerLabel;
  final String modelLabel;
  final String? estimate;
  final VoidCallback onTranscribe;

  /// A long-press on Transcribe: "Transcribe with…", from the button.
  final ValueChanged<BuildContext>? onPickModel;

  /// Speech runs on the phone with this model ("X-ASR"): free, no key,
  /// nothing uploaded. Null in the cloud.
  final String? phoneModel;

  /// With [phoneModel]: speaker detection is on ("with who said what").
  final bool phoneSpeakers;

  /// The provider has switched this model off: the card says so instead of
  /// offering it, and Transcribe's toast leads to the models.
  final bool hasEnded;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final phone = phoneModel;
    if (phone != null) {
      return StateCard(
        key: const ValueKey('transcribe-phone'),
        icon: HoloIcon(HoloIcons.waveform, size: 24, color: holo.accentInk),
        title: 'Not transcribed yet',
        body: 'Turn the audio into text with $phone${phoneSpeakers ? ', with who said what' : ''}. '
            'Free: runs on this phone, and nothing is uploaded.',
        action: Column(
          children: [
            TranscribeButton(label: 'Transcribe', onTap: onTranscribe, onPickModel: onPickModel),
            const SizedBox(height: HoloSpace.s3),
            const PhoneSourceLine(text: 'On this phone · free', center: true),
          ],
        ),
        titleStyle: t.barTitle,
      );
    }
    // Name the provider once: "Deepgram Nova-3", not "Deepgram · Deepgram Nova-3".
    final model = modelLabel.startsWith(providerLabel) ? modelLabel : '$providerLabel · $modelLabel';
    return StateCard(
      icon: HoloIcon(HoloIcons.waveform, size: 24, color: holo.accentInk),
      title: 'Not transcribed yet',
      body: hasEnded
          ? speechModelEndedMessage(providerLabel)
          : 'Turn the audio into text with $model'
              '${estimate != null ? '. $estimate, charged to your own key' : ''}.',
      action: TranscribeButton(label: 'Transcribe', onTap: onTranscribe, onPickModel: onPickModel),
      titleStyle: t.barTitle,
    );
  }
}

/// Transcribe or Transcribe again on the recording page. A long-press
/// ([onPickModel], given the button's own context to grow from) opens
/// "Transcribe with…".
class TranscribeButton extends StatelessWidget {
  const TranscribeButton({super.key, required this.label, required this.onTap, this.onPickModel});
  final String label;
  final VoidCallback? onTap;
  final ValueChanged<BuildContext>? onPickModel;

  @override
  Widget build(BuildContext context) {
    final pick = onPickModel;
    return HoloPrimaryButton(
      label: label,
      icon: HoloIcons.waveform,
      onTap: onTap,
      onLongPress: pick == null ? null : () => pick(context),
      semanticHint: AppText.transcribeWithHint,
    );
  }
}

/// AI on this phone only without the speech models: "Not transcribed yet"
/// with [line] ("…isn't downloaded yet…", "X-ASR is downloading · 42%…")
/// and Download, or Show download while it's on its way ([busy]).
class PhoneSpeechMissingCard extends StatelessWidget {
  const PhoneSpeechMissingCard({super.key, required this.line, required this.busy, required this.onTap});
  final String line;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return StateCard(
      key: const ValueKey('phone-speech-missing'),
      icon: HoloIcon(HoloIcons.waveform, size: 24, color: holo.accentInk),
      title: 'Not transcribed yet',
      body: line,
      titleStyle: holo.textStyles.barTitle,
      action: HoloPrimaryButton(label: busy ? 'Show download' : 'Download', icon: HoloIcons.download, onTap: onTap),
    );
  }
}

/// Where a transcript was made, over it: "X-ASR · on this phone · **Free**"
/// with a phone glyph, or "Gemini 3.5 Transcribe · $0.01" with a globe after
/// a cloud re-transcribe ([cloud]).
class PhoneSourceLine extends StatelessWidget {
  const PhoneSourceLine({super.key, required this.text, this.free = false, this.cloud = false, this.center = false});
  final String text;

  /// Ends in an accent "Free".
  final bool free;
  final bool cloud;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final style = HoloType.tabular(holo.textStyles.caption.copyWith(color: holo.textMuted, fontWeight: FontWeight.w400));
    return Semantics(
      container: true,
      label: free ? '$text, free' : text,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
        mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
        children: [
          cloud ? HoloIcon(HoloIcons.globe, size: 16, color: holo.textSubtle) : PhoneGlyph(color: holo.textSubtle),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                text: text,
                children: [
                  if (free) ...[
                    const TextSpan(text: ' · '),
                    TextSpan(text: 'Free', style: TextStyle(color: holo.accentText, fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}

/// A failure [reason] without its own closing period, so a date can follow
/// it ("Add a key in Models & defaults · Today, 3:14 PM.").
String failureReasonBase(String reason) {
  final r = reason.trimRight();
  return r.endsWith('.') ? r.substring(0, r.length - 1).trimRight() : r;
}

/// A failure card's reason line: the reason, then " · [when]" if given,
/// ending in exactly one period. With no date, a reason that ends in "?" or
/// "!" gets no period added.
String failureReasonLine(String reason, String? when) {
  final base = failureReasonBase(reason);
  if (when != null) return '$base · $when.';
  return base.endsWith('?') || base.endsWith('!') ? base : '$base.';
}

/// "Transcription didn't finish" with Retry and Dismiss (D2 status).
class TranscriptionFailedCard extends StatelessWidget {
  const TranscriptionFailedCard({
    super.key,
    required this.reason,
    this.at,
    required this.onRetry,
    required this.onDismiss,
    this.onPickModel,
  });

  final String reason;
  final DateTime? at;
  final VoidCallback onRetry;

  /// Opens "Transcribe with…" at the button. In place of Retry when the
  /// provider has ended the model ([isSpeechModelEndedReason]).
  final ValueChanged<BuildContext>? onPickModel;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final pickModel = onPickModel;
    return StateCard(
      danger: true,
      icon: HoloIcon(HoloIcons.alert, size: 22, color: holo.danger),
      title: 'Transcription didn’t finish',
      // Not for audio holo never finished: that recording isn't safe.
      body: '${failureReasonLine(reason, at != null ? formatDay(at!) : null)}'
          '${reason == unfinishedAudioMessage ? '' : ' Your recording is safe.'}',
      action: Wrap(
        spacing: HoloSpace.s2,
        runSpacing: HoloSpace.s2,
        alignment: WrapAlignment.center,
        children: [
          if (pickModel != null && isSpeechModelEndedReason(reason))
            Builder(
              builder: (button) => HoloPrimaryButton(label: AppText.changeSpeechModel, onTap: () => pickModel(button)),
            )
          else
            HoloPrimaryButton(label: 'Retry', icon: HoloIcons.refresh, onTap: onRetry),
          HoloTextButton(label: 'Dismiss', onTap: onDismiss, color: holo.textMuted),
        ],
      ),
    );
  }
}

/// A finished transcript with no lines (Q3 #9): the audio was silent or
/// too quiet, or the model heard nothing. [onTranscribeAgain] offers
/// "Transcribe again" (the Transcript tab); the Summary tab passes a
/// [body] instead and no action, since there is nothing to summarize.
class NoSpeechCard extends StatelessWidget {
  const NoSpeechCard({super.key, this.body, this.onTranscribeAgain, this.onPickModel});

  final String? body;
  final VoidCallback? onTranscribeAgain;

  /// A long-press on Transcribe again: "Transcribe with…".
  final ValueChanged<BuildContext>? onPickModel;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return StateCard(
      icon: HoloIcon(HoloIcons.waveform, size: 24, color: holo.accentInk),
      title: 'No speech found in this recording',
      body: body ?? 'It may be silent, or too quiet to make out. You can transcribe it again.',
      action: onTranscribeAgain == null
          ? null
          : TranscribeButton(label: 'Transcribe again', onTap: onTranscribeAgain, onPickModel: onPickModel),
      titleStyle: holo.textStyles.barTitle,
    );
  }
}

/// Summary / Chat while there is no transcript yet.
/// Offline: the job waits for a connection.
class TranscriptionOfflineCard extends StatelessWidget {
  const TranscriptionOfflineCard({super.key, this.stopButton});

  /// Stop transcribing (StopTranscribingButton); null: none.
  final Widget? stopButton;

  @override
  Widget build(BuildContext context) {
    return StateCard(
      icon: HoloIcon(HoloIcons.upload, size: 24, color: context.holo.text),
      title: 'Waiting to upload',
      body: 'You’re offline. This recording is safe on your phone and starts transcribing on its own when you’re back online.',
      action: stopButton,
    );
  }
}

class TabWaitsForTranscript extends StatelessWidget {
  const TabWaitsForTranscript({super.key, required this.transcribing});
  final bool transcribing;

  @override
  Widget build(BuildContext context) {
    return StateCard(
      icon: HoloLogo(gradient: true, thinking: transcribing, size: 24),
      title: transcribing ? 'Available when the transcript is ready' : 'Needs a transcript first',
      body: transcribing
          ? 'You can leave this screen. The transcript keeps going in the background.'
          : 'Transcribe this recording on the Transcript tab, then come back here.',
    );
  }
}

/// The centred card of the tabs' empty and waiting states: a round icon, a
/// title, a body and an optional action. Public for the phone-AI cards
/// (cloud_lock.dart, local_recording_notes.dart).
class StateCard extends StatelessWidget {
  const StateCard({
    super.key,
    this.iconFill,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.danger = false,
    this.titleStyle,
  });

  final Widget icon;
  final String title;
  final String body;
  final Widget? action;
  final bool danger;
  final TextStyle? titleStyle;

  /// The icon circle's fill (default: accent soft).
  final Color? iconFill;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(HoloSpace.s5),
      decoration: BoxDecoration(
        color: danger ? Color.alphaBlend(holo.danger.withValues(alpha: .07), holo.surface) : holo.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
      ),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: danger ? holo.danger.withValues(alpha: .12) : iconFill ?? holo.accentSoft,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: icon,
          ),
          const SizedBox(height: HoloSpace.s3),
          Text(title, style: titleStyle ?? t.barTitle, textAlign: TextAlign.center),
          const SizedBox(height: HoloSpace.s2),
          Text(body, style: t.secondary, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: HoloSpace.s4), action!],
        ],
      ),
    );
  }
}
