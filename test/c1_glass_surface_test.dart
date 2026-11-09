import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBackdropFilter;
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/glass_surface.dart';

Widget _wrap(Widget child, {bool reduceTransparency = false, bool highContrast = false}) => MaterialApp(
      theme: _theme(reduceTransparency),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(highContrast: highContrast),
          child: Center(child: child),
        ),
      ),
    );

const _box = SizedBox(width: 120, height: 48);

final _themes = <bool, ThemeData>{};
// One instance per variant: a fresh ThemeData on every pump would start
// MaterialApp's theme lerp and keep animations running.
ThemeData _theme(bool reduceTransparency) =>
    _themes[reduceTransparency] ??= AppTheme.fromMode(HoloThemeId.pastel, reduceTransparency: reduceTransparency);

void main() {
  testWidgets('glass surface blurs its backdrop, inside a repaint boundary', (tester) async {
    await tester.pumpWidget(_wrap(const GlassSurface(child: _box)));
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(
      find.ancestor(of: find.byType(BackdropFilter), matching: find.byType(RepaintBoundary)),
      findsWidgets,
    );
  });

  testWidgets('reduce transparency makes it solid: no BackdropFilter', (tester) async {
    await tester.pumpWidget(_wrap(const GlassSurface(child: _box), reduceTransparency: true));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('OS high contrast makes it solid', (tester) async {
    await tester.pumpWidget(_wrap(const GlassSurface(child: _box), highContrast: true));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('never glass on glass: a nested surface goes solid', (tester) async {
    await tester.pumpWidget(_wrap(const GlassSurface(
      strong: true,
      padding: EdgeInsets.all(16),
      child: GlassSurface(child: _box),
    )));
    expect(find.byType(GlassSurface), findsNWidgets(2));
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('a GlassScope (custom blurred surface) makes glass inside it solid', (tester) async {
    await tester.pumpWidget(_wrap(const GlassScope(child: GlassSurface(child: _box))));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('solid: true forces the solid variant', (tester) async {
    await tester.pumpWidget(_wrap(const GlassSurface(solid: true, child: _box)));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('no BackdropFilter left in the tree while invisible', (tester) async {
    await tester.pumpWidget(_wrap(const GlassSurface(opacity: 0, child: _box)));
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pumpWidget(_wrap(const GlassSurface(opacity: 0.5, child: _box)));
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('resolvesSolid reports the branch for callers picking ink', (tester) async {
    late bool outer, inner;
    await tester.pumpWidget(_wrap(GlassSurface(
      child: Builder(builder: (context) {
        inner = GlassSurface.resolvesSolid(context);
        return _box;
      }),
    )));
    await tester.pumpWidget(_wrap(Builder(builder: (context) {
      outer = GlassSurface.resolvesSolid(context);
      return _box;
    })));
    expect(inner, isTrue);
    expect(outer, isFalse);
  });

  testWidgets('under a BackdropGroup it shares the read, unless shareBackdrop is false', (tester) async {
    await tester.pumpWidget(_wrap(BackdropGroup(child: const GlassSurface(child: _box))));
    expect(tester.renderObject<RenderBackdropFilter>(find.byType(BackdropFilter)).backdropKey, isNotNull);
    await tester.pumpWidget(_wrap(BackdropGroup(child: const GlassSurface(shareBackdrop: false, child: _box))));
    expect(tester.renderObject<RenderBackdropFilter>(find.byType(BackdropFilter)).backdropKey, isNull);
  });
}
