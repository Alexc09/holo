import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// iPhone: every folder holo owns sits under
/// `…/Data/Application/<UUID>/`, and iOS gives the app a new UUID on each
/// reinstall and each update. A full path saved before that (a recording's
/// audio file) points into the old folder, so it has to be moved over to the
/// new one. Android's folders never move. Tests swap this.
bool Function() appContainerMoves = () => Platform.isIOS;

/// `…/Data/Application/<UUID>/`: the part of a path that changes.
final _containerRoot = RegExp(r'^.*/Data/Application/[0-9A-Fa-f-]{36}/');

/// [stored] moved into the app folder [currentRoot] (a path inside the app's
/// current folder, such as its documents folder): the same place below
/// `<UUID>/`. Null when [stored] isn't in an app folder, or already in the
/// current one.
String? rebasedIntoContainer(String stored, String currentRoot) {
  final old = _containerRoot.firstMatch(stored);
  final now = _containerRoot.firstMatch(currentRoot);
  if (old == null || now == null || old[0] == now[0]) return null;
  return now[0]! + stored.substring(old.end);
}

/// A path inside the app's current folder, for [rebasedIntoContainer].
Future<String> currentContainerPath() async => (await getApplicationDocumentsDirectory()).path;

/// [stored] when its file (or folder) is there; on iPhone, else the same one
/// in the app's current folder when that one is there; else [stored] unchanged.
Future<String> resolveMovedAppPath(String stored, {Future<String> Function()? currentRoot}) async {
  if (!appContainerMoves() || await _isThere(stored)) return stored;
  final moved = rebasedIntoContainer(stored, await (currentRoot ?? currentContainerPath)());
  return moved != null && await _isThere(moved) ? moved : stored;
}

Future<bool> _isThere(String path) async => await FileSystemEntity.type(path) != FileSystemEntityType.notFound;
