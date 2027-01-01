import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart' show EagerGestureRecognizer;
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'location.dart';
import 'models.dart';
import 'position.dart';
import 'stations.g.dart';
import 'strings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  modelColors = ModelColors(prefs);
  stationNames = StationNames(prefs);
  lineHeader = SavedFlag(prefs, 'showLineHeader', initial: true);
  final location = UserLocation(prefs);
  runApp(
    MetrotutkaApp(
      theme: ThemeController(prefs),
      location: location,
      nextTrains: SavedFlag(prefs, 'showNextTrains', initial: true),
    ),
  );
  // Once the first screen is up, so the permission dialog has a window to show over.
  WidgetsBinding.instance.addPostFrameCallback((_) => location.askOnLaunch());
}

/// Light / dark / follow-system choice, remembered between launches.
/// An on/off choice remembered between launches.
class SavedFlag extends ValueNotifier<bool> {
  /// Without [prefs] (tests) the value lives in memory only.
  SavedFlag(this._prefs, this._key, {required bool initial}) : super(_prefs?.getBool(_key) ?? initial);
  final SharedPreferences? _prefs;
  final String _key;

  void toggle() {
    value = !value;
    _prefs?.setBool(_key, value);
  }
}

class ThemeController extends ValueNotifier<ThemeMode> {
  ThemeController(this._prefs)
    : super(ThemeMode.values.firstWhere((m) => m.name == _prefs.getString(_key), orElse: () => ThemeMode.system));

  static const _key = 'themeMode';
  final SharedPreferences _prefs;

  void set(ThemeMode mode) {
    value = mode;
    _prefs.setString(_key, mode.name);
  }

  /// System -> light -> dark -> system.
  void cycle() {
    value = switch (value) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    _prefs.setString(_key, value.name);
  }
}

const metroOrange = Color(0xFFFF6319);

/// Dark colours: orange stays the accent, but the backgrounds, lane tints and
/// outlines come from a near-grey scheme, so dark mode is not brown-orange.
final darkScheme = () {
  final accent = ColorScheme.fromSeed(seedColor: metroOrange, brightness: Brightness.dark);
  final grey = ColorScheme.fromSeed(
    seedColor: metroOrange,
    brightness: Brightness.dark,
    dynamicSchemeVariant: DynamicSchemeVariant.neutral,
  );
  return accent.copyWith(
    surface: grey.surface,
    surfaceDim: grey.surfaceDim,
    surfaceBright: grey.surfaceBright,
    surfaceContainerLowest: grey.surfaceContainerLowest,
    surfaceContainerLow: grey.surfaceContainerLow,
    surfaceContainer: grey.surfaceContainer,
    surfaceContainerHigh: grey.surfaceContainerHigh,
    surfaceContainerHighest: grey.surfaceContainerHighest,
    onSurface: grey.onSurface,
    onSurfaceVariant: grey.onSurfaceVariant,
    outline: grey.outline,
    outlineVariant: grey.outlineVariant,
    inverseSurface: grey.inverseSurface,
    onInverseSurface: grey.onInverseSurface,
    secondaryContainer: grey.secondaryContainer,
    onSecondaryContainer: grey.onSecondaryContainer,
    surfaceTint: Colors.transparent,
  );
}();

/// Train model colours, chosen by the user and remembered between launches.
class ModelColors extends ChangeNotifier {
  /// Without [prefs] (tests) the choice lives in memory only.
  ModelColors([this._prefs]) {
    for (final m in [...models, all]) {
      if (_prefs?.getInt(_key(m)) case final v?) _chosen[m] = Color(v);
    }
    _uniform = _prefs?.getBool(_uniformKey) ?? false;
  }

  static const _uniformKey = 'modelColor.uniform';

  /// The default for the one colour every train gets when [uniform] is on: a
  /// neutral slate, not near the orange line colour, readable with white text
  /// in both themes. The user can change it like a model colour, under [all].
  static const uniformColor = Color(0xFF455A64);

  /// The colour key for "all trains": the shared colour used when [uniform] is on.
  static const all = 'all';

  bool _uniform = false;

  /// One colour for all trains; the model then shows only in the pill's dots.
  /// The chosen model colours are kept for when it is turned off again.
  bool get uniform => _uniform;
  set uniform(bool on) {
    _uniform = on;
    _prefs?.setBool(_uniformKey, on);
    notifyListeners();
  }

  final SharedPreferences? _prefs;
  final _chosen = <String, Color>{};

  static const models = ['M100', 'M200', 'M300'];

  /// Defaults: three muted, clearly different hues, none near the orange line
  /// colour, readable with white text in both themes and distinct for red-green colour blindness.
  static const defaults = {
    'M100': Color(0xFF546E7A), // slate blue-grey: the oldest trains
    'M200': Color(0xFF00897B), // teal
    'M300': Color(0xFF5E35B1), // deep violet: the newest trains
    all: uniformColor,
  };

  /// The colours offered in the picker, in the order of [S.colorNames].
  static const choices = [
    Color(0xFF546E7A), // blue-grey
    Color(0xFF00897B), // teal
    Color(0xFF5E35B1), // violet
    Color(0xFF1E88E5), // blue
    Color(0xFF3949AB), // indigo
    Color(0xFF00ACC1), // cyan
    Color(0xFF43A047), // green
    Color(0xFFC0CA33), // lime
    Color(0xFFFFB300), // amber
    Color(0xFFE53935), // red
    Color(0xFFD81B60), // pink
    Color(0xFF6D4C41), // brown
    Color(0xFFB0BEC5), // light grey
    Color(0xFF212121), // black
    uniformColor, // slate: the default shared colour
  ];

  static String _key(String model) => 'modelColor.$model';

  Color of(String model) {
    final key = _uniform ? all : model;
    return _chosen[key] ?? defaults[key] ?? Colors.black54;
  }

  /// The Finnish name of [model]'s colour, as shown in the picker.
  String nameOf(String model) {
    final i = choices.indexOf(of(model));
    return i < 0 ? S.customColor : S.colorNames[i];
  }

  /// No model colour changed (the shared colour has its own reset).
  bool get isDefault => models.every(isDefaultFor);

  bool isDefaultFor(String model) => !_chosen.containsKey(model);

  void resetModel(String model) {
    _chosen.remove(model);
    _prefs?.remove(_key(model));
    notifyListeners();
  }

  void set(String model, Color color) {
    _chosen[model] = color;
    _prefs?.setInt(_key(model), color.toARGB32());
    notifyListeners();
  }

  void reset() {
    _chosen.clear();
    for (final m in models) {
      _prefs?.remove(_key(m));
    }
    notifyListeners();
  }
}

/// The app's model colours (set up in [main]).
ModelColors modelColors = ModelColors();

/// Short station names (2–3 letters) on or off, remembered between launches.
class StationNames extends ChangeNotifier {
  /// Without [prefs] (tests) the choice lives in memory only.
  StationNames([this._prefs]) : _short = _prefs?.getBool(_key) ?? false;

  static const _key = 'shortStationNames';
  final SharedPreferences? _prefs;
  bool _short;

  bool get short => _short;

  set short(bool value) {
    _short = value;
    _prefs?.setBool(_key, value);
    notifyListeners();
  }
}

/// The app's station name choice (set up in [main]).
StationNames stationNames = StationNames();

/// Show the Linja view's lane header (directions and model key) and the hint
/// under it. Users who know the view can hide them for more room.
SavedFlag lineHeader = SavedFlag(null, 'showLineHeader', initial: true);

/// [name] as shown in the compact views: its short code when the user chose
/// short names, else the full name. Titles and details keep the full name.
String stationLabel(String name) => stationNames.short ? (S.stationShort[name] ?? name) : name;

Color modelColor(String model) => modelColors.of(model);

/// Readable text on a model-coloured fill.
Color modelTextColor(String model) =>
    ThemeData.estimateBrightnessForColor(modelColor(model)) == Brightness.light ? Colors.black : Colors.white;

