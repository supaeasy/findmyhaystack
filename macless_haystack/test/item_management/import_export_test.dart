import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macless_haystack/accessory/accessory_model.dart';
import 'package:macless_haystack/accessory/accessory_registry.dart';
import 'package:macless_haystack/findMy/find_my_controller.dart';
import 'package:macless_haystack/item_management/item_export.dart';
import 'package:macless_haystack/item_management/item_file_import.dart';
import 'package:provider/provider.dart';

Accessory tag(String name, {String apple = '', String? google}) => Accessory(
    id: apple.isNotEmpty ? apple : 'google-$google',
    name: name,
    hashedPublicKey: apple,
    datePublished: DateTime(1970),
    color: const Color(0xFFFF8000),
    additionalKeys: [],
    hashesWithTS: {},
    lastBatteryStatus: null,
    locationHistory: [],
    googleId: google);

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<AccessoryRegistry> import(WidgetTester tester, String json) async {
    final registry = AccessoryRegistry();
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: registry,
        child: MaterialApp(
            home: Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () => Navigator.push(context,
                            MaterialPageRoute(builder: (_) => ItemFileImport(bytes: utf8.encode(json)))),
                        child: const Text('open')))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Import'));
      await Future.delayed(const Duration(milliseconds: 500)); // the keys are calculated
    });
    await tester.pumpAndSettle();
    return registry;
  }

  testWidgets('exported tags come back the same, also without an Apple key', (tester) async {
    late List<String> keys;
    late String json;
    await tester.runAsync(() async {
      keys = [for (var i = 0; i < 2; i++) (await FindMyController.generateKeyPair()).hashedPublicKey];
      json = await ItemExportMenu.encodeAccessories(
          [tag('A', apple: keys[0]), tag('B', apple: keys[1], google: 'g1'), tag('C', google: 'g2')]);
    });
    expect({for (final t in jsonDecode(json)) t['id']}, hasLength(3));

    final registry = await import(tester, json);
    expect([for (final a in registry.accessories) (a.id, a.name, a.googleId)],
        [(keys[0], 'A', null), (keys[1], 'B', 'g1'), ('google-g2', 'C', 'g2')]);
    expect(registry.accessories.map((a) => a.color.toARGB32()).toSet(), {0xFFFF8000});
    expect(find.text('Successfully imported 3 accessories.'), findsOneWidget);
  });

  testWidgets('a damaged key is named and does not stop the others', (tester) async {
    final registry = await import(tester, jsonEncode([
      for (final (name, key) in [('Broken', 'this is not a key!'), ('Good', base64Encode(List.filled(28, 7)))])
        {'id': 0, 'colorComponents': [0, 1, 0, 1], 'name': name, 'privateKey': key, 'icon': '', 'isActive': true}
    ]));
    expect(registry.accessories.single.name, 'Good');
    expect(find.textContaining('The key is damaged: Broken'), findsOneWidget);
  });
}
