import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:macless_haystack/accessory/accessory_battery.dart';
import 'package:macless_haystack/accessory/accessory_icon_model.dart';
import 'package:macless_haystack/findMy/find_my_controller.dart';
import 'package:macless_haystack/location/location_model.dart';
import 'package:latlong2/latlong.dart';
import 'package:logger/logger.dart';

import '../findMy/models.dart';

/// Days the location history is kept on the phone.
const historyDays = 30;

/// A stay at one place, as seen by one network.
class Pair<T1, T2> {
  final LatLng location;
  final DateTime start;
  DateTime end;

  /// 'apple', 'google' or null (stored by an older version, unknown).
  String? network;

  Pair(this.location, this.start, this.end, [this.network]);

  Map<String, dynamic> toJson() {
    return {
      'lat': location.latitude,
      'lon': location.longitude,
      'start': start.toIso8601String(),
      'end': end.toIso8601String(),
      if (network != null) 'network': network,
    };
  }

  static Pair fromJson(Map<String, dynamic> json) {
    return Pair(
      LatLng(json['lat'], json['lon']),
      DateTime.parse(json['start'] as String),
      DateTime.parse(json['end'] as String),
      json['network'],
    );
  }
}

/// A stay at one place as it is shown, seen by one or both networks.
@immutable
class HistoryEntry {
  final LatLng location;
  final DateTime start;
  final DateTime end;
  final Set<String> networks;

  const HistoryEntry(this.location, this.start, this.end, this.networks);

  @override
  bool operator ==(Object other) =>
      other is HistoryEntry &&
      other.location == location &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(location, start, end);
}

/// The last known position from one network.
@immutable
class NetworkFix {
  final LatLng location;
  final DateTime time;

  const NetworkFix(this.location, this.time);

  NetworkFix.fromJson(Map<String, dynamic> json)
      : location = LatLng(json['lat'].toDouble(), json['lon'].toDouble()),
        time = DateTime.fromMillisecondsSinceEpoch(json['time']);

  Map<String, dynamic> toJson() => {
        'lat': location.latitude,
        'lon': location.longitude,
        'time': time.millisecondsSinceEpoch,
      };
}

const defaultIcon = Icons.push_pin;

class Accessory {
  static final logger = Logger(
    printer: PrettyPrinter(methodCount: 0),
  );

  /// The ID of the accessory key.
  String id;

  /// A hash of the public key.
  /// An identifier for the private key stored separately in the key store.
  String hashedPublicKey;

  /// The display name of the accessory.
  String name;

  /// Canonic id of the linked tracker in Google Find Hub (null if not linked).
  String? googleId;

  /// Name of the linked tracker in Google Find Hub.
  String? googleName;

  /// Network that delivered the last known location ('apple' or 'google').
  String? lastNetwork;

  /// Last known position per network ('apple', 'google').
  Map<String, NetworkFix> networkFixes;
  List<String> additionalKeys;

  /// The display icon of the accessory.
  String _icon;

  /// The display color of the accessory.
  Color color;

  /// If the accessory is active.
  bool isActive;

  /// Notify when the phone moves away from this tag.
  bool notifyLeftBehind;

  /// Tell other apps on the phone when this tag is near or gone.
  bool shareNearby;

  /// The timestamp of the last known location
  /// (null if no location known).
  DateTime? datePublished;

  /// The last known locations coordinates
  /// (null if no location known).
  LatLng? _lastLocation;

  /// The last known battery status
  /// (null if battery data not found)
  AccessoryBatteryStatus? lastBatteryStatus;

  /// A list of known locations over time.
  List<Pair<dynamic, dynamic>> locationHistory = [];
  Map<String, dynamic> hashesWithTS = {};

  /// Stores address information about the current location.
  Future<Placemark?> place = Future.value(null);

  LocationModel locationModel = LocationModel();

  bool hasChangedFlag = false;

  /// Creates an accessory with the given properties.
  Accessory(
      {required this.id,
      required this.name,
      required this.hashedPublicKey,
      required this.datePublished,
      this.isActive = true,
      this.notifyLeftBehind = false,
      this.shareNearby = false,
      LatLng? lastLocation,
      String icon = 'mappin',
      this.color = Colors.grey,
      required this.additionalKeys,
      required this.hashesWithTS,
      required this.lastBatteryStatus,
      required this.locationHistory,
      this.googleId,
      this.googleName,
      this.lastNetwork,
      Map<String, NetworkFix>? networkFixes})
      : networkFixes = networkFixes ?? {},
        _icon = icon,
        _lastLocation = lastLocation,
        super() {
    _init();
  }

