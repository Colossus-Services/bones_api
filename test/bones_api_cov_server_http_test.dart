@TestOn('vm')
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bones_api/bones_api_server.dart';
import 'package:bones_api/bones_api_test_vm.dart';
import 'package:path/path.dart' as pack_path;
import 'package:shelf/shelf.dart' show Response;
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

class _CovHttpAPIRoot extends APIRoot {
  _CovHttpAPIRoot(String name, [dynamic apiConfig])
    : super(name, '1.0.2', apiConfig: apiConfig);

  @override
  Set<APIModule> loadModules() => {_CovHttpModule(this)};
}

/// An [APIRoot] that only loads its modules after [gate] completes.
class _CovLazyAPIRoot extends APIRoot {
  final Completer<void> gate;
  final bool fail;

  _CovLazyAPIRoot(String name, this.gate, {this.fail = false})
    : super(name, '1.0.3');

  @override
  Future<Set<APIModule>> loadModules() async {
    await gate.future;
    if (fail) {
      throw StateError('Modules loading failure');
    }
    return {_CovHttpModule(this)};
  }
}

Future<void> _waitPortOpen(int port) async {
  for (var i = 0; i < 200; ++i) {
    try {
      var socket = await Socket.connect('localhost', port);
      socket.destroy();
      return;
    } catch (_) {
      await Future.delayed(Duration(milliseconds: 10));
    }
  }
  throw StateError("Port not opened: $port");
}

/// A rule refusing any request, authenticated or not.
class _RefuseRule extends APIRouteRule {
  const _RefuseRule();

  @override
  bool validate(APIRequest request) => false;

  @override
  Map<String, Object> toJson() => {'rule': 'refuse'};
}

class _CovHttpModule extends APIModule {
  _CovHttpModule(APIRoot apiRoot) : super(apiRoot, 'cov');

  @override
  void configure() {
    routes.any('ok', (request) => APIResponse.ok('OK:${request.method.name}'));

    routes.any(
      'json',
      (request) => APIResponse.ok({
        'a': 1,
        'b': [1, 2],
      }),
    );

    routes.any(
      'big',
      (request) => APIResponse.ok(
        List.generate(300, (i) => {'id': i, 'name': 'item $i'}),
      ),
    );

    routes.any('bigText', (request) => APIResponse.ok('TEXT ' * 500));

    // A `Future` payload:
    routes.any(
      'futureBig',
      (request) => APIResponse.ok(
        Future.delayed(
          Duration(milliseconds: 1),
          () => List.generate(300, (i) => {'id': i, 'name': 'item $i'}),
        ),
      ),
    );

    // A failing `Future` payload: resolved to another `APIResponse` (error).
    routes.any(
      'futureErrorBig',
      (request) => APIResponse.ok(
        Future<Object>.delayed(
          Duration(milliseconds: 1),
          () => throw StateError('FUTURE-FAILURE ${'x' * 2000}'),
        ),
      ),
    );

    // A `Stream` payload:
    routes.any(
      'stream',
      (request) => APIResponse.ok(
        Stream<List<int>>.fromIterable([
          for (var i = 0; i < 50; ++i) utf8.encode('chunk $i ' * 10),
        ]),
        mimeType: 'text/plain',
      ),
    );

    routes.any(
      'errorBig',
      (request) => APIResponse.error(
        error: {'errors': List.generate(100, (i) => 'error #$i')},
      ),
    );

    routes.any(
      'redirect',
      (request) => APIResponse.redirect(Uri.parse('http://example.com/x')),
    );

    routes.any(
      'redirectBad',
      (request) => APIResponse<String>(
        APIResponseStatus.REDIRECT,
        payload: 'not-an-uri',
      ),
    );

    routes.any('notModified', (request) => APIResponse.notModified());

    routes.any(
      'authRealm',
      (request) =>
          APIResponse.unauthorized(payload: 'need auth')
              .requireAuthentication(type: 'Bearer', realm: 'Cov'),
    );

    routes.any(
      'authDefault',
      (request) =>
          APIResponse.unauthorized(payload: 'need auth')
              .requireAuthentication(type: ' ', realm: 'X'),
    );

    routes.any(
      'authBlankRealm',
      (request) =>
          APIResponse.unauthorized(payload: 'need auth')
              .requireAuthentication(type: 'Bearer', realm: ' '),
    );

    // Not a `String` response: a rule's refusal can't be its payload.
    routes.any(
      'authenticated',
      (request) => APIResponse.ok([1, 2]),
      rules: [APIRouteAuthenticatedRule()],
    );

    routes.any(
      'refused',
      (request) => APIResponse.ok([1, 2]),
      rules: [_RefuseRule()],
    );

    // The authentication rule after another one (like a module's global
    // rules after a route's own ones):
    routes.any(
      'refusedAuthenticated',
      (request) => APIResponse.ok([1, 2]),
      rules: [_RefuseRule(), APIRouteAuthenticatedRule()],
    );

    routes.any(
      'bad',
      (request) => APIResponse.badRequest(payload: 'bad input'),
    );

    routes.any(
      'error',
      (request) => APIResponse.error(
        error: 'boom',
        stackTrace: StackTrace.fromString('#0 fake'),
      ),
    );

    routes.any(
      'errorNoStack',
      (request) => APIResponse.error(error: 'boom-no-stack'),
    );

    routes.any('throwAsync', (request) async {
      await Future.delayed(Duration(milliseconds: 1));
      throw StateError('async failure');
    });

    // Thrown in the call (caught by `APIModule.call`):
    routes.any('throwSync', (request) => throw StateError('sync failure'));

    routes.any('cyclic', (request) {
      var l = <Object?>[];
      l.add(l);
      return APIResponse.ok(l);
    });

    routes.any(
      'badError',
      (request) => APIResponse.badRequest(error: 'bad-error'),
    );

    routes.any(
      'conflict',
      (request) => APIResponse.conflict(error: 'already registered'),
    );

    routes.any('auth', (request) {
      request.authentication = APIAuthentication(
        APIToken('joe', token: 'TK123'),
        resumed: request.parameters['resumed'] == 'true',
      );
      return APIResponse.ok(
        'authenticated',
        headers: {
          if (request.parameters['preset'] == 'true') 'X-Access-Token': 'TK123',
        },
      );
    });

    routes.any('metrics', (request) {
      request.setMetric(
        'route-metric',
        duration: Duration(milliseconds: 2),
        description: 'Route',
      );
      return APIResponse.ok('with metrics');
    });

    routes.any(
      'etag',
      (request) => APIResponse.ok(
        'tagged',
        payloadETag: StrongEtag('abc'),
        cacheControl: CacheControl(maxAge: Duration(seconds: 30)),
        headers: {'server-timing': 'custom;dur=1'},
      ),
    );
  }
}

typedef _Res = ({int status, HttpHeaders headers, List<int> body});

