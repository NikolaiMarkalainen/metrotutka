import 'package:flutter_test/flutter_test.dart';

import 'package:metrotutka/models.dart';

void main() {
  test('parses a backend train and labels it', () {
    final t = Train.fromJson({
      'units': [117, 119],
      'model': 'M100',
      'route': 'M1',
      'direction': '2',
      'headsign': 'Kivenlahti',
      'start': '16:42',
      'day_type': 'Su',
      'line': 9,
      'shift': null,
      'lat': 60.17,
      'lon': 24.9,
      'speed': 12.0,
      'next_stop_id': '1020601',
      'last_seen': '2026-12-20T15:08:00Z',
    });
    expect(t.id, '117+119');
    expect(t.shortLabel, 'L9');
    expect(t.westbound, isTrue);
    expect(t.nextStation, 'Rautatientori');
  });
}
