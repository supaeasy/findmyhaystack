import 'dart:convert';
import 'dart:io';

import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:macless_haystack/findMy/endpoint.dart';
import 'package:macless_haystack/preferences/user_preferences_model.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

// Made for this test, used nowhere else
const home = '''
-----BEGIN CERTIFICATE-----
MIIBSzCB8aADAgECAhRPjT+KSeM4v6eB8PJ7xTlr2+T5ajAKBggqhkjOPQQDAjAP
MQ0wCwYDVQQDDARob21lMCAXDTI2MDEwMTAwMDAwMFoYDzIxMjYwMTAxMDAwMDAw
WjAPMQ0wCwYDVQQDDARob21lMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAERQR0
fLYa8OrLi6LpgFPDQrdDp4/ZgI3PSj8s6QedsW0GGHbhZddlYh63dseviBI0n3dB
M2A4E1ukflWjYfICDKMpMCcwFAYDVR0RBA0wC4IJbG9jYWxob3N0MA8GA1UdEwEB
/wQFMAMBAf8wCgYIKoZIzj0EAwIDSQAwRgIhAMA+J+d+3bUL3zBcSJGkAj4psXAy
ms3/i/gUrc4Ik7wVAiEAs67YmJszEpBGuTddPkXL60kpgM72Nx+XviIP9W77aCs=
-----END CERTIFICATE-----
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgR1i/f1a6+KNvzAWo
VaSsAbGBXH/VrxDvJu1seTMk4EyhRANCAARFBHR8thrw6suLoumAU8NCt0Onj9mA
jc9KPyzpB52xbQYYduFl12ViHrd2x6+IEjSfd0EzYDgTW6R+VaNh8gIM
-----END PRIVATE KEY-----
''';
const stranger = '''
-----BEGIN CERTIFICATE-----
MIIBUzCB+aADAgECAhQPD8bdNMW01X37OwUsX6P9WEnicjAKBggqhkjOPQQDAjAT
MREwDwYDVQQDDAhzdHJhbmdlcjAgFw0yNjAxMDEwMDAwMDBaGA8yMTI2MDEwMTAw
MDAwMFowEzERMA8GA1UEAwwIc3RyYW5nZXIwWTATBgcqhkjOPQIBBggqhkjOPQMB
BwNCAAQEiypS+S/jYgahBV9LWdi3G/2GoAg4jTnpi3Atub5HbizS5GDSlE/5uJ4d
ZvnydHIe5MhwDVzI9Ed/FkdD6jsaoykwJzAUBgNVHREEDTALgglsb2NhbGhvc3Qw
DwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNJADBGAiEAumXRFUD2gpI4+fmM
psRvmU8oNXibm4diiSmOoah0iIMCIQDMPlhJHYHjYKRdvK2tgp2YJMNx8Q1Z0Wtl
EQt9h95YxA==
-----END CERTIFICATE-----
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgLUJhezI4QVyYIRW1
K5JD7zMLjqJAKp9RM6ozQPTMK1KhRANCAAQEiypS+S/jYgahBV9LWdi3G/2GoAg4
jTnpi3Atub5HbizS5GDSlE/5uJ4dZvnydHIe5MhwDVzI9Ed/FkdD6jsa
-----END PRIVATE KEY-----
''';

SecurityContext identity(String pem) => SecurityContext()
  ..useCertificateChainBytes(utf8.encode(pem))
  ..usePrivateKeyBytes(utf8.encode(pem));

void main() {
  late List<String?> passwords;
  HttpServer? server;

  /// An endpoint that writes down the passwords it gets.
  Future<void> serve(String certificate, {int port = 0}) async {
    await server?.close(force: true);
    server = await HttpServer.bindSecure('localhost', port, identity(certificate));
    server!.listen((request) async {
      passwords.add(request.headers.value('authorization'));
      request.response.write('{"ok": true}');
      await request.response.close();
    }, onError: (_) {});
    await Settings.setValue<String>(endpointUrl, 'https://localhost:${server!.port}');
  }

  setUp(() async {
    passwords = [];
    SharedPreferences.setMockInitialValues({});
    await Settings.init();
    await Settings.setValue<String>(endpointUser, 'me');
    await Settings.setValue<String>(endpointPass, 'secret');
  });

  tearDown(() => server?.close(force: true));

  test('accepts a self-signed certificate and from then on no other', () async {
    await serve(home);
    expect(await Endpoint.request('GET', '/'), {'ok': true});
    expect(await Endpoint.request('POST', '/', body: {'ids': []}), {'ok': true});
    expect(passwords, hasLength(2));

    await serve(stranger, port: server!.port);
    final CertificateChanged error = await Endpoint.request('GET', '/').then<dynamic>((_) => null).catchError((e) => e);
    expect(passwords, hasLength(2), reason: 'the password must not reach another server');

    await Endpoint.trust(error.host, error.certificate);
    expect(await Endpoint.request('GET', '/'), {'ok': true});
  });

  test('no self-signed certificate after an official one', () async {
    SecurityContext.defaultContext.setTrustedCertificatesBytes(utf8.encode(home.split('-----BEGIN PRIVATE').first));
    await serve(home);
    expect(await Endpoint.request('GET', '/'), {'ok': true});
    await serve(stranger, port: server!.port);
    await expectLater(Endpoint.request('GET', '/'), throwsA(isA<CertificateChanged>()));
    expect(passwords, hasLength(1));
  });

  test('an error of the endpoint is passed on', () async {
    final plain = await HttpServer.bind('localhost', 0);
    plain.listen((request) {
      request.response
        ..statusCode = 409
        ..write('{"error": "Not logged in to Apple"}')
        ..close();
    });
    await Settings.setValue<String>(endpointUrl, 'http://localhost:${plain.port}/');
    await expectLater(Endpoint.request('POST', '/'),
        throwsA(isA<EndpointException>().having((e) => e.message, 'message', 'Not logged in to Apple')));
    await plain.close(force: true);
  });
}
