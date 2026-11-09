import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../motion/reduced_motion.dart';
import '../theme/holo_motion.dart';
import '../theme/holo_theme_ext.dart';
import '../utils/constants.dart';
import 'holo_icon.dart';

/// The creature for a model: D3's metadata for built-ins, D3's name pattern
/// for custom models. Use this everywhere a model gets a badge.
ModelCreature creatureFor(AIModel model) => ModelCreature.forModel(model);

/// How a [Creature] moves.
enum CreatureMotion {
  /// Static (default). Chat chip, summary by-line, settings fields.
  still,

  /// Per-part idle loop. Only inside an open model menu.
  idle,

  /// One 480 ms hop right after its model was picked, then static.
  hop,
}

/// A model creature badge.
///
/// Sizes in the app: 36 in model menus, 32 in pickers, 18 on the chat chip.
/// Light themes draw `full.svg`, the dark themes (`context.holo.isDark`)
/// `full-dark.svg`. The tier ≥ 3 ring is part of the art.
///
/// [CreatureMotion.idle] draws `layered.svg` split into its animated parts and
/// plays its motion loops; it pauses with `TickerMode`
/// (off-screen routes, hidden tabs). Reduced motion: always static.
///
/// Custom and unknown models ([ModelCreature.blob]) get no creature: a
/// neutral round badge of the same size (`surface`, `raised` on dark themes,
/// 1 dp `line` edge) with the chip glyph in `textMuted`, reading as "your own
/// model". It never idles; the pick hop still applies.
///
/// Decorative (excluded from semantics) unless [semanticLabel] is given; a row
/// that shows the model name already says what it is.
class Creature extends StatefulWidget {
  const Creature({
    super.key,
    required this.kind,
    this.size = 32,
    this.motion = CreatureMotion.still,
    this.semanticLabel,
  });

  /// The creature for [model] (see [creatureFor]).
  Creature.model(
    AIModel model, {
    Key? key,
    double size = 32,
    CreatureMotion motion = CreatureMotion.still,
    String? semanticLabel,
  }) : this(key: key, kind: creatureFor(model), size: size, motion: motion, semanticLabel: semanticLabel);

  final ModelCreature kind;
  final double size;
  final CreatureMotion motion;
  final String? semanticLabel;

  /// Asset for the static art (none for [ModelCreature.blob]: see [Creature]).
  static String assetFor(ModelCreature kind, {required bool dark}) =>
      'assets/creatures/${kind.assetName}/${dark ? 'full-dark' : 'full'}.svg';

  @override
  State<Creature> createState() => _CreatureState();
}

class _CreatureState extends State<Creature> with TickerProviderStateMixin {
  AnimationController? _loop;
  AnimationController? _hop;
  _Layered? _layers;
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Creature old) {
    super.didUpdateWidget(old);
    final rehop = widget.motion == CreatureMotion.hop &&
        (old.motion != CreatureMotion.hop || old.kind != widget.kind);
    if (rehop) {
      _hop?.dispose();
      _hop = null;
    }
    if (old.motion != widget.motion || old.kind != widget.kind) _sync();
  }

  void _sync() {
    final reduce = context.reduceMotion;
    // Idle loop: one controller counting milliseconds; parts read it.
    if (widget.motion == CreatureMotion.idle && !reduce && (_motion[widget.kind] ?? const []).isNotEmpty) {
      _loop ??= AnimationController.unbounded(vsync: this)..animateWith(_Clock());
      final dark = context.holo.isDark;
      final l = _layers;
      if (!_failed && (l == null || l.dark != dark || l.kind != widget.kind)) _load(dark);
    } else {
      _loop?.dispose();
      _loop = null;
    }
    if (widget.motion == CreatureMotion.hop && !reduce && _hop == null) {
      _hop = AnimationController(vsync: this, duration: HoloMotion.creaturePick)..forward();
    }
  }

  bool _failed = false;

  Future<void> _load(bool dark) async {
    if (_loading) return;
    _loading = true;
    final kind = widget.kind;
    try {
      final layers = await _Layered.load(DefaultAssetBundle.of(context), kind, dark);
      if (mounted) setState(() => _layers = layers);
    } catch (_) {
      _failed = true; // Keep the static art (missing or malformed layered.svg).
    } finally {
      _loading = false;
      // The theme or kind may have changed while loading: load the right one.
      if (mounted && !_failed) _sync();
    }
  }

  @override
  void dispose() {
    _loop?.dispose();
    _hop?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.holo.isDark;
    final size = widget.size;
    final loop = _loop;
    final layers = _layers;
    Widget art;
    if (widget.kind == ModelCreature.blob) {
      art = _OwnModelBadge(size: size);
    } else if (loop != null && layers != null && layers.dark == dark && layers.kind == widget.kind) {
      art = Flow(
        delegate: _CreatureFlow(layers: layers, clock: loop, size: size),
        children: [
          for (final l in layers.layers)
            SvgPicture.string(l.svg, width: size, height: size, excludeFromSemantics: true),
        ],
      );
    } else {
      art = SvgPicture.asset(
        Creature.assetFor(widget.kind, dark: dark),
        width: size,
        height: size,
        excludeFromSemantics: true,
      );
    }
    final hop = _hop;
    if (hop != null) {
      art = AnimatedBuilder(
        animation: hop,
        builder: (context, child) => Transform(
          transform: _hopMatrix(hop.value, size),
          child: child,
        ),
        child: art,
      );
    }
    art = RepaintBoundary(child: SizedBox.square(dimension: size, child: art));
    final label = widget.semanticLabel;
    if (label == null) return ExcludeSemantics(child: art);
    return Semantics(image: true, label: label, child: ExcludeSemantics(child: art));
  }
}