Future<_Res> _request(
  String url, {
  String method = 'GET',
  Map<String, String>? headers,
  List<int>? body,
  bool noAcceptEncoding = false,
}) async {
  var client = HttpClient();
  client.autoUncompress = false;

  try {
    var req = await client.openUrl(method, Uri.parse(url));
    req.followRedirects = false;
    // `HttpClient` sends `Accept-Encoding: gzip` by default:
    if (noAcceptEncoding) {
      req.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    }
    headers?.forEach(req.headers.set);
    if (body != null) req.add(body);

    var res = await req.close();
    var bytes = await res.expand((e) => e).toList();

    return (status: res.statusCode, headers: res.headers, body: bytes);
  } finally {
    client.close(force: true);
  }
}

String _bodyStr(_Res res) {
  var bytes = res.body;
  switch (res.headers.value('content-encoding')) {
    case 'gzip':
      bytes = gzip.decode(bytes);
    case 'br':
      bytes = APIBrotli.decode(Uint8List.fromList(bytes));
  }
  return utf8.decode(bytes, allowMalformed: true);
}

void main() {
  group('APIServer HTTP', () {
    late APIServer apiServer;

    setUpAll(() async {
      var port = await resolveFreePort(6100);

      apiServer = APIServer(
        _CovHttpAPIRoot('cov-http'),
        'localhost',
        port,
        useSessionID: true,
        cookieless: false,
        logToConsole: false,
        maxPayloadLength: 1024 * 64,
      );

      expect(await apiServer.start(), isTrue);
      // Already started:
      expect(await apiServer.start(), isTrue);
    });

    tearDownAll(() async {
      await apiServer.stop();
      expect(apiServer.isStopped, isTrue);
      expect(await apiServer.waitStopped(), isTrue);
    });

    test('ok + session cookie + keep-alive', () async {
      var res = await _request(
        '${apiServer.url}cov/ok',
        headers: {'connection': 'Keep-Alive'},
      );
      expect(res.status, equals(200));
      expect(_bodyStr(res), equals('OK:GET'));
      expect(res.headers.value('set-cookie'), startsWith('SESSIONID='));
      expect(res.headers.value('x-api-server-worker'), equals('0/1'));
      expect(res.headers.value('keep-alive'), equals('timeout=10, max=1000'));
      expect(
        res.headers.value('server'),
        equals('Bones_API/${BonesAPI.VERSION}'),
      );

      var res2 = await _request(
        '${apiServer.url}cov/ok',
        headers: {'cookie': 'SESSIONID=abc123'},
      );
      expect(res2.status, equals(200));
      expect(res2.headers.value('set-cookie'), isNull);
    });

    test('HEAD', () async {
      var res = await _request('${apiServer.url}cov/ok', method: 'HEAD');
      expect(res.status, equals(200));
      expect(res.body, isEmpty);
    });

    test('json + gzip', () async {
      var res = await _request('${apiServer.url}cov/json');
      expect(res.status, equals(200));
      expect(res.headers.contentType?.mimeType, equals('application/json'));
      expect(
        json.decode(_bodyStr(res)),
        equals({
          'a': 1,
          'b': [1, 2],
        }),
      );

      var res2 = await _request(
        '${apiServer.url}cov/big',
        headers: {'accept-encoding': 'gzip'},
      );
      expect(res2.status, equals(200));
      expect(res2.headers.value('content-encoding'), equals('gzip'));
      expect(res2.headers.value('x-compression-ratio'), isNotNull);
      expect((json.decode(_bodyStr(res2)) as List).length, equals(300));
    });

    test('json + br', () async {
      var res = await _request(
        '${apiServer.url}cov/big',
        headers: {'accept-encoding': 'gzip, deflate, br'},
      );
      expect(res.status, equals(200));
      expect(res.headers.value('content-encoding'), equals('br'));
      expect(res.headers.value('content-length'), equals('${res.body.length}'));
      expect(res.headers.value('vary'), contains('Accept-Encoding'));
      expect(res.headers.value('vary'), contains('Origin'));
      // Compressed once, by `compressResponse` (not while encoding the JSON):
      expect(res.headers.value('server-timing'), contains(',br;dur='));
      expect(res.headers.value('server-timing'), isNot(contains('obj-json-')));
      expect((json.decode(_bodyStr(res)) as List).length, equals(300));

      // A higher `q` wins over the server order:
      var res2 = await _request(
        '${apiServer.url}cov/big',
        headers: {'accept-encoding': 'br;q=0.1, gzip;q=0.9'},
      );
      expect(res2.headers.value('content-encoding'), equals('gzip'));
      expect((json.decode(_bodyStr(res2)) as List).length, equals(300));
    });

    test('json: not compressed without `Accept-Encoding`', () async {
      var res = await _request(
        '${apiServer.url}cov/big',
        noAcceptEncoding: true,
      );
      expect(res.status, equals(200));
      expect(res.headers.value('content-encoding'), isNull);
      expect(res.headers.value('vary'), contains('Accept-Encoding'));
      expect((json.decode(utf8.decode(res.body)) as List).length, equals(300));

      var res2 = await _request(
        '${apiServer.url}cov/big',
        headers: {'accept-encoding': 'br;q=0, gzip;q=0'},
      );
      expect(res2.headers.value('content-encoding'), isNull);
      expect((json.decode(utf8.decode(res2.body)) as List).length, equals(300));
    });

    test('error with a large JSON error', () async {
      // Not compressed without `Accept-Encoding` (it was always GZip, and
      // without the `Content-Encoding` header):
      var res = await _request(
        '${apiServer.url}cov/errorBig',
        noAcceptEncoding: true,
      );
      expect(res.status, equals(500));
      expect(res.headers.value('content-encoding'), isNull);
      expect(
        (json.decode(utf8.decode(res.body)) as Map)['errors'],
        hasLength(100),
      );

      // Compressed once, with the header:
      for (var encoding in ['br', 'gzip']) {
        var res2 = await _request(
          '${apiServer.url}cov/errorBig',
          headers: {'accept-encoding': encoding},
        );
        expect(res2.status, equals(500));
        expect(res2.headers.value('content-encoding'), equals(encoding));
        expect(
          (json.decode(_bodyStr(res2)) as Map)['errors'],
          hasLength(100),
          reason: encoding,
        );
      }
    });

    test('`Future` payload: compressed', () async {
      for (var encoding in ['br', 'gzip']) {
        var res = await _request(
          '${apiServer.url}cov/futureBig',
          headers: {'accept-encoding': encoding},
        );
        expect(res.status, equals(200));
        expect(res.headers.value('content-encoding'), equals(encoding));
        expect(
          res.headers.value('content-length'),
          equals('${res.body.length}'),
        );
        expect((json.decode(_bodyStr(res)) as List).length, equals(300));
      }
    });

    test('failing `Future` payload: 500, compressed once', () async {
      // It used to hang: the error of a `Future` created in the `APIRoot`
      // call `Zone` was not delivered to `resolveBody`.
      var res = await _request(
        '${apiServer.url}cov/futureErrorBig',
        noAcceptEncoding: true,
      ).timeout(const Duration(seconds: 10));
      expect(res.status, equals(500));
      expect(res.headers.value('content-encoding'), isNull);
      expect(utf8.decode(res.body), contains('FUTURE-FAILURE'));

      for (var encoding in ['br', 'gzip']) {
        var res2 = await _request(
          '${apiServer.url}cov/futureErrorBig',
          headers: {'accept-encoding': encoding},
        ).timeout(const Duration(seconds: 10));
        expect(res2.status, equals(500));
        expect(res2.headers.value('content-encoding'), equals(encoding));
        expect(
          res2.headers.value('content-length'),
          equals('${res2.body.length}'),
        );
        expect(_bodyStr(res2), contains('FUTURE-FAILURE'), reason: encoding);
      }
    });

    test('`payloadZone`: a failing `Future` payload, `resolveBody`', () async {
      var apiRoot = apiServer.apiRoot;

      var r = await apiRoot.call(APIRequest.get('/cov/futureErrorBig'));
      expect(r.payload, isA<Future>());
      expect(r.payloadZone, isNotNull);
      expect(r.payloadZone, isNot(same(Zone.current)));

      // Received (not lost as an uncaught error of the call `Zone`):
      var body = await Future.value(APIServer.resolveBody(r.payload, r))
          .timeout(const Duration(seconds: 10));
      expect(body, isA<APIResponse>());
      var error = body as APIResponse;
      expect(error.status, equals(APIResponseStatus.ERROR));
      expect('${error.error}', contains('FUTURE-FAILURE'));

      // A successful `Future` payload:
      var rOk = await apiRoot.call(APIRequest.get('/cov/futureBig'));
      expect(rOk.payloadZone, isNotNull);
      var bodyOk = await Future.value(
        APIServer.resolveBody(
          rOk.payload,
          rOk,
          compression: APIResponseCompression.none,
        ),
      );
      expect(
        (json.decode(utf8.decode(bodyOk as List<int>)) as List).length,
        equals(300),
      );

      // Not a `Future` payload: no `payloadZone`, `runInPayloadZone` runs
      // in the current `Zone`.
      var rText = await apiRoot.call(APIRequest.get('/cov/bigText'));
      expect(rText.payloadZone, isNull);
      expect(rText.runInPayloadZone(() => Zone.current), same(Zone.current));
      expect(r.runInPayloadZone(() => Zone.current), same(r.payloadZone));
    });

    test('`Stream` payload: compressed (buffered)', () async {
      var expected = [for (var i = 0; i < 50; ++i) 'chunk $i ' * 10].join();

      var res = await _request(
        '${apiServer.url}cov/stream',
        headers: {'accept-encoding': 'br'},
      );
      expect(res.status, equals(200));
      expect(res.headers.value('content-encoding'), equals('br'));
      expect(_bodyStr(res), equals(expected));

      var res2 = await _request(
        '${apiServer.url}cov/stream',
        noAcceptEncoding: true,
      );
      expect(res2.headers.value('content-encoding'), isNull);
      expect(utf8.decode(res2.body), equals(expected));
    });

    test('HEAD of a large JSON: no body, not compressed', () async {
      var res = await _request(
        '${apiServer.url}cov/big',
        method: 'HEAD',
        headers: {'accept-encoding': 'br, gzip'},
      );
      expect(res.status, equals(200));
      expect(res.headers.value('content-encoding'), isNull);
      expect(res.body, isEmpty);
    });

    test('compression pool: sized by the workers', () {
      // Configured by the `APIServerWorker` start:
      expect(
        compressionIsolatePool.maxIsolates,
        equals(
          APIIsolatePool.defaultMaxIsolatesFor(workers: apiServer.totalWorkers),
        ),
      );
      expect(compressionIsolatePool.maxIsolates, greaterThanOrEqualTo(2));
    });

    test('text + br', () async {
      var res = await _request(
        '${apiServer.url}cov/bigText',
        headers: {'accept-encoding': 'br'},
      );
      expect(res.status, equals(200));
      expect(res.headers.value('content-encoding'), equals('br'));
      expect(res.headers.value('vary'), contains('Accept-Encoding'));
      expect(res.headers.value('server-timing'), contains('br;dur='));
      expect(_bodyStr(res), equals('TEXT ' * 500));

      var res2 = await _request(
        '${apiServer.url}cov/bigText',
        noAcceptEncoding: true,
      );
      expect(res2.headers.value('content-encoding'), isNull);
      expect(utf8.decode(res2.body), equals('TEXT ' * 500));
    });

    test('redirect', () async {
      var res = await _request('${apiServer.url}cov/redirect');
      expect(res.status, equals(307));
      expect(res.headers.value('location'), equals('http://example.com/x'));
      expect(_bodyStr(res), contains("Redirecting to: <a href='http"));

      var res2 = await _request('${apiServer.url}cov/redirectBad');
      expect(res2.status, equals(400));
      expect(_bodyStr(res2), equals('Invalid redirect URL: not-an-uri'));
    });

    test('notModified', () async {
      var res = await _request('${apiServer.url}cov/notModified');
      expect(res.status, equals(304));
      expect(res.body, isEmpty);
    });

    test('unauthorized with WWW-Authenticate', () async {
      var res = await _request('${apiServer.url}cov/authRealm');
      expect(res.status, equals(401));
      expect(
        res.headers.value('www-authenticate'),
        equals('Bearer realm="Cov"'),
      );
      expect(_bodyStr(res), equals('need auth'));

      var res2 = await _request('${apiServer.url}cov/authDefault');
      expect(res2.status, equals(401));
      expect(res2.headers.value('www-authenticate'), equals('Basic realm="X"'));

      // A blank realm: the default one.
      var res3 = await _request('${apiServer.url}cov/authBlankRealm');
      expect(res3.status, equals(401));
      expect(
        res3.headers.value('www-authenticate'),
        equals('Bearer realm="API"'),
      );
    });

    test('route rules: not authenticated (401) vs refused (403)', () async {
      // No credential, or an invalid token: 401 + `Bearer` (no browser
      // prompt, unlike `Basic`), with the error as the body.
      for (var headers in [
        <String, String>{},
        {'authorization': 'Bearer invalid-token'},
      ]) {
        var res = await _request(
          '${apiServer.url}cov/authenticated',
          headers: headers,
        );
        expect(res.status, equals(401), reason: '$headers');
        expect(
          res.headers.value('www-authenticate'),
          equals('Bearer realm="API"'),
        );
        expect(_bodyStr(res), equals('UNAUTHORIZED: Not authenticated'));
      }

      // Refused by a rule that is not about authentication: 403.
      var res = await _request('${apiServer.url}cov/refused');
      expect(res.status, equals(403));
      expect(res.headers.value('www-authenticate'), isNull);

      // Not authenticated, with the authentication rule after another one
      // refusing it: still 401 (not only the first rule refusing it).
      var res2 = await _request('${apiServer.url}cov/refusedAuthenticated');
      expect(res2.status, equals(401));
      expect(
        res2.headers.value('www-authenticate'),
        equals('Bearer realm="API"'),
      );
    });

    test('bad request + errors', () async {
      var res = await _request('${apiServer.url}cov/bad');
      expect(res.status, equals(400));
      expect(_bodyStr(res), equals('bad input'));

      var res2 = await _request('${apiServer.url}cov/error');
      expect(res2.status, equals(500));
      // Not in development: its stack trace not sent (see the development
      // group below).
      expect(_bodyStr(res2), equals('boom'));
      expect(res2.headers.contentType?.mimeType, equals('text/plain'));

      var res3 = await _request('${apiServer.url}cov/errorNoStack');
      expect(res3.status, equals(500));
      expect(_bodyStr(res3), equals('boom-no-stack'));

      var res4 = await _request('${apiServer.url}cov/throwAsync');
      expect(res4.status, equals(500));
      expect(_bodyStr(res4), contains('async failure'));
      // Not in development: no stack trace (only in the server's log).
      expect(_bodyStr(res4), isNot(contains('.dart')));

      var res4b = await _request('${apiServer.url}cov/throwSync');
      expect(res4b.status, equals(500));
      expect(_bodyStr(res4b), equals('ERROR: Bad state: sync failure'));

      var res5 = await _request('${apiServer.url}cov/cyclic');
      expect(res5.status, equals(500));
      expect(_bodyStr(res5), contains('ERROR while encoding payload to JSON'));
    });

    test('etag + cache-control + server-timing', () async {
      var res = await _request('${apiServer.url}cov/etag');
      expect(res.status, equals(200));
      expect(_bodyStr(res), equals('tagged'));
      expect(res.headers.value('etag'), equals('"abc"'));
      expect(res.headers.value('cache-control'), contains('max-age=30'));
      expect(res.headers.value('server-timing'), startsWith('custom;dur=1, '));
    });

    test('bad request with error', () async {
      var res = await _request('${apiServer.url}cov/badError');
      expect(res.status, equals(400));
      expect(_bodyStr(res), equals('bad-error'));
    });

    test('conflict: 409 with its error', () async {
      var res = await _request('${apiServer.url}cov/conflict');
      expect(res.status, equals(409));
      expect(_bodyStr(res), equals('already registered'));
      // As a client parses it:
      expect(parseAPIResponseStatus(res.status), APIResponseStatus.CONFLICT);
    });

    test('authentication: X-Access-Token', () async {
      var res = await _request('${apiServer.url}cov/auth');
      expect(res.status, equals(200));
      expect(res.headers.value('x-access-token'), equals('TK123'));

      // Sent by the client (request `Authorization`): not sent back.
      var res1 = await _request(
        '${apiServer.url}cov/auth',
        headers: {'authorization': 'Bearer TK123'},
      );
      expect(res1.status, equals(200));
      expect(res1.headers['x-access-token'], isNull);

      // Another token in the request `Authorization`: sent.
      var res1b = await _request(
        '${apiServer.url}cov/auth',
        headers: {'authorization': 'Bearer OTHER'},
      );
      expect(res1b.status, equals(200));
      expect(res1b.headers.value('x-access-token'), equals('TK123'));

      // Already set by the route: not duplicated.
      var res2 = await _request('${apiServer.url}cov/auth?preset=true');
      expect(res2.status, equals(200));
      expect(res2.headers['x-access-token'], equals(['TK123']));

      // Resumed session: always sent:
      var res3 = await _request(
        '${apiServer.url}cov/auth?resumed=true',
        headers: {'authorization': 'Bearer TK123'},
      );
      expect(res3.status, equals(200));
      expect(res3.headers.value('x-access-token'), equals('TK123'));
    });

    test('request metrics', () async {
      var res = await _request('${apiServer.url}cov/metrics');
      expect(res.status, equals(200));
      expect(res.headers.value('server-timing'), contains('route-metric;dur='));
      expect(res.headers.value('server-timing'), contains('desc="Route"'));
      expect(res.headers.value('server-timing'), contains('API-call;dur='));
    });

    test('OPTIONS', () async {
      var res = await _request(
        '${apiServer.url}cov/ok',
        method: 'OPTIONS',
        headers: {'origin': 'http://foo.com'},
      );
      expect(res.status, equals(200));
      expect(
        res.headers.value('access-control-allow-origin'),
        equals('http://foo.com'),
      );

      var res2 = await _request(
        '${apiServer.url}unknownModule/x',
        method: 'OPTIONS',
      );
      expect(res2.status, equals(404));
    });

    test('a request error: its secrets masked', () async {
      // Rejected before an `APIRequest` is built: described from the HTTP
      // request (logged, and in the `500` body).
      var res = await _request(
        '${apiServer.url}cov/ok?page=2&access_token=QUERY-SECRET',
        method: 'POST',
        headers: {
          'content-type': 'application/octet-stream',
          'authorization': 'Bearer BEARER-SECRET',
          'cookie': 'session=COOKIE-SECRET',
          'x-api-key': 'APIKEY-SECRET',
        },
        body: List<int>.filled(1024 * 65, 1),
      );
      expect(res.status, equals(500));

      var body = _bodyStr(res);
      expect(body, contains('ERROR processing request'));
      expect(body, contains('?[page, access_token]'));
      expect(body, contains('authorization: Bearer <masked>'));
      expect(body, contains('cookie: <masked: session>'));
      expect(body, contains('x-api-key: <masked>'));
      for (var secret in [
        'QUERY-SECRET',
        'BEARER-SECRET',
        'COOKIE-SECRET',
        'APIKEY-SECRET',
      ]) {
        expect(body, isNot(contains(secret)), reason: secret);
      }

      // Not in development: no stack trace.
      expect(apiServer.sendsStackTraces, isFalse);
      expect(body, isNot(contains('.dart')));
    });

    test('payload errors', () async {
      var res = await _request(
        '${apiServer.url}cov/ok',
        method: 'POST',
        headers: {'content-type': 'application/octet-stream'},
        body: List<int>.filled(1024 * 65, 1),
      );
      expect(res.status, equals(500));
      expect(_bodyStr(res), contains('ERROR processing request'));
      expect(_bodyStr(res), contains('exceeds `maxPayloadLength`'));

      // With `Content-Length`: rejected before reading the payload.
      var bigPayload = List<int>.filled(1024 * 65, 1);
      var res1 = await _request(
        '${apiServer.url}cov/ok',
        method: 'POST',
        headers: {
          'content-type': 'application/octet-stream',
          'content-length': '${bigPayload.length}',
        },
        body: bigPayload,
      );
      expect(res1.status, equals(500));
      expect(_bodyStr(res1), contains('METHOD: POST'));
      expect(_bodyStr(res1), contains('Content-Length: ${bigPayload.length}'));
      expect(_bodyStr(res1), contains('HEADERS:'));

      var res2 = await _request(
        '${apiServer.url}cov/ok',
        headers: {'authorization': 'Digest abc'},
      );
      expect(res2.status, equals(500));
      expect(_bodyStr(res2), contains('Unsupported `Authorization` type'));
    });

    test('getURL / getURLAsString / getURLAsByteArray', () async {
      var res = await getURL('${apiServer.url}cov/ok');
      expect(res.status, equals(200));
      expect(res.bodyAsString, equals('OK:GET'));

      var res2 = await getURL('${apiServer.url}cov/ok', method: 'POST');
      expect(res2.bodyAsString, equals('OK:POST'));

      var s = await getURLAsString('${apiServer.url}cov/ok', method: 'PUT');
      expect(s, equals('OK:PUT'));

      var bs = await getURLAsByteArray('${apiServer.url}cov/ok');
      expect(utf8.decode(bs!), equals('OK:GET'));

      var closedPort = await resolveFreePort(6900);
      expect(await getURLAsString('http://localhost:$closedPort/x'), isNull);
      expect(await getURLAsByteArray('http://localhost:$closedPort/x'), isNull);
    });
  });

  group('APIServer HTTP (development)', () {
    test('a 500 with its stack trace', () async {
      var port = await resolveFreePort(6250);

      var apiServer = APIServer(
        _CovHttpAPIRoot('cov-http-dev', {'development': true}),
        'localhost',
        port,
        logToConsole: false,
        maxPayloadLength: 1024,
      );

      await apiServer.start();
      addTearDown(apiServer.stop);

      expect(apiServer.sendsStackTraces, isTrue);

      var resError = await _request('${apiServer.url}cov/error');
      expect(resError.status, equals(500));
      expect(_bodyStr(resError), equals('boom\n#0 fake'));

      for (var route in ['throwSync', 'throwAsync']) {
        var res = await _request('${apiServer.url}cov/$route');
        expect(res.status, equals(500));
        expect(_bodyStr(res), contains('failure'), reason: route);
        expect(_bodyStr(res), contains('.dart'), reason: route);
      }

      // Failing before its `APIRequest` (a payload over `maxPayloadLength`):
      var res = await _request(
        '${apiServer.url}cov/ok',
        method: 'POST',
        headers: {'content-type': 'application/octet-stream'},
        body: List<int>.filled(2048, 1),
      );
      expect(res.status, equals(500));
      expect(_bodyStr(res), contains('exceeds `maxPayloadLength`'));
      expect(_bodyStr(res), contains('.dart'));
    });
  });

  group('APIServer HTTP (cookieless + delay)', () {
    test('serverResponseDelay', () async {
      var port = await resolveFreePort(6200);

      var apiServer = APIServer(
        _CovHttpAPIRoot('cov-http-delay'),
        'localhost',
        port,
        cookieless: true,
        logToConsole: false,
        logQueue: true,
        serverResponseDelay: Duration(milliseconds: 20),
      );

      await apiServer.start();
      addTearDown(apiServer.stop);

      var init = DateTime.now();
      var res = await _request(
        '${apiServer.url}cov/ok',
        headers: {'cookie': 'SESSIONID=abc'},
      );
      var elapsed = DateTime.now().difference(init);

      expect(res.status, equals(200));
      expect(_bodyStr(res), equals('OK:GET'));
      expect(res.headers.value('set-cookie'), isNull);
      expect(
        res.headers.value(APIServer.headerXCookielessServer),
        equals(APIServer.headerXCookielessServerValue),
      );
      expect(elapsed.inMilliseconds, greaterThanOrEqualTo(20));
    });
  });

  group('APIServer initialization', () {
    test('request while initializing', () async {
      var port = await resolveFreePort(6500);
      var gate = Completer<void>();

      var apiServer = APIServer(
        _CovLazyAPIRoot('cov-http-lazy', gate),
        'localhost',
        port,
        logToConsole: false,
      );

      var startAsync = apiServer.start();
      expect(apiServer.isStarting, isTrue);

      await _waitPortOpen(port);

      var resAsync = _request('${apiServer.url}cov/ok');

      await Future.delayed(Duration(milliseconds: 50));
      gate.complete();

      expect(await startAsync, isTrue);
      expect(apiServer.isStarting, isFalse);

      var res = await resAsync;
      expect(res.status, equals(200));
      expect(_bodyStr(res), equals('OK:GET'));
      expect(
        res.headers.value('server-timing'),
        contains('APIServerWorker-initialization;dur='),
      );

      await apiServer.stop();
    });

    test('initialization failure', () async {
      var port = await resolveFreePort(6600);
      var gate = Completer<void>();

      var apiRoot = _CovLazyAPIRoot('cov-http-lazy-fail', gate, fail: true);

      var apiServer = APIServer(
        apiRoot,
        'localhost',
        port,
        logToConsole: false,
      );

      var startAsync = apiServer.start();

      await _waitPortOpen(port);

      var resAsync = _request('${apiServer.url}cov/ok');

      await Future.delayed(Duration(milliseconds: 50));
      gate.complete();

      var ok = await startAsync.then<bool>((ok) => ok, onError: (e) => false);
      expect(ok, isFalse);

      var res = await resAsync;
      expect(res.status, greaterThanOrEqualTo(500));

      await apiServer.stop();
      apiRoot.close();
    });

    test("Let's Encrypt without certificates", () async {
      var leDir = await Directory.systemTemp.createTemp('bones_api_cov_le_');
      var docRoot = await Directory.systemTemp.createTemp('bones_api_cov_le_');
      addTearDown(() async {
        await docRoot.delete(recursive: true);
        if (leDir.existsSync()) await leDir.delete(recursive: true);
      });

      var port = await resolveFreePort(6650);

      var apiRoot = _CovHttpAPIRoot('cov-http-le');

      var apiServer = APIServer(
        apiRoot,
        'localhost',
        port,
        securePort: port + 1,
        letsEncrypt: true,
        letsEncryptDirectory: leDir.path,
        domains: {'cov-test.local': docRoot.path},
        logToConsole: false,
      );

      expect(apiServer.canUseLetsEncrypt, isTrue);
      expect(apiServer.domains, equals(['cov-test.local']));
      expect(apiServer.toString(), contains('letsEncrypt: true @staging'));

      // No certificates in the directory and not allowed to request them
      // (no network access is attempted):
      var error = await apiServer.start().then<Object?>(
        (ok) => ok,
        onError: (e) => e,
      );
      expect(error, isA<StateError>());
      expect(
        '$error',
        contains(
          '`requestCertificate` is `false`, can\'t request certificates',
        ),
      );

      apiRoot.close();
    });

    test(
      "Let's Encrypt directory removed after the worker's constructor",
      () async {
        var leDir = await Directory.systemTemp.createTemp('bones_api_cov_le2_');
        var docRoot = await Directory.systemTemp.createTemp(
          'bones_api_cov_le2_',
        );
        addTearDown(() async {
          await docRoot.delete(recursive: true);
          if (leDir.existsSync()) await leDir.delete(recursive: true);
        });

        var port = await resolveFreePort(6670);

        var apiRoot = _CovHttpAPIRoot('cov-http-le2');
        addTearDown(apiRoot.close);

        // An `APIServer` creates its workers on `start` (each one resolving,
        // and creating, the directory): only a worker started after the
        // directory is removed reaches the check.
        var worker = APIServerWorker(
          0,
          apiRoot,
          name: 'LE',
          version: '1.0',
          address: 'localhost',
          port: port,
          securePort: port + 1,
          letsEncrypt: true,
          letsEncryptDirectory: leDir.path,
          domains: {'cov-test.local': docRoot.path},
        );

        expect(worker.canUseLetsEncrypt, isTrue);

        await leDir.delete(recursive: true);

        var error = await worker.start().then<Object?>(
          (ok) => ok,
          onError: (e) => e,
        );
        expect(error, isA<StateError>());
        expect('$error', contains("Let's Encrypt directory doesn't exists"));
      },
    );

    test('restricted CORS + log queue + properties', () async {
      var port = await resolveFreePort(6700);

      var apiRoot = _CovHttpAPIRoot(
        'cov-http-cors',
        APIConfig({
          'properties': {'cov.prop.str': 'x', 'cov.prop.num': 1, 'bad': []},
        }),
      );

      var apiServer = APIServer(
        apiRoot,
        'localhost',
        port,
        logToConsole: true,
        logQueue: false,
        crossOrigin: APICrossOriginConfig(
          api: APICORSConfig(
            allowOrigin: ['https://only.com'],
            allowMethods: [],
          ),
        ),
      );

      await apiServer.start();
      addTearDown(apiServer.stop);

      expect(APIPlatform.get().getProperty('cov.prop.str'), equals('x'));
      expect(APIPlatform.get().getProperty('cov.prop.num'), equals('1'));

      var res = await _request(
        '${apiServer.url}cov/ok',
        headers: {'origin': 'https://other.com'},
      );
      expect(res.status, equals(200));
      expect(res.headers.value('access-control-allow-origin'), isNull);
      expect(res.headers.value('access-control-allow-methods'), isNull);

      var res2 = await _request(
        '${apiServer.url}cov/ok',
        headers: {'origin': 'https://only.com'},
      );
      expect(
        res2.headers.value('access-control-allow-origin'),
        equals('https://only.com'),
      );
    });
  });

  group('APIServerWorker', () {
    late Directory docRoot;

    setUp(() async {
      docRoot = await Directory.systemTemp.createTemp('bones_api_cov_wk_');
      File(pack_path.join(docRoot.path, 'index.html'))
          .writeAsStringSync('<html>WORKER</html>');
    });

    tearDown(() => docRoot.delete(recursive: true));

    test('direct usage', () async {
      var apiRoot = _CovHttpAPIRoot('cov-http-worker');
      addTearDown(apiRoot.close);

      var worker = APIServerWorker(
        1,
        apiRoot,
        name: 'W',
        version: '1.0',
        address: 'localhost',
        port: 6999,
        securePort: 7443,
        domains: {RegExp(r'.*'): docRoot, 'w.com': docRoot},
        totalWorkers: 2,
        cookieless: true,
        longLivedStaticFilesCached: ['/a.js', RegExp(r'\.png$')],
      );

      expect(worker.isMainWorker, isFalse);
      expect(worker.isAuxiliaryWorker, isTrue);
      expect(worker.hasMultipleWorkers, isTrue);
      expect(worker.workerDebugName, startsWith('APIServerWorker#'));
      expect(worker.serverName, equals('W/1.0'));

      var str = worker.toString();
      expect(str, startsWith('APIServerWorker{ apiRoot: cov-http-worker'));
      expect(str, contains('securePort: 7443'));
      expect(str, contains('letsEncrypt: false'));
      expect(str, contains('r/.*/='));
      expect(str, contains('`w.com`='));

      expect(worker.isLongLivedStaticFileCached('a.js'), isTrue);
      expect(worker.isLongLivedStaticFileCached('/img/x.png'), isTrue);
      expect(worker.isLongLivedStaticFileCached('/b.js'), isFalse);

      var withCookie = Response.ok(
        'x',
        headers: {'set-cookie': 'a=1', 'x-foo': 'bar'},
      );
      var noCookie = worker.removeStaticFileCookies(withCookie);
      expect(noCookie.headers['set-cookie'], isNull);
      expect(noCookie.headers['x-foo'], equals('bar'));

      var plain = Response.ok('x');
      expect(identical(worker.removeStaticFileCookies(plain), plain), isTrue);

      // Static file served through `APIRoot.call` (no shelf `Request`):
      var res = await apiRoot.call(
        APIRequest(
          APIRequestMethod.GET,
          '/index.html',
          requestedUri: Uri.parse('http://localhost/index.html'),
        ),
      );
      expect(res.status, equals(APIResponseStatus.OK));

      var worker2 = APIServerWorker(
        0,
        apiRoot,
        name: 'W2',
        version: '1.0',
        cookieless: false,
      );
      expect(worker2.isMainWorker, isTrue);
      expect(worker2.hasMultipleWorkers, isFalse);
      expect(worker2.toString(), isNot(contains('domains:')));
      expect(
        identical(worker2.removeStaticFileCookies(withCookie), withCookie),
        isTrue,
      );
    });
  });

  group('APIServer static files', () {
    late Directory docRoot;
    late APIServer apiServer;

    setUpAll(() async {
      docRoot = await Directory.systemTemp.createTemp('bones_api_cov_www_');

      File(pack_path.join(docRoot.path, 'index.html'))
          .writeAsStringSync('<html><body>INDEX</body></html>');
      File(pack_path.join(docRoot.path, 'style.css'))
          .writeAsStringSync('body { color: red; }');
      File(pack_path.join(docRoot.path, 'data.txt'))
          .writeAsStringSync('DATA ' * 500);

      Directory(pack_path.join(docRoot.path, 'sub')).createSync();
      File(pack_path.join(docRoot.path, 'sub', 'index.html'))
          .writeAsStringSync('<html><body>SUB</body></html>');

      var port = await resolveFreePort(6300);

      apiServer = APIServer(
        _CovHttpAPIRoot('cov-http-static'),
        'localhost',
        port,
        documentRoot: docRoot.path,
        cookieless: true,
        logToConsole: false,
        longLivedStaticFilesCached: ['/index.html', RegExp(r'\.css$')],
        longLivedStaticFilesCacheControl: 'max-age=7777',
        staticFilesCacheControl: 'max-age=11',
        crossOrigin: APICrossOriginConfig(
          staticFiles: APICrossOriginPolicies(
            embedderPolicy: 'require-corp',
            resourcePolicy: 'same-site',
          ),
        ),
      );

      await apiServer.start();
    });

    tearDownAll(() async {
      await apiServer.stop();
      await docRoot.delete(recursive: true);
    });

    test('long-lived + policies', () async {
      var res = await _request('${apiServer.url}index.html');
      expect(res.status, equals(200));
      expect(_bodyStr(res), contains('INDEX'));
      expect(res.headers.value('cache-control'), equals('max-age=7777'));
      expect(
        res.headers.value('cross-origin-embedder-policy'),
        equals('require-corp'),
      );
      expect(
        res.headers.value('cross-origin-opener-policy'),
        equals(APICrossOriginPolicies.defaultOpenerPolicy),
      );
      expect(
        res.headers.value('cross-origin-resource-policy'),
        equals('same-site'),
      );
      expect(
        res.headers.value(APIServer.headerXCookielessServer),
        equals(APIServer.headerXCookielessServerValue),
      );

      var res2 = await _request('${apiServer.url}style.css');
      expect(res2.status, equals(200));
      expect(res2.headers.value('cache-control'), equals('max-age=7777'));
      expect(res2.headers.value('cross-origin-opener-policy'), isNull);
      expect(
        res2.headers.value('cross-origin-resource-policy'),
        equals('same-site'),
      );

      var res3 = await _request(
        '${apiServer.url}data.txt',
        headers: {'accept-encoding': 'gzip'},
      );
      expect(res3.status, equals(200));
      expect(res3.headers.value('cache-control'), equals('max-age=11'));
      expect(_bodyStr(res3), startsWith('DATA DATA'));

      // Cached response:
      var res4 = await _request('${apiServer.url}data.txt');
      expect(res4.status, equals(200));
      expect(_bodyStr(res4), startsWith('DATA DATA'));

      var res5 = await _request('${apiServer.url}sub/');
      expect(res5.status, equals(200));
      expect(_bodyStr(res5), contains('SUB'));

      var res6 = await _request('${apiServer.url}missing.txt');
      expect(res6.status, equals(404));

      var res7 = await _request('${apiServer.url}missing.txt');
      expect(res7.status, equals(404));
    });

    test('br + cached alternatives', () async {
      var data = 'DATA ' * 500;

      for (var i = 0; i < 2; ++i) {
        var resBr = await _request(
          '${apiServer.url}data.txt',
          headers: {'accept-encoding': 'gzip, br'},
        );
        expect(resBr.status, equals(200));
        expect(resBr.headers.value('content-encoding'), equals('br'));
        expect(resBr.headers.value('vary'), contains('Accept-Encoding'));
        expect(_bodyStr(resBr), equals(data));

        var resGz = await _request(
          '${apiServer.url}data.txt',
          headers: {'accept-encoding': 'gzip'},
        );
        expect(resGz.headers.value('content-encoding'), equals('gzip'));
        expect(_bodyStr(resGz), equals(data));

        var resNone = await _request(
          '${apiServer.url}data.txt',
          noAcceptEncoding: true,
        );
        expect(resNone.headers.value('content-encoding'), isNull);
        expect(utf8.decode(resNone.body), equals(data));
      }
    });

    test('HEAD: not compressed, keeps the `Content-Length`', () async {
      var length = File(pack_path.join(docRoot.path, 'data.txt')).lengthSync();

      for (var i = 0; i < 2; ++i) {
        var res = await _request(
          '${apiServer.url}data.txt',
          method: 'HEAD',
          headers: {'accept-encoding': 'br'},
        );
        expect(res.status, equals(200));
        expect(res.headers.value('content-encoding'), isNull);
        expect(res.headers.value('content-length'), equals('$length'));
        expect(res.headers.value('vary'), contains('Accept-Encoding'));
        expect(res.body, isEmpty);
      }
    });

    test('large file: br (q9+, encoded in an `Isolate`)', () async {
      // Over `APIBrotli.isolateMinLength(9)`:
      var data = List.generate(
        3000,
        (i) => 'line $i: ${'abc' * (i % 37)} ${i * 7919 % 10007}',
      ).join('\n');
      expect(data.length, greaterThan(APIBrotli.isolateMinLength(9)));

      File(pack_path.join(docRoot.path, 'large.txt')).writeAsStringSync(data);

      // Concurrent requests:
      var responses = await Future.wait([
        for (var i = 0; i < 3; ++i)
          _request(
            '${apiServer.url}large.txt',
            headers: {'accept-encoding': 'br'},
          ),
      ]);

      for (var res in responses) {
        expect(res.status, equals(200));
        expect(res.headers.value('content-encoding'), equals('br'));
        expect(_bodyStr(res), equals(data));
      }

      // Cached alternatives (identity and gzip, from the br content):
      var resGz = await _request(
        '${apiServer.url}large.txt',
        headers: {'accept-encoding': 'gzip'},
      );
      expect(resGz.headers.value('content-encoding'), equals('gzip'));
      expect(_bodyStr(resGz), equals(data));

      var resNone = await _request(
        '${apiServer.url}large.txt',
        noAcceptEncoding: true,
      );
      expect(resNone.headers.value('content-encoding'), isNull);
      expect(utf8.decode(resNone.body), equals(data));
    });
  });

  group('APIServer HTTP (compressionEncodings)', () {
    late Directory docRoot;
    late APIServer apiServer;

    setUpAll(() async {
      docRoot = await Directory.systemTemp.createTemp('bones_api_cov_www_');
      File(pack_path.join(docRoot.path, 'data.txt'))
          .writeAsStringSync('DATA ' * 500);

      var port = await resolveFreePort(6350);

      apiServer = APIServer(
        _CovHttpAPIRoot('cov-http-gzip-only'),
        'localhost',
        port,
        documentRoot: docRoot.path,
        logToConsole: false,
        compressionEncodings: [APIContentEncoding.gzip],
        brotliQuality: 2,
      );

      await apiServer.start();
    });

    tearDownAll(() async {
      await apiServer.stop();
      await docRoot.delete(recursive: true);
    });

    test('gzip only', () async {
      expect(apiServer.compressionEncodings, equals([APIContentEncoding.gzip]));
      expect(apiServer.brotliQuality, equals(2));

      for (var path in ['cov/big', 'cov/bigText', 'data.txt']) {
        var res = await _request(
          '${apiServer.url}$path',
          headers: {'accept-encoding': 'br'},
        );
        expect(res.status, equals(200), reason: path);
        expect(res.headers.value('content-encoding'), isNull, reason: path);

        var res2 = await _request(
          '${apiServer.url}$path',
          headers: {'accept-encoding': 'br, gzip'},
        );
        expect(
          res2.headers.value('content-encoding'),
          equals('gzip'),
          reason: path,
        );
        expect(_bodyStr(res2), isNotEmpty, reason: path);
      }
    });
  });

  group('APIServer HTTP (compressionEncodings: br)', () {
    late Directory docRoot;
    late APIServer serverBr;

    setUpAll(() async {
      docRoot = await Directory.systemTemp.createTemp('bones_api_cov_www_');
      File(pack_path.join(docRoot.path, 'data.txt'))
          .writeAsStringSync('DATA ' * 500);

      serverBr = APIServer(
        _CovHttpAPIRoot('cov-http-br-only'),
        'localhost',
        await resolveFreePort(6360),
        documentRoot: docRoot.path,
        logToConsole: false,
        compressionEncodings: [APIContentEncoding.br],
      );
      await serverBr.start();
    });

    tearDownAll(() async {
      await serverBr.stop();
      await docRoot.delete(recursive: true);
    });

    test('br only: no GZip (also no `HttpServer.autoCompress`)', () async {
      expect(serverBr.compressionEncodings, equals([APIContentEncoding.br]));

      // Small and large responses, API and static files:
      for (var path in ['cov/ok', 'cov/json', 'cov/big', 'data.txt']) {
        var res = await _request(
          '${serverBr.url}$path',
          headers: {'accept-encoding': 'gzip'},
        );
        expect(res.status, equals(200), reason: path);
        expect(res.headers.value('content-encoding'), isNull, reason: path);
        expect(utf8.decode(res.body), isNotEmpty, reason: path);

        var res2 = await _request(
          '${serverBr.url}$path',
          headers: {'accept-encoding': 'gzip, br'},
        );
        expect(
          res2.headers.value('content-encoding'),
          path == 'cov/ok' || path == 'cov/json' ? isNull : equals('br'),
          reason: path,
        );
        expect(_bodyStr(res2), isNotEmpty, reason: path);
      }
    });
  });

  group('APIServer HTTP (compressionEncodings: none)', () {
    late Directory docRoot;
    late APIServer serverNone;

    setUpAll(() async {
      docRoot = await Directory.systemTemp.createTemp('bones_api_cov_www_');
      File(pack_path.join(docRoot.path, 'data.txt'))
          .writeAsStringSync('DATA ' * 500);

      serverNone = APIServer(
        _CovHttpAPIRoot('cov-http-none'),
        'localhost',
        await resolveFreePort(6370),
        documentRoot: docRoot.path,
        logToConsole: false,
        compressionEncodings: const [],
      );
      await serverNone.start();
    });

    tearDownAll(() async {
      await serverNone.stop();
      await docRoot.delete(recursive: true);
    });

    test('none: never compressed', () async {
      expect(serverNone.compressionEncodings, isEmpty);

      for (var path in ['cov/ok', 'cov/big', 'cov/bigText', 'data.txt']) {
        var res = await _request(
          '${serverNone.url}$path',
          headers: {'accept-encoding': 'br, gzip, deflate'},
        );
        expect(res.status, equals(200), reason: path);
        expect(res.headers.value('content-encoding'), isNull, reason: path);
        expect(
          res.headers.value('vary') ?? '',
          isNot(contains('Accept-Encoding')),
          reason: path,
        );
        expect(utf8.decode(res.body), isNotEmpty, reason: path);
      }
    });
  });

  group('APIServer multiple workers', () {
    test('totalWorkers: 2', () async {
      var port = await resolveFreePort(6400);

      // Created in the test's `Zone` (not `Zone.root`): the `APIRoot` sent to
      // the worker `Isolate` holds no `Zone` (unsendable) before its
      // initialization.
      expect(identical(Zone.current, Zone.root), isFalse);
      var apiRoot = _CovHttpAPIRoot('cov-http-workers');

      var apiServer = APIServer(
        apiRoot,
        'localhost',
        port,
        totalWorkers: 2,
        logToConsole: false,
      );

      expect(apiServer.totalWorkers, equals(2));

      expect(await apiServer.start(), isTrue);

      var workers = <String>{};
      for (var i = 0; i < 10; ++i) {
        var res = await _request('${apiServer.url}cov/ok');
        expect(res.status, equals(200));
        expect(_bodyStr(res), equals('OK:GET'));
        workers.add(res.headers.value('x-api-server-worker')!);
      }

      expect(workers, everyElement(endsWith('/2')));

      await apiServer.stop();
      expect(apiServer.isStopped, isTrue);
    });

    test('totalWorkers: 2 (APIRoot initialized before start)', () async {
      var port = await resolveFreePort(6500);

      var apiRoot = _CovHttpAPIRoot('cov-http-workers-init');
      await apiRoot.ensureInitialized();
      var zoneField = apiRoot.currentAPIRequest;

      var apiServer = APIServer(
        apiRoot,
        'localhost',
        port,
        totalWorkers: 2,
        logToConsole: false,
      );

      // `prepareForIsolateCopy` (by `start`) makes it sendable:
      expect(await apiServer.start(), isTrue);

      for (var i = 0; i < 10; ++i) {
        var res = await _request('${apiServer.url}cov/ok');
        expect(res.status, equals(200));
        expect(_bodyStr(res), equals('OK:GET'));
      }

      // The main `Isolate` keeps its `ZoneField`:
      expect(apiRoot.currentAPIRequest, same(zoneField));

      await apiServer.stop();
      expect(apiServer.isStopped, isTrue);
    });
  });

  group('runTestAPIServer', () {
    test('with channel', () async {
      var controller = StreamChannelController<Object?>();
      var logs = <Object?>[];
      int? callbackPort;

      var serverAsync = runTestAPIServer(
        'cov-test-server',
        {'foo': 'bar'},
        (apiConfig) => _CovHttpAPIRoot('cov-http-test-server', apiConfig),
        channel: controller.local,
        portCallback: (port) => callbackPort = port,
        logPrintter: logs.add,
      );

      var port = await controller.foreign.stream.first as int;
      expect(callbackPort, equals(port));

      var res = await _request('http://localhost:$port/cov/ok');
      expect(res.status, equals(200));
      expect(_bodyStr(res), equals('OK:GET'));

      controller.foreign.sink.add('stop');

      var apiServer = await serverAsync;
      expect(apiServer.isStopped, isTrue);
      expect(apiServer.cookieless, isTrue);
      expect(apiServer.apiRoot.apiConfig['foo'], equals('bar'));

      // `stop`: the `APIRoot` is also closed (as on an unknown command):
      expect(apiServer.apiRoot.isClosed, isTrue);
      expect(APIRoot.getByName(apiServer.apiRoot.name), isNull);

      expect(logs.first, equals('** Resolving free port...'));
      expect(logs.join('\n'), contains('URL: http://localhost:$port/'));
      expect(logs.join('\n'), contains('API Server CMD: stop'));
    });

    test('invalid command', () async {
      var controller = StreamChannelController<Object?>();
      APIRoot? apiRoot;

      var serverAsync = runTestAPIServer(
        'cov-test-server2',
        {},
        (apiConfig) =>
            apiRoot = _CovHttpAPIRoot('cov-http-test-server2', apiConfig),
        channel: controller.local,
        logPrintter: (_) {},
      );

      var port = await controller.foreign.stream.first as int;
      expect(port, greaterThan(0));

      controller.foreign.sink.add('unknown');

      await expectLater(serverAsync, throwsUnsupportedError);

      // `runTestAPIServer` stops the server and closes its `APIRoot`:
      expect(apiRoot!.isClosed, isTrue);
      expect(APIRoot.getByName('cov-http-test-server2'), isNull);

      // The port is free again:
      var server = await HttpServer.bind('localhost', port);
      await server.close(force: true);
    });

    test('without channel', () async {
      var apiServer = await runTestAPIServer(
        'cov-test-server3',
        {},
        (apiConfig) => _CovHttpAPIRoot('cov-http-test-server3', apiConfig),
        cookieless: false,
        logPrintter: (_) {},
      );

      expect(apiServer.isStarted, isTrue);
      expect(apiServer.cookieless, isFalse);

      var res = await _request('${apiServer.url}cov/ok');
      expect(res.status, equals(200));

      await apiServer.stop();
    });
  });
}
