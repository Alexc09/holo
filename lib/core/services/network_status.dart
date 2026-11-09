import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the phone has any network (Wi-Fi, mobile, ethernet, VPN…).
///
/// "Online" only means a network is attached, not that the internet answers,
/// so callers still treat request failures as failures; this is used to tell
/// "offline, wait for a connection" apart from "the service had a problem".
abstract class ConnectivitySource {
  Future<bool> isOnline();
  Stream<bool> get onlineChanges;
}

/// `connectivity_plus` (already a dependency and registered in
/// MainActivity; its manifest brings ACCESS_NETWORK_STATE, a normal
/// permission with no prompt).
class PluginConnectivitySource implements ConnectivitySource {
  final Connectivity _connectivity;

  PluginConnectivitySource([Connectivity? connectivity])
      : _connectivity = connectivity ?? Connectivity();

  static bool _online(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  @override
  Future<bool> isOnline() async {
    try {
      return _online(await _connectivity.checkConnectivity());
    } catch (_) {
      return true; // unknown: never block work on a failed probe
    }
  }

  @override
  Stream<bool> get onlineChanges =>
      _connectivity.onConnectivityChanged.map(_online).handleError((_) {}).distinct();
}

final connectivitySourceProvider =
    Provider<ConnectivitySource>((ref) => PluginConnectivitySource());

/// True while a network is attached. Starts true (no offline flash on start).
final isOnlineProvider = StreamProvider<bool>((ref) async* {
  final source = ref.watch(connectivitySourceProvider);
  yield await source.isOnline();
  yield* source.onlineChanges;
});
