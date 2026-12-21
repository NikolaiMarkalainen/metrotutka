import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'position.dart';

enum LocationStatus { off, locating, denied, serviceOff, failed, on }

/// The user's own location, opt-in. Only the nearest station is derived from it;
/// the coordinates stay on the device and are never sent to the backend.
class UserLocation extends ChangeNotifier {
  UserLocation(this._prefs) {
    // Resume if the user turned it on before, without asking for permission again.
    if (_prefs.getBool(_key) ?? false) unawaited(_resume());
  }

  static const _key = 'showLocation';
  final SharedPreferences _prefs;
  StreamSubscription<Position>? _sub;

  LocationStatus status = LocationStatus.off;
  ({String station, double meters})? nearest;

  bool get enabled => status != LocationStatus.off;

  Future<void> toggle() => enabled ? turnOff() : turnOn();

  /// At launch, if the user has never chosen: ask for location permission
  /// straight away. A refusal turns it off quietly, so no warning shows and
  /// we don't ask again; it can be turned on later in Asetukset.
  Future<void> askOnLaunch() async {
    if (_prefs.getBool(_key) != null) return;
    await turnOn();
    if (status == LocationStatus.denied) await turnOff();
  }

  Future<void> turnOn() async {
    _set(LocationStatus.locating);
    await _prefs.setBool(_key, true);
    if (!await Geolocator.isLocationServiceEnabled()) return _set(LocationStatus.serviceOff);
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return _set(LocationStatus.denied);
    }
    _listen();
  }

  Future<void> turnOff() async {
    await _sub?.cancel();
    _sub = null;
    nearest = null;
    await _prefs.setBool(_key, false);
    _set(LocationStatus.off);
  }

  Future<void> _resume() async {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
      _set(LocationStatus.locating);
      _listen();
    }
  }

  void _listen() {
    // The phone's last known position gives the nearest station at once; a
    // fresh fix can take several seconds, longer indoors.
    unawaited(
      Geolocator.getLastKnownPosition().then((p) {
        if (p != null && nearest == null && _sub != null) {
          nearest = nearestStation(p.latitude, p.longitude);
          _set(LocationStatus.on);
        }
      }, onError: (Object _) {}),
    );
    _sub?.cancel();
    _sub =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 25),
        ).listen((p) {
          nearest = nearestStation(p.latitude, p.longitude);
          _set(LocationStatus.on);
        }, onError: (Object _) => _set(LocationStatus.failed));
  }

  void _set(LocationStatus s) {
    status = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
