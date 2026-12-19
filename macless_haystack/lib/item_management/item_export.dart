import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:macless_haystack/accessory/accessory_dto.dart';
import 'package:macless_haystack/accessory/accessory_model.dart';
import 'package:macless_haystack/accessory/accessory_registry.dart';
import 'package:share_plus/share_plus.dart';

import 'package:universal_html/html.dart' as html;

import 'package:flutter/foundation.dart' show kIsWeb;

class ItemExportMenu extends StatelessWidget {
  /// The accessory to export from
  final Accessory accessory;

  /// Displays a bottom sheet with export options.
  ///
  /// The accessory can be exported to a JSON file or the
  /// key parameters can be exported separately.
  const ItemExportMenu({
    super.key,
    required this.accessory,
  });

  /// Shows the export options for the [accessory].
  void showKeyExportSheet(BuildContext context, Accessory accessory) {
    showModalBottomSheet(
        context: context,
        builder: (BuildContext context) {
          return SafeArea(
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              children: [
                ListTile(
                  trailing: IconButton(
                    onPressed: () {
                      _showKeyExplanationAlert(context);
                    },
                    icon: const Icon(Icons.info),
                  ),
                ),
                ListTile(
                  title: const Text('Export All Accessories (JSON)'),
                  onTap: () async {
                    var accessories =
                        Provider.of<AccessoryRegistry>(context, listen: false)
                            .accessories;
                    await _exportAccessoriesAsJSON(accessories);
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
                ListTile(
                  title: const Text('Export Accessory (JSON)'),
                  onTap: () async {
                    await _exportAccessoriesAsJSON([accessory]);
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
                if (accessory.hasApple)
                  ListTile(
                  title: const Text('Export Hashed Advertisement Key (Base64)'),
                  onTap: () async {
                    var advertisementKey =
                        await accessory.getHashedAdvertisementKey();
                    Share.share(advertisementKey);
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
                if (accessory.hasApple)
                  ListTile(
                  title: const Text('Export Advertisement Key (Base64)'),
                  onTap: () async {
                    var advertisementKey =
                        await accessory.getAdvertisementKey();
                    Share.share(advertisementKey);
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
                if (accessory.hasApple)
                  ListTile(
                  title: const Text('Export Private Key (Base64)'),
                  onTap: () async {
                    var privateKey = await accessory.getPrivateKey();
                    Share.share(privateKey);
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
              ],
            ),
          );
        });
  }

  /// The content of the export file, see [AccessoryDTO].
  @visibleForTesting
  static Future<String> encodeAccessories(List<Accessory> accessories) async {
    // Convert accessories to export format
    List<AccessoryDTO> exportAccessories = [];
    for (Accessory accessory in accessories) {
      String privateKey =
          accessory.hasApple ? await accessory.getPrivateKey() : '';

      List<String> additionalPrivateKeys = accessory.hasApple
          ? await accessory.getAdditionalPrivateKeys()
          : <String>[];

      exportAccessories.add(AccessoryDTO(
          id: int.tryParse(accessory.id) ?? accessory.id.hashCode,
          colorComponents: [
            accessory.color.r,
            accessory.color.g,
            accessory.color.b,
            accessory.color.a,
          ],
          name: accessory.name,
          privateKey: privateKey,
          icon: accessory.rawIcon,
          isActive: accessory.isActive,
          additionalKeys: additionalPrivateKeys,
          googleId: accessory.googleId,
          googleName: accessory.googleName));
    }
    JsonEncoder encoder = const JsonEncoder.withIndent('  '); // format output
    return encoder.convert(exportAccessories);
  }

  /// Export the serialized [accessories] as a JSON file.
  ///
  /// The OpenHaystack export format is used for interoperability with
  /// the desktop app.
  Future<void> _exportAccessoriesAsJSON(List<Accessory> accessories) async {
    const filename = 'accessories.json';
    final encodedAccessories = await encodeAccessories(accessories);

    if (kIsWeb) {
      final blob =
          html.Blob([encodedAccessories], 'application/json', 'native');
      final url = html.Url.createObjectUrlFromBlob(blob);

      html.AnchorElement(href: url)
        ..setAttribute('download', filename)
        ..click();

      html.Url.revokeObjectUrl(url);
    } else {
      // Create temporary directory to store export file
      Directory tempDir = await getTemporaryDirectory();
      String path = tempDir.path;

      // Create file and write accessories as json

      File file = File('$path/$filename');

      await file.writeAsString(encodedAccessories);
      // Share export file over os share dialog

      Share.shareXFiles(
        [XFile(file.path)],
        subject: filename,
      );
    }
  }

  /// Show an explanation how the different key types are used.
  Future<void> _showKeyExplanationAlert(BuildContext context) async {
    return showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Key Overview'),
          content: const SingleChildScrollView(
            child: ListBody(
              children: <Widget>[
                Text('Private Key:',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text('Secret key used for location report decryption.'),
                Text('Advertisement Key:',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text('Shortened public key sent out over Bluetooth.'),
                Text('Hashed Advertisement Key:',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text('Used to retrieve location reports from the server'),
                Text('Accessory:',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text('A file containing all information about the accessory.'),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('Close'),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () {
        showKeyExportSheet(context, accessory);
      },
      icon: const Icon(Icons.open_in_new),
    );
  }
}
