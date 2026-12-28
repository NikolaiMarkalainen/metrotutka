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
    this.heldSecs,
    this.from,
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

  /// Seconds the reported position has not changed: long while the train
  /// stands at a station. Null from a backend that does not send it.
  final int? heldSecs;

  /// First station of the trip, from the timetable. Null when the trip is not
  /// in it, or from a backend that does not send it.
  final String? from;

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
    heldSecs: j['held_secs'] as int?,
    from: j['from'] as String?,
  );

  /// Stable identity across snapshots: the unit numbers.
  String get id => units.join('+');

  String get unitsLabel => units.join(' + ');

  /// Station, or gap between stations, worked out from the coordinates.
  late final TrackPosition? position = locate(
    route: route,
    lat: lat,
    lon: lon,
    eastbound: !westbound,
    from: from,
    to: headsign,
    heldSecs: heldSecs,
  );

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
    final order = routeStations(route, from: from, to: headsign);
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

/// A metro trip from HSL's timetable for today (from the backend's /timetable).
class ScheduledTrip {
  ScheduledTrip({
    required this.route,
    required this.direction,
    required this.headsign,
    required this.start,
    required this.departs,
    required this.stops,
  });
  final String route, direction, headsign, start;

  /// Departure from the first station.
  final DateTime departs;

  /// (station, seconds after [departs]) in travel order.
  final List<(String, int)> stops;

  bool get westbound => direction == '2';

  /// Same key as a live train's trip: line, direction and scheduled start.
  String get key => '$route|$direction|$start';

  /// Scheduled time at [station], or null if the trip does not stop there.
  DateTime? at(String station) {
    for (final (name, offset) in stops) {
      if (name == station) return departs.add(Duration(seconds: offset));
    }
    return null;
  }
}

/// Today's metro timetable.
class DayTimetable {
  DayTimetable(this.day, this.trips);
  final String day;
  final List<ScheduledTrip> trips;

  factory DayTimetable.fromJson(Map<String, dynamic> j) {
    final patterns = [
      for (final p in j['patterns'] as List)
        [for (final s in p as List) ((s as List)[0] as String, (s[1] as num).toInt())],
    ];
    return DayTimetable(j['day'] as String, [
      for (final t in j['trips'] as List)
        ScheduledTrip(
          route: t['route'] as String,
          direction: t['direction'] as String,
          headsign: t['headsign'] as String,
          start: t['start'] as String,
          departs: DateTime.parse(t['departs'] as String),
          stops: patterns[t['pattern'] as int],
        ),
    ]);
  }
}

/// A train arriving at a station: a live train with an estimate, or, for trips
/// not running yet, a timetable trip with its scheduled time.
class Arrival {
  Arrival.live(Train this.train, this.seconds) : scheduled = null;
  Arrival.scheduled(ScheduledTrip this.scheduled, this.seconds) : train = null;
  final Train? train;
  final ScheduledTrip? scheduled;

  /// Seconds from now until it reaches the station (0 = there now).
  final int seconds;

  bool get isLive => train != null;
  bool get westbound => train?.westbound ?? scheduled!.westbound;
  String get route => train?.route ?? scheduled!.route;
  String get headsign => train?.headsign ?? scheduled!.headsign;
}

/// The stations at the ends of the lines, where the next departure is shown.
/// Trips that start mid-line (Tapiola, depot runs) get no departure chip.
const lineEnds = {'Kivenlahti', 'Vuosaari', 'Mellunmäki'};

/// Notices trains leaving a line end while still reporting their old trip,
/// so the departure they took can stop showing as "?" before the feed
/// catches up. Feed it each snapshot with [update]; pass [taken] to
/// [nextDepartures].
class DepartureWatch {
  /// Train id → the line end it was last seen standing at.
  final _at = <String, String>{};

  /// Keys of timetable trips that a train is seen to have taken. Keys repeat
  /// from day to day, so they are dropped when the timetable's day changes.
  final taken = <String>{};

  String? _day;
  DateTime? _updated;

  void update(List<Train> trains, DayTimetable? timetable, DateTime now) {
    if (timetable != null && timetable.day != _day) {
      _day = timetable.day;
      taken.clear();
    }
    // After a break (app in the background) it is not known when a train left.
    if (_updated != null && now.difference(_updated!) > const Duration(minutes: 1)) _at.clear();
    _updated = now;
    final seen = <String>{};
    final live = {for (final t in trains) tripKey(t)};
    for (final t in trains) {
      seen.add(t.id);
      final here = t.position?.atStation;
      if (here != null && lineEnds.contains(here)) {
        _at[t.id] = here;
        continue;
      }
      final from = _at[t.id];
      if (from == null || t.lat == null || t.lon == null) continue;
      // Still near: it may only be pulling in after a stop short of the platform.
      final (lat, lon) = stationCoords[from]!;
      if (metersBetween(t.lat!, t.lon!, lat, lon) <= atStationMeters) continue;
      _at.remove(t.id);
      if (timetable == null) continue;
      // It left [from]. If it already reports a trip from there, that trip is
      // live and needs nothing; otherwise it took the first departure due.
      final own = timetable.trips.where((s) => s.key == tripKey(t));
      if (own.isNotEmpty && own.first.stops.isNotEmpty && own.first.stops.first.$1 == from) continue;
      ScheduledTrip? first;
      for (final s in timetable.trips) {
        if (s.stops.isEmpty || s.stops.first.$1 != from || taken.contains(s.key) || live.contains(s.key)) continue;
        if (s.departs.isBefore(now.subtract(const Duration(minutes: 3)))) continue;
        if (s.departs.isAfter(now.add(const Duration(minutes: 2)))) continue;
        if (first == null || s.departs.isBefore(first.departs)) first = s;
      }
      if (first != null) taken.add(first.key);
    }
    _at.removeWhere((id, _) => !seen.contains(id));
  }
}

