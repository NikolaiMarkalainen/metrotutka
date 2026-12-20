import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'models.dart';
import 'stations.g.dart';

void main() => runApp(const MetrotutkaApp());

const metroOrange = Color(0xFFFF6319);

Color modelColor(String model) => switch (model) {
      'M100' => const Color(0xFF878787),
      'M200' => const Color(0xFF1D9E75),
      'M300' => const Color(0xFF7F77DD),
      _ => Colors.black54,
    };

class MetrotutkaApp extends StatelessWidget {
  const MetrotutkaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Metrotutka',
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
            title: const Text('Metrotutka'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(child: Text(data == null ? 'Connecting…' : '${data.trains.length} trains')),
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
              NavigationDestination(icon: Icon(Icons.linear_scale), label: 'Line'),
              NavigationDestination(icon: Icon(Icons.list), label: 'Trains'),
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
    final unknown = <Train>[];
    for (final t in snapshot.trains) {
      final s = t.nextStation;
      (s == null ? unknown : byStation.putIfAbsent(s, () => [])).add(t);
    }

    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(title, style: Theme.of(context).textTheme.labelLarge),
        );

    Widget station(String name, {bool first = false, bool last = false}) =>
        StationRow(name: name, trains: byStation[name] ?? const [], first: first, last: last,
            onTap: (t) => openDetail(context, t, api, stream));

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const Legend(),
        for (var i = 0; i < trunkStations.length; i++)
          station(trunkStations[i], first: i == 0),
        section('M1 → Vuosaari'),
        for (var i = 0; i < vuosaariBranch.length; i++)
          station(vuosaariBranch[i], last: i == vuosaariBranch.length - 1),
        section('M2 → Mellunmäki'),
        for (var i = 0; i < mellunmakiBranch.length; i++)
          station(mellunmakiBranch[i], last: i == mellunmakiBranch.length - 1),
        if (unknown.isNotEmpty) ...[
          section('Next stop not reported'),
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
        Text('Trains shown at their next station · ↑ west ↓ east',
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c),
        ),
        child: Text('${train.westbound ? '↑' : '↓'} ${train.shortLabel} · ${train.id}',
            style: const TextStyle(fontSize: 12)),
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
              label: Text(m ?? 'All'),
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
              leading: CircleAvatar(backgroundColor: modelColor(t.model), radius: 8),
              title: Text('${t.shortLabel} · ${t.unitsLabel}'),
              subtitle: Text('${t.model} · ${t.route} → ${t.headsign}'
                  '${t.nextStation != null ? ' · next ${t.nextStation}' : ''}'),
              trailing: Text(t.lastSeen == null ? '' : ago(t.lastSeen!)),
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
  return s < 60 ? '${s < 0 ? 0 : s} s' : '${s ~/ 60} min';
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
          appBar: AppBar(title: Text(t.shift != null ? 'Shift ${t.shift}' : 'Train ${t.id}')),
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
                child: Text('This train is no longer in the live feed.'),
              ),
            row('Shift', t.shift?.toString() ?? 'not mapped'),
            row('HFP line field', t.line?.toString() ?? 'not reported yet'),
            row('Direction', t.headsign),
            row('Next station', t.nextStation ?? 'unknown'),
            row('Speed', t.speed == null ? '–' : '${(t.speed! * 3.6).round()} km/h'),
            row('Trip start', t.start),
            row('Day type', t.dayType),
            row('Last seen', t.lastSeen == null ? '–' : '${ago(t.lastSeen!)} ago'),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.edit),
              label: const Text('Tag shift number'),
              onPressed: t.line == null
                  ? null
                  : () => showDialog<void>(context: context, builder: (_) => TagShiftDialog(train: t, api: api)),
            ),
            if (t.line == null)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Tagging is available once the feed has reported this train\'s line number.'),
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
      setState(() => error = 'Enter a shift number');
      return;
    }
    setState(() => saving = true);
    try {
      await widget.api.tagShift(dayType: widget.train.dayType, line: widget.train.line!, shift: shift);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      setState(() {
        saving = false;
        error = 'Couldn\'t save. Check the backend is running.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.train;
    return AlertDialog(
      title: Text('Shift for ${t.id}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Maps line ${t.line} on ${t.dayType} days to this shift number.'),
        const SizedBox(height: 12),
        TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'Shift number', errorText: error),
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => save(),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: saving ? null : save, child: const Text('Save')),
      ],
    );
  }
}