class MetrotutkaApp extends StatelessWidget {
  const MetrotutkaApp({super.key, required this.theme, required this.location, required this.nextTrains});
  final SavedFlag nextTrains;
  final ThemeController theme;
  final UserLocation location;

  @override
  Widget build(BuildContext context) {
    // Rebuilt when the theme or a model colour changes.
    return ListenableBuilder(
      listenable: Listenable.merge([theme, modelColors, stationNames, lineHeader]),
      builder: (context, _) => MaterialApp(
        title: S.appTitle,
        // Finnish only: see "Language: Finnish only" in docs/CONCEPT.md.
        locale: const Locale('fi', 'FI'),
        supportedLocales: const [Locale('fi', 'FI')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        themeMode: theme.value,
        theme: ThemeData(colorSchemeSeed: metroOrange, useMaterial3: true),
        darkTheme: ThemeData(colorScheme: darkScheme, useMaterial3: true),
        home: HomePage(theme: theme, location: location, nextTrains: nextTrains),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.theme, required this.location, required this.nextTrains});

  /// Whether the next-trains strip is open (it can be folded to its title line).
  final SavedFlag nextTrains;
  final ThemeController theme;
  final UserLocation location;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final api = Api();
  late final Stream<Snapshot> stream = api.live().asBroadcastStream();
  int tab = 0;

  /// The update notice was closed: hidden until the next launch.
  bool updateClosed = false;

  /// Shift search, shared by both tabs so a search carries over when switching.
  final search = TextEditingController();

  /// Destination chosen from each lane header (null = all trains in that direction).
  /// Kept here so the next-arrival strip follows the same choice.
  /// Lane destination choices. They only apply while the lane header, where
  /// they are picked, is shown.
  String? westTo, eastTo;

  /// Today's timetable, for trains not running yet. Refetched every 30 minutes
  /// (also picks up the next day and a refreshed timetable).
  DayTimetable? timetable;
  Timer? _timetableTimer;

  /// Trains seen leaving a line end, so their departure's "?" chip goes.
  /// Kept here so it follows the trains on every tab.
  final departureWatch = DepartureWatch();

  Future<void> _loadTimetable() async {
    final t = await api.timetable();
    if (t != null && mounted) setState(() => timetable = t);
  }

  @override
  void initState() {
    super.initState();
    widget.location.addListener(_onLocation);
    _loadTimetable();
    _timetableTimer = Timer.periodic(const Duration(minutes: 30), (_) => _loadTimetable());
  }

  void _onLocation() => setState(() {});

  @override
  void dispose() {
    widget.location.removeListener(_onLocation);
    _timetableTimer?.cancel();
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final location = widget.location;
    return StreamBuilder<Snapshot>(
      stream: stream,
      builder: (context, snap) {
        final data = snap.data;
        if (data != null) departureWatch.update(data.trains, timetable, DateTime.now());
        return Scaffold(
          appBar: AppBar(
            title: const Text(S.appTitle),
            actions: [
              Center(child: Text(data == null ? S.connecting : S.trainCount(data.trains.length))),
              IconButton(
                tooltip: location.enabled ? S.hideLocation : S.showLocation,
                icon: Icon(location.enabled ? Icons.my_location : Icons.location_searching),
                onPressed: location.toggle,
              ),
              IconButton(
                tooltip: switch (widget.theme.value) {
                  ThemeMode.system => S.themeSystem,
                  ThemeMode.light => S.themeLight,
                  ThemeMode.dark => S.themeDark,
                },
                icon: Icon(switch (widget.theme.value) {
                  ThemeMode.system => Icons.brightness_auto,
                  ThemeMode.light => Icons.light_mode,
                  ThemeMode.dark => Icons.dark_mode,
                }),
                onPressed: () => setState(widget.theme.cycle),
              ),
            ],
          ),
          body: tab == 2
              ? SettingsView(
                  theme: widget.theme,
                  location: location,
                  nextTrains: widget.nextTrains,
                  backend: data?.backend,
                  release: newerRelease(data?.app, appBuild),
                )
              : data == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    ShiftSearchField(controller: search, onChanged: () => setState(() {})),
                    if (data.alerts.isNotEmpty) AlertBanner(alerts: data.alerts),
                    if (!updateClosed)
                      if (newerRelease(data.app, appBuild) case final release?)
                        UpdateBanner(release: release, onClose: () => setState(() => updateClosed = true)),
                    if (location.status == LocationStatus.on && location.nearest != null)
                      NextTrainsBar(
                        snapshot: data,
                        station: location.nearest!.station,
                        timetable: timetable,
                        open: widget.nextTrains.value,
                        onToggle: () => setState(widget.nextTrains.toggle),
                        westTo: lineHeader.value ? westTo : null,
                        eastTo: lineHeader.value ? eastTo : null,
                        onTap: () => showArrivals(
                          context,
                          station: location.nearest!.station,
                          westTo: lineHeader.value ? westTo : null,
                          eastTo: lineHeader.value ? eastTo : null,
                          timetable: timetable,
                          api: api,
                          stream: stream,
                          initial: data,
                        ),
                      ),
                    if (location.enabled && LocationProblem.textFor(location.status) != null)
                      LocationProblem(status: location.status),
                    Expanded(
                      child: tab == 0
                          ? LineView(
                              snapshot: data,
                              api: api,
                              stream: stream,
                              query: search.text.trim(),
                              nearest: location.nearest?.station,
                              westTo: lineHeader.value ? westTo : null,
                              eastTo: lineHeader.value ? eastTo : null,
                              timetable: timetable,
                              taken: departureWatch.taken,
                              onDestination: (west, to) => setState(() => west ? westTo = to : eastTo = to),
                            )
                          : TrainList(snapshot: data, api: api, stream: stream, query: search.text.trim()),
                    ),
                  ],
                ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.linear_scale), label: S.tabLine),
              NavigationDestination(icon: Icon(Icons.list), label: S.tabTrains),
              NavigationDestination(icon: Icon(Icons.settings_outlined), label: S.tabSettings),
            ],
          ),
        );
      },
    );
  }
}

class ShiftSearchField extends StatelessWidget {
  const ShiftSearchField({super.key, required this.controller, required this.onChanged});
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textInputAction: TextInputAction.search,
        onChanged: (_) => onChanged(),
        decoration: InputDecoration(
          hintText: S.searchShift,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: S.clearSearch,
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    controller.clear();
                    onChanged();
                  },
                ),
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}

