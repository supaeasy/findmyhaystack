import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:macless_haystack/findMy/decrypt_reports.dart';
import 'package:macless_haystack/findMy/models.dart';

// Encrypted with Python (cryptography) the way an iPhone does it
const key = 'pdJOMtK6UYfP/uxQN4QiFnvPsWxmA7buF2zHZw==';
const payload = 'LLQXgAIEUaxgmI8puDuJqEnk4hN6WYr/yQIzUHHpZgyQ6ZBgsGtYtERbT7Dt3eUHpuRnF3YhJQLvoxoTVEhVlDslljGf6rZ1q5oOdJk59P5KwSR95DBugw==';

void main() {
  Future<FindMyLocationReport> decrypt(Uint8List data) =>
      DecryptReports.decryptReport(FindMyReport(data, 'id', 0), base64Decode(key));

  test('decrypts a report, also in the format with one more byte', () async {
    final data = base64Decode(payload);
    for (final variant in [data, Uint8List.fromList([...data.take(4), 0, ...data.skip(4)])]) {
      final report = await decrypt(variant);
      expect((report.latitude, report.longitude, report.accuracy), (47.3456, 8.7123, 42));
    }
  });

  test('refuses a changed report', () async {
    final data = base64Decode(payload);
    data[63] ^= 1; // the latitude
    await expectLater(decrypt(data), throwsA(anything));
  });
}
