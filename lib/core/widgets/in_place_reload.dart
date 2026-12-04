import 'package:flutter/widgets.dart';

import '../services/app_restart.dart';

/// iPhone only (main.dart): the whole app under a key that changes when
/// [AppRestart.inPlaceReload] runs, after a restore. The old ProviderScope is
/// disposed with every provider in it (the database connection the restore
/// closed among them) and [builder] makes a new one: a fresh database,
/// settings, keys and voice profiles read from what was restored, and a new
/// router on Home. [prepare] first reads again what main.dart reads before
/// the first frame. Android restarts its process instead.
class InPlaceReload extends StatefulWidget {
  const InPlaceReload({super.key, required this.builder, this.prepare});

  final WidgetBuilder builder;
  final Future<void> Function()? prepare;

  @override
  State<InPlaceReload> createState() => _InPlaceReloadState();
}

class _InPlaceReloadState extends State<InPlaceReload> {
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    AppRestart.inPlaceReload = _reload;
  }

  @override
  void dispose() {
    if (AppRestart.inPlaceReload == _reload) AppRestart.inPlaceReload = null;
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      await widget.prepare?.call();
    } catch (e) {
      // What it reads only refines the start (as in main.dart): the reload
      // goes ahead without it.
      debugPrint('[InPlaceReload] $e');
    }
    if (mounted) setState(() => _generation++);
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(key: ValueKey(_generation), child: widget.builder(context));
}
