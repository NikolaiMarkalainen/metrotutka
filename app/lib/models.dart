import 'position.dart';
import 'stations.g.dart';

class Train {
  Train({
    required this.units,
    required this.model,
    required this.route,
    required this.direction,
    required this.headsign,
    required this.start,
    this.shift,
    this.lat,
    this.lon,
    this.speed,
    this.lastSeen,
    this.delay,
  });

  final List<int> units;
  final String model;
  final String route;
  final String direction;
  final String headsign;
  final String start;

  /// Shift number (vuoronumero), from the HFP `line` field. Null until reported.
  final int? shift;
  final double? lat;
  final double? lon;
  final double? speed;
  final DateTime? lastSeen;

  /// Seconds behind the timetable (negative = early), worked out by the backend.
  /// Null when the trip is not in the timetable.
  final int? delay;

  factory Train.fromJson(Map<String, dynamic> j) => Train(
    units: (j['units'] as List).cast<int>(),
    model: j['model'] as String,
    route: j['route'] as String,
    direction: j['direction'] as String,
    headsign: j['headsign'] as String,
    start: j['start'] as String,
    shift: j['shift'] as int?,
    lat: (j['lat'] as num?)?.toDouble(),
    lon: (j['lon'] as num?)?.toDouble(),
    speed: (j['speed'] as num?)?.toDouble(),
    lastSeen: DateTime.tryParse(j['last_seen'] as String? ?? ''),
    delay: j['delay'] as int?,
  );

  /// Stable identity across snapshots: the unit numbers.
  String get id => units.join('+');

  String get unitsLabel => units.join(' + ');

  /// Station, or gap between stations, worked out from the coordinates.
  late final TrackPosition? position = locate(route: route, lat: lat, lon: lon, eastbound: !westbound);

  /// Estimated whole seconds to the next station at [now], counting down from
  /// the moment of the last position report. Null when unknown or at the end of the line.
  int? secondsToNext(DateTime now) {
    final base = position?.secondsToNext;
    if (base == null) return null;
    final elapsed = lastSeen == null ? 0.0 : now.toUtc().difference(lastSeen!.toUtc()).inMilliseconds / 1000;
    return (base - elapsed).clamp(0, double.infinity).round();
  }

  /// Estimated whole seconds until this train reaches [station] at [now]: 0 when it
  /// is there now, null when the station is not ahead of it on this trip (behind
  /// it, on another branch, or past where it turns back).
  /// Live time to its next station, then the timetable run time of each later
  /// segment (GTFS times run station to station, so stops are included).
  int? secondsTo(String station, DateTime now) {
    final p = position;
    if (p == null) return null;
    if (p.atStation == station) return 0;
    final order = routeStations(route);
    final stations = westbound ? order.reversed.toList() : order;
    final next = stations.indexOf(p.nextStation);
    final target = stations.indexOf(station);
    if (next < 0 || target < next || p.to == null) return null;
    final end = stations.indexOf(headsign);
    if (end >= 0 && target > end) return null; // turns back before it
    final first = secondsToNext(now);
    if (first == null) return null;
    var total = first;
    for (var i = next; i < target; i++) {
      final seg = segmentSeconds['${stations[i]}|${stations[i + 1]}'];
      if (seg == null) return null;
      total += seg;
    }
    return total;
  }

  /// Heading west (towards Kivenlahti / Tapiola) is drawn as "up". HFP `dir` 2 is
  /// westbound (verified); the destination name is only a fallback, since short
  /// turns (for example to Matinkylä) have other names.
  bool get westbound => direction == '2' || (direction != '1' && (headsign == 'Kivenlahti' || headsign == 'Tapiola'));

  /// Short label: the shift number, or '?' until the feed has reported it.
  String get shortLabel => shift?.toString() ?? '?';

  /// Whole minutes late, only when at least [lateAfterSeconds] behind: GTFS metro
  /// times are whole minutes, so smaller differences are rounding noise.
  int? get lateMinutes => (delay != null && delay! >= lateAfterSeconds) ? delay! ~/ 60 : null;
}

/// Trains whose shift number (vuoronumero) starts with [query], exact matches first.
/// An empty query returns every train; trains with no reported shift never match a query.
List<Train> searchShift(List<Train> trains, String query) {
  final q = query.trim();
  if (q.isEmpty) return trains;
  final exact = <Train>[], prefix = <Train>[];
  for (final t in trains) {
    final s = t.shift?.toString();
    if (s == q) {
      exact.add(t);
    } else if (s != null && s.startsWith(q)) {
      prefix.add(t);
    }
  }
  prefix.sort((a, b) => a.shift!.compareTo(b.shift!));
  return [...exact, ...prefix];
}

/// A train counts as late from this many seconds behind the timetable.
const lateAfterSeconds = 120;

/// An HSL disruption notice for the metro, in Finnish.
class ServiceAlert {
  ServiceAlert({required this.id, required this.header, required this.description, this.url});
  final String id;
  final String header;
  final String description;
  final String? url;

  factory ServiceAlert.fromJson(Map<String, dynamic> j) => ServiceAlert(
    id: j['id'] as String? ?? '',
    header: j['header'] as String,
    description: j['description'] as String? ?? '',
    url: j['url'] as String?,
  );
}

/// Every train on its way to [station], soonest first, with estimated seconds
/// to get there. [westTo] / [eastTo] limit each direction to one destination.
List<({Train train, int seconds})> arrivalsAt(
  List<Train> trains,
  String station, {
  required DateTime now,
  String? westTo,
  String? eastTo,
}) {
  final out = <({Train train, int seconds})>[];
  for (final t in trains) {
    final to = t.westbound ? westTo : eastTo;
    if (to != null && t.headsign != to) continue;
    final s = t.secondsTo(station, now);
    if (s != null) out.add((train: t, seconds: s));
  }
  return out..sort((a, b) => a.seconds.compareTo(b.seconds));
}

/// The next train in one direction to reach [station]: the train and its
/// estimated seconds to get there. [destination] limits it to trains going
/// there (the lane filter). Null when no train is on its way.
({Train train, int seconds})? nextArrival(
  List<Train> trains,
  String station, {
  required bool west,
  String? destination,
  required DateTime now,
}) {
  ({Train train, int seconds})? best;
  for (final t in trains) {
    if (t.westbound != west || (destination != null && t.headsign != destination)) continue;
    final s = t.secondsTo(station, now);
    if (s != null && (best == null || s < best.seconds)) best = (train: t, seconds: s);
  }
  return best;
}

class Snapshot {
  Snapshot(this.generatedAt, this.trains, [this.alerts = const []]);
  final DateTime generatedAt;
  final List<Train> trains;
  final List<ServiceAlert> alerts;

  factory Snapshot.fromJson(Map<String, dynamic> j) => Snapshot(
    DateTime.parse(j['generated_at'] as String),
    (j['trains'] as List).map((t) => Train.fromJson(t as Map<String, dynamic>)).toList(),
    ((j['alerts'] as List?) ?? const []).map((a) => ServiceAlert.fromJson(a as Map<String, dynamic>)).toList(),
  );
}
