#!/usr/bin/env python3

import base64
import json
import logging
import os
import ssl
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

import requests

import mh_config
import google_service
from register import apple_auth

google_service.prepare_environment(mh_config.getGoogleSecretsFile(), headless=True)
google = google_service.GoogleFindMyService(
    mh_config.getGoogleSecretsFile(),
    mh_config.getGoogleHistoryFile(),
    poll_minutes=mh_config.getGooglePollMinutes(),
    history_days=mh_config.getGoogleHistoryDays(),
    refresh_age_seconds=mh_config.getGoogleRefreshAgeSeconds(),
    locate_timeout=mh_config.getGoogleLocateTimeout())

logger = logging.getLogger()


WEB_APP_ORIGIN = 'https://supaeasy.github.io'


def is_protected():
    return bool(mh_config.getEndpointUser() or mh_config.getEndpointPass())


class ServerHandler(BaseHTTPRequestHandler):
    timeout = 30  # seconds a client may stay silent

    def addCORSHeaders(self):
        # Without a password, any website open in the same network could read the locations
        origin = self.headers.get('Origin') or ''
        if is_protected():
            self.send_header('Access-Control-Allow-Origin', '*')
        else:
            self.send_header('Vary', 'Origin')
            if origin != WEB_APP_ORIGIN and urlparse(origin).hostname not in ('localhost', '127.0.0.1'):
                return
            self.send_header('Access-Control-Allow-Origin', origin)
        self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        self.send_header("Access-Control-Allow-Headers", "X-Requested-With")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.send_header("Access-Control-Allow-Headers", "Authorization")
        self.send_header("Access-Control-Allow-Private-Network","true")

    def authenticate(self):
        if not is_protected():
            return True
        endpoint_user = mh_config.getEndpointUser()
        endpoint_pass = mh_config.getEndpointPass()

        auth_header = self.headers.get('authorization')
        if auth_header:
            auth_type, auth_encoded = auth_header.split(None, 1)
            if auth_type.lower() == 'basic':
                auth_decoded = base64.b64decode(auth_encoded).decode('utf-8')
                username, password = auth_decoded.split(':', 1)
                if username == endpoint_user and password == endpoint_pass:
                    return True

        return False

    def do_OPTIONS(self):
        self.send_response(200, "ok")
        self.addCORSHeaders()
        self.end_headers()

    def sendJson(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.addCORSHeaders()
        self.send_header('Content-type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def readJsonBody(self):
        content_len = int(self.headers.get('content-length') or 0)
        if content_len == 0:
            return {}
        return json.loads(self.rfile.read(content_len))

    def handleGoogle(self, method, path):
        """Routes /google/* requests. Returns True if the request was handled."""
        try:
            if method == 'GET' and path == '/google/status':
                self.sendJson(200, dict(google.status(), appleEnabled=mh_config.isAppleEnabled()))
            elif method == 'GET' and path == '/google/devices':
                self.sendJson(200, {'devices': google.list_devices()})
            elif method == 'POST' and path == '/google/reports':
                body = self.readJsonBody()
                ids = [str(i) for i in body.get('ids', [])]
                results, errors = google.get_reports(ids, int(body.get('days', 7)), bool(body.get('refresh', True)))
                self.sendJson(200, {'results': results, 'errors': errors})
            elif method == 'POST' and path == '/google/eids':
                body = self.readJsonBody()
                ids = [str(i) for i in body.get('ids', [])]
                days = int(body.get('days', google_service.ADVERTISED_EIDS_MAX_DAYS))
                self.sendJson(200, {'tags': google.advertised_eids(ids, days)})
            elif method == 'POST' and path == '/google/register':
                body = self.readJsonBody()
                self.sendJson(200, google.register_custom_tracker(body.get('name'), bool(body.get('rolling', False))))
            else:
                self.sendJson(404, {'error': 'Unknown Google endpoint'})
        except google_service.GoogleNotConfigured as e:
            self.sendJson(409, {'error': str(e), 'configured': False})
        except Exception as e:
            logger.error(f'Google request {path} failed: {e}', exc_info=True)
            self.sendJson(502, {'error': str(e)})

    def do_GET(self):
        if not self.authenticate():
            self.send_response(401)
            self.addCORSHeaders()
            self.send_header('WWW-Authenticate', 'Basic realm="Auth Realm"')
            self.end_headers()
            return
        path = urlparse(self.path).path.rstrip('/')
        if path.startswith('/google'):
            self.handleGoogle('GET', path)
            return
        self.send_response(200)
        self.addCORSHeaders()
        self.send_header('Content-type', 'text/plain')
        self.end_headers()
        self.wfile.write(b"Nothing to see here")

    def do_POST(self):
        if not self.authenticate():
            self.send_response(401)
            self.addCORSHeaders()
            self.send_header('WWW-Authenticate', 'Basic realm="Auth Realm"')
            self.end_headers()
            return
        path = urlparse(self.path).path.rstrip('/')
        if path.startswith('/google'):
            self.handleGoogle('POST', path)
            return
        if not mh_config.isAppleEnabled():
            self.sendJson(409, {'error': 'Apple Find My is disabled on this endpoint'})
            return
        if hasattr(self.headers, 'getheader'):
            content_len = int(self.headers.getheader('content-length', 0))
        else:
            content_len = int(self.headers.get('content-length'))

        post_body = self.rfile.read(content_len)

        logger.debug('Getting with post: ' + str(post_body))
        body = json.loads(post_body)
        if "days" in body:
            days = body['days']
        else:
            days = 7
        logger.debug('Querying for ' + str(days) + ' days')
        startdate = int(time.time()) - (60 * 60 * 24 * days)

        try:
            r = apple_auth.fetch_reports(body['ids'])

            logger.debug('Return from fetch service:')
            logger.debug(r.content.decode())
            result = json.loads(r.content.decode())
            results = result['results']

            def timestamp(entry):
                return int.from_bytes(base64.b64decode(entry['payload'])[0:4], 'big') + 978307200

            result["results"] = sorted((e for e in results if timestamp(e) > startdate), key=timestamp, reverse=True)
            self.send_response(200)
            # send response headers
            self.addCORSHeaders()
            self.end_headers()

            # send the body of the response
            responseBody = json.dumps(result)
            self.wfile.write(responseBody.encode())
        except apple_auth.NotLoggedIn as e:
            logger.warning(str(e))
            self.sendJson(409, {'error': str(e)})
        except requests.exceptions.ConnectTimeout:
            logger.error("Timeout to " + mh_config.getAnisetteServer() +
                         ", is your anisette running and accepting Connections?")
            self.send_response(504)
            self.addCORSHeaders()
            self.end_headers()
        except Exception as e:
            logger.error(f"Unknown error occurred {e}", exc_info=True)
            self.send_response(501)
            self.addCORSHeaders()
            self.end_headers()


def check_if_anisette_is_reachable(max_retries=3, retry_delay=10):
    server_url = mh_config.getAnisetteServer()
    logging.info(f'Checking if Anisette {server_url} is reachable')
    for attempt in range(max_retries):
        try:
            response = requests.get(server_url, timeout=5)
            response.raise_for_status()
            return
        except (requests.RequestException, requests.HTTPError) as e:
            logger.error(f"Attempt {attempt + 1} failed: {str(e)}")
            if attempt < max_retries - 1:
                logger.error(f"Retrying in {retry_delay} seconds...")
                time.sleep(retry_delay)
    logger.error(f"Max retries reached. Program will exit. Make sure your Anisette is reachable and start again with 'docker start -ai macless-haystack'")
    sys.exit()


def create_server():
    """The HTTP server, with HTTPS if there is a certificate."""
    httpd = ThreadingHTTPServer((mh_config.getBindingAddress(), mh_config.getPort()), ServerHandler)
    if os.path.isfile(mh_config.getCertFile()):
        ssl_context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ssl_context.load_cert_chain(certfile=mh_config.getCertFile(),
                                    keyfile=mh_config.getKeyFile() if os.path.isfile(mh_config.getKeyFile()) else None)
        # The handshake belongs to the thread of the client, or a silent one would block all others
        httpd.socket = ssl_context.wrap_socket(httpd.socket, server_side=True, do_handshake_on_connect=False)
    return httpd


if __name__ == "__main__":
    if mh_config.isAppleEnabled():
        if apple_auth.method() is None and sys.stdin.isatty():
            logger.info('Not logged in to Apple yet, starting the login')
            import apple_login
            apple_login.run()
        method = apple_auth.method()
        if method is None:
            logger.warning('Not logged in to Apple, only Google is available. Log in with: '
                           'docker exec -it <container> python endpoint/apple_login.py')
        else:
            logger.info(f'Apple Find My is configured, login through {method} ({apple_auth.auth_file(method)})')
        if method == apple_auth.ANISETTE:
            check_if_anisette_is_reachable()
    else:
        logger.info('Apple Find My is disabled (apple_enabled = false)')

    if google.is_configured():
        minutes = mh_config.getGooglePollMinutes()
        logger.info('Google Find Hub is configured, ' + (f'polling every {minutes} minutes' if minutes > 0 else 'polling is off'))
        google.start_poller()
    else:
        logger.info('Google Find Hub is not configured (no ' + mh_config.getGoogleSecretsFile() +
                    '). Run endpoint/google_setup.py to enable it.')

    httpd = create_server()
    address = mh_config.getBindingAddress() + ":" + str(mh_config.getPort())
    if os.path.isfile(mh_config.getCertFile()):
        logger.info("Certificate file " + mh_config.getCertFile() +
                    " exists, so using SSL")
        logger.info("serving at " + address + " over HTTPS")
    else:
        logger.info("Certificate file " + mh_config.getCertFile() +
                    " not found, so not using SSL")
        logger.info("serving at " + address + " over HTTP")
    if not is_protected():
        logger.warning("Endpoint is not protected by authentication")
    else:
        logger.info("Endpoint is protected by authentication")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
        logger.info('Server stopped')
