import 'dart:math' as math;

import 'stations.g.dart';

/// A train within this distance of a station's centre counts as being at it.
/// Measured on live data (2026-12-20): stopped trains were within 130 m of
/// the station centre in 90% of messages, 223 m at worst.
const atStationMeters = 250.0;

/// Where a train is along its line, worked out from its coordinates only
/// (the feed's next-stop field is not used).
class TrackPosition {
  const TrackPosition.at(String station)
      : atStation = station,
        from = null,
        to = null;
  const TrackPosition.between(String this.from, String this.to) : atStation = null;

  /// Set when the train is at (or beyond the end of the line past) a station.
  final String? atStation;

  /// Set when between stations, in the train's travel direction.
  final String? from;
  final String? to;

  /// The station the train is at, or the one it is heading to.
  String get nextStation => atStation ?? to!;

  /// Key for the gap between two adjacent stations, independent of travel
  /// direction: the stations in eastbound order joined by '|'.
  String? get gapKey => atStation != null ? null : gapKeyFor(from!, to!);
}

String gapKeyFor(String a, String b) {
  final order = [...trunkStations, ...vuosaariBranch, ...mellunmakiBranch];
  return order.indexOf(a) < order.indexOf(b) ? '$a|$b' : '$b|$a';
}

/// Stations of a route in eastbound order.
/// M1: Kivenlahti – Vuosaari. M2: Tapiola – Mellunmäki.
List<String> routeStations(String route) => route == 'M2'
    ? [...trunkStations.sublist(trunkStations.indexOf('Tapiola')), ...mellunmakiBranch]
    : [...trunkStations, ...vuosaariBranch];

/// Locate a train on its route. Returns null if the route or coordinates are unknown.
TrackPosition? locate({required String route, required double? lat, required double? lon, required bool eastbound}) {
  if (lat == null || lon == null) return null;
  final stations = routeStations(route);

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

  final a = stations[bestI], b = stations[bestI + 1];
  final segLen = _dist(xy(a), xy(b));
  final toA = bestT * segLen, toB = (1 - bestT) * segLen;
  if (bestT <= 0 || toA <= atStationMeters) return TrackPosition.at(a);
  if (bestT >= 1 || toB <= atStationMeters) return TrackPosition.at(b);
  return eastbound ? TrackPosition.between(a, b) : TrackPosition.between(b, a);
}

double _dist((double, double) p, (double, double) q) => math.sqrt(math.pow(p.$1 - q.$1, 2) + math.pow(p.$2 - q.$2, 2));
