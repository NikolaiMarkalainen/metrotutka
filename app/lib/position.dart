import 'dart:math' as math;

import 'stations.g.dart';

/// A train within this distance of a station's centre counts as being at it
/// when it is standing there. Measured on live data (2026-12-20 and
/// 2026-12-28): stopped trains were within 130 m of the station centre in 90%
/// of messages, 223 m at worst.
const atStationMeters = 250.0;

/// A train this close to a station's centre counts as at it even while
/// moving: it is pulling in to the platform or has only just left.
const platformMeters = 80.0;

/// The feed freezes a train's reported position for the whole of a station
/// stop, while a running train's position changes every 2–7 s (live sample of
/// 2026-12-28). A position held this long means the train is standing.
const standingSeconds = 8;

/// Where a train is along its line, worked out from its coordinates only
/// (the feed's next-stop field is not used).
class TrackPosition {
  const TrackPosition.at(String station, {String? next}) : atStation = station, from = null, to = next, remaining = 1.0;
  const TrackPosition.between(String this.from, String this.to, {required this.remaining}) : atStation = null;

  /// Share of the current segment still to travel to [to]: 1.0 at a station.
  final double remaining;

  /// Set when the train is at (or beyond the end of the line past) a station.
  final String? atStation;

  /// Between stations: the station behind the train. Null when at a station.
  final String? from;

  /// The next station in the travel direction. Null only at the end of the line.
  final String? to;

  /// The next station, or the current one at the end of the line.
  String get nextStation => to ?? atStation!;

  /// Key for the gap between two adjacent stations, independent of travel
  /// direction: the stations in eastbound order joined by '|'.
  String? get gapKey => atStation != null ? null : gapKeyFor(from!, to!);

  /// Estimated seconds to reach [to], from the timetable run time of the
  /// current segment scaled by the share still to travel. Null at the end of the line.
  double? get secondsToNext {
    if (to == null) return null;
    final seg = segmentSeconds['${atStation ?? from}|$to'];
    return seg == null ? null : seg * remaining;
  }
}

String gapKeyFor(String a, String b) {
  final order = [...trunkStations, ...vuosaariBranch, ...mellunmakiBranch];
  return order.indexOf(a) < order.indexOf(b) ? '$a|$b' : '$b|$a';
}

/// Stations of a train's line in eastbound order, for a trip from [from] to [to].
///
/// Usually M1 is Kivenlahti – Vuosaari and M2 Tapiola – Mellunmäki, but some
/// trips differ (late in the evening M1 runs from Mellunmäki and M2 from
/// Kivenlahti), so the ends of the trip decide and the line number only fills
/// in what they leave open.
List<String> routeStations(String route, {String? from, String? to}) {
  bool endsIn(List<String> part) => part.contains(from) || part.contains(to);
  final tapiola = trunkStations.indexOf('Tapiola');
  final toMellunmaki = endsIn(mellunmakiBranch) || (route == 'M2' && !endsIn(vuosaariBranch));
  final fromTapiola = route == 'M2' && !endsIn(trunkStations.sublist(0, tapiola));
  return [
    ...fromTapiola ? trunkStations.sublist(tapiola) : trunkStations,
    ...toMellunmaki ? mellunmakiBranch : vuosaariBranch,
  ];
}

/// Locate a train on its route. Returns null if the route or coordinates are unknown.
/// [from] and [to] are the ends of its trip, see [routeStations].
///
/// [heldSecs] is how long the reported position has not changed. With it, a
/// train is at a station only while it stands there (or is right at the
/// platform), so an arriving train shows between the stations until it stops
/// and a leaving one as soon as it moves off. Without it (an older backend), any
/// train within [atStationMeters] counts as at the station.
TrackPosition? locate({
  required String route,
  required double? lat,
  required double? lon,
  required bool eastbound,
  String? from,
  String? to,
  int? heldSecs,
}) {
  if (lat == null || lon == null) return null;
  final stations = routeStations(route, from: from, to: to);

  // Local flat projection in metres around the train; fine at metro scale.
  final cosLat = math.cos(lat * math.pi / 180);
  (double, double) xy(String s) {
    final (sLat, sLon) = stationCoords[s]!;
    return ((sLon - lon) * 111320 * cosLat, (sLat - lat) * 110540);
  }

  var bestDist = double.infinity;
  var bestI = 0;
  var bestT = 0.0;
  for (var i = 0; i < stations.length - 1; i++) {
    final (ax, ay) = xy(stations[i]);
    final (bx, by) = xy(stations[i + 1]);
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    final t = len2 == 0 ? 0.0 : ((-ax * dx - ay * dy) / len2).clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    final d = math.sqrt(px * px + py * py);
    if (d < bestDist) {
      bestDist = d;
      bestI = i;
      bestT = t;
    }
  }

  TrackPosition at(int k) {
    final n = eastbound ? k + 1 : k - 1;
    return TrackPosition.at(stations[k], next: n >= 0 && n < stations.length ? stations[n] : null);
  }

  final a = stations[bestI], b = stations[bestI + 1];
  final segLen = _dist(xy(a), xy(b));
  final toA = bestT * segLen, toB = (1 - bestT) * segLen;
  final standing = heldSecs == null || heldSecs >= standingSeconds;
  final near = standing ? atStationMeters : platformMeters;
  if (bestT <= 0 || toA <= near) return at(bestI);
  if (bestT >= 1 || toB <= near) return at(bestI + 1);
  return eastbound ? TrackPosition.between(a, b, remaining: 1 - bestT) : TrackPosition.between(b, a, remaining: bestT);
}

double _dist((double, double) p, (double, double) q) => math.sqrt(math.pow(p.$1 - q.$1, 2) + math.pow(p.$2 - q.$2, 2));

/// The station nearest to a point, with the straight-line distance in metres.
/// Used for the user's own location; the location never leaves the device.
({String station, double meters}) nearestStation(double lat, double lon) {
  String? best;
  var bestM = double.infinity;
  for (final MapEntry(key: name, value: (sLat, sLon)) in stationCoords.entries) {
    final m = metersBetween(lat, lon, sLat, sLon);
    if (m < bestM) {
      bestM = m;
      best = name;
    }
  }
  return (station: best!, meters: bestM);
}

/// Great-circle distance in metres (haversine).
double metersBetween(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a =
      math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}
