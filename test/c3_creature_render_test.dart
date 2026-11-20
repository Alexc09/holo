import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/creature.dart';

import 'support/app_harness.dart';

/// The idle renderer splits layered.svg into parts and re-composes them. For
/// creatures whose loops start at rest, the first idle frame must match the
/// static art (checks the split, the group transforms and the dark recolour).
void main() {
  for (final dark in [false, true]) {
    for (final kind in [ModelCreature.fox, ModelCreature.owl, ModelCreature.hummingbird]) {
      testWidgets('idle frame 0 matches the static art: ${kind.name}${dark ? ' (dark)' : ''}', (tester) async {
        Future<ByteDataPixels> shot(CreatureMotion motion) async {
          final key = GlobalKey();
          await tester.pumpWidget(testApp(
            Center(child: RepaintBoundary(key: key, child: Creature(kind: kind, size: 96, motion: motion))),
            theme: dark ? HoloThemeId.midnight : HoloThemeId.light,
          ));
          for (var i = 0; i < 3; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
            await tester.pump();
          }
          final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final bytes = await tester.runAsync(() async {
            final img = await boundary.toImage();
            return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          });
          return ByteDataPixels(bytes!);
        }

        final still = await shot(CreatureMotion.still);
        final idle = await shot(CreatureMotion.idle);
        expect(find.byType(Flow), findsOneWidget, reason: 'idle uses the layered renderer');
        var maxDiff = 0, bad = 0;
        for (var i = 0; i < still.length; i++) {
          final d = (still[i] - idle[i]).abs();
          if (d > maxDiff) maxDiff = d;
          if (d > 48) bad++;
        }
        // Antialiasing at layer seams differs slightly; the art must not move.
        expect(bad / still.length, lessThan(0.01), reason: 'maxDiff $maxDiff, $bad channels off');
      });
    }
  }
}

class ByteDataPixels {
  ByteDataPixels(this.data);
  final ByteData data;
  int get length => data.lengthInBytes;
  int operator [](int i) => data.getUint8(i);
}
