import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/digests/sha256.dart';

import '../preferences/user_preferences_model.dart';

class EndpointException implements Exception {
  final int? statusCode;
  final String message;

  EndpointException(this.message, [this.statusCode]);

  bool get notConfigured => statusCode == 409;

  @override
  String toString() => message;
}

/// The endpoint shows another certificate than before.
class CertificateChanged extends EndpointException {
  /// Pass it to [Endpoint.trust] if the user confirms the change.
  final String host, certificate;

  CertificateChanged(this.host, this.certificate)
      : super('The certificate of your endpoint has changed. If you renewed it, confirm it under '
            'Settings > Test connection. If not, someone may be reading along.');
}

/// Talks to the endpoint the user has entered in the settings.
class Endpoint {
  static const _certificateKey = 'ENDPOINT_CERTIFICATE_';

  /// Stands for any certificate that the phone itself trusts.
  static const _official = 'official';

  static String get _baseUrl {
    var url = Settings.getValue<String>(endpointUrl) ?? '';
    if (url.isEmpty) url = 'http://localhost:6176';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  static String? get _credentials {
    final user = Settings.getValue<String>(endpointUser, defaultValue: '')!;
    final pass = Settings.getValue<String>(endpointPass, defaultValue: '')!;
    if (user.trim().isEmpty && pass.trim().isEmpty) return null;
    return 'Basic ${base64.encode(utf8.encode("$user:$pass"))}';
  }

  /// Sends a request and returns the decoded JSON answer.
  static Future<dynamic> request(String method, String path,
      {Map<String, dynamic>? body, Duration timeout = const Duration(seconds: 90)}) async {
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{'Content-Type': 'application/json'};
    final credentials = _credentials;
    if (credentials != null) headers['Authorization'] = credentials;

    int status;
    String text;
    if (kIsWeb) {
      final response = method == 'GET'
          ? await http.get(uri, headers: headers).timeout(timeout)
          : await http.post(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(timeout);
      status = response.statusCode;
      text = response.body;
    } else {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      if (uri.isScheme('https')) {
        client.connectionFactory = (uri, _, __) => _connect(uri);
      }
      try {
        final request = await client.openUrl(method, uri).timeout(const Duration(seconds: 15));
        headers.forEach(request.headers.set);
        if (method != 'GET') {
          final encoded = utf8.encode(jsonEncode(body ?? {}));
          request.headers.set(HttpHeaders.contentLengthHeader, encoded.length);
          request.add(encoded);
        }
        final response = await request.close().timeout(timeout);
        status = response.statusCode;
        text = await response.transform(utf8.decoder).join().timeout(timeout);
      } on TimeoutException {
        throw EndpointException('The endpoint does not answer.');
      } finally {
        client.close(force: true);
      }
    }

    if (status == 401) {
      throw EndpointException('Authentication failure. User/password wrong', 401);
    }
    dynamic decoded;
    try {
      decoded = text.isEmpty ? null : jsonDecode(text);
    } catch (_) {
      decoded = null;
    }
    if (status != 200) {
      final error = decoded is Map ? decoded['error'] : null;
      throw EndpointException(error?.toString() ?? 'Endpoint answered $status', status);
    }
    return decoded;
  }

  /// At home the endpoint usually has a self-signed certificate. The app accepts the first one it sees
  /// and from then on only this one, before it sends the password.
  static Future<ConnectionTask<SecureSocket>> _connect(Uri uri) async {
    var official = true;
    final task = await SecureSocket.startConnect(uri.host, uri.port, onBadCertificate: (_) {
      official = false;
      return true;
    });
    return ConnectionTask.fromSocket(
        task.socket.then((socket) async {
          final host = '${uri.host}:${uri.port}';
          final certificate = official ? _official : _fingerprint(socket.peerCertificate!);
          final known = Settings.getValue<String>('$_certificateKey$host');
          if (known == null || official) {
            if (known != certificate) await trust(host, certificate);
          } else if (known != certificate) {
            socket.destroy();
            throw CertificateChanged(host, certificate);
          }
          return socket;
        }),
        task.cancel);
  }

  static String _fingerprint(X509Certificate certificate) =>
      base64.encode(SHA256Digest().process(certificate.der));

  /// Remembers [certificate] as the one of the endpoint at [host].
  static Future<void> trust(String host, String certificate) =>
      Settings.setValue<String>('$_certificateKey$host', certificate);
}