  void _init() {
    if (_lastLocation != null) {
      place = locationModel.getAddress(_lastLocation!);
    }
  }

  /// Creates a new accessory with exactly the same properties of this accessory.
  Accessory clone() {
    return Accessory(
        datePublished: datePublished,
        id: id,
        name: name,
        hashedPublicKey: hashedPublicKey,
        color: color,
        icon: _icon,
        isActive: isActive,
        notifyLeftBehind: notifyLeftBehind,
        shareNearby: shareNearby,
        lastLocation: lastLocation,
        hashesWithTS: hashesWithTS,
        additionalKeys: additionalKeys,
        locationHistory: locationHistory,
        lastBatteryStatus: lastBatteryStatus,
        googleId: googleId,
        googleName: googleName,
        lastNetwork: lastNetwork,
        networkFixes: networkFixes);
  }

  /// If this accessory sends Apple Find My advertisements (has an Apple key).
  bool get hasApple => hashedPublicKey.isNotEmpty;

  /// An [id] no other accessory has.
  String get ownId => hasApple ? hashedPublicKey : 'google-$googleId';

  /// If this accessory is linked to a tracker in Google Find Hub.
  bool get hasGoogle => googleId != null && googleId!.isNotEmpty;

  /// If this accessory uses [network]; null stands for both together.
  bool uses(String? network) => switch (network) {
        'apple' => hasApple,
        'google' => hasGoogle,
        _ => true,
      };

  /// The last known position from [network], or the newest one if null.
  NetworkFix? fixFor(String? network) {
    if (!uses(network)) return null;
    if (network != null && networkFixes.containsKey(network)) {
      return networkFixes[network];
    }
    if (_lastLocation != null &&
        datePublished != null &&
        (network == null || network == lastNetwork)) {
      return NetworkFix(_lastLocation!, datePublished!);
    }
    return null;
  }

  /// The address of [fixFor].
  Future<Placemark?> placeFor(String? network) {
    if (network == null) return place;
    final location = fixFor(network)?.location;
    if (location == null) return Future.value(null);
    final known = _networkPlaces[network];
    if (known != null && known.$1 == location) return known.$2;
    final address = locationModel.getAddress(location);
    _networkPlaces[network] = (location, address);
    return address;
  }

  final Map<String, (LatLng, Future<Placemark?>)> _networkPlaces = {};

  /// Keeps the position of [report] if it is the newest one of its network.
  void updateFix(FindMyLocationReport report) {
    final time = report.timestamp;
    final known = networkFixes[report.network];
    if (time != null && (known == null || time.isAfter(known.time))) {
      networkFixes[report.network] =
          NetworkFix(LatLng(report.latitude!, report.longitude!), time);
    }
  }

  /// Updates the properties of this accessor with the new values of the [newAccessory].
  void update(Accessory newAccessory) {
    id = newAccessory.id;
    name = newAccessory.name;
    hashedPublicKey = newAccessory.hashedPublicKey;
    color = newAccessory.color;
    _icon = newAccessory._icon;
    isActive = newAccessory.isActive;
    notifyLeftBehind = newAccessory.notifyLeftBehind;
    shareNearby = newAccessory.shareNearby;
    hashesWithTS = newAccessory.hashesWithTS;
    locationHistory = newAccessory.locationHistory;
    additionalKeys = newAccessory.additionalKeys;
    googleId = newAccessory.googleId;
    googleName = newAccessory.googleName;
  }

  /// The last known location of the accessory.
  LatLng? get lastLocation {
    return _lastLocation;
  }

  /// The last known location of the accessory.
  set lastLocation(LatLng? newLocation) {
    _lastLocation = newLocation;
    if (_lastLocation != null) {
      place = locationModel.getAddress(_lastLocation!);
    }
  }

  /// The display icon of the accessory.
  IconData get icon {
    IconData? icon = AccessoryIconModel.mapIcon(_icon);
    return icon ?? defaultIcon;
  }

