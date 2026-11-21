// Still pictures a Help tip can show under its text (D3): a tip's optional
// `picture` name in assets/text/help_en.json picks one here, as a page id
// picks its demo in [helpDemos]. help_pages.dart reports an unknown name
// (test/help_content_test.dart fails on it); at runtime it shows no picture.

import 'package:flutter/widgets.dart';

import 'pictures/how_it_knows_picture.dart';

/// Builds a tip's picture.
typedef HelpPictureBuilder = Widget Function();

Widget _howItKnows() => const HowItKnowsPicture();

/// Each picture name a tip may use.
const Map<String, HelpPictureBuilder> helpPictures = {
  'howItKnows': _howItKnows,
};