class ShiftNotFound extends StatelessWidget {
  const ShiftNotFound({super.key, required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Text(S.shiftNotFound(query), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(S.shiftNotFoundHint, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// Status of the user's own location: the nearest station, or why there is none.
/// Shown only when location is switched on but cannot be used. When it works,
/// the nearest station is just highlighted on the line view.
class LocationProblem extends StatelessWidget {
  const LocationProblem({super.key, required this.status});
  final LocationStatus status;

  static String? textFor(LocationStatus status) => switch (status) {
    LocationStatus.denied => S.locationDenied,
    LocationStatus.serviceOff => S.locationServiceOff,
    LocationStatus.failed => S.locationFailed,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.location_disabled, size: 20, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(textFor(status)!, style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The next train each way to reach the user's nearest station, at the top of
/// the screen. Follows the lane destination choice. Tap it for all arrivals.
class NextTrainsBar extends StatelessWidget {
  const NextTrainsBar({
    super.key,
    required this.snapshot,
    required this.station,
    this.timetable,
    this.open = true,
    this.onToggle,
    this.westTo,
    this.eastTo,
    required this.onTap,
  });
  final Snapshot snapshot;
  final String station;
  final DayTimetable? timetable;

  /// Folded to just its title line when false; [onToggle] folds and unfolds it.
  final bool open;
  final VoidCallback? onToggle;
  final String? westTo, eastTo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();

    Widget side(bool west) {
      final next = nextArrival(
        snapshot.trains,
        station,
        west: west,
        destination: west ? westTo : eastTo,
        now: now,
        timetable: timetable,
      );
      return Expanded(
        child: LaneCell(
          west: west,
          child: Row(
            children: [
              DirectionIcon(west: west, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: next == null
                    ? Text(S.noTrainComing, style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            next.seconds == 0 ? S.atStationNow : S.eta(next.seconds),
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Row(
                            children: [
                              ArrivalBadge(arrival: next),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  '${next.route} ${stationLabel(next.headsign)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodySmall,
                                ),
                              ),
                              if (next.train?.lateMinutes case final m?)
                                Text(
                                  ' ${S.lateShort(m)}',
                                  style: text.bodySmall?.copyWith(
                                    color: lateColor(context),
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(Icons.person_pin_circle, size: 16, color: scheme.primary),
                  const SizedBox(width: 4),
                  Expanded(child: Text(S.nextTrainsAt(station), style: text.labelMedium)),
                  Tooltip(
                    message: open ? S.hideNextTrains : S.showNextTrains,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(open ? Icons.expand_less : Icons.expand_more, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Same columns as the lanes below: eastbound on the left, westbound on
          // the right. Tapping anywhere on it opens all arrivals.
          if (open)
            Material(
              child: Tooltip(
                message: S.allArrivals,
                child: InkWell(
                  onTap: onTap,
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        side(laneOrder.first),
                        const SizedBox(width: lineCentreWidth),
                        side(laneOrder.last),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// All trains on their way to [station], updating live: eastbound in the left
/// column, westbound in the right, each soonest first. Live trains, then
/// timetable trips to the end of the day, a few at a time ("Näytä lisää").
void showArrivals(
  BuildContext context, {
  required String station,
  String? westTo,
  String? eastTo,
  DayTimetable? timetable,
  required Api api,
  required Stream<Snapshot> stream,
  required Snapshot initial,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.95,
      builder: (context, controller) => ArrivalsSheet(
        controller: controller,
        station: station,
        westTo: westTo,
        eastTo: eastTo,
        timetable: timetable,
        api: api,
        stream: stream,
        initial: initial,
      ),
    ),
  );
}

class ArrivalsSheet extends StatefulWidget {
  const ArrivalsSheet({
    super.key,
    required this.controller,
    required this.station,
    this.westTo,
    this.eastTo,
    this.timetable,
    required this.api,
    required this.stream,
    required this.initial,
  });
  final ScrollController controller;
  final String station;
  final String? westTo, eastTo;
  final DayTimetable? timetable;
  final Api api;
  final Stream<Snapshot> stream;
  final Snapshot initial;

  /// Trains shown per column at first, and added by each "Näytä lisää".
  static const page = 6;

  @override
  State<ArrivalsSheet> createState() => _ArrivalsSheetState();
}

class _ArrivalsSheetState extends State<ArrivalsSheet> {
  int westShown = ArrivalsSheet.page, eastShown = ArrivalsSheet.page;

  /// Starts from the lane choices of the line view; changes here stay in this list.
  late String? westTo = widget.westTo, eastTo = widget.eastTo;

  /// Only trains of this line (M1 or M2), null for both.
  String? route;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Snapshot>(
      stream: widget.stream,
      initialData: widget.initial,
      builder: (context, snap) {
        final now = DateTime.now();
        final all = arrivalsAt(
          snap.data!.trains,
          widget.station,
          now: now,
          westTo: westTo,
          eastTo: eastTo,
          timetable: widget.timetable,
        );
        final text = Theme.of(context).textTheme;

        Widget column(bool west) {
          final list = all.where((a) => a.westbound == west && (route == null || a.route == route)).toList();
          final shown = west ? westShown : eastShown;
          return Expanded(
            child: LaneCell(
              west: west,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                    child: DestinationMenu(
                      west: west,
                      to: west ? westTo : eastTo,
                      options: destinationsFor(snap.data!.trains, west: west),
                      onChanged: (to) => setState(() => west ? westTo = to : eastTo = to),
                    ),
                  ),
                  if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(S.noTrainComing, style: text.bodyMedium),
                    ),
                  for (final a in list.take(shown))
                    ArrivalCard(
                      arrival: a,
                      now: now,
                      onTap: switch (a.train) {
                        final t? => () => openDetail(context, t, widget.api, widget.stream),
                        null => null,
                      },
                    ),
                  if (list.length > shown)
                    TextButton.icon(
                      icon: const Icon(Icons.expand_more),
                      label: Text(S.showMore(list.length - shown)),
                      onPressed: () => setState(() {
                        if (west) {
                          westShown += ArrivalsSheet.page;
                        } else {
                          eastShown += ArrivalsSheet.page;
                        }
                      }),
                    )
                  else if (list.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(S.endOfDay, style: text.bodySmall, textAlign: TextAlign.center),
                    ),
                ],
              ),
            ),
          );
        }

        return ListView(
          controller: widget.controller,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(S.arrivalsAt(widget.station), style: text.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(S.arrivalsHint, style: text.bodySmall),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final r in [null, ...S.lines])
                    ChoiceChip(
                      label: Text(r ?? S.filterAll),
                      selected: route == r,
                      onSelected: (_) => setState(() => route = r),
                    ),
                ],
              ),
            ),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final west in laneOrder) column(west)],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Shift badge for a live train; an "Aikataulu" tag for a timetable trip
/// (its shift is not known until it runs).
class ArrivalBadge extends StatelessWidget {
  const ArrivalBadge({super.key, required this.arrival});
  final Arrival arrival;

  @override
  Widget build(BuildContext context) {
    if (arrival.train case final t?) return ShiftBadge(train: t, fontSize: 11);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(S.scheduled, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
    );
  }
}

/// One arriving train in the arrivals list: time first, then shift (or
/// "Aikataulu"), line and destination. Live trains open their details.
class ArrivalCard extends StatelessWidget {
  const ArrivalCard({super.key, required this.arrival, required this.now, this.onTap});
  final Arrival arrival;
  final DateTime now;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final t = arrival.train;
    return Card(
      margin: const EdgeInsets.fromLTRB(2, 0, 2, 6),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: t == null ? BorderSide(color: scheme.outlineVariant) : BorderSide(color: modelColor(t.model), width: 1.5),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      arrival.seconds == 0 ? S.atStationNow : S.eta(arrival.seconds),
                      style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(S.clock(now.add(Duration(seconds: arrival.seconds))), style: text.bodySmall),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  ArrivalBadge(arrival: arrival),
                  const SizedBox(width: 6),
                  Text(arrival.route, style: text.labelLarge),
                  if (t?.lateMinutes case final m?)
                    Text(
                      ' ${S.lateShort(m)}',
                      style: text.labelLarge?.copyWith(color: lateColor(context), fontWeight: FontWeight.w800),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                t == null
                    ? S.heading(stationLabel(arrival.headsign))
                    : '${S.heading(stationLabel(arrival.headsign))} · ${t.model}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Delay colour: readable red in both themes.
Color lateColor(BuildContext context) => Theme.of(context).colorScheme.error;

/// A newer APK is published: download it, or close the notice until the next launch.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.release, required this.onClose});
  final AppRelease release;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Material(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            children: [
              Icon(Icons.system_update, size: 20, color: scheme.onSecondaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  S.updateAvailable('${release.version} (${release.build})'),
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
              TextButton(
                onPressed: () => launchUrl(Uri.parse(release.url), mode: LaunchMode.externalApplication),
                child: Text(S.download),
              ),
              IconButton(
                tooltip: S.close,
                icon: Icon(Icons.close, size: 20, color: scheme.onSecondaryContainer),
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// HSL's current metro disruption notices: the first one's headline, tap for all.
class AlertBanner extends StatelessWidget {
  const AlertBanner({super.key, required this.alerts});
  final List<ServiceAlert> alerts;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Material(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => showAlerts(context, alerts),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 20, color: scheme.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    alerts.first.header,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onErrorContainer),
                  ),
                ),
                if (alerts.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(S.moreAlerts(alerts.length - 1), style: TextStyle(color: scheme.onErrorContainer)),
                  ),
                Icon(Icons.chevron_right, color: scheme.onErrorContainer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void showAlerts(BuildContext context, List<ServiceAlert> alerts) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.95,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(S.alertsTitle, style: Theme.of(context).textTheme.titleLarge),
          for (final a in alerts) ...[
            const Divider(height: 24),
            Text(a.header, style: Theme.of(context).textTheme.titleMedium),
            if (a.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(a.description)),
            if (a.url case final url?)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text(S.readMore),
                  onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(S.close)),
          ),
        ],
      ),
    ),
  );
}

void openDetail(BuildContext context, Train t, Api api, Stream<Snapshot> stream) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => TrainDetail(initial: t, api: api, stream: stream),
    ),
  );
}

// ---------------------------------------------------------------- line view

class LineView extends StatefulWidget {
  const LineView({
    super.key,
    required this.snapshot,
    required this.api,
    required this.stream,
    this.query = '',
    this.nearest,
    this.westTo,
    this.eastTo,
    this.onDestination,
    this.timetable,
    this.taken = const {},
  });

  /// Today's timetable: for the station arrivals opened by tapping a station,
  /// and the next departure from each line end.
  final DayTimetable? timetable;

  /// Timetable trips a train has already left on (see [DepartureWatch]).
  final Set<String> taken;
  final Snapshot snapshot;
  final Api api;
  final Stream<Snapshot> stream;

  /// Shift search: when set, only matching trains are drawn and the view scrolls to the best match.
  final String query;

  /// The station nearest to the user, marked on the line. Null when location is off.
  final String? nearest;

  /// Destination chosen from each lane header (null = all), and how to change it.
  final String? westTo, eastTo;
  final void Function(bool west, String? to)? onDestination;

  @override
  State<LineView> createState() => _LineViewState();
}

class _LineViewState extends State<LineView> {
  final focusKey = GlobalKey();

  /// The query the view last scrolled for, so it scrolls once per search, not on every live update.
  String scrolledFor = '';

  final nearestKey = GlobalKey();

  /// Scroll to the nearest station when it first becomes known, and again
  /// each time the app comes back to the foreground.
  String? shownNearest;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) setState(() => shownNearest = null);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _scrollTo(GlobalKey key) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final ctx = key.currentContext;
    if (ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(ctx, alignment: 0.3, duration: const Duration(milliseconds: 300));
    }
  });

  @override
  Widget build(BuildContext context) {
    final api = widget.api, stream = widget.stream, query = widget.query;
    final nearest = widget.nearest;
    if (nearest == null) {
      shownNearest = null;
    } else if (query.isEmpty && shownNearest == null) {
      shownNearest = nearest;
      _scrollTo(nearestKey);
    }
    final westOptions = destinationsFor(widget.snapshot.trains, west: true);
    final eastOptions = destinationsFor(widget.snapshot.trains, west: false);
    final westTo = widget.westTo, eastTo = widget.eastTo;
    final matches = searchShift(widget.snapshot.trains, query).where((t) {
      final to = t.westbound ? westTo : eastTo;
      return to == null || t.headsign == to;
    }).toList();
    final focusId = query.isEmpty || matches.isEmpty ? null : matches.first.id;
    if (query.isEmpty) scrolledFor = '';
    if (focusId != null && scrolledFor != query) {
      scrolledFor = query;
      _scrollTo(focusKey);
    }
    Key? chipKey(Train t) => t.id == focusId ? focusKey : null;

    final byStation = <String, List<Train>>{};
    final byGap = <String, List<Train>>{};
    // The next departure from each line end, from the timetable, until a live
    // train takes that trip. Lane filters apply as to live trains.
    final departures = nextDepartures(
      widget.snapshot.trains,
      widget.timetable,
      now: DateTime.now(),
      taken: widget.taken,
    );
    final unknown = <Train>[];
    for (final t in matches) {
      final p = t.position;
      if (p == null) {
        unknown.add(t);
      } else if (p.atStation != null) {
        byStation.putIfAbsent(p.atStation!, () => []).add(t);
      } else {
        byGap.putIfAbsent(p.gapKey!, () => []).add(t);
      }
    }

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(title, style: Theme.of(context).textTheme.labelLarge),
    );

    Widget station(String name, {bool first = false, bool last = false, bool compact = false}) => StationRow(
      compact: compact,
      key: name == nearest ? nearestKey : null,
      name: name,
      isNearest: name == nearest,
      trains: byStation[name] ?? const [],
      departures: [
        for (final d in departures[name] ?? const <ScheduledTrip>[])
          if ((d.westbound ? westTo : eastTo) case final to when to == null || to == d.headsign) d,
      ],
      first: first,
      last: last,
      onTap: (t) => openDetail(context, t, api, stream),
      chipKey: chipKey,
      onStationTap: () => showArrivals(
        context,
        station: name,
        westTo: widget.westTo,
        eastTo: widget.eastTo,
        timetable: widget.timetable,
        api: api,
        stream: stream,
        initial: widget.snapshot,
      ),
    );

    // Trains between two adjacent stations, drawn on the line between their rows.
    // Every gap has its row even when empty, so a train moving from a station
    // into a gap (or back) does not shift the rows below it.
    List<Widget> gap(String a, String b, {bool compact = false}) => [
      GapRow(
        compact: compact,
        trains: byGap[gapKeyFor(a, b)] ?? const [],
        onTap: (t) => openDetail(context, t, api, stream),
        chipKey: chipKey,
      ),
    ];

    // The lane header stays pinned at the top; everything below it scrolls.
    return Column(
      children: [
        if (lineHeader.value)
          LaneHeader(
            westTo: westTo,
            eastTo: eastTo,
            westOptions: westOptions,
            eastOptions: eastOptions,
            onChanged: widget.onDestination,
          ),
        // A plain scroll view builds every row, so the matched chip can be scrolled to.
        Expanded(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (query.isNotEmpty && matches.isEmpty) ShiftNotFound(query: query),
                if (lineHeader.value) const Legend(),
                for (var i = 0; i < trunkStations.length; i++) ...[
                  station(trunkStations[i], first: i == 0),
                  if (i + 1 < trunkStations.length) ...gap(trunkStations[i], trunkStations[i + 1]),
                ],
                // The two branches run side by side, each on half the width.
                const BranchFork(),
                for (var i = 0; i < math.max(vuosaariBranch.length, mellunmakiBranch.length); i++) ...[
                  BranchPair([
                    for (final b in branchOrder)
                      if (i < b.length) ...gap(i == 0 ? trunkStations.last : b[i - 1], b[i], compact: true) else null,
                  ]),
                  BranchPair([
                    for (final b in branchOrder)
                      if (i < b.length) station(b[i], last: i == b.length - 1, compact: true) else null,
                  ]),
                ],
                if (unknown.isNotEmpty) ...[
                  section(S.positionUnknownSection),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final t in unknown)
                          TrainChip(key: chipKey(t), train: t, onTap: () => openDetail(context, t, api, stream)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class Legend extends StatelessWidget {
  const Legend({super.key});

  @override
  Widget build(BuildContext context) {
    // The model colours are in the lane header's corner (ModelColorKey).
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Text(S.legendHint, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

/// Where the line splits after Itäkeskus: the rail forks into the two branches,
/// each with its destination.
class BranchFork extends StatelessWidget {
  const BranchFork({super.key});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    return CustomPaint(
      painter: const _ForkPainter(),
      child: Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: Row(
          children: [
            for (final title in const [S.towardsMellunmaki, S.towardsVuosaari])
              Expanded(
                child: Center(
                  child: Container(
                    color: Theme.of(context).colorScheme.surface,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(title, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ForkPainter extends CustomPainter {
  const _ForkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = metroOrange
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final trunk = size.width / 2;
    final path = Path()
      ..moveTo(trunk, 0)
      ..lineTo(trunk, 8);
    for (final side in const [-1, 1]) {
      final x = trunk + side * size.width / 4;
      path
        ..moveTo(trunk, 8)
        ..lineTo(x - side * 8, 8)
        ..quadraticBezierTo(x, 8, x, 16)
        ..lineTo(x, size.height);
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(_ForkPainter oldDelegate) => false;
}

/// One row of each branch next to each other, equally high.
class BranchPair extends StatelessWidget {
  const BranchPair(this.cells, {super.key});
  final List<Widget?> cells;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final c in cells) Expanded(child: c ?? const SizedBox.shrink())],
    ),
  );
}

class StationRow extends StatelessWidget {
  const StationRow({
    super.key,
    required this.name,
    required this.trains,
    required this.onTap,
    this.first = false,
    this.last = false,
    this.chipKey,
    this.isNearest = false,
    this.onStationTap,
    this.departures = const [],
    this.compact = false,
  });

  /// Half-width row for the side-by-side branches: the name goes above the lanes.
  final bool compact;

  /// Timetable trips leaving from this station that no live train reports yet.
  final List<ScheduledTrip> departures;

  /// Tapping the station's name: shows the trains arriving there.
  final VoidCallback? onStationTap;
  final String name;

  /// The station nearest to the user.
  final bool isNearest;
  final List<Train> trains;
  final void Function(Train) onTap;
  final Key? Function(Train)? chipKey;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final lanes = Lanes.of(trains, onTap, chipKey: chipKey, departures: departures, compact: compact, atStation: true);
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: compactNameHeight, child: _marker(context)),
          LineRow(lanes: lanes, width: compactRailWidth, centre: last ? const SizedBox.shrink() : const Rail()),
        ],
      );
    }
    return LineRow(lanes: lanes, width: lineCentreWidth, centre: _marker(context));
  }

  /// The station's name on the line, in a frame of the line's colour.
  Widget _marker(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // With a train here the frame is filled and linked to the train's chip.
    // A "?" departure is not a train yet, so it does neither.
    final occupied = trains.isNotEmpty;
    final color = isNearest ? scheme.primary : null;
    final textColor = occupied ? onMetroOrange : color;
    bool here(bool west) => trains.any((t) => t.westbound == west);
    return InkWell(
      onTap: onStationTap,
      child: Tooltip(
        message: S.stationArrivals(name),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: Column(
                children: [
                  Expanded(child: first ? const SizedBox.shrink() : const Rail()),
                  Expanded(child: last ? const SizedBox.shrink() : const Rail()),
                ],
              ),
            ),
            Positioned.fill(
              child: Row(
                children: [
                  for (final west in laneOrder)
                    Expanded(
                      child: !here(west)
                          ? const SizedBox.shrink()
                          : compact
                          // Down to the chip under the name.
                          ? Align(
                              alignment: west == laneOrder.first ? Alignment.bottomRight : Alignment.bottomLeft,
                              child: Container(
                                width: dockWidth,
                                height: compactNameHeight / 2,
                                margin: const EdgeInsets.symmetric(horizontal: compactDockOffset),
                                color: metroOrange,
                              ),
                            )
                          // Across to the chip beside the name.
                          : Center(
                              child: Container(height: dockWidth, color: metroOrange),
                            ),
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: occupied ? metroOrange : scheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: color ?? metroOrange, width: 2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isNearest) Icon(Icons.person_pin_circle, size: 16, color: textColor),
                  Flexible(
                    child: Text(
                      stationLabel(name),
                      textAlign: TextAlign.center,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isNearest || occupied ? FontWeight.bold : null,
                        color: textColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A piece of the line itself.
class Rail extends StatelessWidget {
  const Rail({super.key});

  @override
  Widget build(BuildContext context) => Center(child: Container(width: 4, color: metroOrange));
}

/// A row of the line view: the line in the middle, a direction's lane on each side.
class LineRow extends StatelessWidget {
  const LineRow({super.key, required this.lanes, required this.width, required this.centre});
  final List<Widget> lanes;
  final double width;
  final Widget centre;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: lineRowHeight),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          lanes.first,
          SizedBox(width: width, child: centre),
          lanes.last,
        ],
      ),
    ),
  );
}

/// The middle of the line view: the line with the station names on it.
const lineCentreWidth = 116.0;

/// The link between a station and a train standing at it, and on the branches
/// how far from the line it runs down.
const dockWidth = 4.0;
const compactDockOffset = 17.0;
const compactDockHeight = 8.0;

/// Text on the line's orange.
const onMetroOrange = Color(0xFF1C1B1F);

/// The branches after Itäkeskus, from left to right.
const branchOrder = [mellunmakiBranch, vuosaariBranch];

/// The rail and the station name line in the half-width branch columns.
const compactRailWidth = 14.0;
const compactNameHeight = 32.0;

/// Height of every station and gap row on the line view: one train chip fits.
/// All rows keep it whether or not a train is in them, so the line does not
/// jump as trains move. A row grows only for two trains of one direction.
const lineRowHeight = 60.0;

/// The direction lanes from left to right: eastbound first, then westbound.
/// Every two-column view (line, next trains, arrivals) uses this order.
const laneOrder = [false, true];

/// Splits trains into an eastbound and a westbound column.
abstract final class Lanes {
  static List<Widget> of(
    List<Train> trains,
    void Function(Train) onTap, {
    Key? Function(Train)? chipKey,
    List<ScheduledTrip> departures = const [],
    bool compact = false,
    bool atStation = false,
  }) => [
    for (final west in laneOrder)
      Expanded(
        child: LaneCell(
          west: west,
          compact: compact,
          docked: atStation && trains.any((t) => t.westbound == west),
          // Trains sit next to the line in the middle.
          alignment: west == laneOrder.first ? Alignment.centerRight : Alignment.centerLeft,
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final t in trains.where((t) => t.westbound == west))
                TrainChip(key: chipKey?.call(t), train: t, onTap: () => onTap(t), compact: compact),
              for (final d in departures.where((d) => d.westbound == west)) DepartureChip(trip: d, compact: compact),
            ],
          ),
        ),
      ),
  ];
}

/// One direction's column, with a faint tint so the two directions read as separate tracks.
class LaneCell extends StatelessWidget {
  const LaneCell({
    super.key,
    required this.west,
    required this.child,
    this.compact = false,
    this.docked = false,
    this.alignment = Alignment.centerLeft,
  });
  final bool compact;

  /// A train stands at this row's station: its chip is linked to the station.
  final bool docked;
  final Alignment alignment;
  final bool west;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final left = west == laneOrder.first;
    final side = compact ? 2.0 : 4.0;
    // Beside the name the chip touches the link; under it the link runs down to the chip.
    final padding = !docked
        ? EdgeInsets.symmetric(horizontal: side, vertical: 4)
        : compact
        ? EdgeInsets.fromLTRB(side, compactDockHeight, side, 2)
        : EdgeInsets.fromLTRB(left ? side : 0, 4, left ? 0 : side, 4);
    final cell = Container(
      color: west ? scheme.surfaceContainerLow : scheme.surfaceContainerHigh,
      padding: padding,
      alignment: docked && compact ? (left ? Alignment.topRight : Alignment.topLeft) : alignment,
      child: child,
    );
    if (!docked || !compact) return cell;
    const offset = compactDockOffset - compactRailWidth / 2;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        cell,
        Positioned(
          top: 0,
          left: left ? null : offset,
          right: left ? offset : null,
          child: Container(width: dockWidth, height: compactDockHeight, color: metroOrange),
        ),
      ],
    );
  }
}

/// Destinations to offer for one direction: the line ends first, then any
/// other destination a live train shows (for example a short turn).
List<String> destinationsFor(List<Train> trains, {required bool west}) {
  final ends = west ? const ['Kivenlahti', 'Tapiola'] : const ['Vuosaari', 'Mellunmäki'];
  final others = {
    for (final t in trains)
      if (t.westbound == west && t.headsign.isNotEmpty && !ends.contains(t.headsign)) t.headsign,
  }.toList()..sort();
  return [...ends, ...others];
}

/// Direction title ("Itään" / "Länteen") that opens a choice of destination:
/// over the lanes of the line view and the columns of the arrivals list.
class DestinationMenu extends StatelessWidget {
  const DestinationMenu({super.key, required this.west, this.to, this.options = const [], this.onChanged});
  final bool west;

  /// The chosen destination, null for all.
  final String? to;
  final List<String> options;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final to = this.to;
    return PopupMenuButton<String>(
      tooltip: S.chooseDestination,
      enabled: onChanged != null,
      onSelected: (v) => onChanged?.call(v.isEmpty ? null : v),
      itemBuilder: (context) => [
        CheckedPopupMenuItem(value: '', checked: to == null, child: const Text(S.filterAll)),
        for (final o in options) CheckedPopupMenuItem(value: o, checked: to == o, child: Text(o)),
      ],
      child: Row(
        children: [
          DirectionIcon(west: west, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(west ? S.westbound : S.eastbound, style: text.labelLarge),
                    Icon(Icons.arrow_drop_down, size: 20, color: to == null ? scheme.onSurfaceVariant : scheme.primary),
                  ],
                ),
                to == null
                    ? Text(west ? S.westboundEnds : S.eastboundEnds, style: text.bodySmall)
                    : Text(
                        S.onlyTo(to),
                        style: text.bodySmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Pinned header over the two lanes. Tapping a lane's header picks which
/// destination that lane shows.
class LaneHeader extends StatelessWidget {
  const LaneHeader({
    super.key,
    this.westTo,
    this.eastTo,
    this.westOptions = const [],
    this.eastOptions = const [],
    this.onChanged,
  });
  final String? westTo, eastTo;
  final List<String> westOptions, eastOptions;
  final void Function(bool west, String? to)? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget head(bool west) => Expanded(
      child: LaneCell(
        west: west,
        child: DestinationMenu(
          west: west,
          to: west ? westTo : eastTo,
          options: west ? westOptions : eastOptions,
          onChanged: onChanged == null ? null : (to) => onChanged!(west, to),
        ),
      ),
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head(laneOrder.first),
          const SizedBox(width: lineCentreWidth, child: ModelColorKey()),
          head(laneOrder.last),
        ],
      ),
    );
  }
}

/// Up arrow for westbound (towards Kivenlahti / Tapiola), down for eastbound.
class DirectionIcon extends StatelessWidget {
  const DirectionIcon({super.key, required this.west, this.size = 16});
  final bool west;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(size * 0.12),
      decoration: BoxDecoration(color: scheme.inverseSurface, shape: BoxShape.circle),
      child: Icon(
        west ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
        size: size * 0.76,
        color: scheme.onInverseSurface,
      ),
    );
  }
}

class GapRow extends StatelessWidget {
  const GapRow({super.key, required this.trains, required this.onTap, this.chipKey, this.compact = false});

  /// Half-width row for the side-by-side branches.
  final bool compact;
  final List<Train> trains;
  final void Function(Train) onTap;
  final Key? Function(Train)? chipKey;

  @override
  Widget build(BuildContext context) {
    return LineRow(
      lanes: Lanes.of(trains, onTap, chipKey: chipKey, compact: compact),
      width: compact ? compactRailWidth : lineCentreWidth,
      centre: const Rail(),
    );
  }
}

/// The next departure from a line end, from the timetable, before any live
/// train has taken the trip: a "?" pill (the train and its model are not known
/// yet), the line, the time to departure and the destination.
class DepartureChip extends StatelessWidget {
  const DepartureChip({super.key, required this.trip, this.compact = false});

  /// Narrow chip: the time takes the place of the destination.
  final bool compact;
  final ScheduledTrip trip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secs = trip.departs.difference(DateTime.now()).inSeconds;
    const small = TextStyle(fontSize: 11, fontWeight: FontWeight.w600);
    return Tooltip(
      message: S.unknownDeparture,
      child: Container(
        key: ValueKey('departure-${trip.key}'),
        padding: const EdgeInsets.fromLTRB(3, 3, 6, 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.outline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: scheme.outline),
                  ),
                  child: Text('?', style: small.copyWith(color: scheme.onSurfaceVariant)),
                ),
                const SizedBox(width: 4),
                Text(trip.route, style: small),
                if (!compact) ...[
                  const SizedBox(width: 5),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        S.departsIn(secs < 0 ? 0 : secs),
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 1, top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DirectionIcon(west: trip.westbound, size: 14),
                  const SizedBox(width: 4),
                  Flexible(
                    child: compact
                        ? FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              secs < 5 ? S.departsNow : S.eta(secs),
                              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                            ),
                          )
                        : Text(
                            stationLabel(trip.headsign),
                            style: small.copyWith(color: scheme.onSurfaceVariant),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The shift number (vuoronumero) on a pill in the train model's colour.
class ShiftBadge extends StatelessWidget {
  const ShiftBadge({super.key, required this.train, this.fontSize = 12});
  final Train train;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      padding: EdgeInsets.symmetric(horizontal: fontSize * 0.6, vertical: fontSize * 0.15),
      decoration: BoxDecoration(
        color: modelColor(train.model),
        borderRadius: BorderRadius.circular(fontSize),
        border: Border.all(color: modelColor(train.model)),
      ),
      child: Text(
        train.shortLabel,
        style: TextStyle(color: modelTextColor(train.model), fontSize: fontSize, fontWeight: FontWeight.w600),
      ),
    );
    if (modelDotCount(train.model) == 0) return pill;
    // The dots sit centred on the pill's bottom edge, half outside it.
    final dot = fontSize * 0.5;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: dot / 2),
          child: pill,
        ),
        ModelPips(model: train.model, size: dot),
      ],
    );
  }
}

/// How many dots mark a model on its pill: one for M100, two for M200, three
/// for M300, so the model reads without relying on colour alone.
int modelDotCount(String model) => switch (model) {
  'M100' => 1,
  'M200' => 2,
  'M300' => 3,
  _ => 0,
};

/// Fill and ring of the model dots: the same for every model and theme, so
/// they read on any pill colour.
const pipFill = Colors.white;
const pipRing = Color(0xFF1C1B1F);

/// The model's dots: white with a dark ring.
class ModelPips extends StatelessWidget {
  const ModelPips({super.key, required this.model, this.size = 6});
  final String model;
  final double size;

  @override
  Widget build(BuildContext context) {
    final n = modelDotCount(model);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < n; i++)
          Container(
            width: size,
            height: size,
            margin: EdgeInsets.only(left: i == 0 ? 0 : size * 0.3),
            decoration: BoxDecoration(
              color: pipFill,
              shape: BoxShape.circle,
              border: Border.all(color: pipRing, width: size * 0.18),
            ),
          ),
      ],
    );
  }
}

/// List header: where the train is now and the next station it is heading to.
String locationAndNext(Train t) {
  final p = t.position;
  if (p == null) return S.unknown;
  final here = stationLabel(p.atStation ?? p.from!);
  return p.to == null ? here : S.betweenStations(here, stationLabel(p.to!));
}

String locationText(Train t) {
  final p = t.position;
  if (p == null) return S.unknown;
  return p.atStation != null ? S.atStation(p.atStation!) : S.betweenStations(p.from!, p.to!);
}

class TrainChip extends StatelessWidget {
  const TrainChip({super.key, required this.train, required this.onTap, this.compact = false});

  /// Narrow chip for the side-by-side branches: the time to the next station
  /// takes the place of the destination, which the branch and line tell.
  final bool compact;
  final Train train;
  final VoidCallback onTap;

  /// In a narrow chip a full line (a late train) shrinks rather than overflows.
  Widget _fit(Widget line) =>
      compact ? FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: line) : line;

  @override
  Widget build(BuildContext context) {
    final c = modelColor(train.model);
    final secs = train.secondsToNext(DateTime.now());
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(3, 3, 6, 3),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: modelColor(train.model)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top: shift, line and time to the next station.
            _fit(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ShiftBadge(train: train, fontSize: 11),
                  const SizedBox(width: 4),
                  Text(train.route, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                  if (train.lateMinutes case final m?) ...[
                    const SizedBox(width: 4),
                    Text(
                      S.lateShort(m),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: lateColor(context)),
                    ),
                  ],
                  if (secs != null && !compact) ...[
                    const SizedBox(width: 5),
                    // Shrinks a little rather than overflowing a narrow lane.
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          S.eta(secs),
                          style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Bottom: direction arrow and destination, so the chip reads without the lane header.
            // Unit numbers are left to the detail screen.
            Padding(
              padding: const EdgeInsets.only(left: 1, top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DirectionIcon(west: train.westbound, size: 14),
                  const SizedBox(width: 4),
                  Flexible(
                    child: _fit(
                      compact && secs != null
                          ? Text(
                              S.eta(secs),
                              style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            )
                          : Text(
                              stationLabel(train.headsign),
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- list

class TrainList extends StatefulWidget {
  const TrainList({super.key, required this.snapshot, required this.api, required this.stream, this.query = ''});
  final Snapshot snapshot;
  final Api api;
  final Stream<Snapshot> stream;
  final String query;

  @override
  State<TrainList> createState() => _TrainListState();
}

class _TrainListState extends State<TrainList> {
  String? model;

  @override
  Widget build(BuildContext context) {
    final byModel = widget.snapshot.trains.where((t) => model == null || t.model == model).toList();
    final query = widget.query;
    final trains = searchShift(byModel, query);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Wrap(
            spacing: 8,
            children: [
              for (final m in [null, 'M100', 'M200', 'M300'])
                ChoiceChip(
                  label: Text(m ?? S.filterAll),
                  selected: model == m,
                  onSelected: (_) => setState(() => model = m),
                ),
            ],
          ),
        ),
        if (trains.isEmpty && query.isNotEmpty) ShiftNotFound(query: query),
        Expanded(
          child: ListView.separated(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            // The last row is the version line.
            itemCount: trains.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              if (i == trains.length) return VersionLine(backend: widget.snapshot.backend);
              final t = trains[i];
              return ListTile(
                leading: SizedBox(
                  width: 56,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ShiftBadge(train: t, fontSize: 15),
                  ),
                ),
                title: Text(locationAndNext(t)),
                subtitle: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '${t.model} ${S.heading(stationLabel(t.headsign))}'),
                      if (t.lateMinutes case final m?)
                        TextSpan(
                          text: ' · ${S.late(m)}',
                          style: TextStyle(color: lateColor(context), fontWeight: FontWeight.w700),
                        ),
                    ],
                  ),
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    DirectionIcon(west: t.westbound, size: 22),
                    if (t.secondsToNext(DateTime.now()) case final secs?)
                      Padding(padding: const EdgeInsets.only(top: 2), child: Text(S.eta(secs))),
                  ],
                ),
                onTap: () => openDetail(context, t, widget.api, widget.stream),
              );
            },
          ),
        ),
      ],
    );
  }
}

String ago(DateTime t) {
  final s = DateTime.now().toUtc().difference(t.toUtc()).inSeconds;
  return s < 60 ? S.secondsShort(s < 0 ? 0 : s) : S.minutesShort(s ~/ 60);
}

// ---------------------------------------------------------------- detail

class TrainDetail extends StatelessWidget {
  const TrainDetail({super.key, required this.initial, required this.api, required this.stream});
  final Train initial;
  final Api api;
  final Stream<Snapshot> stream;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Snapshot>(
      stream: stream,
      builder: (context, snap) {
        final live = snap.data?.trains.where((t) => t.id == initial.id).firstOrNull;
        final t = live ?? initial;
        final text = Theme.of(context).textTheme;
        Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(k, style: TextStyle(color: Theme.of(context).hintColor)),
              ),
              Text(v),
            ],
          ),
        );
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                ShiftBadge(train: t, fontSize: 18),
                const SizedBox(width: 12),
                Text(t.shift != null ? S.shiftTitle(t.shift!) : S.trainTitle(t.id)),
              ],
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.unitsLabel, style: text.headlineMedium),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          Chip(
                            avatar: ModelDot(model: t.model, radius: 6),
                            label: Text(t.model),
                          ),
                          Chip(label: Text(t.route)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (live == null) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text(S.notInFeed)),
              row(S.shiftNumber, t.shift?.toString() ?? S.shiftNotReported),
              row(S.direction, '${t.westbound ? S.westbound : S.eastbound} · ${t.headsign}'),
              row(S.location, locationText(t)),
              row(S.nextStationLabel, t.position?.nextStation ?? S.unknown),
              row(S.schedule, switch ((t.delay, t.lateMinutes)) {
                (_, final m?) => S.late(m),
                (final int _, null) => S.onSchedule,
                _ => '–',
              }),
              row(S.etaLabel, switch (t.secondsToNext(DateTime.now())) {
                final s? => S.eta(s),
                null => '–',
              }),
              row(S.speed, t.speed == null ? '–' : S.kmh((t.speed! * 3.6).round())),
              row(S.tripStart, t.start),
              row(S.lastSeen, t.lastSeen == null ? '–' : S.ago(ago(t.lastSeen!))),
            ],
          ),
        );
      },
    );
  }
}