  /// The cupertino icon name.
  String get rawIcon {
    return _icon;
  }

  /// The display icon of the accessory.
  setIcon(String icon) {
    _icon = icon;
  }

  /// Creates an accessory from deserialized JSON data.
  ///
  /// Uses the same format as in [toJson]
  ///
  /// Typically used with JSON decoder.
  /// ```dart
  ///   String json = '...';
  ///   var accessoryDTO = Accessory.fromJSON(jsonDecode(json));
  /// ```
  Accessory.fromJson(Map<String, dynamic> json)
      : id = json['id'],
        name = json['name'],
        hashedPublicKey = json['hashedPublicKey'],
        datePublished = json['datePublished'] != null
            ? DateTime.fromMillisecondsSinceEpoch(json['datePublished'])
            : null,
        _lastLocation = json['latitude'] != null && json['longitude'] != null
            ? LatLng(json['latitude'].toDouble(), json['longitude'].toDouble())
            : null,
        /*isDeployed is only for migration an can be removed in the future*/
        isActive = json['isDeployed'] ?? json['isActive'],
        notifyLeftBehind = json['notifyLeftBehind'] ?? false,
        shareNearby = json['shareNearby'] ?? false,
        _icon = json['icon'],
        color = Color(int.parse(json['color'].substring(0, 8), radix: 16)),
        lastBatteryStatus = json['lastBatteryStatus'] != null
            ? AccessoryBatteryStatus.values.byName(json['lastBatteryStatus'])
            : null,
        hashesWithTS = json['hashesWithTS'] != null
            ? jsonDecode(json['hashesWithTS']) as Map<String, dynamic>
            : <String, dynamic>{},
        additionalKeys =
            json['additionalKeys']?.cast<String>() ?? List.empty(),
        googleId = json['googleId'],
        googleName = json['googleName'],
        lastNetwork = json['lastNetwork'],
        networkFixes = {
          for (final e in ((json['networkFixes'] as Map?) ?? const {}).entries)
            e.key as String:
                NetworkFix.fromJson(Map<String, dynamic>.from(e.value))
        } {
    _init();
  }