/// Custom / unknown model: a neutral round badge with the chip glyph.
class _OwnModelBadge extends StatelessWidget {
  const _OwnModelBadge({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: h.isDark ? h.raised : h.surface,
        border: Border.all(color: h.line),
      ),
      child: Center(child: HoloIcon(HoloIcons.cpu, size: size * 0.5, color: h.textMuted)),
    );
  }
}

/// The pick hop (`cr-pick`): origin 50 % 80 %, ease-out per keyframe segment.
Matrix4 _hopMatrix(double t, double size) {
  final v = _sample(_hopKeys, t, HoloMotion.out);
  final ox = size * 0.5, oy = size * 0.8;
  return Matrix4.identity()
    ..translateByDouble(ox, oy, 0, 1)
    ..scaleByDouble(v[0], v[0], 1, 1)
    ..translateByDouble(0, v[1], 0, 1)
    ..translateByDouble(-ox, -oy, 0, 1);
}

const _hopKeys = [
  _K(0, [0.88, 2]),
  _K(0.55, [1.04, -1.5]),
  _K(1, [1, 0]),
];

/// Elapsed milliseconds, forever (the idle loop's time base).
class _Clock extends Simulation {
  @override
  double x(double time) => time * 1000;
  @override
  double dx(double time) => 1000;
  @override
  bool isDone(double time) => false;
}

// ---------------------------------------------------------------------------
// Motion data per creature
// (CSS keyframe semantics: offsets 0..1, the easing applies per segment).
// Transform values follow [_Part.ops] in order; translate in viewBox units,
// rotate in degrees. Custom models (blob) are a static badge: no idle parts.

enum _Op { tx, ty, rot, sx, sy }

class _K {
  const _K(this.at, this.v);
  final double at;
  final List<double> v;
}

class _Part {
  const _Part({
    required this.ids,
    required this.ms,
    required this.delayMs,
    required this.curve,
    required this.ops,
    required this.transform,
    required this.opacity,
  });
  final List<String> ids;
  final int ms;
  final int delayMs;
  final Curve curve;
  final List<_Op> ops;
  final List<_K> transform;
  final List<_K> opacity;
}

