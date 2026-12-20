import 'stations.g.dart';

class Train {
  Train({
    required this.units,
    required this.model,
    required this.route,
    required this.direction,
    required this.headsign,
    required this.start,
    required this.dayType,
    this.line,
    this.shift,
    this.lat,
    this.lon,
    this.speed,
    this.nextStopId,
    this.lastSeen,
  });

  final List<int> units;
  final String model;
  final String route;
  final String direction;
  final String headsign;
  final String start;
  final String dayType;
  final int? line;
  final int? shift;
  final double? lat;
  final double? lon;
  final double? speed;
  final String? nextStopId;
  final DateTime? lastSeen;

  factory Train.fromJson(Map<String, dynamic> j) => Train(
        units: (j['units'] as List).cast<int>(),
        model: j['model'] as String,
        route: j['route'] as String,
        direction: j['direction'] as String,
        headsign: j['headsign'] as String,
        start: j['start'] as String,
        dayType: j['day_type'] as String,
        line: j['line'] as int?,
        shift: j['shift'] as int?,
        lat: (j['lat'] as num?)?.toDouble(),
        lon: (j['lon'] as num?)?.toDouble(),
        speed: (j['speed'] as num?)?.toDouble(),
        nextStopId: j['next_stop_id'] as String?,
        lastSeen: DateTime.tryParse(j['last_seen'] as String? ?? ''),
      );

  /// Stable identity across snapshots: the unit numbers.
  String get id => units.join('+');

  String get unitsLabel => units.join(' + ');

  String? get nextStation => nextStopId == null ? null : stopIdToStation[nextStopId];

  /// Heading west (towards Kivenlahti / Tapiola) is drawn as "up".
  bool get westbound => headsign == 'Kivenlahti' || headsign == 'Tapiola';

  /// Short label: the mapped shift if known, else the raw HFP line value.
  String get shortLabel {
    if (shift != null) return '#$shift';
    if (line != null) return 'L$line';
    return '?';
  }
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