/// A small dot in a model's colour.
class ModelDot extends StatelessWidget {
  const ModelDot({super.key, required this.model, required this.radius});
  final String model;
  final double radius;

  // Listens itself: a dot inside a const widget (the colour key) is not
  // rebuilt by the app-wide rebuild when a colour changes.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: modelColors,
    builder: (context, _) => Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        color: modelColor(model),
        shape: BoxShape.circle,
        border: Border.all(color: modelColor(model)),
      ),
    ),
  );
}

/// App and backend version, small and grey at the bottom of the train list.
class VersionLine extends StatelessWidget {
  const VersionLine({super.key, required this.backend});
  final String? backend;

  @override
  Widget build(BuildContext context) {
    final app = appBuild.isEmpty ? S.devBuild : '$appVersion ($appBuild)';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Text(
        S.versionInfo(app, backend),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline),
      ),
    );
  }
}

/// M100, M200 and M300 from top to bottom, each with its colour. Tapping a
/// row opens the colour choice for that model.
class ModelColorKey extends StatelessWidget {
  const ModelColorKey({super.key});

  // Listens itself: it is const inside the lane header, so the app-wide
  // rebuild does not reach it when the one-colour setting changes.
  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: modelColors, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium;
    // One colour for all: the key shows each model's dots instead, and there
    // are no colours to change.
    if (modelColors.uniform) {
      // Tapping the key changes the one colour all trains share.
      return Tooltip(
        message: S.changeAllTrainsColor,
        child: InkWell(
          key: const ValueKey('colorKey-all'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => showModelColor(context, ModelColors.all),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in ModelColors.models)
                  Padding(
                    key: ValueKey('dotKey-$m'),
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(width: 30, child: ModelPips(model: m, size: 8)),
                        const SizedBox(width: 6),
                        Text(m, style: style),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final m in ModelColors.models)
            Tooltip(
              message: S.changeColor(m),
              child: InkWell(
                key: ValueKey('colorKey-$m'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => showModelColor(context, m),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ModelDot(model: m, radius: 8),
                      const SizedBox(width: 8),
                      Text(m, style: style),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom sheet: the colour choices for one train model, and a reset button.
void showModelColor(BuildContext context, String model) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => ListenableBuilder(
      listenable: modelColors,
      builder: (context, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ModelDot(model: model, radius: 10),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      model == ModelColors.all ? S.allTrainsColorTitle : S.modelColorTitle(model),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, c) in ModelColors.choices.indexed)
                    ColorSwatchButton(
                      key: ValueKey('$model-$i'),
                      color: c,
                      name: S.colorNames[i],
                      selected: modelColors.of(model) == c,
                      onTap: () => modelColors.set(model, c),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text(S.customColor, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(S.customColorHint, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              HsvColorPicker(
                key: ValueKey('picker-$model'),
                color: modelColors.of(model),
                onChanged: (c) => modelColors.set(model, c),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: modelColors.isDefaultFor(model) ? null : () => modelColors.resetModel(model),
                  child: Text(S.resetColor),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A large free colour picker: a saturation and brightness square over a hue
/// bar. It keeps its own hue, so dragging to grey or black and back does not
/// lose the hue the user picked.
class HsvColorPicker extends StatefulWidget {
  const HsvColorPicker({super.key, required this.color, required this.onChanged});
  final Color color;
  final ValueChanged<Color> onChanged;

  @override
  State<HsvColorPicker> createState() => _HsvColorPickerState();
}

class _HsvColorPickerState extends State<HsvColorPicker> {
  late HSVColor hsv = HSVColor.fromColor(widget.color);

  @override
  void didUpdateWidget(HsvColorPicker old) {
    super.didUpdateWidget(old);
    // A swatch or reset changed the colour from outside: follow it.
    if (widget.color != hsv.toColor()) hsv = HSVColor.fromColor(widget.color);
  }

  void update(HSVColor next) {
    setState(() => hsv = next);
    widget.onChanged(next.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final ring = Theme.of(context).colorScheme.outlineVariant;
    Widget thumb(double size, Color fill) => IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 3)],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        const squareHeight = 200.0, barHeight = 32.0, thumbSize = 26.0;
        void square(Offset p) {
          update(hsv.withSaturation((p.dx / w).clamp(0.0, 1.0)).withValue(1 - (p.dy / squareHeight).clamp(0.0, 1.0)));
        }

        void bar(Offset p) => update(hsv.withHue((p.dx / w).clamp(0.0, 1.0) * 360));
        final pure = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
        return Column(
          children: [
            Semantics(
              label: S.shadeLabel,
              child: _TouchArea(
                key: const ValueKey('picker-square'),
                onTouch: square,
                child: SizedBox(
                  height: squareHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: ring),
                            gradient: LinearGradient(colors: [Colors.white, pure]),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            gradient: const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: hsv.saturation * w - thumbSize / 2,
                        top: (1 - hsv.value) * squareHeight - thumbSize / 2,
                        child: thumb(thumbSize, hsv.toColor()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Semantics(
              label: S.hueLabel,
              child: _TouchArea(
                key: const ValueKey('picker-hue'),
                onTouch: bar,
                child: SizedBox(
                  height: barHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(barHeight / 2),
                            border: Border.all(color: ring),
                            gradient: LinearGradient(
                              colors: [
                                for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: hsv.hue / 360 * w - thumbSize / 2,
                        top: (barHeight - thumbSize) / 2,
                        child: thumb(thumbSize, pure),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Reports every touch position at once, and claims the touch on contact so
/// dragging inside it never scrolls the sheet around it.
class _TouchArea extends StatelessWidget {
  const _TouchArea({super.key, required this.onTouch, required this.child});
  final ValueChanged<Offset> onTouch;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Opaque, so the rounded corners count as inside too.
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => onTouch(e.localPosition),
      onPointerMove: (e) => onTouch(e.localPosition),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
        },
        child: child,
      ),
    );
  }
}

/// One colour choice: a filled circle, ticked when selected.
class ColorSwatchButton extends StatelessWidget {
  const ColorSwatchButton({
    super.key,
    required this.color,
    required this.name,
    required this.selected,
    required this.onTap,
  });
  final Color color;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onColor = ThemeData.estimateBrightnessForColor(color) == Brightness.light ? Colors.black : Colors.white;
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: selected,
        label: name,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? Theme.of(context).colorScheme.onSurface
                    : Theme.of(context).colorScheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
            ),
            child: selected ? Icon(Icons.check, color: onColor, size: 22) : null,
          ),
        ),
      ),
    );
  }
}

/// The settings tab: theme, model colours, own location, the next-trains bar,
/// and the app version. Every choice is saved on the phone.
class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    required this.theme,
    required this.location,
    required this.nextTrains,
    this.backend,
    this.release,
  });
  final ThemeController theme;
  final UserLocation location;
  final SavedFlag nextTrains;
  final String? backend;

  /// A newer published version, if there is one.
  final AppRelease? release;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(title, style: text.titleSmall?.copyWith(color: scheme.primary)),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([theme, location, nextTrains, modelColors, stationNames, lineHeader]),
      builder: (context, _) => ListView(
        children: [
          heading(S.settingsLook),
          for (final (mode, label, icon) in const [
            (ThemeMode.system, S.themeAuto, Icons.brightness_auto),
            (ThemeMode.light, S.themeLightShort, Icons.light_mode_outlined),
            (ThemeMode.dark, S.themeDarkShort, Icons.dark_mode_outlined),
          ])
            ListTile(
              key: ValueKey('settingsTheme-${mode.name}'),
              leading: Icon(icon),
              title: Text(label),
              trailing: theme.value == mode ? Icon(Icons.check, color: scheme.primary) : null,
              selected: theme.value == mode,
              onTap: () => theme.set(mode),
            ),
          heading(S.settingsColors),
          SwitchListTile(
            key: const ValueKey('settingsUniformColor'),
            title: const Text(S.uniformColor),
            subtitle: const Text(S.uniformColorHint),
            value: modelColors.uniform,
            onChanged: (v) => modelColors.uniform = v,
          ),
          // While every train has the same colour, only that colour can be changed.
          if (modelColors.uniform)
            ListTile(
              key: const ValueKey('settingsColor-all'),
              leading: ModelDot(model: ModelColors.all, radius: 12),
              title: const Text(S.allTrains),
              subtitle: Text(modelColors.nameOf(ModelColors.all)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showModelColor(context, ModelColors.all),
            ),
          if (!modelColors.uniform) ...[
            for (final m in ModelColors.models)
              ListTile(
                key: ValueKey('settingsColor-$m'),
                leading: ModelDot(model: m, radius: 12),
                title: Text(m),
                subtitle: Text(modelColors.nameOf(m)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showModelColor(context, m),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TextButton(
                  onPressed: modelColors.isDefault ? null : modelColors.reset,
                  child: const Text(S.resetColors),
                ),
              ),
            ),
          ],
          heading(S.settingsLineView),
          SwitchListTile(
            key: const ValueKey('settingsLineHeader'),
            title: const Text(S.showLineHeader),
            subtitle: const Text(S.showLineHeaderHint),
            value: lineHeader.value,
            onChanged: (_) => lineHeader.toggle(),
          ),
          heading(S.settingsStations),
          SwitchListTile(
            key: const ValueKey('settingsShortNames'),
            title: const Text(S.shortStationNames),
            subtitle: const Text(S.shortStationNamesHint),
            value: stationNames.short,
            onChanged: (v) => stationNames.short = v,
          ),
          heading(S.location),
          SwitchListTile(
            key: const ValueKey('settingsLocation'),
            title: const Text(S.showLocation),
            subtitle: const Text(S.locationPrivacy),
            value: location.enabled,
            onChanged: (_) => location.toggle(),
          ),
          SwitchListTile(
            key: const ValueKey('settingsNextTrains'),
            title: const Text(S.showNextTrains),
            subtitle: const Text(S.nextTrainsHint),
            value: nextTrains.value,
            onChanged: location.enabled ? (_) => nextTrains.toggle() : null,
          ),
          heading(S.settingsAbout),
          if (release case final r?)
            ListTile(
              leading: const Icon(Icons.system_update),
              title: Text(S.updateAvailable('${r.version} (${r.build})')),
              trailing: FilledButton.tonal(
                onPressed: () => launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication),
                child: const Text(S.download),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text(S.appTitle),
            subtitle: Text(S.versionInfo(appBuild.isEmpty ? S.devBuild : '$appVersion ($appBuild)', backend)),
          ),
          ListTile(
            key: const ValueKey('settingsCheckUpdates'),
            leading: const Icon(Icons.open_in_new),
            title: const Text(S.checkUpdates),
            subtitle: const Text(S.checkUpdatesHint),
            onTap: () => launchUrl(Uri.parse(releasesUrl), mode: LaunchMode.externalApplication),
          ),
          const ListTile(
            leading: Icon(Icons.dataset_outlined),
            title: Text(S.dataSource),
            subtitle: Text(S.dataSourceDetail),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
