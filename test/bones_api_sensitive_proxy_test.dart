@TestOn('vm')
@Timeout(Duration(seconds: 60))
library;

import 'package:bones_api/bones_api_server.dart';
import 'package:mercury_client/mercury_client.dart' as mercury;
import 'package:test/test.dart';

import 'bones_api_entity_field_encryption_tests_base.dart' show capturedLogs;

part 'bones_api_sensitive_proxy_test.reflection.g.dart';

/// `@APISensitive()` in the clients (`APIModuleProxy`): sent by `POST`, and
/// masked in the errors. Also a whole sensitive route, the refusal of a
/// sensitive parameter in the URL, and the limit of a `GET` URL.

class VaultAPIRoot extends APIRoot {
  VaultAPIRoot(String name, {bool refuse = false})
    : super(
        name,
        '1.0',
        apiConfig: {
          'development': true,
          if (refuse) APIRoot.refuseSensitiveQueryParametersConfigKey: true,
        },
      );

  @override
  Set<APIModule> loadModules() => {VaultModule(this)};
}

@EnableReflection()
class VaultModule extends APIModule {
  VaultModule(APIRoot apiRoot) : super(apiRoot, 'vault');

  @override
  void configure() {
    routes.anyFrom(reflection);

    // A sensitive route without reflection:
    routes.any(
      'manual',
      (request) => APIResponse.ok('manual'),
      config: APIRouteConfig(sensitive: true),
    );
  }

  /// The request, as received: its method, URL query string and [values].
  static APIResponse<String> _received(
    APIRequest request,
    List<Object?> values,
  ) => APIResponse.ok(
    '${request.method.name} [${request.requestedUri.query}] $values',
  );

  /// A sensitive parameter.
  APIResponse<String> open(
    int id,
    @APISensitive() String? combination,
    APIRequest request,
  ) => _received(request, [id, combination]);

  /// A sensitive route.
  @APISensitive()
  APIResponse<String> change(String current, String next, APIRequest request) =>
      _received(request, [current, next]);

  /// Nothing sensitive.
  APIResponse<String> describe(int id, String text, APIRequest request) =>
      _received(request, [id, text.length]);

  APIResponse<String> openFail(
    int id,
    @APISensitive() String combination,
    String password,
  ) => APIResponse.error(error: 'Failed: #$id');

  @APISensitive()
  APIResponse<String> changeFail(String current, int? attempts) =>
      APIResponse.error(error: 'Failed');

  APIResponse<String> describeFail(int id, String password) =>
      APIResponse.error(error: 'Failed: #$id');
}

@APIModuleProxy('VaultModule')
class VaultModuleProxy extends APIModuleProxyCaller {
  VaultModuleProxy(super.target) : super(moduleName: 'vault');
}

/// The error thrown by [call].
Future<APIModuleProxyCallerResponseError> _errorOf(
  Future<Object?> Function() call,
) async {
  try {
    await call();
  } on APIModuleProxyCallerResponseError catch (e) {
    return e;
  }
  throw StateError('No error thrown');
}

