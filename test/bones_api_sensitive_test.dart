@TestOn('vm')
@Timeout(Duration(seconds: 60))
library;

import 'package:bones_api/bones_api.dart';
import 'package:test/test.dart';

import 'bones_api_entity_field_encryption_tests_base.dart';

part 'bones_api_sensitive_test.reflection.g.dart';

/// `@APISensitive()` parameters, `APIRouteConfig.sensitiveParameters` and
/// the masking of the sensitive headers and parameters in the logs
/// (`APIRequest.toString`).

class SensitiveAPIRoot extends APIRoot {
  SensitiveAPIRoot(String name, {bool development = false})
    : super(name, '1.0', apiConfig: {'development': development});

  @override
  Set<APIModule> loadModules() => {SensitiveModule(this)};
}

@EnableReflection()
class SensitiveModule extends APIModule {
  SensitiveModule(APIRoot apiRoot) : super(apiRoot, 'sensitive');

  @override
  void configure() {
    routes.anyFrom(reflection);

    // A route without reflection: its sensitive parameters configured.
    routes.any(
      'manual',
      (request) => throw StateError('manual failure'),
      config: APIRouteConfig(sensitiveParameters: {'pin2'}),
    );

    // A parameter of an entity whose handler is registered later.
    routes.any(
      'late',
      (request) => APIResponse.ok('late'),
      parameters: {'lateCard': TypeInfo.fromType(LateCard)},
    );
  }

  APIResponse<String> register(
    int customerId,
    @APISensitive() String cardNumber,
    @APISensitive() String cvv,
  ) => throw StateError('register failure');

  APIResponse<String> echo(String name, {@APISensitive() String? code}) =>
      APIResponse.ok(name);

  APIResponse<String> storeCard(EncryptedCard card) => APIResponse.ok('ok');
}

/// An entity with an encrypted field (as [EncryptedCard]) whose handler is
/// registered only by a test (after its route's first use).
class LateCard extends EncryptedCard {
  LateCard({super.id, super.holder, super.secret});
}

