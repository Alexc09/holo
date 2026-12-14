// QA1 (2026-11-21) regressions.
// B1: in a transcript's select mode, tapping a line's TEXT must toggle it
// once. The text's Listener and the row's GestureDetector both toggled, so the
// two cancelled and "0 lines selected" stayed.
// B6: the "Not transcribed yet" card names the provider once
// ("Deepgram Nova-3", not "Deepgram · Deepgram Nova-3").
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/widgets/editable_segment_tile.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart' show TranscribeCta;

const _seg = TranscriptSegment(
  id: 1,
  transcriptId: 't',
  speakerId: 'A',
  speakerLabel: 'Emma',
  startMs: 4000,
  endMs: 11000,
  segmentText: 'Okay, let us start.',
  orderIndex: 0,
);

Widget _app({required bool selectMode, required VoidCallback onToggle, required VoidCallback onSeek}) => ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 360,
              child: EditableSegmentTile(
                segment: _seg,
                speakerColor: const Color(0xFF3B82F6),
                editMode: false,
                selectMode: selectMode,
                isSelected: false,
                searchQuery: '',
                onTapTimestamp: onSeek,
                onToggleSelect: onToggle,
                onTextEdited: (_) {},
                onSpeakerTap: () {},
                onLongPressSelect: () {},
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('select mode: a tap on the text toggles the line once', (tester) async {
    var toggles = 0;
    var seeks = 0;
    await tester.pumpWidget(_app(selectMode: true, onToggle: () => toggles++, onSeek: () => seeks++));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.textContaining('Okay, let us start.'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(toggles, 1);
    expect(seeks, 0);
  });

  testWidgets('select mode: a tap on the padding toggles the line once', (tester) async {
    var toggles = 0;
    await tester.pumpWidget(_app(selectMode: true, onToggle: () => toggles++, onSeek: () {}));
    await tester.pump(const Duration(milliseconds: 500));
    final row = tester.getRect(find.byType(EditableSegmentTile));
    await tester.tapAt(row.topRight + const Offset(-4, 4));
    await tester.pump(const Duration(milliseconds: 600));
    expect(toggles, 1);
  });

  testWidgets('normal mode: a tap on the text seeks once and does not toggle', (tester) async {
    var toggles = 0;
    var seeks = 0;
    await tester.pumpWidget(_app(selectMode: false, onToggle: () => toggles++, onSeek: () => seeks++));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.textContaining('Okay, let us start.'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(seeks, 1);
    expect(toggles, 0);
  });

  testWidgets('Not transcribed yet: each speech model names its provider once', (tester) async {
    const expected = {
      AppConstants.transcriptionModelGemini: 'Turn the audio into text with Google Gemini · Gemini 3.5 Transcribe.',
      'gemini-transcribe-1': 'Turn the audio into text with Google Gemini · Gemini Transcribe 1.',
      AppConstants.transcriptionModelDiarize: 'Turn the audio into text with OpenAI · GPT-4o Transcribe.',
      AppConstants.transcriptionModelMuse: 'Turn the audio into text with Meta · Muse Voice Transcribe 1.0.',
      AppConstants.transcriptionModelDeepgram: 'Turn the audio into text with Deepgram Nova-3.',
    };
    expect(AppConstants.transcriptionModels.map((m) => m.id).toSet(), expected.keys.toSet());
    for (final m in AppConstants.transcriptionModels) {
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TranscribeCta(providerLabel: m.providerLabel, modelLabel: m.displayName, estimate: null, onTranscribe: () {}),
            ),
          ),
        ),
      ));
      expect(find.text(expected[m.id]!), findsOneWidget, reason: m.id);
    }
  });
}
