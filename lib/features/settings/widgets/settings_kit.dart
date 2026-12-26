// Shared building pieces for the Settings, Usage and Help screens.
//
// Nothing here animates on open: rows and buttons only press.

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_switch.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/scroll_blur_header.dart';
import '../../../core/widgets/toast_host.dart' show ToastRoom;

// ---------------------------------------------------------------------------
// Formatting

/// Money: "$0.00", "<$0.01", "$1,234.56".
String holoMoney(double v) {
  if (v <= 0 || v.isNaN) return '\$0.00';
  if (v < 0.01) return '<\$0.01';
  return NumberFormat.currency(locale: 'en_US', symbol: '\$', decimalDigits: 2).format(v);
}

/// [holoMoney], or for a total that includes requests holo couldn't price
/// ([unknown]: an OpenAI-compatible model saved without prices) "Cost
/// unknown" when nothing else was spent and "$0.12 + unknown" otherwise.
/// Never "$0.00" for an unknown cost.
String holoCost(double v, {bool unknown = false}) {
  if (!unknown) return holoMoney(v);
  if (v <= 0 || v.isNaN) return ApiPricing.costUnknownLabel;
  return '${holoMoney(v)} + unknown';
}

/// "1 recording", "2 recordings".
String plural(int n, String one, [String? many]) =>
    '${NumberFormat.decimalPattern('en_US').format(n)} ${n == 1 ? one : (many ?? '${one}s')}';

/// "Today" / "Yesterday" / "Nov 3".
String holoDay(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return DateFormat('MMM d', 'en_US').format(d);
}

/// "Today, 9:05 AM".
String holoWhen(DateTime d, {DateTime? now}) => '${holoDay(d, now: now)}, ${DateFormat('h:mm a', 'en_US').format(d)}';

/// "1.3 GB" / "640 MB", from bytes (decimal, like formatModelSize and
/// Android's storage screen, so one size reads the same on every screen).
String holoBytes(int bytes) {
  final gb = bytes / 1e9;
  if (gb < 1) {
    final mb = (bytes / 1e6).round();
    return '${mb < 1 && bytes > 0 ? 1 : mb} MB';
  }
  return '${NumberFormat('#,##0.#', 'en_US').format(gb)} GB';
}

/// Last four characters of a key ("••3f9a").
String keyTail(String key) {
  final k = key.trim();
  return k.length <= 4 ? k : k.substring(k.length - 4);
}

/// Text is scaled past 1.5×: rows move trailing buttons and amounts under
/// their text instead of squeezing it (amounts are never truncated).
bool largeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(14) > 21;

// ---------------------------------------------------------------------------
// Page shell

/// Back bar (← + 18/600 title) over a scrolling page with the 28/600 page
/// title, on the themed screen background. [children] sit inside the
/// 20 px page padding unless [padded] is false.
class SettingsScaffold extends StatefulWidget {
  const SettingsScaffold({
    super.key,
    required this.barTitle,
    this.title,
    required this.children,
    this.padded = true,
    this.onBack,
    this.footer,
    this.controller,
  });

  final String barTitle;
  final String? title;
  final List<Widget> children;
  final bool padded;

  /// Defaults to pop, or go to Settings / Home when nothing is under.
  final VoidCallback? onBack;

  /// Scrolls the page, when the caller needs to (Help's pager); else its own.
  final ScrollController? controller;

  /// Pinned under the scroll view (Help pager buttons).
  final Widget? footer;

  @override
  State<SettingsScaffold> createState() => _SettingsScaffoldState();
}

class _SettingsScaffoldState extends State<SettingsScaffold> {
  ScrollController? _own;
  ScrollController get _scroll => widget.controller ?? (_own ??= ScrollController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final top = ScrollBlurHeader.heightOf(context);
    final body = <Widget>[
      if (widget.title != null) PageTitle(widget.title!),
      if (widget.padded)
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
        )
      else
        ...widget.children,
      // So the last card can scroll clear of a toast.
      const ToastRoom(),
    ];
    return HoloScreenBackground(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  ListView(
                    controller: _scroll,
                    padding: EdgeInsets.only(
                      top: top,
                      bottom: widget.footer == null ? MediaQuery.viewPaddingOf(context).bottom : 0,
                    ),
                    children: body,
                  ),
                  ScrollBlurHeader(
                    controller: _scroll,
                    style: ScrollHeaderStyle.hairline,
                    child: BackBar(title: widget.barTitle, onBack: widget.onBack),
                  ),
                ],
              ),
            ),
            if (widget.footer != null) DefaultTextStyle(style: h.textStyles.body, child: widget.footer!),
          ],
        ),
      ),
    );
  }
}

