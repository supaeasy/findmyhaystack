import 'dart:collection';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logger/logger.dart';
import 'package:macless_haystack/accessory/accessory_model.dart';
import 'package:latlong2/latlong.dart';
import 'package:macless_haystack/findMy/find_my_controller.dart';
import 'package:macless_haystack/findMy/models.dart';
import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:macless_haystack/preferences/user_preferences_model.dart';
import 'package:macless_haystack/google/google_find_hub.dart';

const accessoryStorageKey = 'ACCESSORIES';
const historyStorageKey = 'HISTORY';

class AccessoryRegistry extends ChangeNotifier {
  FlutterSecureStorage _storage = secureStorage;
  List<Accessory> _accessories = [];
  bool loading = false;
  bool initialLoadFinished = false;

  /// Why the accessories could not be read. Nothing is stored then: the empty
  /// list would replace them.
  Object? loadError;

  /// Problems of the last refresh that did not stop it (e.g. one network failed).
  List<String> lastWarnings = [];

  /// Fetches the Apple Find My reports of one accessory. Replaceable in tests.
  @visibleForTesting
  Future<List<FindMyLocationReport>> Function(Accessory accessory)
      appleReportsFetcher = _fetchAppleReports;

  /// Fetches the Google Find Hub reports of the given trackers for the last
  /// [days] days. Replaceable in tests.
  @visibleForTesting
  Future<Map<String, List<FindMyLocationReport>>> Function(
      List<String> ids, int days) googleReportsFetcher = GoogleFindHub.reports;

  var logger = Logger(
    printer: PrettyPrinter(methodCount: 0),
  );

  /// Creates the accessory registry.
  ///
  /// This is used to manage the accessories of the user.
  AccessoryRegistry() : super();

  /// A list of the user's accessories.
  UnmodifiableListView<Accessory> get accessories =>
      UnmodifiableListView(_accessories);

  /// Loads the user's accessories from persistent storage.
  Future<void> loadAccessories() async {
    loading = true;
    loadError = null;
    try {
      final serialized = await _storage.read(key: accessoryStorageKey);
      final accessoryJson = serialized == null ? [] : json.decode(serialized) as List;
      _accessories = [for (final val in accessoryJson) Accessory.fromJson(val)];
      await clearInvalidAccessories(_accessories);
      final separated = _separateIds();
      await loadHistory();
      if (separated) await _storeAccessories();
    } catch (e) {
      logger.e('The accessories could not be read', error: e);
      loadError = e;
      _accessories = [];
    }
    loading = false;

    notifyListeners();
  }

  /// Deletes everything, for a storage that stays unreadable (e.g. copied from another phone).
  Future<void> startOver() async {
    await const FlutterSecureStorage().deleteAll(); // with the default options it also deletes what it cannot read
    await loadAccessories();
  }

  /// Files exported before version 1.4.2 gave every tag the id 0, so the imported tags shared one
  /// history. It belongs to none of them for sure: forget it and load the reports again.
  bool _separateIds() {
    final count = <String, int>{};
    for (final a in _accessories) {
      count[a.id] = (count[a.id] ?? 0) + 1;
    }
    final shared = _accessories.where((a) => count[a.id]! > 1).toList();
    for (final a in shared) {
      a.id = a.ownId;
      a.hashesWithTS.clear();
    }
    return shared.isNotEmpty;
  }

  set setStorage(FlutterSecureStorage s) {
    _storage = s;
  }

  Future<void> loadHistory() async {
    String? history = await _storage.read(key: historyStorageKey);
    if (history != null) {
      Map<String, dynamic> jsonDecoded = jsonDecode(history);
      for (var item in _accessories) {
        var currElement = jsonDecoded[item.id];
        if (currElement != null) {
          item.addLocationHistory(currElement);
        }
      }
    }
  }