void main() {
  setUpAll(() {
    SensitiveModule$reflection.boot();

    // The handler of `EncryptedCard` (with an encrypted field), registered
    // in the global provider:
    GenericEntityHandler<EncryptedCard>(
      instantiatorDefault: EncryptedCard.new,
      sampleEntity: EncryptedCard(),
    );
  });

  group('APIRequest.isSensitiveName', () {
    test('sensitive', () {
      for (var name in [
        'Authorization',
        'proxy-authorization',
        'Cookie',
        'set-cookie',
        'x-token',
        'x-refresh-token',
        'X-APIToken',
        'x-api-key',
        'x-auth-token',
        'x-csrf-token',
        'x-sessionid',
        'token',
        'access_token',
        'accessToken',
        'refreshToken',
        'password',
        'pass',
        'pin',
        'cvv',
        'CVC',
        'clientSecret',
        'signature',
      ]) {
        expect(APIRequest.isSensitiveName(name), isTrue, reason: name);
      }
    });

    test('not sensitive', () {
      for (var name in [
        'content-type',
        'x-forwarded-for',
        'accept',
        'keep-alive',
        'user-agent',
        'customerId',
        'name',
        'page',
      ]) {
        expect(APIRequest.isSensitiveName(name), isFalse, reason: name);
      }
    });
  });

  group('APIRequest.toString', () {
    var request = APIRequest(
      APIRequestMethod.POST,
      '/sensitive/x',
      parameters: {
        'page': 2,
        'token': 'TOKEN-PARAM',
        'access_token': 'ACCESS-PARAM',
      },
      headers: {
        'authorization': 'Bearer BEARER-SECRET',
        'cookie': 'session=COOKIE-SECRET; theme=dark',
        'set-cookie': 'sid=SETCOOKIE-SECRET; Path=/; HttpOnly',
        'x-apitoken': 'APITOKEN-SECRET',
        'x-api-key': 'APIKEY-SECRET',
        'x-refresh-token': 'REFRESH-SECRET',
        'x-forwarded-for': '10.0.0.1',
        'content-type': 'application/json',
      },
    );

    const secrets = [
      'TOKEN-PARAM',
      'ACCESS-PARAM',
      'BEARER-SECRET',
      'COOKIE-SECRET',
      'SETCOOKIE-SECRET',
      'APITOKEN-SECRET',
      'APIKEY-SECRET',
      'REFRESH-SECRET',
    ];

    test('default: parameters names only, sensitive headers masked', () {
      var s = request.toString();

      expect(s, contains('parameters: [page, token, access_token]'));
      expect(s, isNot(contains('page: 2')));

      expect(s, contains('authorization: Bearer <masked>'));
      expect(s, contains('cookie: <masked: session, theme>'));
      expect(s, contains('set-cookie: <masked: sid>'));
      expect(s, contains('x-apitoken: <masked>'));
      expect(s, contains('x-api-key: <masked>'));
      expect(s, contains('x-refresh-token: <masked>'));
      expect(s, contains('x-forwarded-for: 10.0.0.1'));
      expect(s, contains('content-type: application/json'));

      for (var secret in secrets) {
        expect(s, isNot(contains(secret)), reason: secret);
      }
    });

    test('withParameterValues: sensitive ones masked', () {
      var s = request.toString(withParameterValues: true);

      expect(s, contains('page: 2'));
      expect(s, contains('token: <sensitive>'));
      expect(s, contains('access_token: <sensitive>'));

      for (var secret in secrets) {
        expect(s, isNot(contains(secret)), reason: secret);
      }
    });

    test('maskHeaders and uriToLogString', () {
      expect(
        APIRequest.maskHeaders({
          'Authorization': 'Basic QWxhZGRpbjpvcGVu',
          'authorization2': 'NOSCHEME',
          'accept': 'text/html',
        }),
        equals({
          'Authorization': 'Basic <masked>',
          'authorization2': '<masked>',
          'accept': 'text/html',
        }),
      );

      expect(
        APIRequest.uriToLogString(
          Uri.parse('http://h/a/b?page=2&access_token=SECRET&page=3'),
        ),
        equals('http://h/a/b?[page, access_token]'),
      );
      expect(
        APIRequest.uriToLogString(Uri.parse('http://h/a/b')),
        equals('http://h/a/b'),
      );
    });

    test('a multi-value header: each value masked', () {
      var r = APIRequest(
        APIRequestMethod.GET,
        '/x',
        headers: {
          'set-cookie': ['a=SECRET-A; Path=/', 'b=SECRET-B'],
        },
      );
      var s = r.toString();
      expect(s, contains('set-cookie: [<masked: a>, <masked: b>]'));
      expect(s, isNot(contains('SECRET-')));
    });
  });

  group('routes', () {
    test('sensitiveParameters', () async {
      var apiRoot = SensitiveAPIRoot('sensitive-params');
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      var module = apiRoot.getModule('sensitive')!;

      Set<String> sensitiveOf(String route) =>
          module.getRouteHandler(route)!.sensitiveParameters;

      // `@APISensitive()` (lowercase: matched ignoring case):
      expect(sensitiveOf('register'), equals({'cardnumber', 'cvv'}));
      expect(sensitiveOf('echo'), equals({'code'}));
      // An entity with an encrypted field: sensitive with no annotation.
      expect(sensitiveOf('storeCard'), equals({'card'}));
      // Configured (`APIRouteConfig.sensitiveParameters`):
      expect(sensitiveOf('manual'), equals({'pin2'}));

      var request = APIRequest.post(
        '/sensitive/register',
        parameters: {'customerId': 7, 'cardNumber': '4111', 'CVV': '123'},
      );
      await apiRoot.call(request);

      expect(request.isSensitiveParameter('cardNumber'), isTrue);
      expect(request.isSensitiveParameter('CardNumber'), isTrue);
      expect(request.isSensitiveParameter('cvv'), isTrue);
      expect(request.isSensitiveParameter('customerId'), isFalse);

      // `API-INFO`: with their declared names.
      var info = APIRouteInfo(module.getRouteHandler('register')!).toJson();
      expect(info['sensitiveParameters'], equals(['cardNumber', 'cvv']));

      var infoManual = APIRouteInfo(module.getRouteHandler('manual')!).toJson();
      expect(infoManual['sensitiveParameters'], equals(['pin2']));

      var infoEcho = APIRouteInfo(module.getRouteHandler('echo')!).toJson();
      expect(infoEcho['sensitiveParameters'], equals(['code']));
    });

    test('an entity handler registered later: checked again', () async {
      var apiRoot = SensitiveAPIRoot('sensitive-late');
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      var handler = apiRoot.getModule('sensitive')!.getRouteHandler('late')!;

      // No handler of `LateCard` yet: unknown (not cached as not sensitive).
      expect(handler.sensitiveParameters, isEmpty);

      GenericEntityHandler<LateCard>(
        instantiatorDefault: LateCard.new,
        sampleEntity: LateCard(),
      );

      expect(handler.sensitiveParameters, equals({'latecard'}));
      expect(handler.sensitiveParameters, equals({'latecard'}));
    });

    Future<String> callRouteLogs(
      SensitiveAPIRoot apiRoot,
      String route,
      Map<String, Object?> parameters,
    ) => capturedLogs(() async {
      await apiRoot.call(
        APIRequest.post('/sensitive/$route', parameters: parameters),
      );
    });

    test('a route error, in development: values, sensitive masked', () async {
      var apiRoot = SensitiveAPIRoot('sensitive-dev', development: true);
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      var logs = await callRouteLogs(apiRoot, 'register', {
        'customerId': 7,
        'cardNumber': '4111111111111111',
        'cvv': '987',
      });

      expect(logs, contains('Error calling route `register`'));
      expect(logs, contains('customerId: 7'));
      expect(logs, contains('cardNumber: <sensitive>'));
      expect(logs, isNot(contains('4111111111111111')));
      expect(logs, isNot(contains('987')));

      var logsManual = await callRouteLogs(apiRoot, 'manual', {
        'pin2': 'PIN-SECRET',
        'page': 3,
      });
      expect(logsManual, contains('Error calling route `manual`'));
      expect(logsManual, contains('pin2: <sensitive>'));
      expect(logsManual, contains('page: 3'));
      expect(logsManual, isNot(contains('PIN-SECRET')));
    });

    test('a route error, not in development: names only', () async {
      var apiRoot = SensitiveAPIRoot('sensitive-prod');
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      var logs = await callRouteLogs(apiRoot, 'register', {
        'customerId': 7,
        'cardNumber': '4111111111111111',
        'cvv': '987',
      });

      expect(logs, contains('Error calling route `register`'));
      expect(logs, contains('parameters: [customerId, cardNumber, cvv]'));
      expect(logs, isNot(contains('4111111111111111')));
      expect(logs, isNot(contains('customerId: 7')));
    });

    test('a sensitive parameter in the URL query string: warned', () async {
      var apiRoot = SensitiveAPIRoot('sensitive-query');
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      // As received by an HTTP server (an `originalRequest`):
      APIRequest httpRequest() => APIRequest(
        APIRequestMethod.GET,
        '/sensitive/echo',
        parameters: {'name': 'joe', 'code': 'QUERY-SECRET'},
        requestedUri: Uri.parse(
          'http://localhost/sensitive/echo?name=joe&code=QUERY-SECRET',
        ),
        originalRequest: Object(),
      );

      var logs = await capturedLogs(() async {
        var response = await apiRoot.call(httpRequest());
        expect(response.payload, equals('joe'));
      });

      expect(
        logs,
        contains(
          'Sensitive parameter `code` of route `sensitive.echo` received in '
          'the URL query string',
        ),
      );
      expect(logs, isNot(contains('QUERY-SECRET')));

      // Once per route and parameter:
      var logs2 = await capturedLogs(() async {
        await apiRoot.call(httpRequest());
      });
      expect(logs2, isNot(contains('Sensitive parameter')));

      // A request built in code (no `originalRequest`): not checked.
      var apiRoot2 = SensitiveAPIRoot('sensitive-query-code');
      addTearDown(apiRoot2.close);
      await apiRoot2.ensureInitialized();

      var logs3 = await capturedLogs(() async {
        await apiRoot2.call(
          APIRequest.get(
            '/sensitive/echo',
            parameters: {'name': 'joe', 'code': 'QUERY-SECRET'},
          ),
        );
      });
      expect(logs3, isNot(contains('Sensitive parameter')));
    });
  });
}
