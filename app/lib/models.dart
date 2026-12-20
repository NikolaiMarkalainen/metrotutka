import 'position.dart';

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

  /// Heading west (towards Kivenlahti / Tapiola) is drawn as "up".
  bool get westbound => headsign == 'Kivenlahti' || headsign == 'Tapiola';

  /// Short label: the shift number, or '?' until the feed has reported it.
  String get shortLabel => shift?.toString() ?? '?';
}

class Snapshot {
  Snapshot(this.generatedAt, this.trains);
  final DateTime generatedAt;
  final List<Train> trains;

  factory Snapshot.fromJson(Map<String, dynamic> j) => Snapshot(
    DateTime.parse(j['generated_at'] as String),
    (j['trains'] as List).map((t) => Train.fromJson(t as Map<String, dynamic>)).toList(),
  );
}
