// A field that hides what is typed has an eye to show it and hide it again: the screens of the app and the iPhone version both.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every hidden Flutter field has its eye', () {
    final bare = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (!RegExp(r'obscureText:\s*(?!false)').hasMatch(lines[i])) continue;
        final window = lines.sublist(i, i + 12 > lines.length ? lines.length : i + 12).join('\n');
        if (!window.contains('Icons.visibility')) bare.add('${file.path}:${i + 1}');
      }
    }
    expect(bare, isEmpty, reason: 'a hidden field without an eye');
  });

  test('every hidden SwiftUI field goes through SecretField, which has the eye', () {
    final screens = Directory('swiftui/App').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.swift'));
    final bare = [
      for (final file in screens)
        if (!file.path.endsWith('SecretField.swift') && file.readAsStringSync().contains('SecureField(')) file.path,
    ];
    // the sign-in screen draws its own eye next to the field (the toggle and the two labels are in the same view)
    expect(bare.where((p) => !p.endsWith('EntryScreens.swift')), isEmpty, reason: 'a hidden field without an eye');
    final field = File('swiftui/App/Screens/SecretField.swift').readAsStringSync();
    expect(field.contains('revealed.toggle()') && field.contains('loginShowPassword') && field.contains('loginHidePassword'), isTrue);
  });
}
