import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app is Finnish only, and all UI text lives in lib/strings.dart.
/// This guards against inline string literals creeping into widgets.
void main() {
  test('widgets use strings.dart instead of inline UI text', () {
    final inlineText = RegExp(r"""(Text|label:|labelText:|title:|errorText:)\s*\(?\s*'[A-Za-zÅÄÖåäö]""");
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('strings.dart') || f.path.endsWith('.g.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (inlineText.hasMatch(lines[i])) offenders.add('${f.path}:${i + 1}: ${lines[i].trim()}');
      }
    }
    expect(offenders, isEmpty, reason: 'Move UI text to lib/strings.dart (in Finnish).');
  });
}