  /// Creates a JSON map of the serialized accessory.
  ///
  /// Uses the same format as in [Accessory.fromJson].
  ///
  /// Typically used by JSON encoder.
  /// ```dart
  ///   var accessory = Accessory(...);
  ///   jsonEncode(accessory);
  /// ```
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'hashedPublicKey': hashedPublicKey,
        'datePublished': datePublished?.millisecondsSinceEpoch,
        'latitude': _lastLocation?.latitude,
        'longitude': _lastLocation?.longitude,
        'isActive': isActive,
        if (notifyLeftBehind) 'notifyLeftBehind': true,
        if (shareNearby) 'shareNearby': true,
        'icon': _icon,
        'color': color.value.toRadixString(16).padLeft(8, '0'),
        'hashesWithTS': jsonEncode(hashesWithTS),
        'additionalKeys': additionalKeys,
        if (googleId != null) 'googleId': googleId,
        if (googleName != null) 'googleName': googleName,
        if (lastNetwork != null) 'lastNetwork': lastNetwork,
        if (networkFixes.isNotEmpty) 'networkFixes': networkFixes,
        ...lastBatteryStatus != null
            ? {'lastBatteryStatus': lastBatteryStatus!.name}
            : {}
      };

  /// Returns the Base64 encoded hash of the advertisement key
  /// (used to fetch location reports).
  Future<String> getHashedAdvertisementKey() async {
    var keyPair = await FindMyController.getKeyPair(hashedPublicKey);
    return keyPair.getHashedAdvertisementKey();
  }

  /// Returns the Base64 encoded advertisement key
  /// (sent out by the accessory via BLE).
  Future<String> getAdvertisementKey() async {
    var keyPair = await FindMyController.getKeyPair(hashedPublicKey);
    return keyPair.getBase64AdvertisementKey();
  }

  /// Returns the Base64 encoded private key.
  Future<String> getPrivateKey() async {
    var keyPair = await FindMyController.getKeyPair(hashedPublicKey);
    return keyPair.getBase64PrivateKey();
  }

  Future<List<String>> getAdditionalPrivateKeys() {
    return Stream.fromIterable(additionalKeys)
        .asyncMap(
            (hashedPublicKey) => FindMyController.getKeyPair(hashedPublicKey))
        .map((event) => event.getBase64PrivateKey())
        .toList();
  }

  /// Adds a report to the history. The stays of both networks are kept apart,
  /// so they can be shown separately; [historyFor] puts them together.
  void addLocationHistoryEntry(FindMyLocationReport report) {
    final time = report.timestamp!;
    final location = LatLng(report.latitude!, report.longitude!);

    // The stay this report belongs to: the last one that began before it
    Pair? closest;
    for (final entry in locationHistory) {
      if (entry.network == report.network &&
          !entry.start.isAfter(time) &&
          (closest == null || entry.start.isAfter(closest.start))) {
        closest = entry;
      }
    }

    if (closest != null && _isClose(closest.location, location)) {
      if (time.isAfter(closest.end)) closest.end = time;
      return;
    }
    if (closest != null &&
        (time.isAtSameMomentAs(closest.start) || time.isAtSameMomentAs(closest.end))) {
      logger.w('Skipping the report at $time, there is already one at another location.');
      return;
    }
    locationHistory.add(Pair(location, time, time, report.network));
    if (closest != null && time.isBefore(closest.end)) {
      // In the middle of a stay somewhere else: split that stay
      locationHistory.add(
          Pair(closest.location, closest.end, closest.end, closest.network));
      closest.end = closest.start;
    }
  }

  /// About 100 m; such reports count as the same place.
  static bool _isClose(LatLng a, LatLng b) =>
      (a.latitude - b.latitude).abs() <= 0.001 &&
      (a.longitude - b.longitude).abs() <= 0.001;

  /// The history in chronological order, from one [network] ('apple' or
  /// 'google') or, if null, put together from both.
  List<HistoryEntry> historyFor(String? network) {
    if (network != null) {
      return [
        for (final e in locationHistory)
          if (e.network == network)
            HistoryEntry(e.location, e.start, e.end, {network})
      ]..sort((a, b) => a.start.compareTo(b.start));
    }
    // Begin and end of every stay in order; neighbours at the same place are
    // one stay, no matter which network saw the tag there.
    final events = [
      for (final e in locationHistory) ...[
        (time: e.start, entry: e),
        if (e.end.isAfter(e.start)) (time: e.end, entry: e),
      ]
    ]..sort((a, b) => a.time.compareTo(b.time));
    final merged = <HistoryEntry>[];
    for (final (:time, :entry) in events) {
      final networks = {if (entry.network != null) entry.network!};
      if (merged.isNotEmpty && _isClose(merged.last.location, entry.location)) {
        final last = merged.removeLast();
        merged.add(HistoryEntry(
            last.location, last.start, time, {...last.networks, ...networks}));
      } else {
        merged.add(HistoryEntry(entry.location, time, time, networks));
      }
    }
    return merged;
  }

  void addLocationHistory(List<dynamic> historyList) {
    // Entries from before both networks were kept apart have no network
    final only = hasApple == hasGoogle ? null : (hasApple ? 'apple' : 'google');
    locationHistory = historyList.map((item) {
      return Pair.fromJson(item)..network ??= only;
    }).toList();
  }

  /// Remembers that a report has been read. Returns false if it already was.
  bool markAsRead(FindMyLocationReport report) {
    final hash = report.hash;
    if (hash == null || hash.length < 10) return true;
    final short = hash.substring(hash.length - 10);
    final key = report.network == 'google' ? '$_googleHash$short' : short;
    if (hashesWithTS.containsKey(key)) return false;
    final known = hashesWithTS.containsKey(short); // stored by older versions
    hashesWithTS[key] = DateTime.now().millisecondsSinceEpoch;
    return !known;
  }

  static const _googleHash = 'g:';

  /// Forgets reports that cannot be delivered again: Apple keeps them for
  /// 7 days, the endpoint keeps those of Google for 30.
  void removeOldHashes() {
    final now = DateTime.now().millisecondsSinceEpoch;
    hashesWithTS.removeWhere((key, value) {
      final days = key.startsWith(_googleHash) ? historyDays + 1 : 8;
      return now - value > days * Duration.millisecondsPerDay;
    });
  }
}
