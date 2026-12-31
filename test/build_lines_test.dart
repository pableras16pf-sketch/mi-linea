import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/build_lines.dart' show needsRevision;

void main() {
  test('regenerar: avisa si los datos cambian sin subir la revisión', () {
    final old = File('assets/lines/PI2.json').readAsStringSync();
    String edit(void Function(Map<String, dynamic>) f) {
      final j = jsonDecode(old) as Map<String, dynamic>;
      f(j);
      return jsonEncode(j);
    }

    void change(Map<String, dynamic> j) => (j['trips'][0]['times'] as List)[0] += 60;
    expect(needsRevision(old, edit((j) => j['meta']['generatedAt'] = 'otra')), isFalse);
    expect(needsRevision(old, edit(change)), isTrue);
    expect(needsRevision(old, edit((j) {
      change(j);
      j['meta']['revision'] += 1;
    })), isFalse);
    expect(needsRevision(old, edit((j) {
      change(j);
      j['meta']['feedVersion'] = '20270110';
    })), isFalse);
  });
}
