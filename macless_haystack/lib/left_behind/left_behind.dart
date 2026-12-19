import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../accessory/accessory_model.dart';
import '../accessory/accessory_registry.dart';
import '../findMy/find_my_controller.dart';
import '../google/google_find_hub.dart';

/// A place where tags may stay behind without a notification, such as home.
class SafePlace {
  static const defaultRadius = 150.0;

  final String name;
  final LatLng location;
  final double radius;

  const SafePlace(this.name, this.location, {this.radius = defaultRadius});

  SafePlace.fromJson(Map<String, dynamic> json)
      : name = json['name'],
        location = LatLng((json['latitude'] as num).toDouble(), (json['longitude'] as num).toDouble()),
        radius = (json['radius'] as num?)?.toDouble() ?? defaultRadius;

  Map<String, dynamic> toJson() => {
        'name': name,
        'latitude': location.latitude,
        'longitude': location.longitude,
        'radius': radius,
      };
}

/// What the Android side reports about the watch.
class WatchState {
  final bool supported, running;
  final bool bluetooth, location, backgroundLocation, notifications, battery;
  final List<SafePlace> places;

  /// When each tag (accessory id) was last near this phone.
  final Map<String, DateTime> lastSeen;

  const WatchState({
    this.supported = false,
    this.running = false,
    this.bluetooth = false,
    this.location = false,
    this.backgroundLocation = false,
    this.notifications = false,
    this.battery = false,
    this.places = const [],
    this.lastSeen = const {},
  });

  factory WatchState.fromMap(Map<dynamic, dynamic> map) => WatchState(
        supported: map['supported'] == true,
        running: map['running'] == true,
        bluetooth: map['bluetooth'] == true,
        location: map['location'] == true,
        backgroundLocation: map['backgroundLocation'] == true,
        notifications: map['notifications'] == true,
        battery: map['battery'] == true,
        places: [
          for (final place in jsonDecode(map['places'] as String? ?? '[]') as List)
            SafePlace.fromJson(Map<String, dynamic>.from(place))
        ],
        lastSeen: {
          for (final e in ((map['lastSeen'] as Map?) ?? const {}).entries)
            e.key as String: DateTime.fromMillisecondsSinceEpoch(e.value as int)
        },
      );

  /// The watch can work while the phone stays on.
  bool get canWatch => bluetooth && location && notifications;
}

/// Notifications when the phone moves away from a tag, and messages to other
/// apps when a tag is near or gone. The watch itself is an
/// Android service (android/…/leftbehind); this class tells it what the tags
/// send and passes on its state.
class LeftBehind extends ChangeNotifier with WidgetsBindingObserver {
  static const _channel = MethodChannel('findmyhaystack/left_behind');
  static const _googleIdsKey = 'LEFT_BEHIND_GOOGLE_IDS';

  /// Rolling Google identifiers are known for 30 days; fetched again after:
  static const _googleIdsAge = Duration(days: 3);
  static const _googleIdsRetry = Duration(minutes: 10);

  final AccessoryRegistry registry;
  final _logger = Logger(printer: PrettyPrinter(methodCount: 0));

  WatchState state = const WatchState();

  /// Why a tag (accessory id) cannot be watched, if so.
  Map<String, String> problems = {};

  /// Set when the user tapped a notification; the dashboard takes it.
  String? openedTag;

  String? _sentTags;
  Future<void>? _syncing;
  bool _syncAgain = false;

  /// Apple key parts by hashed key; deriving them takes a moment.
  final Map<String, String> _appleKeys = {};

  /// When identifiers were last asked for in vain, by Google id.
  final Map<String, DateTime> _googleIdsFailed = {};

