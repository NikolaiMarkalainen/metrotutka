import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:metrotutka/models.dart';
import 'package:metrotutka/position.dart';
import 'package:metrotutka/stations.g.dart';

Train train({required String route, required String headsign, required (double, double) at, int? line = 9}) =>
    Train.fromJson({
      'units': [117, 119],
      'model': 'M100',
      'route': route,
      'direction': '2',
      'headsign': headsign,
      'start': '16:42',
      'day_type': 'Su',
      'line': line,
      'shift': null,
      'lat': at.$1,
      'lon': at.$2,
      'speed': 12.0,
      'last_seen': '2026-12-20T15:08:00Z',
    });

(double, double) mid(String a, String b) {
  final (la, oa) = stationCoords[a]!;
  final (lb, ob) = stationCoords[b]!;
  return ((la + lb) / 2, (oa + ob) / 2);
}

void main() {
  test('parses a backend train and labels it', () {
    final t = train(route: 'M1', headsign: 'Kivenlahti', at: stationCoords['Rautatientori']!);
    expect(t.id, '117+119');
    expect(t.shortLabel, 'L9');
    expect(t.westbound, isTrue);
    expect(t.position!.atStation, 'Rautatientori');
    expect(t.position!.to, 'Kamppi');
  });

  test('at a terminus there is no next station', () {
    final p = train(route: 'M1', headsign: 'Vuosaari', at: stationCoords['Vuosaari']!).position!;
    expect(p.atStation, 'Vuosaari');
    expect(p.to, isNull);
    expect(p.nextStation, 'Vuosaari');
  });

  test('between stations, next station follows travel direction', () {
    final west = train(route: 'M1', headsign: 'Kivenlahti', at: mid('Kamppi', 'Rautatientori')).position!;
    expect(west.atStation, isNull);
    expect((west.from, west.to), ('Rautatientori', 'Kamppi'));
    expect(west.nextStation, 'Kamppi');

    final east = train(route: 'M1', headsign: 'Vuosaari', at: mid('Kamppi', 'Rautatientori')).position!;
    expect((east.from, east.to), ('Kamppi', 'Rautatientori'));
    expect(west.gapKey, east.gapKey);
  });

  test('branches: M1 goes to Vuosaari, M2 to Mellunmäki', () {
    expect(train(route: 'M1', headsign: 'Vuosaari', at: mid('Itäkeskus', 'Puotila')).position!.to, 'Puotila');
    expect(train(route: 'M2', headsign: 'Mellunmäki', at: mid('Itäkeskus', 'Myllypuro')).position!.to, 'Myllypuro');
  });

  test('missing coordinates give no position', () {
    final t = Train.fromJson({
      'units': [302], 'model': 'M300', 'route': 'M1', 'direction': '1', 'headsign': 'Vuosaari',
      'start': '16:32', 'day_type': 'Su',
    });
    expect(t.position, isNull);
  });

  test('stopped trains in the recorded live sample locate at a station', () {
    final f = File('../data/samples/hfp_metro_2026-12-20_1652-1700.txt');
    var stopped = 0, atStation = 0;
    for (final l in f.readAsLinesSync()) {
      final i = l.indexOf(' | ');
      if (i < 0) continue;
      final vp = (jsonDecode(l.substring(i + 3)) as Map<String, dynamic>)['VP'] as Map<String, dynamic>;
      if (((vp['spd'] as num?) ?? 1) >= 0.5 || vp['lat'] == null) continue;
      final headsign = l.split('/')[11];
      final p = locate(
        route: vp['desi'] as String,
        lat: (vp['lat'] as num).toDouble(),
        lon: (vp['long'] as num).toDouble(),
        eastbound: headsign == 'Vuosaari' || headsign == 'Mellunmäki',
      );
      stopped++;
      if (p?.atStation != null) atStation++;
    }
    expect(stopped, greaterThan(100));
    expect(atStation / stopped, greaterThan(0.95));
  });
}