  /// Fetches new location reports and matches them to their accessory.
  Future<int> loadLocationReports(
      Iterable<Accessory> currentAccessories) async {
    List<Future<List<FindMyLocationReport>>> runningLocationRequests = [];
    final warnings = <String>[];

    // Google Find Hub: one request for all linked trackers, runs in parallel to Apple
    final googleIds = currentAccessories
        .where((a) => a.hasGoogle)
        .map((a) => a.googleId!)
        .toList();
    final days = Settings.getValue<int>(numberOfDaysToFetch,
        defaultValue: defaultDaysToFetch)!;
    final Future<Map<String, List<FindMyLocationReport>>> googleRequest =
        googleIds.isEmpty
            ? Future.value(<String, List<FindMyLocationReport>>{})
            : googleReportsFetcher(googleIds, days).catchError((Object e) {
                logger.e('Google Find Hub request failed', error: e);
                warnings.add('Google Find Hub: $e');
                return <String, List<FindMyLocationReport>>{};
              });

    // request location updates for all accessories simultaneously
    for (var i = 0; i < currentAccessories.length; i++) {
      var accessory = currentAccessories.elementAt(i);
      if (!accessory.hasApple) {
        runningLocationRequests.add(Future.value(<FindMyLocationReport>[]));
        continue;
      }

      var locationRequest =
          appleReportsFetcher(accessory).catchError((Object e) {
        logger.e('Apple Find My request failed', error: e);
        if (!warnings.any((w) => w.startsWith('Apple'))) {
          warnings.add('Apple Find My: $e');
        }
        return <FindMyLocationReport>[];
      });
      runningLocationRequests.add(locationRequest);
    }

    var appleReports = await Future.wait(runningLocationRequests);
    var googleReports = await googleRequest;
    lastWarnings = warnings;
    var reportsForAccessories = <List<FindMyLocationReport>>[];
    for (var i = 0; i < currentAccessories.length; i++) {
      var accessory = currentAccessories.elementAt(i);
      reportsForAccessories.add([
        if (accessory.hasGoogle) ...?googleReports[accessory.googleId],
        ...appleReports[i],
      ]);
    }
    final total = reportsForAccessories.fold<int>(0, (n, r) => n + r.length);
    if (total == 0 && warnings.isNotEmpty) {
      throw Exception(warnings.join('\n'));
    }
    int out = 0;
    Map<Accessory, Future<List<Pair<dynamic, dynamic>>>> historyEntries = {};
    for (var i = 0; i < currentAccessories.length; i++) {
      var accessory = currentAccessories.elementAt(i);
      var reports = reportsForAccessories.elementAt(i);
      out += reports.length;
      logger.i(
          '${reports.length} reports fetched for ${accessory.hashedPublicKey} in total');

      var decrypted = reports
          .where((element) => !element.isEncrypted() && hasValidCoordinates(element));
      if (decrypted.isNotEmpty) {
        // Reports of both networks are mixed: pick the newest decrypted one.
        var lastReport = decrypted
            .reduce((a, b) => (b.timestamp ?? DateTime(1970))
                    .isAfter(a.timestamp ?? DateTime(1970))
                ? b
                : a);
        var reportDate = lastReport.timestamp ?? DateTime.fromMicrosecondsSinceEpoch(0);
        if (accessory.datePublished != null &&
            reportDate.isAfter(accessory.datePublished!)) {
          accessory.datePublished = reportDate;
          accessory.lastLocation =
              LatLng(lastReport.latitude!, lastReport.longitude!);

          accessory.lastNetwork = lastReport.network;

          // Update last battery status (only Apple reports carry it)
          if (lastReport.batteryStatus != null) {
            accessory.lastBatteryStatus = lastReport.batteryStatus;
          }
          accessory.hasChangedFlag = true;
        }
      }
      historyEntries[accessory] = fillLocationHistory(reports, accessory);
    }
    // Wait until the histories are filled: they also set the last location of
    // accessories that had none before.
    await Future.wait(historyEntries.values);

    // Store updated lastLocation and datePublished for accessories
    await _storeAccessories();

    await _storeHistory(historyEntries);

    initialLoadFinished = true;
    notifyListeners();
    return Future.value(out);
  }