/// Pops, or goes somewhere sensible when the page was opened by a deep link.
void settingsBack(BuildContext context, {String fallback = HoloRoutes.settings}) {
  final router = GoRouter.maybeOf(context);
  if (router == null) {
    Navigator.of(context).maybePop();
  } else if (router.canPop()) {
    router.pop();
  } else {
    router.go(fallback);
  }
}

class BackBar extends StatelessWidget {
  const BackBar({super.key, required this.title, this.onBack});
  final String title;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: HoloSpace.topBar),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s2, HoloSpace.s2),
        child: Row(
          children: [
            HoloIconButton(icon: HoloIcons.back, semanticLabel: 'Back', onTap: onBack ?? () => settingsBack(context)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Semantics(
                  header: true,
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: h.textStyles.barTitle),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `.page-title`: Figtree 28/600 on a 1.5 line (the page's line-height),
/// padding 8 / 20 / 16.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s2, HoloSpace.s5, HoloSpace.s4),
    child: Semantics(
      header: true,
      child: Text(text, style: context.holo.textStyles.screenTitle.copyWith(letterSpacing: -0.015 * 28, height: 1.5)),
    ),
  );
}

/// A 48 dp round icon button (`.icon-btn`).
class HoloIconButton extends StatelessWidget {
  const HoloIconButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.size = 48,
    this.iconSize = 22,
    this.color,
  });

  final HoloIcons icon;
  final String semanticLabel;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      scale: 0.94,
      focusRadius: size / 2,
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: HoloIcon(icon, size: iconSize, color: color ?? h.textMuted),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Groups and rows

/// `.group-label`: 12/600, +8 % tracking, uppercase, textSubtle.
class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s2),
    child: Semantics(header: true, child: Text(text.toUpperCase(), style: context.holo.textStyles.sectionLabel)),
  );
}

/// `.group`: rows 2 px apart, 16 px corners on the first and last row only,
/// 20 px below.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children, this.bottom = HoloSpace.s5});
  final List<Widget> children;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    const r = Radius.circular(HoloRadius.panel);
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 2),
            ClipRRect(
              borderRadius: BorderRadius.only(
                topLeft: i == 0 ? r : Radius.zero,
                topRight: i == 0 ? r : Radius.zero,
                bottomLeft: i == children.length - 1 ? r : Radius.zero,
                bottomRight: i == children.length - 1 ? r : Radius.zero,
              ),
              child: children[i],
            ),
          ],
        ],
      ),
    );
  }
}

/// `.row-label`: 16/500 on a 24 px line.
TextStyle rowLabelStyle(HoloTheme h) => h.textStyles.body.copyWith(fontWeight: FontWeight.w500, height: 1.5);

/// `.row-help`: 12 on an 18 px line, textSubtle.
TextStyle rowHelpStyle(HoloTheme h) => h.textStyles.caption.copyWith(fontWeight: FontWeight.w400);