const Map<ModelCreature, List<_Part>> _motion = {
  ModelCreature.dragon: [
    _Part(ids: ['wing-l'], ms: 5600, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.rot, _Op.sy], transform: [_K(0, [0, 1]), _K(0.38, [-16, 0.94]), _K(0.56, [4, 1]), _K(0.7, [0, 1]), _K(1, [0, 1])], opacity: []),
    _Part(ids: ['wing-r'], ms: 5600, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.rot, _Op.sy], transform: [_K(0, [0, 1]), _K(0.38, [16, 0.94]), _K(0.56, [-4, 1]), _K(0.7, [0, 1]), _K(1, [0, 1])], opacity: []),
    _Part(ids: ['embers'], ms: 2800, delayMs: 0, curve: Curves.easeInOut, ops: [], transform: [], opacity: [_K(0, [0.55]), _K(0.5, [1]), _K(1, [0.55])]),
    _Part(ids: ['ember-halo'], ms: 5600, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.sx, _Op.sy], transform: [_K(0, [0.92, 0.92]), _K(0.5, [1.06, 1.06]), _K(1, [0.92, 0.92])], opacity: [_K(0, [0.45]), _K(0.5, [1]), _K(1, [0.45])]),
    _Part(ids: ['spark'], ms: 5600, delayMs: 0, curve: Curves.easeOut, ops: [_Op.tx, _Op.ty, _Op.sx, _Op.sy], transform: [_K(0, [0, 0, 1, 1]), _K(0.5, [0, 0, 1, 1]), _K(0.8, [2, -12, 0.4, 0.4]), _K(1, [2, -12, 0.4, 0.4])], opacity: [_K(0, [0]), _K(0.5, [0]), _K(0.56, [1]), _K(0.8, [0]), _K(1, [0])]),
    _Part(ids: ['eyes'], ms: 5600, delayMs: 3000, curve: Curves.ease, ops: [_Op.sy], transform: [_K(0, [1]), _K(0.9, [1]), _K(0.94, [0.08]), _K(1, [1])], opacity: []),
  ],
  ModelCreature.fox: [
    _Part(ids: ['tail', 'tail-2'], ms: 4000, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.rot], transform: [_K(0, [0]), _K(0.46, [0]), _K(0.56, [-14]), _K(0.66, [7]), _K(0.76, [-6]), _K(0.86, [0]), _K(1, [0])], opacity: []),
    _Part(ids: ['eyes'], ms: 4000, delayMs: 1400, curve: Curves.ease, ops: [_Op.sy], transform: [_K(0, [1]), _K(0.9, [1]), _K(0.94, [0.08]), _K(1, [1])], opacity: []),
  ],
  ModelCreature.hummingbird: [
    _Part(ids: ['hover'], ms: 2800, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.ty], transform: [_K(0, [0]), _K(0.5, [-1.6]), _K(1, [0])], opacity: []),
    _Part(ids: ['wing-back', 'wing-front'], ms: 2800, delayMs: 0, curve: Curves.linear, ops: [_Op.rot, _Op.sy], transform: [_K(0, [0, 1]), _K(0.02, [-30, 0.82]), _K(0.04, [0, 1]), _K(0.06, [-30, 0.82]), _K(0.08, [0, 1]), _K(0.1, [-30, 0.82]), _K(0.12, [0, 1]), _K(0.14, [-30, 0.82]), _K(0.16, [0, 1]), _K(0.18, [-30, 0.82]), _K(0.2, [0, 1]), _K(0.22, [-30, 0.82]), _K(0.24, [0, 1]), _K(0.26, [-30, 0.82]), _K(0.28, [0, 1]), _K(0.3, [-30, 0.82]), _K(0.32, [0, 1]), _K(0.34, [-30, 0.82]), _K(0.36, [0, 1]), _K(0.38, [-30, 0.82]), _K(0.4, [0, 1]), _K(0.52, [-6, 1]), _K(1, [-6, 1])], opacity: []),
    _Part(ids: ['eyes'], ms: 2800, delayMs: 1000, curve: Curves.ease, ops: [_Op.sy], transform: [_K(0, [1]), _K(0.9, [1]), _K(0.94, [0.08]), _K(1, [1])], opacity: []),
  ],
  ModelCreature.owl: [
    _Part(ids: ['head'], ms: 5200, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.rot], transform: [_K(0, [0]), _K(0.22, [0]), _K(0.34, [-12]), _K(0.52, [-12]), _K(0.64, [9]), _K(0.76, [9]), _K(0.88, [0]), _K(1, [0])], opacity: []),
    _Part(ids: ['eyes'], ms: 5200, delayMs: 0, curve: Curves.ease, ops: [_Op.sy], transform: [_K(0, [1]), _K(0.8, [1]), _K(0.84, [0.1]), _K(0.87, [0.1]), _K(1, [1])], opacity: []),
  ],
  ModelCreature.parrot: [
    _Part(ids: ['beak-lower'], ms: 3200, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.rot], transform: [_K(0, [0]), _K(0.08, [18]), _K(0.16, [2]), _K(0.26, [14]), _K(0.34, [0]), _K(0.44, [20]), _K(0.54, [0]), _K(0.64, [0]), _K(1, [0])], opacity: []),
    _Part(ids: ['sound-waves'], ms: 3200, delayMs: 0, curve: Curves.easeOut, ops: [_Op.tx], transform: [_K(0, [-2]), _K(0.1, [0]), _K(0.5, [0]), _K(0.62, [-2]), _K(1, [-2])], opacity: [_K(0, [0]), _K(0.1, [1]), _K(0.5, [1]), _K(0.62, [0]), _K(1, [0])]),
    _Part(ids: ['eyes'], ms: 3200, delayMs: 2400, curve: Curves.ease, ops: [_Op.sy], transform: [_K(0, [1]), _K(0.9, [1]), _K(0.94, [0.08]), _K(1, [1])], opacity: []),
  ],
  ModelCreature.wolf: [
    _Part(ids: ['chest'], ms: 4400, delayMs: 0, curve: Curves.easeInOut, ops: [_Op.sx, _Op.sy], transform: [_K(0, [1, 1]), _K(0.45, [1.035, 1.07]), _K(1, [1, 1])], opacity: []),
    _Part(ids: ['glint'], ms: 4400, delayMs: 0, curve: Curves.easeOut, ops: [_Op.sx, _Op.sy, _Op.rot], transform: [_K(0, [0, 0, 0]), _K(0.62, [0, 0, 0]), _K(0.72, [1.25, 1.25, 45]), _K(0.84, [0, 0, 90]), _K(1, [0, 0, 0])], opacity: [_K(0, [0]), _K(0.62, [0]), _K(0.72, [1]), _K(0.84, [0]), _K(1, [0])]),
    _Part(ids: ['eyes'], ms: 4400, delayMs: 2000, curve: Curves.ease, ops: [_Op.sy], transform: [_K(0, [1]), _K(0.9, [1]), _K(0.94, [0.08]), _K(1, [1])], opacity: []),
  ],
};

