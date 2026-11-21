// Whether the phone is on Wi-Fi, for phone model downloads (Wi-Fi only
// unless the user allows mobile data). A seam (CODING_BEST_PRACTICES §6):
// tests give their own.
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// Whether the phone is on Wi-Fi (or ethernet): a network that doesn't use
/// mobile data.
abstract class WifiSource {
  Future<bool> onWifi();
  Stream<bool> get changes;
}

/// `connectivity_plus` (already in the app). A failed probe counts as "not
/// on Wi-Fi": the user can still turn on "Use mobile data".
class PluginWifiSource implements WifiSource {
  PluginWifiSource([Connectivity? connectivity]) : _connectivity = connectivity ?? Connectivity();
  final Connectivity _connectivity;

  static bool _isWifi(List<ConnectivityResult> results) =>
      results.contains(ConnectivityResult.wifi) || results.contains(ConnectivityResult.ethernet);

  @override
  Future<bool> onWifi() async {
    try {
      return _isWifi(await _connectivity.checkConnectivity());
    } catch (e) {
      // No answer (no plugin in tests, a platform error): not on Wi-Fi, so
      // nothing downloads over mobile data by mistake.
      if (kDebugMode) debugPrint('[Wifi] check failed: $e');
      return false;
    }
  }

  @override
  Stream<bool> get changes => _connectivity.onConnectivityChanged.map(_isWifi).handleError((Object e) {
        // A broken event stream: the next check (app resume, a retry) asks
        // again, so dropping the error is safe.
        if (kDebugMode) debugPrint('[Wifi] change stream: $e');
      }).distinct();
}
