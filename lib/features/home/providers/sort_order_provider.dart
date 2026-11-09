import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../widgets/home_formatting.dart';

/// Home's sort order, backed by `PrefKeys.sortOrder`. Home watches it; a
/// settings import that rewrites the pref calls `ref.invalidate(homeSortOrderProvider)`
/// so the list re-sorts without a restart.
class HomeSortOrderNotifier extends Notifier<SortOrder> {
  @override
  SortOrder build() {
    var alive = true;
    ref.onDispose(() => alive = false);
    SharedPreferences.getInstance().then((prefs) {
      if (alive) state = SortOrderLabel.parse(prefs.getString(PrefKeys.sortOrder));
    });
    return SortOrder.newest;
  }

  Future<void> set(SortOrder order) async {
    if (order == state) return;
    state = order;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.sortOrder, order.name);
  }
}

final homeSortOrderProvider = NotifierProvider<HomeSortOrderNotifier, SortOrder>(HomeSortOrderNotifier.new);