/// Value of a keyframe track at progress [p] (0..1).
List<double> _sample(List<_K> keys, double p, Curve curve) {
  if (p <= keys.first.at) return keys.first.v;
  for (var i = 0; i < keys.length - 1; i++) {
    final a = keys[i], b = keys[i + 1];
    if (p <= b.at) {
      final span = b.at - a.at;
      final t = span <= 0 ? 1.0 : curve.transform(((p - a.at) / span).clamp(0.0, 1.0));
      return [for (var j = 0; j < a.v.length; j++) a.v[j] + (b.v[j] - a.v[j]) * t];
    }
  }
  return keys.last.v;
}

// ---------------------------------------------------------------------------
// layered.svg → stacked layers. Each layer is a run of elements that share the
// same chain of animated ancestors (and static group transforms), drawn as its
// own SVG on the 48×48 viewBox; the Flow delegate applies the chain per frame.

sealed class _Link {}

class _MatrixLink extends _Link {
  _MatrixLink(this.matrix);
  final Matrix4 matrix;
}

class _PartLink extends _Link {
  _PartLink(this.part, this.ox, this.oy, this.baseOpacity);
  final _Part part;
  final double ox, oy;
  final double baseOpacity;
}

class _Layer {
  _Layer(this.chain, this.wraps, this.svg);
  final List<_Link> chain;
  final List<String> wraps;
  String svg;
}

class _Layered {
  _Layered(this.kind, this.dark, this.layers);
  final ModelCreature kind;
  final bool dark;
  final List<_Layer> layers;

  static final Map<String, _Layered> _cache = {};

