import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:web_socket_channel/io.dart';

import 'models.dart';

/// Backend base URL. Override at build time:
///   flutter run --dart-define=BACKEND_URL=http://192.168.1.10:8080
/// The default reaches the host machine from the Android emulator.
const backendUrl = String.fromEnvironment('BACKEND_URL', defaultValue: 'http://10.0.2.2:8080');

/// App key the backend checks (its APP_KEY). Built in at build time, never
/// written in the code or committed:
///   flutter build apk --dart-define-from-file=config.local.json
/// Empty for a local backend without a key.
const appKey = String.fromEnvironment('APP_KEY');

/// App version and build number, set at build time (tools/build_apk.sh and the
/// GitHub build). Empty in development runs.
const appVersion = String.fromEnvironment('APP_VERSION');

/// The newest release on GitHub, where the APK can be downloaded by hand.
const releasesUrl = 'https://github.com/NikolaiMarkalainen/metrotutka/releases/latest';
const appBuild = String.fromEnvironment('APP_BUILD');

Map<String, String> get _keyHeaders => appKey.isEmpty ? const {} : {'x-app-key': appKey};

class Api {
  Api({String baseUrl = backendUrl}) : base = Uri.parse(baseUrl);
  final Uri base;

  /// Today's metro timetable, for scheduled arrivals. Null if unreachable.
  Future<DayTimetable?> timetable() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(base.replace(path: '/timetable'));
      _keyHeaders.forEach(req.headers.set);
      final res = await req.close();
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join();
      return DayTimetable.fromJson(jsonDecode(body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Live snapshots from the backend, reconnecting forever on errors.
  Stream<Snapshot> live() async* {
    final wsUri = base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '/live');
    while (true) {
      try {
        final channel = IOWebSocketChannel.connect(wsUri, headers: _keyHeaders);
        await channel.ready;
        await for (final msg in channel.stream) {
          yield Snapshot.fromJson(jsonDecode(msg as String) as Map<String, dynamic>);
        }
      } catch (_) {
        // Fall through to retry.
      }
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }
}