/// Key of a live train's trip, comparable with [ScheduledTrip.key].
String tripKey(Train t) => '${t.route}|${t.direction}|${t.start}';

/// The next departure from each line end ([lineEnds]), for trips no live
/// train reports yet and not in [taken] (see [DepartureWatch]).
/// At a line end the arriving train keeps its old trip, or goes quiet, until
/// it leaves, so the next departure is known only from the timetable until
/// then (live samples of 2026-12-20). One trip per station, line and
/// direction: the first that departs within [ahead], or departed less than
/// [grace] ago and is not live yet. Keyed by the first station.
Map<String, List<ScheduledTrip>> nextDepartures(
  List<Train> trains,
  DayTimetable? timetable, {
  required DateTime now,
  Set<String> taken = const {},
  Duration ahead = const Duration(minutes: 20),
  Duration grace = const Duration(minutes: 1),
}) {
  if (timetable == null) return const {};
  final live = {for (final t in trains) tripKey(t)};
  final next = <String, ScheduledTrip>{};
  for (final trip in timetable.trips) {
    if (trip.stops.isEmpty || !lineEnds.contains(trip.stops.first.$1)) continue;
    if (live.contains(trip.key) || taken.contains(trip.key)) continue;
    if (trip.departs.isBefore(now.subtract(grace)) || trip.departs.isAfter(now.add(ahead))) continue;
    final k = '${trip.stops.first.$1}|${trip.route}|${trip.direction}';
    final had = next[k];
    if (had == null || trip.departs.isBefore(had.departs)) next[k] = trip;
  }
  final out = <String, List<ScheduledTrip>>{};
  for (final trip in next.values) {
    out.putIfAbsent(trip.stops.first.$1, () => []).add(trip);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.departs.compareTo(b.departs));
  }
  return out;
}

/// Every train on its way to [station], soonest first: live trains with their
/// estimate, then, from [timetable], trips that no live train covers yet,
/// with their scheduled time, until the end of the day.
/// [westTo] / [eastTo] limit each direction to one destination.
List<Arrival> arrivalsAt(
  List<Train> trains,
  String station, {
  required DateTime now,
  String? westTo,
  String? eastTo,
  DayTimetable? timetable,
}) {
  bool wanted(bool west, String headsign) {
    final to = west ? westTo : eastTo;
    return to == null || headsign == to;
  }

  final out = <Arrival>[];
  for (final t in trains) {
    if (!wanted(t.westbound, t.headsign)) continue;
    final s = t.secondsTo(station, now);
    if (s != null) out.add(Arrival.live(t, s));
  }
  if (timetable != null) {
    final live = {for (final t in trains) tripKey(t)};
    for (final trip in timetable.trips) {
      if (live.contains(trip.key) || !wanted(trip.westbound, trip.headsign)) continue;
      final at = trip.at(station);
      if (at == null || at.isBefore(now)) continue;
      out.add(Arrival.scheduled(trip, at.difference(now).inSeconds));
    }
  }
  return out..sort((a, b) => a.seconds.compareTo(b.seconds));
}

/// The next train in one direction to reach [station], live or scheduled.
/// [destination] limits it to trains going there (the lane filter).
Arrival? nextArrival(
  List<Train> trains,
  String station, {
  required bool west,
  String? destination,
  required DateTime now,
  DayTimetable? timetable,
}) {
  final all = arrivalsAt(
    trains,
    station,
    now: now,
    westTo: west ? destination : null,
    eastTo: west ? null : destination,
    timetable: timetable,
  );
  for (final a in all) {
    if (a.westbound == west) return a;
  }
  return null;
}

class Snapshot {
  Snapshot(this.generatedAt, this.trains, [this.alerts = const [], this.backend, this.app]);
  final DateTime generatedAt;
  final List<Train> trains;
  final List<ServiceAlert> alerts;

  /// The commit the backend was built from.
  final String? backend;

  /// The newest app release on GitHub, as the backend last saw it.
  final AppRelease? app;

  factory Snapshot.fromJson(Map<String, dynamic> j) => Snapshot(
    DateTime.parse(j['generated_at'] as String),
    (j['trains'] as List).map((t) => Train.fromJson(t as Map<String, dynamic>)).toList(),
    ((j['alerts'] as List?) ?? const []).map((a) => ServiceAlert.fromJson(a as Map<String, dynamic>)).toList(),
    j['backend'] as String?,
    switch (j['app']) {
      final Map<String, dynamic> a => AppRelease.fromJson(a),
      _ => null,
    },
  );
}

/// A published APK: version, build number and download link.
class AppRelease {
  const AppRelease(this.version, this.build, this.url);
  final String version;
  final int build;
  final String url;

  factory AppRelease.fromJson(Map<String, dynamic> j) =>
      AppRelease(j['version'] as String, (j['build'] as num).toInt(), j['url'] as String);
}

/// [latest] if it is newer than the running build. Development builds (no
/// build number) are never offered updates.
AppRelease? newerRelease(AppRelease? latest, String currentBuild) {
  final current = int.tryParse(currentBuild);
  if (latest == null || current == null) return null;
  return latest.build > current ? latest : null;
}
