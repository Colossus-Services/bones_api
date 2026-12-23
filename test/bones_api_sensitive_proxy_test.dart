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
  late final APISecurity security = _VaultSecurity();

  @override
  Set<APIModule> loadModules() => {VaultModule(this), GetOnlyModule(this)};
}

/// Accepts the password `PASS-SECRET`.
class _VaultSecurity extends APISecurity {
  @override
  FutureOr<bool> checkCredentialPassword(APICredential credential) =>
      credential.checkPassword('PASS-SECRET');

  @override
  FutureOr<List<APIPermission>> getCredentialPermissions(
    APICredential credential,
    List<APIPermission>? previousPermissions,
  ) => [];
}

/// A module whose routes only accept `GET`.
@EnableReflection()
class GetOnlyModule extends APIModule {
  GetOnlyModule(APIRoot apiRoot) : super(apiRoot, 'getonly');

  @override
  void configure() => routes.getFrom(reflection);

  APIResponse<String> describe(String text) =>
      APIResponse.ok('got ${text.length}');

  APIResponse<String> open(@APISensitive() String combination) =>
      APIResponse.ok('opened');
}

@APIModuleProxy('GetOnlyModule')
class GetOnlyModuleProxy extends APIModuleProxyCaller {
  GetOnlyModuleProxy(super.target) : super(moduleName: 'getonly');
}

/// An app's caller that overrides `onCall` (e.g. to log or retry).
class _InterceptorHttpCaller<T> extends APIModuleProxyHttpCaller<T> {
  final calls = <String>[];

  _InterceptorHttpCaller(super.httpClient) : super(moduleRoute: 'vault');

  @override
  Future onCall(
    dynamic instance,
    String methodName,
    Map<String, Object?> parameters,
    TypeReflection? returnType, {
    ClassProxyMethodInfo? methodInfo,
  }) {
    calls.add(methodName);
    return super.onCall(
      instance,
      methodName,
      parameters,
      returnType,
      methodInfo: methodInfo,
    );
  }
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

  APIResponse<String> registerFail(Map<String, Object?> user) =>
      APIResponse.error(error: 'Failed');

  /// A `404` returned by the route itself.
  @APISensitive()
  APIResponse<String?> find(String? code) => APIResponse.notFound();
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

      expect(logs, contains('Sensitive parameter `current` of route'));
      // Also a parameter that the route doesn't declare, without its name:
      expect(logs, contains('Sensitive parameter (undeclared) of route'));
      expect(logs, isNot(contains('`other`')));
      expect(logs, isNot(contains('-SECRET')));
    });

    test('the warning never has a text of the client', () async {
      var client = mercury.HttpClient(apiServer.url);

      var logs = await capturedLogs(() async {
        // More undeclared names than any limit, a value without a name, and a
        // line break:
        for (var i = 0; i < 110; ++i) {
          await client.get('vault/find?made-up-$i=1');
        }
        await client.get('vault/find?NAME-SECRET');
        await client.get('vault/find?a%0AFORGED-LINE=1');
      });

      expect('(undeclared)'.allMatches(logs), hasLength(1));
      for (var text in ['made-up', 'NAME-SECRET', 'FORGED-LINE']) {
        expect(logs, isNot(contains(text)));
      }

      // A declared one is still warned about:
      logs = await capturedLogs(() async {
        await client.get('vault/find?code=CODE-SECRET');
      });
      expect(logs, contains('Sensitive parameter `code` of route'));
      expect(logs, isNot(contains('CODE-SECRET')));
    });

    test('a route that only accepts GET', () async {
      var getOnly = GetOnlyModuleProxy(mercury.HttpClient(apiServer.url));

      // A long URL: sent again by GET.
      expect(await getOnly.describe('x' * 3000), equals('got 3000'));

      // Never the sensitive ones: an error, not `null`.
      var error = await _errorOf(() => getOnly.open('abc'));
      expect(error.responseError, contains('must accept `POST`'));
      expect(error.responseStatus, equals(APIResponseStatus.NOT_FOUND));
      expect(error.parameters, equals({'combination': '<sensitive>'}));

      // A `404` of the route is still `null`:
      expect(await proxy.find('abc'), isNull);
    });

    test('a caller that overrides `onCall` intercepts all the calls', () async {
      var caller = _InterceptorHttpCaller<dynamic>(
        mercury.HttpClient(apiServer.url),
      );
      var proxy = VaultModuleProxy(caller);

      expect(await proxy.open(7, 'abc'), equals('POST [] [7, abc]'));
      expect(await proxy.describe(7, 'abc'), startsWith('GET ['));
      expect(caller.calls, equals(['open', 'describe']));
    });

    test('a `requestHandler` knows if the call is sensitive', () async {
      var sensitive = <String, bool>{};

      var caller = APIModuleProxyHttpCaller<dynamic>(
        mercury.HttpClient(apiServer.url),
        moduleRoute: 'vault',
      );
      caller.requestHandler = (caller, methodName, parameters, {methodInfo}) {
        sensitive[methodName] = APIModuleProxyCallerListener.isSensitiveCall(
          methodInfo,
        );
        return null;
      };

      var proxy = VaultModuleProxy(caller);
      await proxy.open(7, 'abc');
      await proxy.change('a', 'b');
      await proxy.describe(7, 'abc');

      expect(
        sensitive,
        equals({'open': true, 'change': true, 'describe': false}),
      );
    });

    test('errors: a secret inside a parameter', () async {
      var error = await _errorOf(
        () => proxy.registerFail({
          'name': 'joe',
          'password': 'A-SECRET',
          'cards': [
            {'id': 1, 'accessToken': 'B-SECRET'},
          ],
          'tags': ['a', 'b'],
          'token': null,
        }),
      );

      expect(
        error.parameters,
        equals({
          'user': {
            'name': 'joe',
            'password': '<sensitive>',
            'cards': [
              {'id': 1, 'accessToken': '<sensitive>'},
            ],
            'tags': ['a', 'b'],
            'token': null,
          },
        }),
      );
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

    test('authentication: the password in the URL', () async {
      for (var path in ['authenticate', 'vault/authenticate']) {
        var response = await client.get(
          path,
          parameters: {'username': 'joe', 'password': 'PASS-SECRET'},
        );
        expect(response.status, equals(400), reason: path);
        expect(response.bodyAsString, isNot(contains('PASS-SECRET')));

        // As the error says: in a form body, or in the header.
        response = await client.post(
          path,
          body: 'username=joe&password=PASS-SECRET',
          contentType: 'application/x-www-form-urlencoded',
        );
        expect(response.status, equals(200), reason: path);

        response = await client.get(
          path,
          authorization: mercury.BasicCredential('joe', 'PASS-SECRET'),
        );
        expect(response.status, equals(200), reason: path);
      }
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