  static Future<List<FindMyLocationReport>> _fetchAppleReports(
      Accessory accessory) async {
    var keyPair = await FindMyController.getKeyPair(accessory.hashedPublicKey);

    List<FindMyKeyPair> keyPairs =
        await Stream.fromIterable(accessory.additionalKeys)
            .asyncMap((hashedPublicKey) =>
                FindMyController.getKeyPair(hashedPublicKey))
            .toList();

    keyPairs.add(keyPair);
    return FindMyController.fetchReports(keyPairs);
  }

  Future<void> _storeHistory(
      Map<Accessory, Future<List<Pair<dynamic, dynamic>>>>
          historyEntries) async {
    Map<String, List<Pair<dynamic, dynamic>>> historyEntriesAsJson = {};
    for (var entry in historyEntries.entries) {
      Accessory key = entry.key;
      Future<List<Pair<dynamic, dynamic>>> future = entry.value;
      List<Pair<dynamic, dynamic>> result = await future;
      var nowMinusDays = DateTime.now().subtract(const Duration(days: historyDays));
      var upperDayLimit =
          DateTime(nowMinusDays.year, nowMinusDays.month, nowMinusDays.day);
      var filtered = result
          .where((element) => element.end.isAfter(upperDayLimit))
          .toList();
      if (filtered.length != result.length) {
        logger.i(
            '${result.length - filtered.length} history elements have been filtered out and will be deleted due to age.');
      }
      historyEntriesAsJson[key.id] = filtered;
    }
    //find all accessories not in list (inactive or single item refresh)
    accessories
        .where((a) => !historyEntriesAsJson.keys.toList().contains(a.id))
        .forEach((a) {
      historyEntriesAsJson[a.id] = a.locationHistory;
    });

    if (loadError != null) return;
    var historyJson = jsonEncode(historyEntriesAsJson);
    _storage.write(key: historyStorageKey, value: historyJson);
  }

  /// Stores the user's accessories in persistent storage.
  Future<void> _storeAccessories() async {
    if (loadError != null) return;
    List jsonList = _accessories.map(jsonEncode).toList();
    await _storage.write(key: accessoryStorageKey, value: jsonList.toString());
  }

  /// Adds a new accessory to this registry.
  void addAccessory(Accessory accessory) {
    Accessory? foundOne;
    for (var acc in _accessories) {
      if ((accessory.hasApple &&
              accessory.hashedPublicKey == acc.hashedPublicKey) ||
          (!accessory.hasApple &&
              accessory.hasGoogle &&
              !acc.hasApple &&
              accessory.googleId == acc.googleId)) {
        foundOne = acc;
        break; // There is already one with this id
      }
    }
    if (foundOne != null) {
      _accessories.remove(foundOne);
    }

    _accessories.add(accessory);
    _storeAccessories();
    notifyListeners();
  }

  /// Removes [accessory] from this registry.
  void removeAccessory(Accessory accessory) {
    _accessories.remove(accessory);
    if (accessory.hasApple) {
      _storage.delete(key: accessory.hashedPublicKey);
    }

    _storeAccessories();
    notifyListeners();
  }