void main() {
  setUpAll(VaultModule$reflection.boot);

  group('APIModuleProxy, by HTTP', () {
    late final APIServer apiServer;
    late final VaultModuleProxy proxy;

    setUpAll(() async {
      apiServer = APIServer(
        VaultAPIRoot('vault-http'),
        'localhost',
        5587,
        logToConsole: false,
      );
      await apiServer.start();

      proxy = VaultModuleProxy(mercury.HttpClient(apiServer.url));
    });

    tearDownAll(() => apiServer.stop());

    test('a sensitive parameter: POST, not in the URL', () async {
      expect(await proxy.open(7, 'abc'), equals('POST [] [7, abc]'));
      expect(await proxy.open(7, null), equals('POST [] [7, null]'));
      expect(
        await proxy.open(7, 'á&b=c d+e%'),
        equals('POST [] [7, á&b=c d+e%]'),
      );
    });

    test('a sensitive route: POST, not in the URL', () async {
      expect(await proxy.change('a', 'b'), equals('POST [] [a, b]'));
    });

    test('nothing sensitive: GET', () async {
      expect(
        await proxy.describe(7, 'abc'),
        equals('GET [id=7&text=abc] [7, 3]'),
      );
    });

    test('a long URL: POST', () async {
      var received = await proxy.describe(7, 'x' * 3000);
      expect(received, equals('POST [] [7, 3000]'));
    });

    test('a warning for a GET with a sensitive parameter', () async {
      var client = mercury.HttpClient(apiServer.url);

      var logs = await capturedLogs(() async {
        var response = await client.get(
          'vault/change',
          parameters: {'current': 'QUERY-SECRET', 'other': 'OTHER-SECRET'},
        );
        expect(response.status, isNot(equals(400)));
      });

      // Also a parameter that the route doesn't declare:
      for (var name in ['current', 'other']) {
        expect(logs, contains('Sensitive parameter `$name` of route'));
      }
      expect(logs, isNot(contains('-SECRET')));
    });

    test('errors: the sensitive parameters masked', () async {
      var error = await _errorOf(() => proxy.openFail(7, 'abc', 'PASS'));
      expect(
        error.parameters,
        equals({
          'id': 7,
          'combination': '<sensitive>',
          // By its name (`APIRequest.isSensitiveName`):
          'password': '<sensitive>',
        }),
      );
      expect(error.responseError, contains('Failed: #7'));

      error = await _errorOf(() => proxy.changeFail('abc', null));
      expect(
        error.parameters,
        equals({'current': '<sensitive>', 'attempts': null}),
      );
    });

    test('errors: only the names in the URL of the response', () async {
      // Sent by GET: only its name is sensitive, it isn't annotated.
      var error = await _errorOf(() => proxy.describeFail(7, 'PASS-SECRET'));

      expect('$error', contains('vault/describeFail?[id, password]'));
      expect('$error', isNot(contains('PASS-SECRET')));
    });
  });

  group('refuseSensitiveQueryParameters', () {
    late final APIServer apiServer;
    late final mercury.HttpClient client;

    setUpAll(() async {
      apiServer = APIServer(
        VaultAPIRoot('vault-refuse', refuse: true),
        'localhost',
        5588,
        logToConsole: false,
      );
      await apiServer.start();
      client = mercury.HttpClient(apiServer.url);
    });

    tearDownAll(() => apiServer.stop());

    test('default', () {
      expect(
        VaultAPIRoot('vault-default').refuseSensitiveQueryParameters,
        isFalse,
      );
      expect(apiServer.apiRoot.refuseSensitiveQueryParameters, isTrue);
    });

    test('a sensitive parameter in the URL: 400, without its value', () async {
      var response = await client.get(
        'vault/open',
        parameters: {'id': '7', 'combination': 'QUERY-SECRET'},
      );

      expect(response.status, equals(400));
      expect(response.bodyAsString, contains('combination'));
      expect(response.bodyAsString, isNot(contains('QUERY-SECRET')));

      // Also in a `POST` URL:
      response = await client.post(
        'vault/open?combination=QUERY-SECRET',
        body: {'id': 7},
        contentType: 'application/json',
      );
      expect(response.status, equals(400));
    });

    test('a sensitive route: any parameter in the URL', () async {
      var response = await client.get(
        'vault/manual',
        parameters: {'<b>any</b>': 'x'},
      );

      expect(response.status, equals(400));
      // Not declared by the route: not echoed.
      expect(response.bodyAsString, isNot(contains('any')));

      expect((await client.get('vault/manual')).status, equals(200));
    });

    test('accepted: in the body, or nothing sensitive', () async {
      var proxy = VaultModuleProxy(client);
      expect(await proxy.open(7, 'abc'), equals('POST [] [7, abc]'));
      expect(await proxy.change('a', 'b'), equals('POST [] [a, b]'));
      expect(await proxy.describe(7, 'abc'), startsWith('GET ['));
    });
  });

  group('APIModuleProxy, direct', () {
    test('calls, and errors with the sensitive parameters masked', () async {
      var apiRoot = VaultAPIRoot('vault-direct');
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      var proxy = VaultModuleProxy(apiRoot);

      expect(await proxy.open(7, 'abc'), endsWith('[7, abc]'));

      var error = await _errorOf(() => proxy.openFail(7, 'abc', 'PASS'));
      expect(
        error.parameters,
        equals({
          'id': 7,
          'combination': '<sensitive>',
          'password': '<sensitive>',
        }),
      );
    });
  });

  group('a sensitive route', () {
    test('its parameters, config and info', () async {
      var apiRoot = VaultAPIRoot('vault-info');
      addTearDown(apiRoot.close);
      await apiRoot.ensureInitialized();

      var module = apiRoot.getModule('vault')!;

      var change = module.getRouteHandler('change')!;
      expect(change.isSensitive, isTrue);
      // Not the `APIRequest`:
      expect(change.sensitiveParameters, equals({'current', 'next'}));
      expect(change.isSensitiveParameter('NEXT'), isTrue);
      expect(change.isSensitiveParameter('undeclared'), isTrue);

      var info = APIRouteInfo(change).toJson();
      expect(info['sensitive'], isTrue);
      expect(info['sensitiveParameters'], equals(['current', 'next']));

      var manual = module.getRouteHandler('manual')!;
      expect(manual.isSensitive, isTrue);
      expect(manual.isSensitiveParameter('any'), isTrue);

      var open = module.getRouteHandler('open')!;
      expect(open.isSensitive, isFalse);
      expect(open.isSensitiveParameter('combination'), isTrue);
      expect(open.isSensitiveParameter('id'), isFalse);
      expect(APIRouteInfo(open).toJson().containsKey('sensitive'), isFalse);

      // Masked in the logs:
      var request = APIRequest.post(
        '/vault/change',
        parameters: {'current': 'A-SECRET', 'other': 'B-SECRET'},
      );
      await apiRoot.call(request);
      expect(
        request.toString(withParameterValues: true),
        allOf(
          contains('current: <sensitive>'),
          contains('other: <sensitive>'),
          isNot(contains('-SECRET')),
        ),
      );
    });

    test('APIRouteConfig', () {
      var config = APIRouteConfig(slowCall: true, sensitiveParameters: {'a'});
      expect(config.sensitive, isFalse);

      var sensitive = config.asSensitive();
      expect(sensitive.sensitive, isTrue);
      expect(sensitive.slowCall, isTrue);
      expect(sensitive.sensitiveParameters, equals({'a'}));
      expect(sensitive.asSensitive(), same(sensitive));
      expect(sensitive.withSensitiveParameters({'b'}).sensitive, isTrue);
      expect('$sensitive', contains('sensitive: true'));
    });
  });

  group('APIModuleProxyHttpCaller.maxGetURLLength', () {
    late List<String> methods;
    late APIModuleProxyHttpCaller caller;

    setUp(() {
      methods = [];
      var simulation = mercury.HttpClientRequesterSimulation()
        ..simulateGET(RegExp('.*'), (url, params) {
          methods.add('GET ${url.length}');
          return '1';
        })
        ..simulatePOST(RegExp('.*'), (url, params) {
          methods.add('POST');
          return '1';
        });

      caller = APIModuleProxyHttpCaller(
        mercury.HttpClient('http://localhost/', simulation),
        moduleRoute: 'm',
      );
    });

    test('at the limit: GET; over it: POST', () async {
      expect(caller.maxGetURLLength, equals(2000));

      await caller.doRequest('r', {'a': 'x' * 100}, null);
      var length = int.parse(methods.single.split(' ').last);

      // The estimated length is never lower than the real one:
      caller.maxGetURLLength = length - 1;
      await caller.doRequest('r', {'a': 'x' * 100}, null);
      expect(methods.last, equals('POST'));

      caller.maxGetURLLength = length + 2;
      await caller.doRequest('r', {'a': 'x' * 100}, null);
      expect(methods.last, startsWith('GET'));

      // Encoded (3 characters each):
      await caller.doRequest('r', {'a': '&' * 100}, null);
      expect(methods.last, equals('POST'));
    });

    test('no limit', () async {
      caller.maxGetURLLength = null;
      await caller.doRequest('r', {'a': 'x' * 5000}, null);
      expect(methods.single, startsWith('GET'));
    });
  });
}
