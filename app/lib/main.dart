import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'models.dart';
import 'position.dart';
import 'stations.g.dart';
import 'strings.dart';

void main() => runApp(const MetrotutkaApp());

const metroOrange = Color(0xFFFF6319);

/// Model colours: clearly different hues, none close to the orange line colour.
Color modelColor(String model) => switch (model) {
      'M100' => const Color(0xFF1E5BD8), // blue
      'M200' => const Color(0xFF13A538), // green
      'M300' => const Color(0xFFB0179E), // magenta
      _ => Colors.black54,
    };

class MetrotutkaApp extends StatelessWidget {
  const MetrotutkaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: S.appTitle,
      // Finnish only: see "Language: Finnish only" in docs/CONCEPT.md.
      locale: const Locale('fi', 'FI'),
      supportedLocales: const [Locale('fi', 'FI')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(colorSchemeSeed: metroOrange, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: metroOrange, brightness: Brightness.dark, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final api = Api();
  late final Stream<Snapshot> stream = api.live().asBroadcastStream();
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Snapshot>(
      stream: stream,
      builder: (context, snap) {
        final data = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: const Text(S.appTitle),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(child: Text(data == null ? S.connecting : S.trainCount(data.trains.length))),
              ),
            ],
          ),
          body: data == null
              ? const Center(child: CircularProgressIndicator())
              : tab == 0
                  ? LineView(snapshot: data, api: api, stream: stream)
                  : TrainList(snapshot: data, api: api, stream: stream),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.linear_scale), label: S.tabLine),
              NavigationDestination(icon: Icon(Icons.list), label: S.tabTrains),
            ],
          ),
        );
      },
    );
  }
}

void openDetail(BuildContext context, Train t, Api api, Stream<Snapshot> stream) {
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => TrainDetail(initial: t, api: api, stream: stream),
  ));
}

// ---------------------------------------------------------------- line view

class LineView extends StatelessWidget {
  const LineView({super.key, required this.snapshot, required this.api, required this.stream});
  final Snapshot snapshot;
  final Api api;
  final Stream<Snapshot> stream;

  @override
  Widget build(BuildContext context) {
    final byStation = <String, List<Train>>{};
    final byGap = <String, List<Train>>{};
    final unknown = <Train>[];
    for (final t in snapshot.trains) {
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

    Widget station(String name, {bool first = false, bool last = false}) =>
        StationRow(name: name, trains: byStation[name] ?? const [], first: first, last: last,
            onTap: (t) => openDetail(context, t, api, stream));

    // Trains between two adjacent stations, drawn on the line between their rows.
    List<Widget> gap(String a, String b) {
      final trains = byGap[gapKeyFor(a, b)];
      if (trains == null) return const [];
      return [GapRow(trains: trains, onTap: (t) => openDetail(context, t, api, stream))];
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const Legend(),
        for (var i = 0; i < trunkStations.length; i++) ...[
          station(trunkStations[i], first: i == 0),
          if (i + 1 < trunkStations.length) ...gap(trunkStations[i], trunkStations[i + 1]),
        ],
        for (final (title, branch) in [(S.towardsVuosaari, vuosaariBranch), (S.towardsMellunmaki, mellunmakiBranch)]) ...[
          section(title),
          for (var i = 0; i < branch.length; i++) ...[
            ...gap(i == 0 ? trunkStations.last : branch[i - 1], branch[i]),
            station(branch[i], last: i == branch.length - 1),
          ],
        ],
        if (unknown.isNotEmpty) ...[
          section(S.positionUnknownSection),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final t in unknown) TrainChip(train: t, onTap: () => openDetail(context, t, api, stream)),
            ]),
          ),
        ],
      ],
    );
  }
}

class Legend extends StatelessWidget {
  const Legend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(String m) => Row(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(radius: 5, backgroundColor: modelColor(m)),
          const SizedBox(width: 4),
          Text(m, style: Theme.of(context).textTheme.bodySmall),
        ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Wrap(spacing: 14, children: [
        item('M100'),
        item('M200'),
        item('M300'),
        Text(S.legendHint,
            style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}

class StationRow extends StatelessWidget {
  const StationRow({super.key, required this.name, required this.trains, required this.onTap, this.first = false, this.last = false});
  final String name;
  final List<Train> trains;
  final void Function(Train) onTap;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 40,
          child: Stack(alignment: Alignment.center, children: [
            Positioned(
              top: first ? 20 : 0,
              bottom: last ? 20 : 0,
              child: Container(width: 4, color: metroOrange),
            ),
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: metroOrange, width: 3),
              ),
            ),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              SizedBox(width: 130, child: Text(name)),
              Expanded(
                child: Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final t in trains) TrainChip(train: t, onTap: () => onTap(t)),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class GapRow extends StatelessWidget {
  const GapRow({super.key, required this.trains, required this.onTap});
  final List<Train> trains;
  final void Function(Train) onTap;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 40, child: Center(child: Container(width: 4, color: metroOrange))),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 0, 4),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              for (final t in trains) TrainChip(train: t, onTap: () => onTap(t)),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The shift label (or raw line value) on a pill in the train model's colour.
class ShiftBadge extends StatelessWidget {
  const ShiftBadge({super.key, required this.train, this.fontSize = 12});
  final Train train;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: fontSize * 0.6, vertical: fontSize * 0.15),
      decoration: BoxDecoration(color: modelColor(train.model), borderRadius: BorderRadius.circular(fontSize)),
      child: Text(train.shortLabel,
          style: TextStyle(color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.w600)),
    );
  }
}