/// A row title that wraps between words but never inside one: when its
/// longest word is wider than the row (320 dp at 2× text, "Appearance"), the
/// text scale drops just enough for that word to fit (Q3 #15).
class RowTitle extends StatelessWidget {
  const RowTitle(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final scaler = MediaQuery.textScalerOf(context);
      var widest = 0.0;
      for (final word in text.split(RegExp(r'\s+'))) {
        final tp = TextPainter(
          text: TextSpan(text: word, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        if (tp.width > widest) widest = tp.width;
        tp.dispose();
      }
      if (!c.hasBoundedWidth || widest <= c.maxWidth) return Text(text, style: style);
      final size = style.fontSize ?? 16;
      final fitted = TextScaler.linear(scaler.scale(size) * (c.maxWidth / widest) / size);
      return Text(text, style: style, textScaler: fitted);
    },
  );
}

/// `.row-item`: icon 22 · label 16/500 on 24 + help 12 on 18, 2 apart
/// (68 px with the 12 / 16 padding) · chevron 20. Press = .985.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    this.icon,
    this.leading,
    required this.label,
    this.help,
    this.trailing,
    this.onTap,
    this.chevron = true,
  });

  final HoloIcons? icon;
  final Widget? leading;
  final String label;
  final String? help;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final lead = leading ?? (icon == null ? null : HoloIcon(icon!, size: 22, color: h.textMuted));
    final content = Container(
      constraints: const BoxConstraints(minHeight: 64),
      color: h.surface,
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
      child: Row(
        children: [
          if (lead != null) ...[lead, const SizedBox(width: HoloSpace.s3)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                RowTitle(label, style: rowLabelStyle(h)),
                if (help != null && help!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(help!, style: rowHelpStyle(h)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: HoloSpace.s3), trailing!],
          if (trailing == null && chevron && onTap != null) ...[
            const SizedBox(width: HoloSpace.s3),
            HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      semanticValue: help,
      scale: HoloMotionFixes.rowPressScale,
      focusRadius: 0,
      child: content,
    );
  }
}

/// A row that is the label of its [GlassSwitch]: tapping anywhere toggles.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.label, this.help, required this.value, required this.onChanged});

  final String label;
  final String? help;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return MergeSemantics(
      child: PressScale(
        enabled: onChanged != null,
        scale: HoloMotionFixes.rowPressScale,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onChanged == null ? null : () => onChanged!(!value),
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            color: h.surface,
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RowTitle(label, style: rowLabelStyle(h)),
                      if (help != null && help!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(help!, style: rowHelpStyle(h)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: HoloSpace.s3),
                GlassSwitch(value: value, onChanged: onChanged, semanticLabel: label),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.panel`: surface, radius 16, padding 16.
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(HoloSpace.s4),
    this.bottom = 0,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double bottom;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: bottom),
    child: DecoratedBox(
      decoration: BoxDecoration(color: context.holo.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// `.sheet-sub`: 14 textMuted intro line, 12 below.
class SheetSub extends StatelessWidget {
  const SheetSub(this.text, {super.key, this.bottom = HoloSpace.s3});
  final String text;
  final double bottom;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: bottom),
    child: Text(text, style: context.holo.textStyles.secondary),
  );
}

/// `.legal`: 12 textSubtle, line-height 1.6.
class LegalText extends StatelessWidget {
  const LegalText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: context.holo.textStyles.caption.copyWith(fontWeight: FontWeight.w400, height: 1.6));
}

/// `.kv`: key (textMuted) · value (600, tabular), rows split by a hairline.
class KeyValueList extends StatelessWidget {
  const KeyValueList(this.rows, {super.key});
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.secondary;
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++)
          Container(
            decoration: BoxDecoration(
              border: i == 0 ? null : Border(top: BorderSide(color: h.line)),
            ),
            padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: Text(rows[i].$1, style: style)),
                const SizedBox(width: HoloSpace.s3),
                Text(
                  rows[i].$2,
                  style: style.copyWith(color: h.text, fontWeight: FontWeight.w600, fontFeatures: HoloFonts.tabular),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// `.banner`: 22 px warning icon, bold title, 14 body, optional button.
class SettingsBanner extends StatelessWidget {
  const SettingsBanner({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.bottom = HoloSpace.s5,
    this.leading,
  });

  final HoloIcons icon;

  /// Drawn instead of [icon] (22 dp), e.g. a glyph not in [HoloIcons].
  final Widget? leading;
  final String title;
  final String body;
  final Widget? action;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(HoloSpace.s4),
          decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              leading ?? HoloIcon(icon, size: 22, color: h.warning),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: h.textStyles.body.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: HoloSpace.s2),
                    Text(body, style: h.textStyles.secondary),
                    if (action != null) ...[const SizedBox(height: HoloSpace.s2), action!],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Buttons

enum HoloButtonKind { primary, tonal, text, outline, danger }

/// `.btn`: 48 dp pill, 14/600, 20 px icon. Press .97, disabled .45.
class HoloButton extends StatelessWidget {
  const HoloButton({
    super.key,
    required this.label,
    required this.onTap,
    this.kind = HoloButtonKind.primary,
    this.icon,
    this.expand = false,
    this.minHeight = HoloSpace.touchTarget,
    this.semanticLabel,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onTap;
  final HoloButtonKind kind;
  final HoloIcons? icon;
  final bool expand;
  final double minHeight;
  final String? semanticLabel;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final (Color? bg, Gradient? grad, Color fg, Border? border) = switch (kind) {
      HoloButtonKind.primary => (null, h.accentGradient, h.onGradient, null),
      HoloButtonKind.tonal => (h.raised, null, h.text, null),
      HoloButtonKind.text => (null, null, h.accentText, null),
      HoloButtonKind.outline => (null, null, h.text, Border.all(color: h.lineStrong)),
      HoloButtonKind.danger => (h.dangerStrong, null, h.onDanger, null),
    };
    final style = h.textStyles.button.copyWith(fontSize: HoloFontSize.sm, color: fg);
    final text = Text(label, textAlign: TextAlign.center, style: style);
    final child = Container(
      constraints: BoxConstraints(minHeight: minHeight, minWidth: minHeight),
      padding: EdgeInsets.symmetric(
        horizontal: kind == HoloButtonKind.text ? HoloSpace.s3 : HoloSpace.s5,
        vertical: HoloSpace.s1,
      ),
      decoration: BoxDecoration(
        color: bg,
        gradient: grad,
        border: border,
        borderRadius: BorderRadius.circular(HoloRadius.pill),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[HoloIcon(icon!, size: 20, color: fg), const SizedBox(width: HoloSpace.s2)],
          Flexible(child: text),
        ],
      ),
    );
    return HoloPressable(
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      autofocus: autofocus,
      focusRadius: minHeight / 2,
      child: Opacity(opacity: onTap == null ? 0.45 : 1, child: child),
    );
  }
}

/// Buttons side by side that wrap onto the next line with large text
/// (`.od-cluster`, `.tray-actions`).
class ButtonCluster extends StatelessWidget {
  const ButtonCluster({super.key, required this.children, this.end = false});
  final List<Widget> children;
  final bool end;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: HoloSpace.s2,
    runSpacing: HoloSpace.s2,
    alignment: end ? WrapAlignment.end : WrapAlignment.start,
    children: children,
  );
}

/// `.tray-actions`: 16 px above, buttons 8 apart sharing the full width
/// (`flex: 1 1 0`), so a lone primary is a full-width pill. At very large
/// text they stack instead.
class TrayActions extends StatelessWidget {
  const TrayActions({super.key, required this.children, this.top = HoloSpace.s4});
  final List<HoloButton> children;
  final double top;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final b in children)
        HoloButton(
          key: b.key,
          label: b.label,
          onTap: b.onTap,
          kind: b.kind,
          icon: b.icon,
          expand: true,
          minHeight: b.minHeight,
          semanticLabel: b.semanticLabel,
          autofocus: b.autofocus,
        ),
    ];
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: largeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < buttons.length; i++) ...[
                  if (i > 0) const SizedBox(height: HoloSpace.s2),
                  buttons[i],
                ],
              ],
            )
          : Row(
              children: [
                for (var i = 0; i < buttons.length; i++) ...[
                  if (i > 0) const SizedBox(width: HoloSpace.s2),
                  Expanded(child: buttons[i]),
                ],
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Fields

/// `.field label`: 14/500 text.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: context.holo.textStyles.secondary.copyWith(color: context.holo.text, fontWeight: FontWeight.w500),
    ),
  );
}

/// `.field .helper` (12 textSubtle) or `.field .error` (12/500 danger).
class FieldNote extends StatelessWidget {
  const FieldNote(this.text, {super.key, this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: h.textStyles.caption.copyWith(
          color: error ? h.danger : h.textSubtle,
          fontWeight: error ? FontWeight.w500 : FontWeight.w400,
        ),
      ),
    );
  }
}

/// `.input`: 48 dp, 1 px lineStrong, radius 12, page-colour fill; focus and
/// error borders.
/// [style] is the field's own text style, so the hint uses the same font
/// (e.g. mono for key fields).
InputDecoration holoInputDecoration(
  BuildContext context, {
  String? hint,
  bool invalid = false,
  Widget? suffix,
  TextStyle? style,
}) {
  final h = context.holo;
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(HoloRadius.control),
    borderSide: BorderSide(color: c, width: w),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: (style ?? h.textStyles.body).copyWith(color: h.textSubtle),
    filled: true,
    fillColor: h.background,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: 13),
    suffixIcon: suffix,
    suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    enabledBorder: border(invalid ? h.danger : h.lineStrong),
    focusedBorder: border(invalid ? h.danger : h.focus, 2),
    border: border(h.lineStrong),
  );
}

/// `.tag-chip` with an × (`.allowed-tags`): surface-3 pill with a hairline,
/// 40 px tall inside a 48 px hit row; long tags wrap inside the chip.
class RemovableChip extends StatelessWidget {
  const RemovableChip({super.key, required this.label, required this.onRemove, this.removeLabel, this.onTap});
  final String label;
  final VoidCallback onRemove;
  final String? removeLabel;
  final VoidCallback? onTap;

  /// Visible pill inset from the 48 px hit row (48 − 2 × 4 = 40).
  static const double inset = 4;

  /// The × hit box is 44 wide; the pill ends [endInset] before it, so the
  /// × centre sits 16 from the pill's end (`.chip-x` negative margins).
  static const double endInset = 6;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final text = Text(label, style: h.textStyles.secondary.copyWith(color: h.text, height: 1.3));
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: HoloSpace.touchTarget),
      child: Stack(
        children: [
          PositionedDirectional(
            start: 0,
            top: inset,
            bottom: inset,
            end: endInset,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: h.raisedHigh,
                borderRadius: BorderRadius.circular(HoloRadius.pill),
                border: Border.all(color: h.line),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: HoloSpace.s3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4 + inset),
                    child: onTap == null ? text : HoloPressable(onTap: onTap, semanticLabel: label, child: text),
                  ),
                ),
                HoloPressable(
                  onTap: onRemove,
                  semanticLabel: removeLabel ?? 'Remove $label',
                  scale: 0.94,
                  focusRadius: 18,
                  child: SizedBox(
                    width: HoloSpace.touchTargetMin,
                    height: HoloSpace.touchTarget,
                    child: Center(child: HoloIcon(HoloIcons.close, size: 16, color: h.textSubtle)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
