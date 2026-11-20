import 'package:flutter/widgets.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/holo_tokens.dart';

/// The holo UI icon set: 24×24 line icons (stroke 1.75, round caps), files in `assets/icons/ui/`.
/// Usage: `HoloIcon(HoloIcons.mic)`.
enum HoloIcons {
  alert('alert'),
  arrowUp('arrowUp'),
  az('az'),
  back('back'),
  bell('bell'),
  captions('captions'),
  chart('chart'),
  chat('chat'),
  check('check'),
  checkCircle('checkCircle'),
  checkbox('checkbox'),
  checkboxOn('checkboxOn'),
  chevDown('chevDown'),
  chevRight('chevRight'),
  chevUp('chevUp'),
  circle('circle'),
  circleOn('circleOn'),
  clock('clock'),
  close('close'),
  collapse('collapse'),
  copy('copy'),
  cpu('cpu'),
  download('download'),
  edit('edit'),
  expand('expand'),
  external('external'),
  eye('eye'),
  eyeOff('eyeOff'),
  file('file'),
  fileUp('fileUp'),
  folder('folder'),
  folderMove('folderMove'),
  folderPlus('folderPlus'),
  forward10('forward10'),
  gear('gear'),
  globe('globe'),
  help('help'),
  history('history'),
  info('info'),
  key('key'),
  library('library'),
  lock('lock'),
  longest('longest'),
  menu('menu'),
  merge('merge'),
  mic('mic'),
  minus('minus'),
  moon('moon'),
  more('more'),
  newest('newest'),
  oldest('oldest'),
  palette('palette'),
  pause('pause'),
  play('play'),

  /// The play triangle filled: the
  /// big and mini players' gradient buttons (Q2 #7).
  playFill('playFill'),
  plus('plus'),
  prompt('prompt'),
  refresh('refresh'),
  rename('rename'),
  rewind10('rewind10'),
  search('search'),
  select('select'),
  send('send'),
  share('share'),
  shield('shield'),
  shortest('shortest'),
  sliders('sliders'),
  sort('sort'),
  split('split'),
  stop('stop'),
  stopFill('stopFill'),
  storage('storage'),
  sun('sun'),
  tag('tag'),
  toastDelete('toast-delete'),
  toastError('toast-error'),
  toastInfo('toast-info'),
  toastSuccess('toast-success'),
  trash('trash'),
  upload('upload'),
  users('users'),

  /// A head with sound waves: a speaker named from a voice profile.
  voiceMark('voiceMark'),
  waveform('waveform'),
  za('za');

  const HoloIcons(this.fileName);

  /// File name without extension, as delivered by the design.
  final String fileName;

  String get assetPath => 'assets/icons/ui/$fileName.svg';

  /// Filled shape + a check drawn in the screen background colour.
  bool get isTwoTone => this == checkboxOn || this == circleOn;

  /// Arrows that point "back"/"forward" and should mirror in right-to-left layouts.
  bool get isDirectional => this == back || this == chevRight;
}

/// A holo line icon. Colour and size follow the ambient [IconTheme] (like Material's `Icon`)
/// unless given. Decorative by default; pass [semanticLabel] when the icon carries meaning on its own.
class HoloIcon extends StatelessWidget {
  const HoloIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.checkColor,
    this.semanticLabel,
  });

  final HoloIcons icon;

  /// Square size in logical pixels. Defaults to `IconTheme.size`, else 24.
  final double? size;

  /// Defaults to `IconTheme.color` (with its opacity), else the palette's text colour.
  final Color? color;

  /// Two-tone icons only ([HoloIcons.checkboxOn], [HoloIcons.circleOn]): colour of the check.
  /// Defaults to the palette's background colour.
  final Color? checkColor;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final palette = Theme.of(context).extension<HoloPalette>() ?? HoloPalette.light;
    final side = size ?? iconTheme.size ?? 24;
    var tint = color ?? iconTheme.color ?? palette.text;
    if (color == null && iconTheme.opacity != null && iconTheme.opacity != 1) {
      tint = tint.withValues(alpha: tint.a * iconTheme.opacity!);
    }

    final label = semanticLabel;
    final Widget picture;
    if (icon.isTwoTone) {
      // srcIn would flatten the check into the fill, so resolve currentColor and swap the white check instead.
      picture = SvgPicture.asset(
        icon.assetPath,
        width: side,
        height: side,
        theme: SvgTheme(currentColor: tint),
        colorMapper: _CheckColorMapper(checkColor ?? palette.background),
        matchTextDirection: icon.isDirectional,
        semanticsLabel: label,
        excludeFromSemantics: label == null,
      );
    } else {
      picture = SvgPicture.asset(
        icon.assetPath,
        width: side,
        height: side,
        colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
        matchTextDirection: icon.isDirectional,
        semanticsLabel: label,
        excludeFromSemantics: label == null,
      );
    }
    return SizedBox.square(dimension: side, child: picture);
  }
}

/// Replaces the pure-white check stroke of the two-tone icons.
class _CheckColorMapper extends ColorMapper {
  const _CheckColorMapper(this.check);

  final Color check;

  @override
  Color substitute(String? id, String elementName, String attributeName, Color color) =>
      color.toARGB32() == 0xFFFFFFFF ? check : color;

  @override
  bool operator ==(Object other) => other is _CheckColorMapper && other.check == check;

  @override
  int get hashCode => check.hashCode;
}
