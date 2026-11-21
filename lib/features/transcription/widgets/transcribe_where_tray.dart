part of 'recording_trays.dart';

/// ⋮ › Transcribe again while AI uses the phone: the tray's answer.
enum TranscribeWhere {
  phone,
  cloud,

  /// The phone row's Download: the speech models aren't on the phone.
  download,
}

/// ⋮ › Transcribe again with speech on the phone (HANDOFF 6.13): where should
/// it run? Null when closed. [phoneMissing] ("Not downloaded", "Downloading
/// 42%", e.g. after a Delete): the phone row is greyed out and can't be
/// picked, and a Download under it answers [TranscribeWhere.download].
/// [cloudModel] is null while AI runs on this phone only: no cloud row.
Future<TranscribeWhere?> showTranscribeWhereTray(
  BuildContext context, {
  required String phoneHelp,
  String? phoneMissing,
  required String? cloudModel,
  required bool cloudNeedsKey,
  required String cloudEstimate,
  required Widget phoneIcon,
  BuildContext? origin,
}) {
  return MorphingTray.show<TranscribeWhere>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Transcribe again',
      builder: (ctx) {
        final holo = ctx.holo;
        Widget trail(String text) => Padding(
              padding: const EdgeInsetsDirectional.only(start: HoloSpace.s2),
              child: Text(text, style: HoloType.tabular(holo.textStyles.secondary.copyWith(color: holo.textMuted))),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s2),
              child: Text(
                cloudModel == null
                    ? 'It runs on this phone. The new transcript replaces this one.'
                    : 'Pick where it runs. The new transcript replaces this one.',
                style: holo.textStyles.secondary.copyWith(color: holo.textMuted),
                textAlign: TextAlign.center,
              ),
            ),
            _TrayRow(
              key: const ValueKey('where-phone'),
              leading: SizedBox.square(dimension: 22, child: Center(child: phoneIcon)),
              label: 'On this phone · free',
              help: phoneHelp,
              trailing: trail(phoneMissing ?? ApiPricing.freeLabel),
              onTap: phoneMissing != null ? null : () => MorphingTray.of(ctx).close(TranscribeWhere.phone),
            ),
            if (phoneMissing != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: HoloTextButton(
                    key: const ValueKey('where-phone-download'),
                    label: 'Download',
                    icon: HoloIcons.download,
                    onTap: () => MorphingTray.of(ctx).close(TranscribeWhere.download),
                  ),
                ),
              ),
            if (cloudModel != null)
              _TrayRow(
                key: const ValueKey('where-cloud'),
                leading: HoloIcon(HoloIcons.globe, size: 22, color: holo.textMuted),
                label: 'In the cloud · $cloudModel',
                help: cloudNeedsKey ? 'Needs a key' : 'Charged to your own key',
                trailing: trail(cloudNeedsKey ? 'Add key' : cloudEstimate),
                onTap: () => MorphingTray.of(ctx).close(TranscribeWhere.cloud),
              ),
            const SizedBox(height: HoloSpace.s3),
          ],
        );
      },
    ),
  );
}
