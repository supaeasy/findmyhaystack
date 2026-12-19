import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macless_haystack/accessory/accessory_model.dart';
import 'package:macless_haystack/accessory/accessory_registry.dart';
import 'package:macless_haystack/findMy/models.dart';
import 'package:macless_haystack/main.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Storage extends TestFlutterSecureStoragePlatform {
  Storage(super.data);
  bool broken = false;

  @override
  Future<String?> read({required String key, required Map<String, String> options}) {
    if (broken) throw PlatformException(code: 'Exception encountered');
    return super.read(key: key, options: options);
  }
}

Accessory googleTag(String id, String google) => Accessory(
    id: id,
    name: google,
    hashedPublicKey: '',
    datePublished: DateTime(1970),
    additionalKeys: [],
    hashesWithTS: {},
    lastBatteryStatus: null,
    locationHistory: [],
    googleId: google);

void main() {
  late Map<String, String> data;
  late Storage storage;
  late AccessoryRegistry registry;

  void store(List<Accessory> tags) {
    data = {accessoryStorageKey: jsonEncode(tags)};
    FlutterSecureStoragePlatform.instance = storage = Storage(data);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Settings.init();
    registry = AccessoryRegistry();
  });

  test('an unreadable list is not replaced by an empty one', () async {
    store([googleTag('1', 'keys')]);
    final before = data[accessoryStorageKey];
    storage.broken = true;
    await registry.loadAccessories();
    await registry.loadLocationReports(registry.accessories);
    registry.addAccessory(googleTag('2', 'bike'));
    await pumpEventQueue();
    expect(registry.loadError, isNotNull);
    expect(data, {accessoryStorageKey: before});

    storage.broken = false;
    await registry.loadAccessories();
    expect(registry.loadError, isNull);
    expect(registry.accessories.single.name, 'keys');
  });

  testWidgets('the app says so and can start over', (tester) async {
    store([googleTag('1', 'keys')]);
    storage.broken = true;
    await tester.runAsync(registry.loadAccessories);
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: registry, child: const MaterialApp(home: StorageErrorPage())));
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Start over'));
    await tester.pumpAndSettle();
    expect(data, isNotEmpty);
    storage.broken = false;
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(data, isEmpty);
    expect(registry.loadError, isNull);
  });

  test('tags that share an id are separated', () async {
    store([googleTag('0', 'a'), googleTag('0', 'b'), googleTag('5', 'c')]);
    data[historyStorageKey] = jsonEncode({
      '0': [{'lat': 1.0, 'lon': 1.0, 'start': '2026-01-01T00:00:00', 'end': '2026-01-01T00:00:00'}]
    });
    await registry.loadAccessories();
    expect(registry.accessories.map((a) => a.id), ['google-a', 'google-b', '5']);
    expect(registry.accessories.every((a) => a.locationHistory.isEmpty), isTrue);

    registry.googleReportsFetcher = (ids, days) async => {
          for (final (i, id) in ids.indexed)
            id: [FindMyLocationReport.withHash(i + 1.0, 2, DateTime.now(), 'report-of-tag-$id')..network = 'google']
        };
    await registry.loadLocationReports(registry.accessories);
    await pumpEventQueue();
    final restarted = AccessoryRegistry();
    await restarted.loadAccessories();
    expect(restarted.accessories.map((a) => a.locationHistory.single.location.latitude), [1, 2, 3]);
  });

  test('a damaged report does not stop the refresh', () async {
    store([]);
    final tag = googleTag('1', 'a');
    registry.googleReportsFetcher = (ids, days) async => {
          'a': [
            FindMyLocationReport.decrypted({'payload': base64Encode(List.filled(88, 1)), 'statusCode': 0}, base64Encode(List.filled(28, 7)), 'x'),
            FindMyLocationReport.withHash(3, 4, DateTime.now(), 'good-report-1')..network = 'google',
          ]
        };
    await registry.loadLocationReports([tag]);
    expect(tag.lastLocation?.latitude, 3);
  });
}