  static Future<_Layered> load(AssetBundle bundle, ModelCreature kind, bool dark) async {
    final key = '${kind.name}/$dark';
    final hit = _cache[key];
    if (hit != null) return hit;
    final dir = 'assets/creatures/${kind.assetName}';
    // `load` + decode, not `loadString`: the parsed result is cached here, so
    // the bundle need not keep a second copy of the text.
    Future<String> read(String path) async => utf8.decode((await bundle.load(path)).buffer.asUint8List());
    var layered = await read('$dir/layered.svg');
    if (dark) {
      // layered.svg is resolved for the light themes. full.svg and
      // full-dark.svg are the same art with every colour swapped in order,
      // so the pairwise map converts the layered file too.
      final light = await read('$dir/full.svg');
      final darkArt = await read('$dir/full-dark.svg');
      layered = recolor(layered, light, darkArt);
    }
    return _cache[key] = parse(kind, dark, layered);
  }

  static final _hex = RegExp(r'#[0-9A-Fa-f]{6,8}\b');

  static String recolor(String svg, String light, String dark) {
    final a = _hex.allMatches(light).map((m) => m[0]!).toList();
    final b = _hex.allMatches(dark).map((m) => m[0]!).toList();
    final map = <String, String>{};
    for (var i = 0; i < a.length && i < b.length; i++) {
      map[a[i].toUpperCase()] = b[i];
    }
    return svg.replaceAllMapped(_hex, (m) => map[m[0]!.toUpperCase()] ?? m[0]!);
  }

  static final _tag = RegExp(r'<(/?)([A-Za-z][\w:-]*)((?:[^>"]|"[^"]*")*?)(/?)>');
  static final _attr = RegExp(r'([\w:-]+)="([^"]*)"');

  static _Layered parse(ModelCreature kind, bool dark, String source) {
    final svg = source.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final defsMatch = RegExp(r'<defs>[\s\S]*?</defs>').firstMatch(svg);
    final defs = defsMatch?[0] ?? '';
    final bodyStart = defsMatch?.end ?? svg.indexOf('>', svg.indexOf('<svg')) + 1;
    final bodyEnd = svg.lastIndexOf('</svg>');
    final body = svg.substring(bodyStart, bodyEnd);

    final parts = <String, _Part>{
      for (final p in _motion[kind]!)
        for (final id in p.ids) id: p,
    };

    final layers = <_Layer>[];
    final chain = <_Link>[];
    final wraps = <String>[];
    // Per open <g>: did it push a link?
    final pushed = <bool>[];

    void emit(String element, List<_Link> c) {
      final last = layers.isEmpty ? null : layers.last;
      if (last != null && _same(last.chain, c) && _sameWraps(last.wraps, wraps)) {
        last.svg += element;
      } else {
        layers.add(_Layer(List.of(c), List.of(wraps), element));
      }
    }

    for (final m in _tag.allMatches(body)) {
      final closing = m[1] == '/';
      final name = m[2]!;
      final rawAttrs = m[3]!;
      final selfClosing = m[4] == '/';
      if (closing) {
        if (name == 'g' && pushed.isNotEmpty) {
          if (pushed.removeLast()) chain.removeLast();
          wraps.removeLast();
        }
        continue;
      }
      final attrs = {for (final a in _attr.allMatches(rawAttrs)) a[1]!: a[2]!};
      final id = attrs['id'];
      final part = id == null ? null : parts[id];
      _Link? link;
      if (part != null) {
        final o = (attrs['data-origin'] ?? '24 24').trim().split(RegExp(r'\s+')).map(double.parse).toList();
        final base = part.opacity.isNotEmpty ? double.tryParse(attrs['opacity'] ?? '') ?? 1 : 1.0;
        link = _PartLink(part, o[0], o[1], base);
      } else if (name == 'g' && attrs['transform'] != null) {
        link = _MatrixLink(_parseTransform(attrs['transform']!));
      }
      // Strip what the chain now carries (CSS overrides these on animated parts).
      final kept = Map.of(attrs)
        ..remove('data-origin')
        ..remove('id');
      if (link != null && (part != null || name == 'g')) kept.remove('transform');
      if (part != null && part.opacity.isNotEmpty) kept.remove('opacity');
      final attrText = kept.entries.map((e) => ' ${e.key}="${e.value}"').join();

      if (name == 'g' && !selfClosing) {
        pushed.add(link != null);
        if (link != null) chain.add(link);
        wraps.add(attrText);
        continue;
      }
      emit('<$name$attrText/>', link == null ? chain : [...chain, link]);
    }

    for (final l in layers) {
      final open = l.wraps.map((w) => '<g$w>').join();
      final close = '</g>' * l.wraps.length;
      l.svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" width="48" height="48">'
          '$defs$open${l.svg}$close</svg>';
    }
    return _Layered(kind, dark, layers);
  }