  LeftBehind(this.registry) {
    if (!available) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openTag') await _takeOpenedTag();
    });
    registry.addListener(_sync);
    WidgetsBinding.instance.addObserver(this);
    refresh();
    _takeOpenedTag();
  }

  /// Only Android lets an app listen for Bluetooth in the background like this.
  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get supported => available && state.supported;

  @override
  void dispose() {
    registry.removeListener(_sync);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    refresh(); // the user may come back from the system settings
    _sync();
  }

  Future<void> _takeOpenedTag() async {
    openedTag = await _invoke('takeOpenedTag') as String?;
    if (openedTag != null) notifyListeners();
  }

  Future<Object?> _invoke(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null; // e.g. in tests
    }
  }

  Future<void> _update(String method, [Object? arguments]) async {
    final result = await _invoke(method, arguments);
    if (result is! Map) return;
    state = WatchState.fromMap(result);
    notifyListeners();
  }

  /// Reads the state again, e.g. after the user came back from the settings.
  Future<void> refresh() => _update('state');

  Future<void> requestPermissions() => _update('requestPermissions');

  Future<void> requestBackgroundLocation() => _update('requestBackgroundLocation');

  Future<void> openAppSettings() async => _invoke('openAppSettings');

  Future<void> openBatterySettings() async => _invoke('openBatterySettings');

  Future<void> setPlaces(List<SafePlace> places) =>
      _update('setPlaces', jsonEncode([for (final p in places) p.toJson()]));

  /// Switches the watch for one tag. Returns a problem to show, or null.
  Future<String?> setWatched(Accessory accessory, bool watched) =>
      _switch(accessory, watched, (on) => accessory.notifyLeftBehind = on);

  /// Switches the messages to other apps for one tag, like [setWatched].
  Future<String?> setShared(Accessory accessory, bool shared) =>
      _switch(accessory, shared, (on) => accessory.shareNearby = on);

  Future<String?> _switch(Accessory accessory, bool on, void Function(bool) set) async {
    set(on);
    _googleIdsFailed.remove(accessory.googleId);
    registry.editAccessory(accessory, accessory.clone());
    await _sync();
    final problem = on ? problems[accessory.id] : null;
    if (problem != null) {
      set(false);
      registry.editAccessory(accessory, accessory.clone());
    }
    return problem;
  }

  /// Gives the watch what the tags send. Runs whenever the tags change.
  /// Ends when the latest change has arrived.
  Future<void> _sync() {
    if (registry.loading || registry.loadError != null || !available) return Future.value();
    _syncAgain = _syncing != null;
    return _syncing ??= _sendTags().whenComplete(() => _syncing = null);
  }

  Future<void> _sendTags() async {
    try {
      do {
        _syncAgain = false;
        final watched = [
          for (final a in registry.accessories)
            if ((a.notifyLeftBehind || a.shareNearby) && a.isActive) a
        ];
        final tags = await describeTags(watched);
        final json = jsonEncode(tags);
        if (json != _sentTags) {
          await _update('setTags', json);
          _sentTags = json;
        }
      } while (_syncAgain);
    } catch (e, stack) {
      _logger.e('The watch for left-behind tags could not be updated', error: e, stackTrace: stack);
    }
  }

  @visibleForTesting
  Future<List<Map<String, dynamic>>> describeTags(List<Accessory> watched) async {
    final problems = <String, String>{};
    final googleIds = await _loadGoogleIds(watched, problems);
    final tags = <Map<String, dynamic>>[];
    for (final accessory in watched) {
      final appleKeys = [
        if (accessory.hasApple)
          for (final hash in [accessory.hashedPublicKey, ...accessory.additionalKeys]) await _appleKey(hash)
      ];
      final google = googleIds[accessory.googleId];
      if (appleKeys.isEmpty && google == null) continue;
      problems.remove(accessory.id);
      tags.add({
        'id': accessory.id,
        'name': accessory.name,
        'appleKeys': appleKeys,
        'googleIds': google?['eids'] ?? const [],
        'googleIdsUntil': google?['validUntil'] == null ? null : (google!['validUntil'] as num).toInt() * 1000,
        'alert': accessory.notifyLeftBehind,
        'share': accessory.shareNearby,
      });
    }
    this.problems = problems;
    return tags;
  }

  /// Bytes 6..27 of the advertisement key, as the tag sends them. The private
  /// key stays in the app.
  Future<String> _appleKey(String hashedPublicKey) async {
    final known = _appleKeys[hashedPublicKey];
    if (known != null) return known;
    final pair = await FindMyController.getKeyPair(hashedPublicKey);
    final key = base64Decode(pair.getBase64AdvertisementKey());
    return _appleKeys[hashedPublicKey] =
        [for (final b in key.skip(6)) b.toRadixString(16).padLeft(2, '0')].join();
  }

  /// The identifiers of the Google tags, from the endpoint or as stored before.
  Future<Map<String, dynamic>> _loadGoogleIds(
      List<Accessory> watched, Map<String, String> problems) async {
    final preferences = await SharedPreferences.getInstance();
    final stored = jsonDecode(preferences.getString(_googleIdsKey) ?? '{}') as Map<String, dynamic>;
    final wanted = {for (final a in watched) if (a.hasGoogle) a.googleId!};
    stored.removeWhere((id, _) => !wanted.contains(id));

    final now = DateTime.now().millisecondsSinceEpoch;
    bool outdated(String id) {
      final entry = stored[id];
      return entry == null ||
          entry['rolling'] == true && now - (entry['fetched'] as int) > _googleIdsAge.inMilliseconds;
    }

    bool justFailed(String id) =>
        DateTime.now().difference(_googleIdsFailed[id] ?? DateTime(1970)) < _googleIdsRetry;

    final missing = wanted.where((id) => outdated(id) && !justFailed(id)).toList();
    if (missing.isNotEmpty) {
      try {
        final fetched = await GoogleFindHub.advertisedIds(missing);
        for (final id in missing) {
          if (fetched[id] == null) _googleIdsFailed[id] = DateTime.now();
          fetched[id] == null ? stored.remove(id) : stored[id] = {...fetched[id]!, 'fetched': now};
        }
        for (final a in watched.where((a) => missing.contains(a.googleId) && fetched[a.googleId] == null)) {
          problems[a.id] = 'Only DIY tags can be recognized nearby, not bought Google trackers.';
        }
      } catch (e) {
        _logger.w('No Google identifiers from the endpoint', error: e);
        for (final id in missing) {
          _googleIdsFailed[id] = DateTime.now();
        }
        for (final a in watched.where((a) => stored[a.googleId] == null)) {
          problems[a.id] = '$e';
        }
      }
    }
    await preferences.setString(_googleIdsKey, jsonEncode(stored));
    return stored;
  }
}
