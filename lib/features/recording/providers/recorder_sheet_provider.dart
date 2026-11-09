import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/headless_recording_controller.dart';

/// True while the recorder sheet is on screen: from the push until the sheet
/// has left (it flips back to false 240 ms into a Stop close, 120 ms into a
/// Discard / back collapse, which is when Home's Record pill returns).
///
/// Home pauses its idle loops, hides the Record pill and turns its tickers off
/// while this is true (the `/record` route is not opaque).
final recorderSheetOpenProvider = StateProvider<bool>((ref) => false);

/// True from Stop / Discard in the sheet until the recording has been saved or
/// deleted. The headless controller stays "active" while it saves, so this
/// keeps the slim "Recording · Open" bar from flashing up meanwhile.
final recorderFinishingProvider = StateProvider<bool>((ref) => false);

/// True while the Record pill starts a recording, before the sheet opens
/// (see `openRecorderSheet`): the recording is already active, so this keeps
/// the slim bar from flashing up for those frames.
final recorderStartingProvider = StateProvider<bool>((ref) => false);

/// Whether Home should show the slim "Recording 12:03 · Open" bar (D-H6 B): a
/// recording is running (e.g. started from the home-screen widget, or the
/// sheet was collapsed with Android back) and the sheet is not on screen.
final recorderBarVisibleProvider = Provider<bool>((ref) {
  final active = ref.watch(headlessRecordingProvider.select((s) => s.isActive));
  return active &&
      !ref.watch(recorderSheetOpenProvider) &&
      !ref.watch(recorderFinishingProvider) &&
      !ref.watch(recorderStartingProvider);
});