  static bool _same(List<_Link> a, List<_Link> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  static bool _sameWraps(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Matrix4 _parseTransform(String t) {
    final m = Matrix4.identity();
    for (final f in RegExp(r'(\w+)\(([^)]*)\)').allMatches(t)) {
      final a = f[2]!.trim().split(RegExp(r'[\s,]+')).where((s) => s.isNotEmpty).map(double.parse).toList();
      switch (f[1]) {
        case 'matrix' when a.length == 6:
          m.multiply(Matrix4(a[0], a[1], 0, 0, a[2], a[3], 0, 0, 0, 0, 1, 0, a[4], a[5], 0, 1));
        case 'translate':
          m.translateByDouble(a[0], a.length > 1 ? a[1] : 0, 0, 1);
        case 'scale':
          m.scaleByDouble(a[0], a.length > 1 ? a[1] : a[0], 1, 1);
        case 'rotate':
          final cx = a.length > 2 ? a[1] : 0.0, cy = a.length > 2 ? a[2] : 0.0;
          m
            ..translateByDouble(cx, cy, 0, 1)
            ..rotateZ(a[0] * 3.141592653589793 / 180)
            ..translateByDouble(-cx, -cy, 0, 1);
      }
    }
    return m;
  }
}

class _CreatureFlow extends FlowDelegate {
  _CreatureFlow({required this.layers, required this.clock, required this.size}) : super(repaint: clock);

  final _Layered layers;
  final Animation<double> clock;
  final double size;

  @override
  void paintChildren(FlowPaintingContext context) {
    final ms = clock.value;
    final s = size / 48;
    for (var i = 0; i < context.childCount; i++) {
      final layer = layers.layers[i];
      final m = Matrix4.identity()..scaleByDouble(s, s, 1, 1);
      var opacity = 1.0;
      for (final link in layer.chain) {
        switch (link) {
          case _MatrixLink(:final matrix):
            m.multiply(matrix);
          case _PartLink():
            final part = link.part;
            final t = ms - part.delayMs;
            if (t < 0) {
              opacity *= link.baseOpacity;
              continue;
            }
            final p = (t % part.ms) / part.ms;
            if (part.opacity.isNotEmpty) opacity *= _sample(part.opacity, p, part.curve)[0];
            if (part.ops.isEmpty) continue;
            final v = _sample(part.transform, p, part.curve);
            m.translateByDouble(link.ox, link.oy, 0, 1);
            for (var k = 0; k < part.ops.length; k++) {
              switch (part.ops[k]) {
                case _Op.tx:
                  m.translateByDouble(v[k], 0, 0, 1);
                case _Op.ty:
                  m.translateByDouble(0, v[k], 0, 1);
                case _Op.rot:
                  m.rotateZ(v[k] * 3.141592653589793 / 180);
                case _Op.sx:
                  m.scaleByDouble(v[k], 1, 1, 1);
                case _Op.sy:
                  m.scaleByDouble(1, v[k], 1, 1);
              }
            }
            m.translateByDouble(-link.ox, -link.oy, 0, 1);
        }
      }
      if (opacity <= 0.001) continue;
      m.scaleByDouble(1 / s, 1 / s, 1, 1);
      context.paintChild(i, transform: m, opacity: opacity.clamp(0.0, 1.0));
    }
  }

  @override
  bool shouldRepaint(_CreatureFlow old) => old.layers != layers || old.size != size || old.clock != clock;
}

/// Test hook: the layers a creature's `layered.svg` splits into.
@visibleForTesting
int debugCreatureLayerCount(ModelCreature kind, String layeredSvg) =>
    _Layered.parse(kind, false, layeredSvg).layers.length;

/// Test hook: recolours light layered art with the full/full-dark pair.
@visibleForTesting
String debugRecolorCreature(String layered, String light, String dark) => _Layered.recolor(layered, light, dark);
