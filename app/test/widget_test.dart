import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:metrotutka/models.dart';
import 'package:metrotutka/position.dart';
import 'package:metrotutka/stations.g.dart';
import 'package:metrotutka/strings.dart';
import 'package:metrotutka/train_diagram.dart';
import 'package:material_ui/material_ui.dart';

Train train({required String route, required String headsign, required (double, double) at, int? shift = 9}) =>
    Train.fromJson({
      'units': [117, 119],
      'model': 'M100',
      'route': route,
      'direction': '2',
      'headsign': headsign,
      'start': '16:42',
      'shift': shift,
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
  test('M300 car letters: A at the west end, so A leads westbound and D eastbound', () {
    final at = stationCoords['Kamppi']!;
    Train m300(String headsign) {
      final t = train(route: 'M1', headsign: headsign, at: at);
      return Train(
        units: [309],
        model: 'M300',
        route: t.route,
        direction: t.direction,
        headsign: headsign,
        start: t.start,
        lat: t.lat,
        lon: t.lon,
        lastSeen: t.lastSeen,
      );
    }

    expect(carLettersWestToEast(m300('Kivenlahti')), ['A', 'B', 'C', 'D']);
    expect(frontCar(m300('Kivenlahti')), 'A');
    expect(frontCar(m300('Vuosaari')), 'D');
  });

  test('M100 and M200 have no car letters: the feed only gives unit numbers', () {
    final t = train(route: 'M1', headsign: 'Kivenlahti', at: stationCoords['Kamppi']!); // M100 117+119
    expect(carLettersWestToEast(t), [null, null, null, null]);
    expect(frontCar(t), isNull);
  });

  testWidgets('train diagram draws without errors', (WidgetTester tester) async {
    final t = train(route: 'M2', headsign: 'Mellunmäki', at: stationCoords['Kamppi']!);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TrainDiagram(train: t)),
      ),
    );
    expect(find.text(S.trainLayoutTitle), findsOneWidget);
    expect(find.text(S.unitOrderUnknown), findsOneWidget);
  });

  test('nearest station to a point', () {
    final (lat, lon) = stationCoords['Kamppi']!;
    final at = nearestStation(lat, lon);
    expect(at.station, 'Kamppi');
    expect(at.meters, lessThan(1));

    // A little east of Rautatientori, still closest to it.
    final (rLat, rLon) = stationCoords['Rautatientori']!;
    final near = nearestStation(rLat, rLon + 0.002);
    expect(near.station, 'Rautatientori');
    expect(near.meters, closeTo(111, 15));

    // Kamppi to Rautatientori is about 0.6 km.
    expect(metersBetween(lat, lon, rLat, rLon), inInclusiveRange(500, 800));
  });

  test('distance text uses Finnish decimal comma', () {
    expect(S.distance(347), '350 m');
    expect(S.distance(1240), '1,2 km');
  });

  test('shift search: exact match first, then prefix matches, unknown shifts never match', () {
    final at = stationCoords['Kamppi']!;
    final trains = [
      for (final n in [12, 1, 21, 10, null]) train(route: 'M1', headsign: 'Kivenlahti', at: at, shift: n),
    ];
    List<int?> shifts(String q) => searchShift(trains, q).map((t) => t.shift).toList();
    expect(shifts(''), [12, 1, 21, 10, null]);
    expect(shifts('1'), [1, 10, 12]);
    expect(shifts(' 21 '), [21]);
    expect(shifts('5'), isEmpty);
  });

  test('time to next station uses the segment run time', () {
    final atKamppi = train(route: 'M1', headsign: 'Kivenlahti', at: stationCoords['Kamppi']!).position!;
    expect(atKamppi.to, 'Ruoholahti');
    expect(atKamppi.secondsToNext, segmentSeconds['Kamppi|Ruoholahti']);

    final half = train(route: 'M1', headsign: 'Kivenlahti', at: mid('Kamppi', 'Ruoholahti')).position!;
    expect(half.secondsToNext, closeTo(segmentSeconds['Kamppi|Ruoholahti']! / 2, 5));

    final end = train(route: 'M2', headsign: 'Mellunmäki', at: stationCoords['Mellunmäki']!).position!;
    expect(end.secondsToNext, isNull);
  });

  test('countdown subtracts time since the last report', () {
    final t = train(route: 'M1', headsign: 'Kivenlahti', at: stationCoords['Kamppi']!);
    final seen = t.lastSeen!;
    final full = segmentSeconds['Kamppi|Ruoholahti']!;
    expect(t.secondsToNext(seen), full);
    expect(t.secondsToNext(seen.add(const Duration(seconds: 30))), full - 30);
    expect(t.secondsToNext(seen.add(const Duration(hours: 1))), 0);
  });

  test('eta text is rounded and Finnish', () {
    expect(S.eta(3), 'saapuu');
    expect(S.eta(43), '45 s');
    expect(S.eta(60), '1 min');
    expect(S.eta(58), '1 min');
    expect(S.eta(83), '1 min 20 s');
    expect(S.eta(122), '2 min');
  });

  test('parses a backend train and labels it', () {
    final t = train(route: 'M1', headsign: 'Kivenlahti', at: stationCoords['Rautatientori']!);
    expect(t.id, '117+119');
    expect(t.shortLabel, '9');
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
      'units': [302],
      'model': 'M300',
      'route': 'M1',
      'direction': '1',
      'headsign': 'Vuosaari',
      'start': '16:32',
    });
    expect(t.position, isNull);
    expect(t.shortLabel, '?');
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