  Future<List<Pair<dynamic, dynamic>>> fillLocationHistory(
      List<FindMyLocationReport> reports, Accessory accessory) async {
    List<FindMyLocationReport> decryptedReports = [];
    //Decrypt only reports that are not already decrypted
    int count = 0;
    //This will be achieved by saving the hash(payload) of all already decrypted reports
    for (var i = 0; i < reports.length; i++) {
      if (accessory.markAsRead(reports[i])) {
        logger.d('Decrypting report $i of ${reports.length} with id ${reports[i].hash}');
        try {
          await reports[i].decrypt();
          decryptedReports.add(reports[i]);
        } catch (e) {
          logger.w('Skipping a damaged report', error: e);
        }
      } else {
        count++;
      }
    }
    logger.d(
        '${reports.length - count} reports decrypted. Decryption of $count reports skipped, because they are already fetched and decrypted.');
    //All hashes, that are not in the reports anymore can be deleted, because they are out of time
    accessory.removeOldHashes();
    reports
        .where((r) => !r.isEncrypted() && hasValidCoordinates(r))
        .forEach(accessory.updateFix);
    //Sort by date
    decryptedReports.sort((a, b) {
      var aDate = a.timestamp ?? DateTime(1970);
      var bDate = b.timestamp ?? DateTime(1970);
      return aDate.compareTo(bDate);
    });

    //Update the latest timestamp (reports with invalid coordinates are ignored)
    var validReports = decryptedReports.where(hasValidCoordinates);
    if (validReports.isNotEmpty) {
      var lastReport = validReports.last;
      var oldTs = accessory.datePublished;
      var latestReportTS =
          lastReport.timestamp ??  DateTime(1971);

      if (oldTs == null || oldTs.isBefore(latestReportTS)) {
        //only an actualization if oldTS is not set or is older than the latest of the new ones
        accessory.lastLocation =
            LatLng(lastReport.latitude!, lastReport.longitude!);
        accessory.datePublished = latestReportTS;

        accessory.lastNetwork = lastReport.network;

        //Update battery status (only Apple reports carry it)
        if (lastReport.batteryStatus != null) {
          accessory.lastBatteryStatus = lastReport.batteryStatus;
        }

        accessory.hasChangedFlag = true;

        notifyListeners(); //redraw the UI, if the timestamp has changed
      }
    }

//add to history in correct order
    for (var i = 0; i < decryptedReports.length; i++) {
      FindMyLocationReport report = decryptedReports[i];
      if (hasValidCoordinates(report)) {
        accessory.addLocationHistoryEntry(report);
      } else {
        logger.d(
            'Report skipped, because of anomaly data (lat: ${report.latitude}, lon: ${report.longitude}, acc: ${report.accuracy})');
      }
    }
    _storeAccessories();
    return accessory.locationHistory;
  }

  /// If the report has coordinates within the valid range.
  static bool hasValidCoordinates(FindMyLocationReport report) =>
      report.latitude != null &&
      report.longitude != null &&
      report.latitude!.abs() <= 90 &&
      report.longitude!.abs() <= 180;

  /// Updates [oldAccessory] with the values from [newAccessory].
  void editAccessory(Accessory oldAccessory, Accessory newAccessory) {
    oldAccessory.update(newAccessory);
    _storeAccessories();
    notifyListeners();
  }

  Future<void> clearInvalidAccessories(List<Accessory> loadedAccessories) async {
    List<int> indicesToRemove = [];
    for (int i = 0; i < accessories.length; i++) {
      if (!accessories[i].hasApple && accessories[i].hasGoogle) {
        continue; // Google-only accessories have no Apple key
      }
      bool containsKey =
          await _storage.containsKey(key: accessories[i].hashedPublicKey);
      if (!containsKey) {
        // Invalid Element should be removed
        indicesToRemove.add(i);
      }
    }
    for (int index in indicesToRemove.reversed) {
      loadedAccessories.removeAt(index);
    }
  }

  void deleteData(Accessory accessory) {
    accessory.lastBatteryStatus = null;
    accessory.lastLocation = null;
    accessory.lastNetwork = null;
    accessory.networkFixes.clear();
    accessory.hashesWithTS.clear();
    accessory.datePublished = DateTime(1970);
    accessory.place = Future.value(null);
    accessory.locationHistory.clear();
    _removeHistoryEntry(accessory);
    _storeAccessories();
    notifyListeners();
  }

  Future<void> _removeHistoryEntry(Accessory accessoryToRemove) async {
    String? history = await _storage.read(key: historyStorageKey);
    if (history == null || history.isEmpty) {
      return;
    }
    Map<String, dynamic> historyMap = jsonDecode(history);

    historyMap.remove(accessoryToRemove.id);

    await _storage.write(key: historyStorageKey, value: jsonEncode(historyMap));
  }

  void saveOrderUpdates(List<Accessory> newOrder) {
    final Map<Accessory, int> positionMap = {
      for (int i = 0; i < newOrder.length; i++) newOrder[i]: i,
    };
    _accessories.sort((a, b) => positionMap[a]!.compareTo(positionMap[b]!));
    _storeAccessories();
  }
}
