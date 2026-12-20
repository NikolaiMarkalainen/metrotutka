import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'models.dart';

/// Backend base URL. Override at build time:
///   flutter run --dart-define=BACKEND_URL=http://192.168.1.10:8080
/// The default reaches the host machine from the Android emulator.
const backendUrl = String.fromEnvironment('BACKEND_URL', defaultValue: 'http://10.0.2.2:8080');

class Api {
  Api({String baseUrl = backendUrl}) : base = Uri.parse(baseUrl);
  final Uri base;

  /// Today's metro timetable, for scheduled arrivals. Null if unreachable.
  Future<DayTimetable?> timetable() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(base.replace(path: '/timetable'));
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
        final channel = WebSocketChannel.connect(wsUri);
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
