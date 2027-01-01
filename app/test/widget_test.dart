import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:metrotutka/api.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:metrotutka/location.dart';
import 'package:metrotutka/main.dart';
import 'package:metrotutka/models.dart';
import 'package:metrotutka/position.dart';
import 'package:metrotutka/stations.g.dart';
import 'package:metrotutka/strings.dart';

Train train({required String route, required String headsign, required (double, double) at, int? shift = 9}) =>
    Train.fromJson({
      'units': [117, 119],
      'model': 'M100',
      'route': route,
      'direction': headsign == 'Kivenlahti' || headsign == 'Tapiola' ? '2' : '1',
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
  test('every station has a unique short name of 2-3 letters', () {
    final all = [...trunkStations, ...vuosaariBranch, ...mellunmakiBranch];
    for (final name in all) {
      final short = S.stationShort[name];
      expect(short, isNotNull, reason: name);
      expect(short!.length, inInclusiveRange(2, 3), reason: name);
    }
    expect(S.stationShort.values.toSet().length, S.stationShort.length);
    expect(S.stationShort.length, all.length);
  });

  test('station labels follow the short-name setting and are remembered', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    stationNames = StationNames(prefs);
    expect(stationLabel('Rautatientori'), 'Rautatientori');
    stationNames.short = true;
    expect(stationLabel('Rautatientori'), 'RT');
    expect(StationNames(prefs).short, isTrue); // next launch
    stationNames = StationNames();
  });

  testWidgets('settings tab sets the theme, opens a model colour and shows the version', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    modelColors = ModelColors(prefs);
    final theme = ThemeController(prefs);
    final nextTrains = SavedFlag(prefs, 'showNextTrains', initial: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(theme: theme, location: UserLocation(prefs), nextTrains: nextTrains, backend: 'abc1234'),
        ),
      ),
    );
    await tester.tap(find.text(S.themeDarkShort));
    await tester.pump();
    expect(theme.value, ThemeMode.dark);
    expect(ThemeController(prefs).value, ThemeMode.dark); // remembered

    expect(find.text(S.colorNames[2]), findsOneWidget); // M300 violet
    await tester.tap(find.byKey(const ValueKey('settingsColor-M300')));
    await tester.pumpAndSettle();
    expect(find.text(S.modelColorTitle('M300')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('M300-9')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10)); // close the sheet
    await tester.pumpAndSettle();
    expect(find.text(S.colorNames[9]), findsOneWidget); // row shows the new colour

    // Location is off, so the next-trains switch can't be used.
    await tester.scrollUntilVisible(find.byKey(const ValueKey('settingsNextTrains')), 100);
    final sw = tester.widget<SwitchListTile>(find.byKey(const ValueKey('settingsNextTrains')));
    expect(sw.onChanged, isNull);

    await tester.scrollUntilVisible(find.textContaining('abc1234'), 100);
    expect(find.textContaining('abc1234'), findsOneWidget);
    modelColors = ModelColors();
  });

  test('model colours are remembered between launches and can be reset', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var colors = ModelColors(prefs);
    expect(colors.of('M300'), ModelColors.defaults['M300']);
    colors.set('M300', ModelColors.choices[9]);
    colors = ModelColors(prefs); // next launch
    expect(colors.of('M300'), ModelColors.choices[9]);
    expect(colors.of('M100'), ModelColors.defaults['M100']);
    colors.reset();
    expect(ModelColors(prefs).of('M300'), ModelColors.defaults['M300']);
    expect(S.colorNames.length, ModelColors.choices.length);
  });

  testWidgets('tapping a model in the colour key changes only that model and resets it', (tester) async {
    modelColors = ModelColors();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: ModelColorKey())),
      ),
    );
    expect(find.text('M100'), findsOneWidget);
    expect(find.text('M300'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('colorKey-M300')));
    await tester.pumpAndSettle();
    expect(find.text(S.modelColorTitle('M300')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('M300-9'))); // red
    await tester.pumpAndSettle();
    expect(modelColor('M300'), ModelColors.choices[9]);
    expect(modelColor('M200'), ModelColors.defaults['M200']);
    // The key's own dot follows at once, without a restart.
    Color dotColor(String m) =>
        ((tester
                    .widget<Container>(
                      find.descendant(of: find.byKey(ValueKey('colorKey-$m')), matching: find.byType(Container)).first,
                    )
                    .decoration)
                as BoxDecoration)
            .color!;
    expect(dotColor('M300'), ModelColors.choices[9]);
    await tester.tap(find.text(S.resetColor));
    await tester.pumpAndSettle();
    expect(modelColor('M300'), ModelColors.defaults['M300']);
    modelColors = ModelColors();
  });

  testWidgets('one colour for all trains: saved, keeps the model colours, key shows dots', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    modelColors = ModelColors(prefs);
    modelColors.set('M300', ModelColors.choices[9]);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: ModelColorKey())),
      ),
    );
    expect(find.byKey(const ValueKey('colorKey-M300')), findsOneWidget);
    modelColors.uniform = true;
    await tester.pump();
    for (final m in ModelColors.models) {
      expect(modelColor(m), ModelColors.uniformColor);
      expect(find.byKey(ValueKey('dotKey-$m')), findsOneWidget);
    }
    // No colours to tap while every train has the same colour.
    expect(find.byKey(const ValueKey('colorKey-M300')), findsNothing);
    expect(ModelColors(prefs).uniform, isTrue); // next launch
    // The shared colour can be changed too, from the key, and is saved.
    await tester.tap(find.byKey(const ValueKey('colorKey-all')));
    await tester.pumpAndSettle();
    expect(find.text(S.allTrainsColorTitle), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('all-6'))); // green
    await tester.pumpAndSettle();
    for (final m in ModelColors.models) {
      expect(modelColor(m), ModelColors.choices[6]);
    }
    expect(ModelColors(prefs).of('M100'), ModelColors.choices[6]);
    expect(modelColors.isDefault, isFalse); // M300 is still red underneath
    await tester.tap(find.text(S.resetColor));
    await tester.pumpAndSettle();
    expect(modelColor('M200'), ModelColors.uniformColor);
    Navigator.of(tester.element(find.text(S.allTrainsColorTitle))).pop();
    await tester.pumpAndSettle();
    modelColors.uniform = false;
    await tester.pump();
    expect(modelColor('M300'), ModelColors.choices[9]);
    expect(find.byKey(const ValueKey('colorKey-M300')), findsOneWidget);
    modelColors = ModelColors();
  });

  testWidgets('the custom picker sets any colour, keeps the hue at grey and follows swatches', (tester) async {
    modelColors = ModelColors();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: ModelColorKey())),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('colorKey-M100')));
    await tester.pumpAndSettle();
    expect(find.text(S.customColor), findsOneWidget);
    final hue = find.byKey(const ValueKey('picker-hue'));
    final square = find.byKey(const ValueKey('picker-square'));
    // Pick a hue a third of the way along (green), then the square's top-right corner.
    final bar = tester.getRect(hue);
    await tester.tapAt(Offset(bar.left + bar.width / 3, bar.center.dy));
    await tester.pump();
    final box = tester.getRect(square);
    await tester.tapAt(box.topRight + const Offset(-1, 1));
    await tester.pump();
    var hsv = HSVColor.fromColor(modelColor('M100'));
    expect(hsv.hue, closeTo(120, 3));
    expect(hsv.saturation, greaterThan(0.95));
    expect(hsv.value, greaterThan(0.95));
    expect(modelColors.nameOf('M100'), S.customColor);
    // Drag to white (top-left) and back: the hue is still green.
    await tester.tapAt(box.topLeft + const Offset(1, 1));
    await tester.pump();
    await tester.tapAt(box.topRight + const Offset(-1, 1));
    await tester.pump();
    expect(HSVColor.fromColor(modelColor('M100')).hue, closeTo(120, 3));
    // A swatch moves the picker to that colour.
    await tester.tap(find.byKey(const ValueKey('M100-9'))); // red
    await tester.pump();
    expect(modelColor('M100'), ModelColors.choices[9]);
    await tester.tapAt(box.center);
    await tester.pump();
    hsv = HSVColor.fromColor(modelColor('M100'));
    expect(hsv.hue, closeTo(HSVColor.fromColor(ModelColors.choices[9]).hue, 1));
    modelColors = ModelColors();
  });

  test('an update is offered only for a newer build of a numbered build', () {
    const latest = AppRelease('1.0.0', 31, 'https://example.org/a.apk');
    expect(newerRelease(latest, '30'), latest);
    expect(newerRelease(latest, '31'), isNull);
    expect(newerRelease(latest, ''), isNull); // development build
    expect(newerRelease(null, '30'), isNull);
    final snap = Snapshot.fromJson({
      'generated_at': '2026-12-21T09:00:00Z',
      'trains': [],
      'backend': 'abc1234',
      'app': {'version': '1.0.0', 'build': 31, 'url': 'https://example.org/a.apk'},
    });
    expect((snap.app?.build, snap.backend), (31, 'abc1234'));
  });

  testWidgets('update notice offers the download and can be closed', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateBanner(
            release: const AppRelease('1.0.0', 31, 'https://example.org/a.apk'),
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    expect(find.text(S.updateAvailable('1.0.0 (31)')), findsOneWidget);
    expect(find.text(S.download), findsOneWidget);
    await tester.tap(find.byTooltip(S.close));
    expect(closed, isTrue);
  });

  testWidgets('train list ends with the app and backend version', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrainList(
            snapshot: Snapshot(DateTime.now(), const [], const [], 'abc1234'),
            api: Api(),
            stream: const Stream.empty(),
          ),
        ),
      ),
    );
    expect(find.text(S.versionInfo(S.devBuild, 'abc1234')), findsOneWidget);
    expect(S.versionInfo('1.0.0 (30)', 'da02789'), '1.0.0 (30) · da02789');
  });

  testWidgets('line rows keep their height whether or not a train is in them', (tester) async {
    final t = Train(
      units: [301],
      model: 'M300',
      route: 'M1',
      direction: '1',
      headsign: 'Vuosaari',
      start: '10:00',
      shift: 12,
    );
    Future<double> height(Widget row) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ListView(children: [row])),
        ),
      );
      return tester.getSize(find.byWidget(row)).height;
    }

    expect(await height(StationRow(name: 'Kamppi', trains: const [], onTap: (_) {})), lineRowHeight);
    expect(await height(StationRow(name: 'Kamppi', trains: [t], onTap: (_) {})), lineRowHeight);
    expect(await height(GapRow(trains: const [], onTap: (_) {})), lineRowHeight);
    expect(await height(GapRow(trains: [t], onTap: (_) {})), lineRowHeight);
    // Every gap has a row, empty or not.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LineView(snapshot: Snapshot(DateTime.now(), const []), api: Api(), stream: const Stream.empty()),
        ),
      ),
    );
    final stations = trunkStations.length + vuosaariBranch.length + mellunmakiBranch.length;
    expect(find.byType(GapRow, skipOffstage: false), findsNWidgets(stations - 1));
  });

  testWidgets('the two branches run side by side and fit a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is too wide for the lane header at this width; only the branches matter here.
    lineHeader = SavedFlag(null, 'showLineHeader', initial: false);
    addTearDown(() => lineHeader = SavedFlag(null, 'showLineHeader', initial: true));
    Train at(int unit, String route, String from, String to, (double, double) p) => Train(
      units: [unit],
      model: 'M300',
      route: route,
      direction: to == 'Kivenlahti' || to == 'Tapiola' ? '2' : '1',
      headsign: to,
      start: '16:42',
      from: from,
      shift: 21,
      lat: p.$1,
      lon: p.$2,
      delay: 720,
      heldSecs: 20,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LineView(
            snapshot: Snapshot(DateTime.now(), [
              for (final (i, (name, route)) in const [('Rastila', 'M1'), ('Kontula', 'M2')].indexed) ...[
                at(301 + i, route, 'Kivenlahti', route == 'M1' ? 'Vuosaari' : 'Mellunmäki', stationCoords[name]!),
                at(311 + i, route, route == 'M1' ? 'Vuosaari' : 'Mellunmäki', 'Kivenlahti', stationCoords[name]!),
              ],
            ]),
            api: Api(),
            stream: const Stream.empty(),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull); // no overflow
    Rect row(String name) => tester.getRect(find.byWidgetPredicate((w) => w is StationRow && w.name == name));
    for (var i = 0; i < 3; i++) {
      final v = row(vuosaariBranch[i]), m = row(mellunmakiBranch[i]);
      expect((v.top, v.bottom), (m.top, m.bottom));
      expect(m.right, lessThanOrEqualTo(v.left));
    }
    // Each branch shows its own trains, one per direction.
    for (final name in ['Rastila', 'Kontula']) {
      final chips = find.descendant(
        of: find.byWidgetPredicate((w) => w is StationRow && w.name == name),
        matching: find.byType(TrainChip),
      );
      expect(chips, findsNWidgets(2));
    }
  });

  testWidgets('the line runs in the middle, eastbound trains on its left and westbound on its right', (tester) async {
    Train going(String to) => train(route: 'M1', headsign: to, at: stationCoords['Kamppi']!);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StationRow(name: 'Kamppi', trains: [going('Vuosaari'), going('Kivenlahti')], onTap: (_) {}),
        ),
      ),
    );
    final row = tester.getRect(find.byType(StationRow)), name = tester.getRect(find.text('Kamppi'));
    expect(name.center.dx, closeTo(row.center.dx, 1));
    Rect chip(bool west) => tester.getRect(find.byWidgetPredicate((w) => w is TrainChip && w.train.westbound == west));
    expect(chip(false).right, lessThan(name.left));
    expect(chip(true).left, greaterThan(name.right));
  });

  testWidgets('the next-trains strip lines up with the lanes below it', (tester) async {
    final snapshot = Snapshot(DateTime.now(), const []);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              NextTrainsBar(snapshot: snapshot, station: 'Kulosaari', onTap: () => taps++),
              StationRow(name: 'Kulosaari', trains: const [], onTap: (_) {}),
            ],
          ),
        ),
      ),
    );
    for (final west in laneOrder) {
      Rect lane(Type parent) => tester.getRect(
        find.descendant(
          of: find.byType(parent),
          matching: find.byWidgetPredicate((w) => w is LaneCell && w.west == west),
        ),
      );
      final strip = lane(NextTrainsBar), row = lane(StationRow);
      expect((strip.left, strip.right), (row.left, row.right));
    }
    // No label over the line, but a tap there still opens all arrivals.
    expect(find.text(S.allArrivals), findsNothing);
    final bar = tester.getRect(find.byType(NextTrainsBar));
    await tester.tapAt(Offset(bar.center.dx, tester.getCenter(find.byType(LaneCell).first).dy));
    expect(taps, 1);
  });

  testWidgets('a train at a station is linked to it, a "?" departure or a train in a gap is not', (tester) async {
    final t = train(route: 'M1', headsign: 'Vuosaari', at: stationCoords['Rastila']!);
    final trip = ScheduledTrip(
      route: 'M1',
      direction: '1',
      headsign: 'Vuosaari',
      start: '16:59',
      departs: DateTime.now().add(const Duration(minutes: 3)),
      stops: const [('Kivenlahti', 0)],
    );
    Future<(bool, double)> look(Widget row, {double width = 400}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [SizedBox(width: width, child: row)],
            ),
          ),
        ),
      );
      final docked = tester.widgetList<LaneCell>(find.byType(LaneCell)).any((c) => c.docked);
      return (docked, tester.getSize(find.byWidget(row)).height);
    }

    for (final compact in [false, true]) {
      final width = compact ? 180.0 : 400.0;
      StationRow row(List<Train> trains, [List<ScheduledTrip> departures = const []]) =>
          StationRow(name: 'Rastila', trains: trains, departures: departures, onTap: (_) {}, compact: compact);
      final empty = await look(row(const []), width: width);
      expect(empty.$1, isFalse);
      expect((await look(row(const [], [trip]), width: width)).$1, isFalse);
      // Docked, and the row keeps its height.
      expect(await look(row([t]), width: width), (true, empty.$2));
      expect(
        (await look(
          GapRow(trains: [t], onTap: (_) {}, compact: compact),
          width: width,
        )).$1,
        isFalse,
      );
    }
  });

  testWidgets('the lane header and hint can be hidden in the line view', (tester) async {
    Widget view() => MaterialApp(
      home: Scaffold(
        body: LineView(snapshot: Snapshot(DateTime.now(), const []), api: Api(), stream: const Stream.empty()),
      ),
    );
    lineHeader = SavedFlag(null, 'showLineHeader', initial: true);
    await tester.pumpWidget(view());
    expect(find.byType(LaneHeader), findsOneWidget);
    expect(find.text(S.legendHint), findsOneWidget);
    lineHeader.toggle();
    await tester.pumpWidget(view());
    expect(find.byType(LaneHeader), findsNothing);
    expect(find.text(S.legendHint), findsNothing);
    expect(find.text('Kivenlahti'), findsWidgets); // the line itself is still there
    lineHeader = SavedFlag(null, 'showLineHeader', initial: true);
  });

  testWidgets('line view scrolls to the nearest station, and again when the app comes back', (tester) async {
    Widget view() => MaterialApp(
      home: Scaffold(
        body: LineView(
          snapshot: Snapshot(DateTime.now(), const []),
          api: Api(),
          stream: const Stream.empty(),
          nearest: 'Vuosaari',
        ),
      ),
    );
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    expect(find.text('Vuosaari').hitTestable(), findsWidgets);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 20000));
    await tester.pumpAndSettle();
    expect(find.text('Vuosaari').hitTestable(), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Vuosaari').hitTestable(), findsWidgets);
  });

  testWidgets('arrivals list shows a page per column, then loads more to the end of the day', (tester) async {
    final start = DateTime.now().toUtc().add(const Duration(minutes: 5));
    final timetable = DayTimetable.fromJson({
      'day': 'x',
      'patterns': [
        [
          ['Itäkeskus', 0],
          ['Kulosaari', 240],
          ['Tapiola', 1500],
        ],
      ],
      'trips': [
        for (var i = 0; i < 10; i++)
          {
            'route': 'M2',
            'direction': '2',
            'headsign': 'Tapiola',
            'start': 'S$i',
            'departs': start.add(Duration(minutes: 5 * i)).toIso8601String(),
            'pattern': 0,
          },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ArrivalsSheet(
            controller: ScrollController(),
            station: 'Kulosaari',
            timetable: timetable,
            api: Api(),
            stream: const Stream.empty(),
            initial: Snapshot(DateTime.now(), const []),
          ),
        ),
      ),
    );
    expect(find.text(S.arrivalsAt('Kulosaari')), findsOneWidget);
    expect(find.text(S.scheduled), findsNWidgets(ArrivalsSheet.page));
    expect(find.text(S.showMore(10 - ArrivalsSheet.page)), findsOneWidget);
    await tester.ensureVisible(find.text(S.showMore(10 - ArrivalsSheet.page)));
    await tester.pump();
    await tester.tap(find.text(S.showMore(10 - ArrivalsSheet.page)));
    await tester.pump();
    expect(find.text(S.scheduled), findsNWidgets(10));
    await tester.ensureVisible(find.text(S.endOfDay));
    expect(find.text(S.endOfDay), findsOneWidget);
    expect(find.text(S.noTrainComing), findsOneWidget); // nothing eastbound
  });

  test('timetable fills arrivals for trips not running yet, until the end of the day', () {
    final now = DateTime.utc(2026, 12, 20, 15, 8);
    final timetable = DayTimetable.fromJson({
      'day': '2026-12-20',
      'patterns': [
        [
          ['Kivenlahti', 0],
          ['Herttoniemi', 2100],
          ['Vuosaari', 2580],
        ],
      ],
      'trips': [
        // Already left Herttoniemi: not shown.
        {
          'route': 'M1',
          'direction': '1',
          'headsign': 'Vuosaari',
          'start': '16:00',
          'departs': '2026-12-20T14:00:00Z',
          'pattern': 0,
        },
        // Running live (same key as the live train below): the live estimate is used instead.
        {
          'route': 'M1',
          'direction': '1',
          'headsign': 'Vuosaari',
          'start': '16:42',
          'departs': '2026-12-20T14:42:00Z',
          'pattern': 0,
        },
        // Not started yet: shown with its scheduled time, 15:35 + 35 min = 16:10 UTC.
        {
          'route': 'M1',
          'direction': '1',
          'headsign': 'Vuosaari',
          'start': '17:35',
          'departs': '2026-12-20T15:35:00Z',
          'pattern': 0,
        },
      ],
    });
    final live = train(route: 'M1', headsign: 'Vuosaari', at: stationCoords['Kulosaari']!); // start 16:42
    final all = arrivalsAt([live], 'Herttoniemi', now: now, timetable: timetable);
    expect(all.length, 2);
    expect(all.first.isLive, isTrue);
    expect(all.last.isLive, isFalse);
    expect(all.last.seconds, const Duration(hours: 1, minutes: 2).inSeconds); // 15:08 -> 16:10
    expect(all.last.headsign, 'Vuosaari');
    expect(arrivalsAt([], 'Herttoniemi', now: now, timetable: timetable, eastTo: 'Mellunmäki'), isEmpty);
    // With no live train at all, the strip falls back to the timetable.
    final next = nextArrival([], 'Herttoniemi', west: false, now: now, timetable: timetable)!;
    expect(next.isLive, isFalse);
    expect(next.scheduled!.start, '16:42');
  });

  group('next departure from a line end', () {
    Map<String, dynamic> trip(String route, String dir, String headsign, String start, String departs, int pattern) => {
      'route': route,
      'direction': dir,
      'headsign': headsign,
      'start': start,
      'departs': departs,
      'pattern': pattern,
    };
    final timetable = DayTimetable.fromJson({
      'day': '2026-12-28',
      'patterns': [
        [
          ['Vuosaari', 0],
          ['Rastila', 120],
          ['Kivenlahti', 2580],
        ],
        [
          ['Kivenlahti', 0],
          ['Espoonlahti', 120],
          ['Vuosaari', 2580],
        ],
      ],
      'trips': [
        trip('M1', '2', 'Kivenlahti', '16:50', '2026-12-28T14:50:00Z', 0), // left 3 min ago
        trip('M1', '2', 'Kivenlahti', '16:54', '2026-12-28T14:54:30Z', 0), // left 30 s ago, not live yet
        trip('M1', '2', 'Kivenlahti', '16:58', '2026-12-28T14:58:00Z', 0),
        trip('M1', '1', 'Vuosaari', '16:55', '2026-12-28T14:55:00Z', 1), // live already
        trip('M1', '1', 'Vuosaari', '16:59', '2026-12-28T14:59:00Z', 1),
        trip('M1', '1', 'Vuosaari', '17:40', '2026-12-28T15:40:00Z', 1), // too far ahead
      ],
    });
    final now = DateTime.utc(2026, 12, 28, 14, 55);

    test('the first trip per line end not live yet, including one that has only just left', () {
      final live = Train(
        units: [320],
        model: 'M300',
        route: 'M1',
        direction: '1',
        headsign: 'Vuosaari',
        start: '16:55',
        lat: stationCoords['Kivenlahti']!.$1,
        lon: stationCoords['Kivenlahti']!.$2,
      );
      final next = nextDepartures([live], timetable, now: now);
      expect(next.keys.toSet(), {'Vuosaari', 'Kivenlahti'});
      expect(next['Vuosaari']!.single.start, '16:54'); // just left, its train not reporting it yet
      expect(next['Kivenlahti']!.single.start, '16:59'); // 16:55 is live
      // Once the 16:54 train reports its trip, the next one shows.
      final left = Train(
        units: [151],
        model: 'M100',
        route: 'M1',
        direction: '2',
        headsign: 'Kivenlahti',
        start: '16:54',
      );
      expect(nextDepartures([live, left], timetable, now: now)['Vuosaari']!.single.start, '16:58');
      expect(nextDepartures([], null, now: now), isEmpty);
    });

    test('only at the line ends', () {
      final mid = DayTimetable('today', [
        ScheduledTrip(
          route: 'M2',
          direction: '1',
          headsign: 'Mellunmäki',
          start: '16:56',
          departs: now.add(const Duration(minutes: 1)),
          stops: const [('Tapiola', 0), ('Mellunmäki', 2000)],
        ),
      ]);
      expect(nextDepartures([], mid, now: now), isEmpty);
    });

    test('a train leaving the line end on its old trip takes the "?" departure', () {
      final v = stationCoords['Vuosaari']!, r = stationCoords['Rastila']!;
      Train unit(String dir, String headsign, String start, (double, double) at, int held) => Train(
        units: [151],
        model: 'M100',
        route: 'M1',
        direction: dir,
        headsign: headsign,
        start: start,
        lat: at.$1,
        lon: at.$2,
        heldSecs: held,
      );
      final between = ((v.$1 + r.$1) / 2, (v.$2 + r.$2) / 2);
      final watch = DepartureWatch();
      final t1 = DateTime.utc(2026, 12, 28, 14, 54, 20);
      // Standing at Vuosaari on the trip it arrived with.
      watch.update([unit('1', 'Vuosaari', '16:10', v, 40)], timetable, t1);
      expect(watch.taken, isEmpty);
      // Pulls out, still on the old trip: it took the 16:54.
      final t2 = t1.add(const Duration(seconds: 40));
      watch.update([unit('1', 'Vuosaari', '16:10', between, 0)], timetable, t2);
      expect(watch.taken, {'M1|2|16:54'});
      expect(nextDepartures([], timetable, now: t2, taken: watch.taken)['Vuosaari']!.single.start, '16:58');

      // Leaving on the new trip already: the next departure stays.
      final w2 = DepartureWatch();
      w2.update([unit('2', 'Kivenlahti', '16:54', v, 40)], timetable, t1);
      w2.update([unit('2', 'Kivenlahti', '16:54', between, 0)], timetable, t2);
      expect(w2.taken, isEmpty);
      // An arriving train that was never at the line end takes nothing.
      final w3 = DepartureWatch();
      w3.update([unit('1', 'Vuosaari', '16:10', between, 0)], timetable, t2);
      expect(w3.taken, isEmpty);

      // Stopped short of the platform, then pulling in: it has not left.
      (double, double) off(double share) => (v.$1 + (r.$1 - v.$1) * share, v.$2 + (r.$2 - v.$2) * share);
      final gap = metersBetween(v.$1, v.$2, r.$1, r.$2);
      final w4 = DepartureWatch();
      w4.update([unit('1', 'Vuosaari', '16:10', off(200 / gap), 10)], timetable, t1);
      w4.update([unit('1', 'Vuosaari', '16:10', off(120 / gap), 0)], timetable, t2);
      expect(w4.taken, isEmpty);
      // A lost position is not a departure either, but the real one still counts.
      w4.update(
        [
          Train(units: [151], model: 'M100', route: 'M1', direction: '1', headsign: 'Vuosaari', start: '16:10'),
        ],
        timetable,
        t2,
      );
      expect(w4.taken, isEmpty);
      w4.update([unit('1', 'Vuosaari', '16:10', between, 0)], timetable, t2);
      expect(w4.taken, {'M1|2|16:54'});

      // The same trip runs again the next day.
      w4.update([], DayTimetable('2026-12-29', timetable.trips), t2);
      expect(w4.taken, isEmpty);

      // After a long break the time it left is unknown.
      final w5 = DepartureWatch();
      w5.update([unit('1', 'Vuosaari', '16:10', v, 40)], timetable, t2.subtract(const Duration(minutes: 10)));
      w5.update([unit('1', 'Vuosaari', '16:10', between, 0)], timetable, t2);
      expect(w5.taken, isEmpty);
    });

    testWidgets('shows as a "?" chip in the outgoing lane at the line end', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LineView(
              snapshot: Snapshot(DateTime.now(), const []),
              api: Api(),
              stream: const Stream.empty(),
              timetable: DayTimetable('today', [
                ScheduledTrip(
                  route: 'M1',
                  direction: '1',
                  headsign: 'Vuosaari',
                  start: '16:59',
                  departs: DateTime.now().add(const Duration(minutes: 3)),
                  stops: const [('Kivenlahti', 0), ('Vuosaari', 2580)],
                ),
              ]),
            ),
          ),
        ),
      );
      final chip = find.byKey(const ValueKey('departure-M1|1|16:59'));
      expect(chip, findsOneWidget);
      expect(find.descendant(of: chip, matching: find.text('?')), findsOneWidget);
      expect(find.descendant(of: chip, matching: find.text(S.departsIn(180))), findsOneWidget);
      // In the Kivenlahti row.
      expect(find.ancestor(of: chip, matching: find.byType(StationRow)), findsOneWidget);
      final row = tester.widget<StationRow>(find.ancestor(of: chip, matching: find.byType(StationRow)));
      expect(row.name, 'Kivenlahti');
    });
  });

  test('arrival at a station: live first segment plus timetable run times, only if ahead', () {
    final now = DateTime.utc(2026, 12, 20, 15, 8); // = last_seen, so no countdown yet
    int seg(String a, String b) => segmentSeconds['$a|$b']!;
    final east = train(route: 'M1', headsign: 'Vuosaari', at: stationCoords['Kalasatama']!);
    expect(east.secondsTo('Herttoniemi', now), seg('Kalasatama', 'Kulosaari') + seg('Kulosaari', 'Herttoniemi'));
    expect(east.secondsTo('Kalasatama', now), 0); // there now
    expect(east.secondsTo('Sörnäinen', now), isNull); // behind it

    final west = train(route: 'M2', headsign: 'Tapiola', at: stationCoords['Siilitie']!);
    expect(west.secondsTo('Herttoniemi', now), seg('Siilitie', 'Herttoniemi'));

    final m2 = train(route: 'M2', headsign: 'Mellunmäki', at: stationCoords['Herttoniemi']!);
    expect(m2.secondsTo('Rastila', now), isNull, reason: 'M2 never goes to the Vuosaari branch');
    final shortTurn = train(route: 'M1', headsign: 'Itäkeskus', at: stationCoords['Herttoniemi']!);
    expect(shortTurn.secondsTo('Puotila', now), isNull, reason: 'turns back at Itäkeskus');

    final next = nextArrival([east, m2, west], 'Itäkeskus', west: false, now: now)!;
    expect(next.train, same(m2)); // closer than the one at Kalasatama
    expect(nextArrival([east, m2], 'Itäkeskus', west: false, destination: 'Vuosaari', now: now)!.train, same(east));
    expect(nextArrival([east], 'Herttoniemi', west: true, now: now), isNull);
    final all = arrivalsAt([east, m2, west, shortTurn], 'Herttoniemi', now: now);
    expect(all.first.seconds, 0); // m2 and the short turn are there now
    expect(all.map((a) => a.seconds), orderedEquals([...all.map((a) => a.seconds)]..sort()));
    expect(all.length, 4);
    expect(arrivalsAt([east, m2], 'Herttoniemi', now: now, eastTo: 'Vuosaari').single.train, same(east));
  });

  testWidgets('arrivals list can be limited to a line, and the lane choice changed in it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final start = DateTime.now().toUtc().add(const Duration(minutes: 5));
    Map<String, Object> trip(String route, String to, int pattern) => {
      'route': route,
      'direction': '1',
      'headsign': to,
      'start': '$route$to',
      'departs': start.toIso8601String(),
      'pattern': pattern,
    };
    final timetable = DayTimetable.fromJson({
      'day': 'x',
      'patterns': [
        [
          ['Tapiola', 0],
          ['Kulosaari', 1200],
          ['Vuosaari', 2000],
        ],
        [
          ['Tapiola', 0],
          ['Kulosaari', 1260],
          ['Mellunmäki', 2000],
        ],
      ],
      'trips': [trip('M1', 'Vuosaari', 0), trip('M2', 'Mellunmäki', 1)],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ArrivalsSheet(
            controller: ScrollController(),
            station: 'Kulosaari',
            eastTo: 'Vuosaari', // chosen in the line view
            timetable: timetable,
            api: Api(),
            stream: const Stream.empty(),
            initial: Snapshot(DateTime.now(), const []),
          ),
        ),
      ),
    );
    final cards = find.byType(ArrivalCard);
    Finder line(String r) => find.descendant(of: cards, matching: find.text(r));
    expect((cards.evaluate().length, line('M1').evaluate().length), (1, 1));

    // The header opens the same choice as in the line view.
    await tester.tap(find.text(S.eastbound));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, S.filterAll));
    await tester.pumpAndSettle();
    expect(cards, findsNWidgets(2));

    await tester.tap(find.widgetWithText(ChoiceChip, 'M2'));
    await tester.pumpAndSettle();
    expect((cards.evaluate().length, line('M2').evaluate().length), (1, 1));
    await tester.tap(find.widgetWithText(ChoiceChip, S.filterAll));
    await tester.pumpAndSettle();
    expect(cards, findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  test('lane destinations: line ends first, then live short turns in that direction', () {
    Train t(String dir, String to) => Train.fromJson({
      'units': [101],
      'model': 'M100',
      'route': 'M1',
      'direction': dir,
      'headsign': to,
      'start': '16:00',
    });
    final trains = [t('2', 'Kivenlahti'), t('2', 'Matinkylä'), t('1', 'Vuosaari'), t('1', 'Itäkeskus')];
    expect(destinationsFor(trains, west: true), ['Kivenlahti', 'Tapiola', 'Matinkylä']);
    expect(destinationsFor(trains, west: false), ['Vuosaari', 'Mellunmäki', 'Itäkeskus']);
    expect(t('2', 'Matinkylä').westbound, isTrue);
  });

  testWidgets('late train chip shows +minutes, punctual one does not', (tester) async {
    Train t(int d) => Train.fromJson({
      'units': [309],
      'model': 'M300',
      'route': 'M1',
      'direction': '1',
      'headsign': 'Vuosaari',
      'start': '16:00',
      'delay': d,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 170,
                child: TrainChip(train: t(400), onTap: () {}),
              ),
              SizedBox(
                width: 170,
                child: TrainChip(train: t(60), onTap: () {}),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text(S.lateShort(6)), findsOneWidget);
    expect(find.text(S.lateShort(1)), findsNothing);
    expect(tester.takeException(), isNull); // no overflow in a narrow lane
  });

  test('delay: late only from 2 minutes, alerts parsed from the snapshot', () {
    Train withDelay(int? d) => Train.fromJson({
      'units': [309],
      'model': 'M300',
      'route': 'M1',
      'direction': '1',
      'headsign': 'Vuosaari',
      'start': '16:00',
      'delay': d,
    });
    expect(withDelay(null).lateMinutes, isNull);
    expect(withDelay(90).lateMinutes, isNull); // timetable rounding noise
    expect(withDelay(-60).lateMinutes, isNull);
    expect(withDelay(130).lateMinutes, 2);
    expect(withDelay(400).lateMinutes, 6);
    expect(S.late(6), 'Myöhässä 6 min');

    final snap = Snapshot.fromJson({
      'generated_at': '2026-12-20T15:00:00Z',
      'trains': [],
      'alerts': [
        {'id': 'a', 'header': 'Metroliikenteessä häiriö', 'description': 'Junat kulkevat harvemmin.', 'url': null},
      ],
    });
    expect(snap.alerts.single.header, 'Metroliikenteessä häiriö');
    expect(Snapshot.fromJson({'generated_at': '2026-12-20T15:00:00Z', 'trains': []}).alerts, isEmpty);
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

  test('the ends of the trip decide the branch, not the line number', () {
    Train trip(String route, String from, String to, (double, double) at) => Train(
      units: [181],
      model: 'M100',
      route: route,
      direction: to == 'Kivenlahti' || to == 'Tapiola' ? '2' : '1',
      headsign: to,
      start: '21:29',
      from: from,
      lat: at.$1,
      lon: at.$2,
      heldSecs: 20,
    );
    final now = DateTime.now();
    // M1 from Mellunmäki, as late in the evening of 2026-12-28.
    final m1 = trip('M1', 'Mellunmäki', 'Kivenlahti', stationCoords['Mellunmäki']!);
    expect((m1.position!.atStation, m1.position!.to), ('Mellunmäki', 'Kontula'));
    expect(m1.secondsTo('Itäkeskus', now), 123 + 120 + 158);
    expect(m1.secondsTo('Puotila', now), isNull);
    final m1Way = trip('M1', 'Mellunmäki', 'Kivenlahti', mid('Kontula', 'Myllypuro')).position!;
    expect((m1Way.from, m1Way.to), ('Kontula', 'Myllypuro'));
    // M2 from Kivenlahti.
    final m2 = trip('M2', 'Kivenlahti', 'Mellunmäki', mid('Soukka', 'Kaitaa')).position!;
    expect((m2.from, m2.to), ('Soukka', 'Kaitaa'));
    // Ordinary trips are as before.
    expect(trip('M1', 'Vuosaari', 'Kivenlahti', stationCoords['Rastila']!).position!.atStation, 'Rastila');
    final end = trip('M2', 'Mellunmäki', 'Tapiola', stationCoords['Tapiola']!).position!;
    expect((end.atStation, end.to), ('Tapiola', null));
    // From the depot at Itäkeskus the destination decides.
    expect(trip('M1', 'Itäkeskus', 'Vuosaari', stationCoords['Puotila']!).position!.atStation, 'Puotila');
    expect(
      Train.fromJson({
        'units': [181],
        'model': 'M100',
        'route': 'M1',
        'direction': '2',
        'headsign': 'Kivenlahti',
        'start': '21:29',
        'from': 'Mellunmäki',
      }).from,
      'Mellunmäki',
    );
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

  test('replaying the live sample: at a station only while standing there or at the platform', () {
    // Replays each unit's messages and works out how long its position has been
    // held, as the backend does, then checks every message.
    final f = File('../data/samples/hfp_metro_2026-12-20_1652-1700.txt');
    final last = <int, (double, double, DateTime)>{};
    var standing = 0, standingAt = 0, running = 0, runningAt = 0, approaching = 0;
    for (final l in f.readAsLinesSync()) {
      final i = l.indexOf(' | ');
      if (i < 0) continue;
      final vp = (jsonDecode(l.substring(i + 3)) as Map<String, dynamic>)['VP'] as Map<String, dynamic>;
      if (vp['lat'] == null) continue;
      final veh = vp['veh'] as int;
      final lat = (vp['lat'] as num).toDouble(), lon = (vp['long'] as num).toDouble();
      final tst = DateTime.parse(vp['tst'] as String);
      final prev = last[veh];
      final held = prev != null && metersBetween(prev.$1, prev.$2, lat, lon) < 1 ? prev : (lat, lon, tst);
      last[veh] = held;
      final heldSecs = tst.difference(held.$3).inSeconds;
      final headsign = l.split('/')[11];
      final p = locate(
        route: vp['desi'] as String,
        lat: lat,
        lon: lon,
        eastbound: headsign == 'Vuosaari' || headsign == 'Mellunmäki',
        heldSecs: heldSecs,
      )!;
      final nearest = nearestStation(lat, lon).meters;
      if (heldSecs >= standingSeconds && nearest <= 200) {
        standing++;
        if (p.atStation != null) standingAt++;
      } else if (heldSecs < 3 && nearest > platformMeters + 20) {
        running++;
        if (p.atStation != null) runningAt++;
        if (nearest <= atStationMeters) approaching++;
      }
    }
    // A train standing near a station is at it.
    expect(standing, greaterThan(1000));
    expect(standingAt / standing, greaterThan(0.98));
    // A running train clear of the platform is between stations, including the
    // ones within 250 m that the old rule showed as already at the station.
    expect(approaching, greaterThan(100));
    expect(runningAt / running, lessThan(0.02));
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