/// List header: where the train is now and the next station it is heading to.
String locationAndNext(Train t) {
  final p = t.position;
  if (p == null) return S.unknown;
  final here = p.atStation ?? p.from!;
  return p.to == null ? here : S.betweenStations(here, p.to!);
}

String locationText(Train t) {
  final p = t.position;
  if (p == null) return S.unknown;
  return p.atStation != null ? S.atStation(p.atStation!) : S.betweenStations(p.from!, p.to!);
}

class TrainChip extends StatelessWidget {
  const TrainChip({super.key, required this.train, required this.onTap});
  final Train train;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = modelColor(train.model);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 3, 8, 3),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(train.westbound ? '↑' : '↓', style: const TextStyle(fontSize: 12)),
          const SizedBox(width: 4),
          ShiftBadge(train: train, fontSize: 11),
          const SizedBox(width: 4),
          Text(train.id, style: const TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- list

class TrainList extends StatefulWidget {
  const TrainList({super.key, required this.snapshot, required this.api, required this.stream});
  final Snapshot snapshot;
  final Api api;
  final Stream<Snapshot> stream;

  @override
  State<TrainList> createState() => _TrainListState();
}

class _TrainListState extends State<TrainList> {
  String? model;

  @override
  Widget build(BuildContext context) {
    final trains = widget.snapshot.trains.where((t) => model == null || t.model == model).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(spacing: 8, children: [
          for (final m in [null, 'M100', 'M200', 'M300'])
            ChoiceChip(
              label: Text(m ?? S.filterAll),
              selected: model == m,
              onSelected: (_) => setState(() => model = m),
            ),
        ]),
      ),
      Expanded(
        child: ListView.separated(
          itemCount: trains.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final t = trains[i];
            return ListTile(
              leading: SizedBox(width: 56, child: Align(alignment: Alignment.centerLeft, child: ShiftBadge(train: t, fontSize: 15))),
              title: Text(locationAndNext(t)),
              subtitle: Text('${t.model} ${S.heading(t.headsign)}'),
              onTap: () => openDetail(context, t, widget.api, widget.stream),
            );
          },
        ),
      ),
    ]);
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
              child: Row(children: [
                Expanded(child: Text(k, style: TextStyle(color: Theme.of(context).hintColor))),
                Text(v),
              ]),
            );
        return Scaffold(
          appBar: AppBar(
            title: Row(children: [
              ShiftBadge(train: t, fontSize: 18),
              const SizedBox(width: 12),
              Text(t.shift != null ? S.shiftTitle(t.shift!) : S.trainTitle(t.id)),
            ]),
          ),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.unitsLabel, style: text.headlineMedium),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, children: [
                    Chip(
                      avatar: CircleAvatar(backgroundColor: modelColor(t.model), radius: 6),
                      label: Text(t.model),
                    ),
                    Chip(label: Text(t.route)),
                  ]),
                ]),
              ),
            ),
            if (live == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(S.notInFeed),
              ),
            row(S.shift, t.shift?.toString() ?? S.shiftNotMapped),
            row(S.lineField, t.line?.toString() ?? S.lineNotReported),
            row(S.direction, t.headsign),
            row(S.location, locationText(t)),
            row(S.nextStationLabel, t.position?.nextStation ?? S.unknown),
            row(S.speed, t.speed == null ? '–' : S.kmh((t.speed! * 3.6).round())),
            row(S.tripStart, t.start),
            row(S.dayType, t.dayType),
            row(S.lastSeen, t.lastSeen == null ? '–' : S.ago(ago(t.lastSeen!))),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.edit),
              label: const Text(S.tagShift),
              onPressed: t.line == null
                  ? null
                  : () => showDialog<void>(context: context, builder: (_) => TagShiftDialog(train: t, api: api)),
            ),
            if (t.line == null)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(S.tagNeedsLine),
              ),
          ]),
        );
      },
    );
  }
}

class TagShiftDialog extends StatefulWidget {
  const TagShiftDialog({super.key, required this.train, required this.api});
  final Train train;
  final Api api;

  @override
  State<TagShiftDialog> createState() => _TagShiftDialogState();
}

class _TagShiftDialogState extends State<TagShiftDialog> {
  final controller = TextEditingController();
  String? error;
  bool saving = false;

  Future<void> save() async {
    final shift = int.tryParse(controller.text.trim());
    if (shift == null || shift <= 0) {
      setState(() => error = S.enterShiftNumber);
      return;
    }
    setState(() => saving = true);
    try {
      await widget.api.tagShift(dayType: widget.train.dayType, line: widget.train.line!, shift: shift);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      setState(() {
        saving = false;
        error = S.saveFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.train;
    return AlertDialog(
      title: Text(S.tagDialogTitle(t.id)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(S.tagDialogBody(t.line!, t.dayType)),
        const SizedBox(height: 12),
        TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: S.shiftNumber, errorText: error),
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => save(),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(S.cancel)),
        FilledButton(onPressed: saving ? null : save, child: const Text(S.save)),
      ],
    );
  }
}
