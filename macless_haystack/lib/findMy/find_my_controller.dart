import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:macless_haystack/findMy/endpoint.dart';
import 'package:macless_haystack/findMy/models.dart';
import 'package:logger/logger.dart';
import 'package:pointycastle/export.dart';

// ignore: implementation_imports
import 'package:pointycastle/src/platform_check/platform_check.dart';

// ignore: implementation_imports
import 'package:pointycastle/src/utils.dart' as pc_utils;

import '../preferences/user_preferences_model.dart';

/// Keys exist only here: an error while reading must not delete them, which is the default.
const secureStorage = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false));

class FindMyController {
  static const _storage = secureStorage;
  static final ECCurve_secp224r1 _curveParams = ECCurve_secp224r1();

  static final logger = Logger(
    printer: PrettyPrinter(methodCount: 0),
  );

  /// Fetches the location reports for the given [FindMyKeyPair]s, newest first.
  /// Only the newest one is decrypted yet.
  static Future<List<FindMyLocationReport>> fetchReports(
      List<FindMyKeyPair> keyPairs) async {
    final byId = {for (final e in keyPairs) e.getHashedAdvertisementKey(): e};
    final days = Settings.getValue<int>(numberOfDaysToFetch,
        defaultValue: defaultDaysToFetch)!;
    final answer = await Endpoint.request('POST', '/',
        body: {'ids': byId.keys.toList(), 'days': days == 0 ? 7 : days},
        timeout: const Duration(minutes: 3)); // the first Apple request after a start is slow
    final reports = [
      // 0 = latest location only
      for (final result in (answer['results'] as List).take(days == 0 ? 1 : 1 << 30))
        FindMyLocationReport.decrypted(
            result, byId[result['id']]!.getBase64PrivateKey(), result['id'])
    ];
    if (reports.isNotEmpty) {
      try {
        await reports.first.decrypt();
      } catch (e) {
        logger.w('Skipping a damaged report', error: e);
      }
    }
    return reports;
  }

  /// Derives an [ECPublicKey] from a given [ECPrivateKey] on the given curve.
  static ECPublicKey _derivePublicKey(ECPrivateKey privateKey) {
    final pk = _curveParams.G * privateKey.d;
    final publicKey = ECPublicKey(pk, _curveParams);
    return publicKey;
  }

  /// Returns the to the base64 encoded given hashed public key
  /// corresponding [FindMyKeyPair] from the local [FlutterSecureStorage].
  static Future<FindMyKeyPair> getKeyPair(String base64HashedPublicKey) async {
    final privateKeyBase64 = await _storage.read(key: base64HashedPublicKey);

    ECPrivateKey privateKey = ECPrivateKey(
        pc_utils.decodeBigIntWithSign(1, base64Decode(privateKeyBase64!)),
        _curveParams);
    ECPublicKey publicKey = _derivePublicKey(privateKey);

    return FindMyKeyPair(
        publicKey, base64HashedPublicKey, privateKey, DateTime.now(), -1);
  }

  /// Imports a base64 encoded private key to the local [FlutterSecureStorage].
  /// Returns a [FindMyKeyPair] containing the corresponding [ECPublicKey].
  static Future<FindMyKeyPair> importKeyPair(String privateKeyBase64) async {
    final privateKeyBytes = base64Decode(privateKeyBase64);
    final ECPrivateKey privateKey = ECPrivateKey(
        pc_utils.decodeBigIntWithSign(1, privateKeyBytes), _curveParams);
    final ECPublicKey publicKey = _derivePublicKey(privateKey);
    final hashedPublicKey = getHashedPublicKey(publicKey: publicKey);
    final keyPair = FindMyKeyPair(
        publicKey, hashedPublicKey, privateKey, DateTime.now(), -1);

    await _storage.write(
        key: hashedPublicKey, value: keyPair.getBase64PrivateKey());

    return keyPair;
  }

  /// Generates a [ECCurve_secp224r1] keypair.
  /// Returns the newly generated keypair as a [FindMyKeyPair] object.
  static Future<FindMyKeyPair> generateKeyPair() async {
    final ecCurve = ECCurve_secp224r1();
    final secureRandom = SecureRandom('Fortuna')
      ..seed(
          KeyParameter(Platform.instance.platformEntropySource().getBytes(32)));
    ECKeyGenerator keyGen = ECKeyGenerator()
      ..init(ParametersWithRandom(
          ECKeyGeneratorParameters(ecCurve), secureRandom));

    final newKeyPair = keyGen.generateKeyPair();
    final ECPublicKey publicKey = newKeyPair.publicKey;
    final ECPrivateKey privateKey = newKeyPair.privateKey;
    final hashedKey = getHashedPublicKey(publicKey: publicKey);
    final keyPair =
        FindMyKeyPair(publicKey, hashedKey, privateKey, DateTime.now(), -1);
    await _storage.write(key: hashedKey, value: keyPair.getBase64PrivateKey());

    return keyPair;
  }

  /// Returns hashed, base64 encoded public key for given [publicKeyBytes]
  /// or for an [ECPublicKey] object [publicKey], if [publicKeyBytes] equals null.
  /// Returns the base64 encoded hashed public key as a [String].
  static String getHashedPublicKey(
      {Uint8List? publicKeyBytes, ECPublicKey? publicKey}) {
    var pkBytes = publicKeyBytes ?? publicKey!.Q!.getEncoded(false);
    final shaDigest = SHA256Digest();
    shaDigest.update(pkBytes, 0, pkBytes.lengthInBytes);
    Uint8List out = Uint8List(shaDigest.digestSize);
    shaDigest.doFinal(out, 0);
    return base64Encode(out);
  }
}
