// Restore from backup, right after the file is picked: holo copies it into
// its cache before the restore can read it (a 1.2 GB file takes about 10 s).
// "Copying the file you picked…" with a bar, the bytes so far and Cancel,
// in the same panel as the restore's own progress dialog.

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../core/services/document_picker.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/widgets/holo_dialog.dart';
import '../../settings/widgets/settings_kit.dart';

class PickCopyDialog extends StatelessWidget {
  const PickCopyDialog({super.key, required this.onCancel});

  /// Stops the copy ([DocumentPicker.cancelCopy]); the caller closes the
  /// dialog when the pick returns.
  final VoidCallback onCancel;

  /// Back can't close it: Cancel is the way out, and it says what happens.
  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: ValueListenableBuilder<PickCopyProgress?>(
          valueListenable: DocumentPicker.copying,
          builder: (context, p, _) {
            final h = context.holo;
            final copied = p?.copied ?? 0;
            final total = p?.total;
            final known = total != null && total > 0;
            return HoloDialogPanel(
              title: AppText.copyingPickedTitle,
              icon: HoloIcons.upload,
              message: AppText.copyingPickedMessage,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HairlineProgress(
                    value: known ? (copied / total).clamp(0.0, 1.0) : null,
                    height: 6,
                    color: h.accentInk,
                    trackColor: h.raisedHigh,
                    semanticsLabel: AppText.copyingPickedTitle,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    known
                        ? AppText.copyingPickedProgress(formatModelSize(copied), formatModelSize(total))
                        : formatModelSize(copied),
                    style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, fontFeatures: HoloFonts.tabular),
                  ),
                ],
              ),
              actions: [HoloButton(label: 'Cancel', kind: HoloButtonKind.text, onTap: onCancel)],
            );
          },
        ),
      );
}
