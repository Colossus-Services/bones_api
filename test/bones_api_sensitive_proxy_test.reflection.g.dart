//
// GENERATED CODE - DO NOT MODIFY BY HAND!
// BUILDER: reflection_factory/2.16.0
// BUILD COMMAND: dart run build_runner build
//

// coverage:ignore-file
// ignore_for_file: unused_element
// ignore_for_file: no_leading_underscores_for_local_identifiers
// ignore_for_file: camel_case_types
// ignore_for_file: camel_case_extensions
// ignore_for_file: deprecated_member_use
// ignore_for_file: deprecated_member_use_from_same_package
// ignore_for_file: unnecessary_const
// ignore_for_file: unnecessary_cast
// ignore_for_file: unnecessary_type_check

part of 'bones_api_sensitive_proxy_test.dart';

typedef __TR<T> = TypeReflection<T>;
typedef __TI<T> = TypeInfo<T>;
typedef __PR = ParameterReflection;

mixin __ReflectionMixin {
  static final Version _version = Version.parse('2.16.0');

  Version get reflectionFactoryVersion => _version;

  List<Reflection> siblingsReflection() => _siblingsReflection();
}

abstract class __ClassReflectionBase<O> extends ClassReflection<O>
    with __ReflectionMixin {
  __ClassReflectionBase(super.classType, super.className, [super.object]);
}

Symbol? _getSymbol(String? key) {
  if (key == null) return null;

  switch (key) {
    case r"allowInProgress":
      return const Symbol(r"allowInProgress");
    case r"config":
      return const Symbol(r"config");
    case r"method":
      return const Symbol(r"method");
    case r"parameters":
      return const Symbol(r"parameters");
    case r"parent":
      return const Symbol(r"parent");
    case r"rules":
      return const Symbol(r"rules");
    default:
      return null;
  }
}

Future<T> __retFut$<T>(Object? o) => ClassProxy.returnFuture<T>(o);

// ignore: non_constant_identifier_names
GetOnlyModule GetOnlyModule$fromJson(Map<String, Object?> map) =>
    GetOnlyModule$reflection.staticInstance.fromJson(map);
// ignore: non_constant_identifier_names
GetOnlyModule GetOnlyModule$fromJsonEncoded(String jsonEncoded) =>
    GetOnlyModule$reflection.staticInstance.fromJsonEncoded(jsonEncoded);
// ignore: non_constant_identifier_names
VaultModule VaultModule$fromJson(Map<String, Object?> map) =>
    VaultModule$reflection.staticInstance.fromJson(map);
// ignore: non_constant_identifier_names
VaultModule VaultModule$fromJsonEncoded(String jsonEncoded) =>
    VaultModule$reflection.staticInstance.fromJsonEncoded(jsonEncoded);

class GetOnlyModule$reflection extends __ClassReflectionBase<GetOnlyModule> {
  static final Expando<GetOnlyModule$reflection> _objectReflections = Expando();

  factory GetOnlyModule$reflection([GetOnlyModule? object]) {
    if (object == null) return staticInstance;
    return _objectReflections[object] ??= GetOnlyModule$reflection._(object);
  }

  GetOnlyModule$reflection._([GetOnlyModule? object])
    : super(GetOnlyModule, r'GetOnlyModule', object);

  static bool _registered = false;
  @override
  void register() {
    if (!_registered) {
      _registered = true;
      super.register();
      _registerSiblingsReflection();
    }
  }

  @override
  Version get languageVersion => Version.parse('3.13.0');

  @override
  GetOnlyModule$reflection withObject([GetOnlyModule? obj]) =>
      GetOnlyModule$reflection(obj)..setupInternalsWith(this);

  static GetOnlyModule$reflection? _withoutObjectInstance;
  @override
  GetOnlyModule$reflection withoutObjectInstance() => staticInstance;

  @override
  Symbol? getSymbol(String? key) => _getSymbol(key);

  static GetOnlyModule$reflection get staticInstance =>
      _withoutObjectInstance ??= GetOnlyModule$reflection._();

  @override
  GetOnlyModule$reflection getStaticInstance() => staticInstance;

  static bool _boot = false;
  static void boot() {
    if (_boot) return;
    _boot = true;
    GetOnlyModule$reflection.staticInstance;
  }

  @override
  bool get hasDefaultConstructor => false;
  @override
  GetOnlyModule? createInstanceWithDefaultConstructor() => null;

  @override
  bool get hasEmptyConstructor => false;
  @override
  GetOnlyModule? createInstanceWithEmptyConstructor() => null;
  @override
  bool get hasNoRequiredArgsConstructor => false;
  @override
  GetOnlyModule? createInstanceWithNoRequiredArgsConstructor() => null;

  static const List<String> _constructorsNames = const <String>[''];

  @override
  List<String> get constructorsNames => _constructorsNames;

  @override
  ConstructorReflection<GetOnlyModule>? constructorImpl(
    String constructorName,
  ) {
    var lc = constructorName.trim().toLowerCase();

    switch (lc) {
      case '':
        return ConstructorReflection<GetOnlyModule>(
          this,
          GetOnlyModule,
          '',
          () => GetOnlyModule.new,
          const <__PR>[__PR(__TR<APIRoot>(APIRoot), 'apiRoot', false, true)],
          null,
          null,
          null,
          invoker: (a) => GetOnlyModule(a[0] as APIRoot),
        );
      default:
        return null;
    }
  }

  static const List<Object> _classAnnotations = <Object>[];

  @override
  List<Object> get classAnnotations => _classAnnotations;

  static const List<Type> _supperTypes = const <Type>[APIModule, Initializable];

  @override
  List<Type> get supperTypes => _supperTypes;

  @override
  bool get hasMethodToJson => false;

  @override
  Object? callMethodToJson([GetOnlyModule? obj]) => null;

  static const List<String> _fieldsNames = const <String>[
    'allRoutesNames',
    'apiConfig',
    'apiRoot',
    'authenticationRoute',
    'cronJobs',
    'cyclicDependencies',
    'defaultRouteName',
    'hashCode',
    'initializationStatus',
    'isAsyncInitialization',
    'isInitialized',
    'isInitializing',
    'name',
    'routes',
    'security',
    'version',
  ];

  @override
  List<String> get fieldsNames => _fieldsNames;

  @override
  FieldReflection<GetOnlyModule, dynamic>? fieldImpl(
    String fieldName,
    GetOnlyModule? obj,
  ) {
    obj ??= object;

    var lc = fieldName.trim().toLowerCase();

    switch (lc) {
      case 'apiroot':
        return FieldReflection<GetOnlyModule, APIRoot>.direct(
          this,
          APIModule,
          const __TR<APIRoot>(APIRoot),
          'apiRoot',
          false,
          (o) => o.apiRoot,
          null,
          obj,
          true,
        );
      case 'name':
        return FieldReflection<GetOnlyModule, String>.direct(
          this,
          APIModule,
          __TR.tString,
          'name',
          false,
          (o) => o.name,
          null,
          obj,
          true,
        );
      case 'version':
        return FieldReflection<GetOnlyModule, String?>.direct(
          this,
          APIModule,
          __TR.tString,
          'version',
          true,
          (o) => o.version,
          null,
          obj,
          true,
        );
      case 'apiconfig':
        return FieldReflection<GetOnlyModule, APIConfig>.direct(
          this,
          APIModule,
          const __TR<APIConfig>(APIConfig),
          'apiConfig',
          false,
          (o) => o.apiConfig,
          null,
          obj,
          false,
        );
      case 'defaultroutename':
        return FieldReflection<GetOnlyModule, String?>.direct(
          this,
          APIModule,
          __TR.tString,
          'defaultRouteName',
          true,
          (o) => o.defaultRouteName,
          null,
          obj,
          false,
        );
      case 'cronjobs':
        return FieldReflection<GetOnlyModule, List<APICronJob>>.direct(
          this,
          APIModule,
          const __TR<List<APICronJob>>(List, <__TR>[
            __TR<APICronJob>(APICronJob),
          ]),
          'cronJobs',
          false,
          (o) => o.cronJobs,
          null,
          obj,
          false,
        );
      case 'allroutesnames':
        return FieldReflection<GetOnlyModule, Set<String>>.direct(
          this,
          APIModule,
          __TR.tSetString,
          'allRoutesNames',
          false,
          (o) => o.allRoutesNames,
          null,
          obj,
          false,
        );
      case 'routes':
        return FieldReflection<
          GetOnlyModule,
          APIRouteBuilder<APIModule>
        >.direct(
          this,
          APIModule,
          const __TR<APIRouteBuilder<APIModule>>(APIRouteBuilder, <__TR>[
            __TR<APIModule>(APIModule),
          ]),
          'routes',
          false,
          (o) => o.routes,
          null,
          obj,
          false,
        );
      case 'authenticationroute':
        return FieldReflection<GetOnlyModule, String>.direct(
          this,
          APIModule,
          __TR.tString,
          'authenticationRoute',
          false,
          (o) => o.authenticationRoute,
          null,
          obj,
          false,
        );
      case 'security':
        return FieldReflection<GetOnlyModule, APISecurity?>.direct(
          this,
          APIModule,
          const __TR<APISecurity>(APISecurity),
          'security',
          true,
          (o) => o.security,
          null,
          obj,
          false,
        );
      case 'hashcode':
        return FieldReflection<GetOnlyModule, int>.direct(
          this,
          APIModule,
          __TR.tInt,
          'hashCode',
          false,
          (o) => o.hashCode,
          null,
          obj,
          false,
          const [override],
        );
      case 'initializationstatus':
        return FieldReflection<GetOnlyModule, InitializationStatus>.direct(
          this,
          Initializable,
          const __TR<InitializationStatus>(InitializationStatus),
          'initializationStatus',
          false,
          (o) => o.initializationStatus,
          null,
          obj,
          false,
        );
      case 'isinitialized':
        return FieldReflection<GetOnlyModule, bool>.direct(
          this,
          Initializable,
          __TR.tBool,
          'isInitialized',
          false,
          (o) => o.isInitialized,
          null,
          obj,
          false,
        );
      case 'isinitializing':
        return FieldReflection<GetOnlyModule, bool>.direct(
          this,
          Initializable,
          __TR.tBool,
          'isInitializing',
          false,
          (o) => o.isInitializing,
          null,
          obj,
          false,
        );
      case 'isasyncinitialization':
        return FieldReflection<GetOnlyModule, bool>.direct(
          this,
          Initializable,
          __TR.tBool,
          'isAsyncInitialization',
          false,
          (o) => o.isAsyncInitialization,
          null,
          obj,
          false,
        );
      case 'cyclicdependencies':
        return FieldReflection<GetOnlyModule, List<Initializable>>.direct(
          this,
          Initializable,
          const __TR<List<Initializable>>(List, <__TR>[
            __TR<Initializable>(Initializable),
          ]),
          'cyclicDependencies',
          false,
          (o) => o.cyclicDependencies,
          null,
          obj,
          false,
        );
      default:
        return null;
    }
  }

  @override
  Map<String, dynamic> getFieldsValues(
    GetOnlyModule? obj, {
    bool withHashCode = false,
  }) {
    obj ??= object;
    return <String, dynamic>{
      'apiRoot': obj?.apiRoot,
      'name': obj?.name,
      'version': obj?.version,
      'apiConfig': obj?.apiConfig,
      'defaultRouteName': obj?.defaultRouteName,
      'cronJobs': obj?.cronJobs,
      'allRoutesNames': obj?.allRoutesNames,
      'routes': obj?.routes,
      'authenticationRoute': obj?.authenticationRoute,
      'security': obj?.security,
      'initializationStatus': obj?.initializationStatus,
      'isInitialized': obj?.isInitialized,
      'isInitializing': obj?.isInitializing,
      'isAsyncInitialization': obj?.isAsyncInitialization,
      'cyclicDependencies': obj?.cyclicDependencies,
      if (withHashCode) 'hashCode': obj?.hashCode,
    };
  }

  static const List<String> _staticFieldsNames = const <String>[];

  @override
  List<String> get staticFieldsNames => _staticFieldsNames;

  @override
  StaticFieldReflection<GetOnlyModule, T>? staticField<T>(String fieldName) =>
      null;

  static const List<String> _methodsNames = const <String>[
    'acceptsRequest',
    'addCronJob',
    'addRoute',
    'addRouteHandler',
    'apiInfo',
    'call',
    'checkInitialized',
    'configure',
    'describe',
    'doInitialization',
    'ensureConfigured',
    'ensureInitialized',
    'ensureInitializedAsync',
    'executeInitialized',
    'getRouteHandler',
    'getRouteHandlerByRequest',
    'getRoutesHandlersNames',
    'initialize',
    'initializeDependencies',
    'open',
    'resolveRoute',
  ];

  @override
  List<String> get methodsNames => _methodsNames;

  @override
  MethodReflection<GetOnlyModule, dynamic>? methodImpl(
    String methodName,
    GetOnlyModule? obj,
  ) {
    obj ??= object;

    var lc = methodName.trim().toLowerCase();

    switch (lc) {
      case 'configure':
        return MethodReflection<GetOnlyModule, void>(
          this,
          GetOnlyModule,
          'configure',
          __TR.tVoid,
          false,
          (o) => o!.configure,
          obj,
          null,
          null,
          null,
          const [override],
        );
      case 'describe':
        return MethodReflection<GetOnlyModule, APIResponse<String>>(
          this,
          GetOnlyModule,
          'describe',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.describe,
          obj,
          const <__PR>[__PR(__TR.tString, 'text', false, true)],
          null,
          null,
          null,
        );
      case 'open':
        return MethodReflection<GetOnlyModule, APIResponse<String>>(
          this,
          GetOnlyModule,
          'open',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.open,
          obj,
          const <__PR>[
            __PR(__TR.tString, 'combination', false, true, null, const [
              APISensitive(),
            ]),
          ],
          null,
          null,
          null,
        );
      case 'addcronjob':
        return MethodReflection<GetOnlyModule, void>(
          this,
          APIModule,
          'addCronJob',
          __TR.tVoid,
          false,
          (o) => o!.addCronJob,
          obj,
          const <__PR>[__PR(__TR<APICronJob>(APICronJob), 'job', false, true)],
          null,
          null,
          null,
        );
      case 'ensureconfigured':
        return MethodReflection<GetOnlyModule, void>(
          this,
          APIModule,
          'ensureConfigured',
          __TR.tVoid,
          false,
          (o) => o!.ensureConfigured,
          obj,
          null,
          null,
          null,
          null,
        );
      case 'initialize':
        return MethodReflection<GetOnlyModule, FutureOr<InitializationResult>>(
          this,
          APIModule,
          'initialize',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.initialize,
          obj,
          null,
          null,
          null,
          const [override],
        );
      case 'getrouteshandlersnames':
        return MethodReflection<GetOnlyModule, Iterable<String>>(
          this,
          APIModule,
          'getRoutesHandlersNames',
          const __TR<Iterable<String>>(Iterable, <__TR>[__TR.tString]),
          false,
          (o) => o!.getRoutesHandlersNames,
          obj,
          null,
          null,
          const <String, __PR>{
            'method': __PR(
              __TR<APIRequestMethod>(APIRequestMethod),
              'method',
              true,
              false,
            ),
          },
          null,
        );
      case 'addroute':
        return MethodReflection<GetOnlyModule, APIModule>(
          this,
          APIModule,
          'addRoute',
          const __TR<APIModule>(APIModule),
          false,
          (o) => o!.addRoute,
          obj,
          const <__PR>[
            __PR(
              __TR<APIRequestMethod>(APIRequestMethod),
              'method',
              true,
              true,
            ),
            __PR(__TR.tString, 'name', false, true),
            __PR(
              __TR<APIRouteFunction<dynamic>>(APIRouteFunction, <__TR>[
                __TR.tDynamic,
              ]),
              'function',
              false,
              true,
            ),
          ],
          null,
          const <String, __PR>{
            'config': __PR(
              __TR<APIRouteConfig>(APIRouteConfig),
              'config',
              true,
              false,
            ),
            'parameters': __PR(
              __TR<Map<String, TypeInfo>>(Map, <__TR>[
                __TR.tString,
                __TR<TypeInfo<dynamic>>(TypeInfo, <__TR>[__TR.tDynamic]),
              ]),
              'parameters',
              true,
              false,
            ),
            'rules': __PR(
              __TR<Iterable<APIRouteRule>>(Iterable, <__TR>[
                __TR<APIRouteRule>(APIRouteRule),
              ]),
              'rules',
              true,
              false,
            ),
          },
          null,
        );
      case 'addroutehandler':
        return MethodReflection<GetOnlyModule, APIModule>(
          this,
          APIModule,
          'addRouteHandler',
          const __TR<APIModule>(APIModule),
          false,
          (o) => o!.addRouteHandler,
          obj,
          const <__PR>[
            __PR(
              __TR<APIRouteHandler<dynamic>>(APIRouteHandler, <__TR>[
                __TR.tDynamic,
              ]),
              'routeHandler',
              false,
              true,
            ),
          ],
          null,
          null,
          null,
        );
      case 'getroutehandler':
        return MethodReflection<GetOnlyModule, APIRouteHandler<dynamic>?>(
          this,
          APIModule,
          'getRouteHandler',
          const __TR<APIRouteHandler<dynamic>>(APIRouteHandler, <__TR>[
            __TR.tDynamic,
          ]),
          true,
          (o) => o!.getRouteHandler,
          obj,
          const <__PR>[__PR(__TR.tString, 'name', false, true)],
          const <__PR>[
            __PR(
              __TR<APIRequestMethod>(APIRequestMethod),
              'method',
              true,
              false,
            ),
          ],
          null,
          null,
        );
      case 'getroutehandlerbyrequest':
        return MethodReflection<GetOnlyModule, APIRouteHandler<dynamic>?>(
          this,
          APIModule,
          'getRouteHandlerByRequest',
          const __TR<APIRouteHandler<dynamic>>(APIRouteHandler, <__TR>[
            __TR.tDynamic,
          ]),
          true,
          (o) => o!.getRouteHandlerByRequest,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          const <__PR>[__PR(__TR.tString, 'routeName', true, false)],
          null,
          null,
        );
      case 'resolveroute':
        return MethodReflection<GetOnlyModule, String>(
          this,
          APIModule,
          'resolveRoute',
          __TR.tString,
          false,
          (o) => o!.resolveRoute,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          null,
        );
      case 'call':
        return MethodReflection<GetOnlyModule, FutureOr<APIResponse<dynamic>>>(
          this,
          APIModule,
          'call',
          const __TR<FutureOr<APIResponse>>(FutureOr, <__TR>[
            __TR<APIResponse<dynamic>>(APIResponse, <__TR>[__TR.tDynamic]),
          ]),
          false,
          (o) => o!.call,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          null,
        );
      case 'acceptsrequest':
        return MethodReflection<GetOnlyModule, bool>(
          this,
          APIModule,
          'acceptsRequest',
          __TR.tBool,
          false,
          (o) => o!.acceptsRequest,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'apiRequest', false, true),
          ],
          null,
          null,
          null,
        );
      case 'apiinfo':
        return MethodReflection<GetOnlyModule, APIModuleInfo>(
          this,
          APIModule,
          'apiInfo',
          const __TR<APIModuleInfo>(APIModuleInfo),
          false,
          (o) => o!.apiInfo,
          obj,
          null,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'apiRequest', true, false),
          ],
          null,
          null,
        );
      case 'ensureinitialized':
        return MethodReflection<GetOnlyModule, FutureOr<InitializationResult>>(
          this,
          Initializable,
          'ensureInitialized',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.ensureInitialized,
          obj,
          null,
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      case 'ensureinitializedasync':
        return MethodReflection<GetOnlyModule, FutureOr<InitializationResult>>(
          this,
          Initializable,
          'ensureInitializedAsync',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.ensureInitializedAsync,
          obj,
          null,
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      case 'doinitialization':
        return MethodReflection<GetOnlyModule, FutureOr<InitializationResult>>(
          this,
          Initializable,
          'doInitialization',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.doInitialization,
          obj,
          null,
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      case 'initializedependencies':
        return MethodReflection<GetOnlyModule, FutureOr<List<Initializable>>>(
          this,
          Initializable,
          'initializeDependencies',
          const __TR<FutureOr<List<Initializable>>>(FutureOr, <__TR>[
            __TR<List<Initializable>>(List, <__TR>[
              __TR<Initializable>(Initializable),
            ]),
          ]),
          false,
          (o) => o!.initializeDependencies,
          obj,
          null,
          null,
          null,
          null,
        );
      case 'checkinitialized':
        return MethodReflection<GetOnlyModule, void>(
          this,
          Initializable,
          'checkInitialized',
          __TR.tVoid,
          false,
          (o) => o!.checkInitialized,
          obj,
          null,
          null,
          const <String, __PR>{
            'allowInProgress': __PR(
              __TR.tBool,
              'allowInProgress',
              false,
              false,
              true,
            ),
          },
          null,
        );
      case 'executeinitialized':
        return MethodReflection<GetOnlyModule, FutureOr<dynamic>>(
          this,
          Initializable,
          'executeInitialized',
          __TR.tFutureOrDynamic,
          false,
          (o) => o!.executeInitialized,
          obj,
          const <__PR>[
            __PR(
              __TR<ExecuteInitializedCallback<dynamic>>(
                ExecuteInitializedCallback,
                <__TR>[__TR.tDynamic],
              ),
              'callback',
              false,
              true,
            ),
          ],
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      default:
        return null;
    }
  }

  static const List<String> _staticMethodsNames = const <String>[];

  @override
  List<String> get staticMethodsNames => _staticMethodsNames;

  @override
  StaticMethodReflection<GetOnlyModule, R>? staticMethod<R>(
    String methodName,
  ) => null;
}

class VaultModule$reflection extends __ClassReflectionBase<VaultModule> {
  static final Expando<VaultModule$reflection> _objectReflections = Expando();

  factory VaultModule$reflection([VaultModule? object]) {
    if (object == null) return staticInstance;
    return _objectReflections[object] ??= VaultModule$reflection._(object);
  }

  VaultModule$reflection._([VaultModule? object])
    : super(VaultModule, r'VaultModule', object);

  static bool _registered = false;
  @override
  void register() {
    if (!_registered) {
      _registered = true;
      super.register();
      _registerSiblingsReflection();
    }
  }

  @override
  Version get languageVersion => Version.parse('3.13.0');

  @override
  VaultModule$reflection withObject([VaultModule? obj]) =>
      VaultModule$reflection(obj)..setupInternalsWith(this);

  static VaultModule$reflection? _withoutObjectInstance;
  @override
  VaultModule$reflection withoutObjectInstance() => staticInstance;

  @override
  Symbol? getSymbol(String? key) => _getSymbol(key);

  static VaultModule$reflection get staticInstance =>
      _withoutObjectInstance ??= VaultModule$reflection._();

  @override
  VaultModule$reflection getStaticInstance() => staticInstance;

  static bool _boot = false;
  static void boot() {
    if (_boot) return;
    _boot = true;
    VaultModule$reflection.staticInstance;
  }

  @override
  bool get hasDefaultConstructor => false;
  @override
  VaultModule? createInstanceWithDefaultConstructor() => null;

  @override
  bool get hasEmptyConstructor => false;
  @override
  VaultModule? createInstanceWithEmptyConstructor() => null;
  @override
  bool get hasNoRequiredArgsConstructor => false;
  @override
  VaultModule? createInstanceWithNoRequiredArgsConstructor() => null;

  static const List<String> _constructorsNames = const <String>[''];

  @override
  List<String> get constructorsNames => _constructorsNames;

  @override
  ConstructorReflection<VaultModule>? constructorImpl(String constructorName) {
    var lc = constructorName.trim().toLowerCase();

    switch (lc) {
      case '':
        return ConstructorReflection<VaultModule>(
          this,
          VaultModule,
          '',
          () => VaultModule.new,
          const <__PR>[__PR(__TR<APIRoot>(APIRoot), 'apiRoot', false, true)],
          null,
          null,
          null,
          invoker: (a) => VaultModule(a[0] as APIRoot),
        );
      default:
        return null;
    }
  }

  static const List<Object> _classAnnotations = <Object>[];

  @override
  List<Object> get classAnnotations => _classAnnotations;

  static const List<Type> _supperTypes = const <Type>[APIModule, Initializable];

  @override
  List<Type> get supperTypes => _supperTypes;

  @override
  bool get hasMethodToJson => false;

  @override
  Object? callMethodToJson([VaultModule? obj]) => null;

  static const List<String> _fieldsNames = const <String>[
    'allRoutesNames',
    'apiConfig',
    'apiRoot',
    'authenticationRoute',
    'cronJobs',
    'cyclicDependencies',
    'defaultRouteName',
    'hashCode',
    'initializationStatus',
    'isAsyncInitialization',
    'isInitialized',
    'isInitializing',
    'name',
    'routes',
    'security',
    'version',
  ];

  @override
  List<String> get fieldsNames => _fieldsNames;

  @override
  FieldReflection<VaultModule, dynamic>? fieldImpl(
    String fieldName,
    VaultModule? obj,
  ) {
    obj ??= object;

    var lc = fieldName.trim().toLowerCase();

    switch (lc) {
      case 'apiroot':
        return FieldReflection<VaultModule, APIRoot>.direct(
          this,
          APIModule,
          const __TR<APIRoot>(APIRoot),
          'apiRoot',
          false,
          (o) => o.apiRoot,
          null,
          obj,
          true,
        );
      case 'name':
        return FieldReflection<VaultModule, String>.direct(
          this,
          APIModule,
          __TR.tString,
          'name',
          false,
          (o) => o.name,
          null,
          obj,
          true,
        );
      case 'version':
        return FieldReflection<VaultModule, String?>.direct(
          this,
          APIModule,
          __TR.tString,
          'version',
          true,
          (o) => o.version,
          null,
          obj,
          true,
        );
      case 'apiconfig':
        return FieldReflection<VaultModule, APIConfig>.direct(
          this,
          APIModule,
          const __TR<APIConfig>(APIConfig),
          'apiConfig',
          false,
          (o) => o.apiConfig,
          null,
          obj,
          false,
        );
      case 'defaultroutename':
        return FieldReflection<VaultModule, String?>.direct(
          this,
          APIModule,
          __TR.tString,
          'defaultRouteName',
          true,
          (o) => o.defaultRouteName,
          null,
          obj,
          false,
        );
      case 'cronjobs':
        return FieldReflection<VaultModule, List<APICronJob>>.direct(
          this,
          APIModule,
          const __TR<List<APICronJob>>(List, <__TR>[
            __TR<APICronJob>(APICronJob),
          ]),
          'cronJobs',
          false,
          (o) => o.cronJobs,
          null,
          obj,
          false,
        );
      case 'allroutesnames':
        return FieldReflection<VaultModule, Set<String>>.direct(
          this,
          APIModule,
          __TR.tSetString,
          'allRoutesNames',
          false,
          (o) => o.allRoutesNames,
          null,
          obj,
          false,
        );
      case 'routes':
        return FieldReflection<VaultModule, APIRouteBuilder<APIModule>>.direct(
          this,
          APIModule,
          const __TR<APIRouteBuilder<APIModule>>(APIRouteBuilder, <__TR>[
            __TR<APIModule>(APIModule),
          ]),
          'routes',
          false,
          (o) => o.routes,
          null,
          obj,
          false,
        );
      case 'authenticationroute':
        return FieldReflection<VaultModule, String>.direct(
          this,
          APIModule,
          __TR.tString,
          'authenticationRoute',
          false,
          (o) => o.authenticationRoute,
          null,
          obj,
          false,
        );
      case 'security':
        return FieldReflection<VaultModule, APISecurity?>.direct(
          this,
          APIModule,
          const __TR<APISecurity>(APISecurity),
          'security',
          true,
          (o) => o.security,
          null,
          obj,
          false,
        );
      case 'hashcode':
        return FieldReflection<VaultModule, int>.direct(
          this,
          APIModule,
          __TR.tInt,
          'hashCode',
          false,
          (o) => o.hashCode,
          null,
          obj,
          false,
          const [override],
        );
      case 'initializationstatus':
        return FieldReflection<VaultModule, InitializationStatus>.direct(
          this,
          Initializable,
          const __TR<InitializationStatus>(InitializationStatus),
          'initializationStatus',
          false,
          (o) => o.initializationStatus,
          null,
          obj,
          false,
        );
      case 'isinitialized':
        return FieldReflection<VaultModule, bool>.direct(
          this,
          Initializable,
          __TR.tBool,
          'isInitialized',
          false,
          (o) => o.isInitialized,
          null,
          obj,
          false,
        );
      case 'isinitializing':
        return FieldReflection<VaultModule, bool>.direct(
          this,
          Initializable,
          __TR.tBool,
          'isInitializing',
          false,
          (o) => o.isInitializing,
          null,
          obj,
          false,
        );
      case 'isasyncinitialization':
        return FieldReflection<VaultModule, bool>.direct(
          this,
          Initializable,
          __TR.tBool,
          'isAsyncInitialization',
          false,
          (o) => o.isAsyncInitialization,
          null,
          obj,
          false,
        );
      case 'cyclicdependencies':
        return FieldReflection<VaultModule, List<Initializable>>.direct(
          this,
          Initializable,
          const __TR<List<Initializable>>(List, <__TR>[
            __TR<Initializable>(Initializable),
          ]),
          'cyclicDependencies',
          false,
          (o) => o.cyclicDependencies,
          null,
          obj,
          false,
        );
      default:
        return null;
    }
  }

  @override
  Map<String, dynamic> getFieldsValues(
    VaultModule? obj, {
    bool withHashCode = false,
  }) {
    obj ??= object;
    return <String, dynamic>{
      'apiRoot': obj?.apiRoot,
      'name': obj?.name,
      'version': obj?.version,
      'apiConfig': obj?.apiConfig,
      'defaultRouteName': obj?.defaultRouteName,
      'cronJobs': obj?.cronJobs,
      'allRoutesNames': obj?.allRoutesNames,
      'routes': obj?.routes,
      'authenticationRoute': obj?.authenticationRoute,
      'security': obj?.security,
      'initializationStatus': obj?.initializationStatus,
      'isInitialized': obj?.isInitialized,
      'isInitializing': obj?.isInitializing,
      'isAsyncInitialization': obj?.isAsyncInitialization,
      'cyclicDependencies': obj?.cyclicDependencies,
      if (withHashCode) 'hashCode': obj?.hashCode,
    };
  }

  static const List<String> _staticFieldsNames = const <String>[];

  @override
  List<String> get staticFieldsNames => _staticFieldsNames;

  @override
  StaticFieldReflection<VaultModule, T>? staticField<T>(String fieldName) =>
      null;

  static const List<String> _methodsNames = const <String>[
    'acceptsRequest',
    'addCronJob',
    'addRoute',
    'addRouteHandler',
    'apiInfo',
    'call',
    'change',
    'changeFail',
    'checkInitialized',
    'configure',
    'describe',
    'describeFail',
    'doInitialization',
    'ensureConfigured',
    'ensureInitialized',
    'ensureInitializedAsync',
    'executeInitialized',
    'find',
    'getRouteHandler',
    'getRouteHandlerByRequest',
    'getRoutesHandlersNames',
    'initialize',
    'initializeDependencies',
    'open',
    'openFail',
    'registerFail',
    'resolveRoute',
  ];

  @override
  List<String> get methodsNames => _methodsNames;

  @override
  MethodReflection<VaultModule, dynamic>? methodImpl(
    String methodName,
    VaultModule? obj,
  ) {
    obj ??= object;

    var lc = methodName.trim().toLowerCase();

    switch (lc) {
      case 'configure':
        return MethodReflection<VaultModule, void>(
          this,
          VaultModule,
          'configure',
          __TR.tVoid,
          false,
          (o) => o!.configure,
          obj,
          null,
          null,
          null,
          const [override],
        );
      case 'open':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'open',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.open,
          obj,
          const <__PR>[
            __PR(__TR.tInt, 'id', false, true),
            __PR(__TR.tString, 'combination', true, true, null, const [
              APISensitive(),
            ]),
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          null,
        );
      case 'change':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'change',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.change,
          obj,
          const <__PR>[
            __PR(__TR.tString, 'current', false, true),
            __PR(__TR.tString, 'next', false, true),
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          const [APISensitive()],
        );
      case 'describe':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'describe',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.describe,
          obj,
          const <__PR>[
            __PR(__TR.tInt, 'id', false, true),
            __PR(__TR.tString, 'text', false, true),
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          null,
        );
      case 'openfail':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'openFail',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.openFail,
          obj,
          const <__PR>[
            __PR(__TR.tInt, 'id', false, true),
            __PR(__TR.tString, 'combination', false, true, null, const [
              APISensitive(),
            ]),
            __PR(__TR.tString, 'password', false, true),
          ],
          null,
          null,
          null,
        );
      case 'changefail':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'changeFail',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.changeFail,
          obj,
          const <__PR>[
            __PR(__TR.tString, 'current', false, true),
            __PR(__TR.tInt, 'attempts', true, true),
          ],
          null,
          null,
          const [APISensitive()],
        );
      case 'describefail':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'describeFail',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.describeFail,
          obj,
          const <__PR>[
            __PR(__TR.tInt, 'id', false, true),
            __PR(__TR.tString, 'password', false, true),
          ],
          null,
          null,
          null,
        );
      case 'registerfail':
        return MethodReflection<VaultModule, APIResponse<String>>(
          this,
          VaultModule,
          'registerFail',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.registerFail,
          obj,
          const <__PR>[__PR(__TR.tMapStringObject, 'user', false, true)],
          null,
          null,
          null,
        );
      case 'find':
        return MethodReflection<VaultModule, APIResponse<String?>>(
          this,
          VaultModule,
          'find',
          const __TR<APIResponse<String?>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.find,
          obj,
          const <__PR>[__PR(__TR.tString, 'code', true, true)],
          null,
          null,
          const [APISensitive()],
        );
      case 'addcronjob':
        return MethodReflection<VaultModule, void>(
          this,
          APIModule,
          'addCronJob',
          __TR.tVoid,
          false,
          (o) => o!.addCronJob,
          obj,
          const <__PR>[__PR(__TR<APICronJob>(APICronJob), 'job', false, true)],
          null,
          null,
          null,
        );
      case 'ensureconfigured':
        return MethodReflection<VaultModule, void>(
          this,
          APIModule,
          'ensureConfigured',
          __TR.tVoid,
          false,
          (o) => o!.ensureConfigured,
          obj,
          null,
          null,
          null,
          null,
        );
      case 'initialize':
        return MethodReflection<VaultModule, FutureOr<InitializationResult>>(
          this,
          APIModule,
          'initialize',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.initialize,
          obj,
          null,
          null,
          null,
          const [override],
        );
      case 'getrouteshandlersnames':
        return MethodReflection<VaultModule, Iterable<String>>(
          this,
          APIModule,
          'getRoutesHandlersNames',
          const __TR<Iterable<String>>(Iterable, <__TR>[__TR.tString]),
          false,
          (o) => o!.getRoutesHandlersNames,
          obj,
          null,
          null,
          const <String, __PR>{
            'method': __PR(
              __TR<APIRequestMethod>(APIRequestMethod),
              'method',
              true,
              false,
            ),
          },
          null,
        );
      case 'addroute':
        return MethodReflection<VaultModule, APIModule>(
          this,
          APIModule,
          'addRoute',
          const __TR<APIModule>(APIModule),
          false,
          (o) => o!.addRoute,
          obj,
          const <__PR>[
            __PR(
              __TR<APIRequestMethod>(APIRequestMethod),
              'method',
              true,
              true,
            ),
            __PR(__TR.tString, 'name', false, true),
            __PR(
              __TR<APIRouteFunction<dynamic>>(APIRouteFunction, <__TR>[
                __TR.tDynamic,
              ]),
              'function',
              false,
              true,
            ),
          ],
          null,
          const <String, __PR>{
            'config': __PR(
              __TR<APIRouteConfig>(APIRouteConfig),
              'config',
              true,
              false,
            ),
            'parameters': __PR(
              __TR<Map<String, TypeInfo>>(Map, <__TR>[
                __TR.tString,
                __TR<TypeInfo<dynamic>>(TypeInfo, <__TR>[__TR.tDynamic]),
              ]),
              'parameters',
              true,
              false,
            ),
            'rules': __PR(
              __TR<Iterable<APIRouteRule>>(Iterable, <__TR>[
                __TR<APIRouteRule>(APIRouteRule),
              ]),
              'rules',
              true,
              false,
            ),
          },
          null,
        );
      case 'addroutehandler':
        return MethodReflection<VaultModule, APIModule>(
          this,
          APIModule,
          'addRouteHandler',
          const __TR<APIModule>(APIModule),
          false,
          (o) => o!.addRouteHandler,
          obj,
          const <__PR>[
            __PR(
              __TR<APIRouteHandler<dynamic>>(APIRouteHandler, <__TR>[
                __TR.tDynamic,
              ]),
              'routeHandler',
              false,
              true,
            ),
          ],
          null,
          null,
          null,
        );
      case 'getroutehandler':
        return MethodReflection<VaultModule, APIRouteHandler<dynamic>?>(
          this,
          APIModule,
          'getRouteHandler',
          const __TR<APIRouteHandler<dynamic>>(APIRouteHandler, <__TR>[
            __TR.tDynamic,
          ]),
          true,
          (o) => o!.getRouteHandler,
          obj,
          const <__PR>[__PR(__TR.tString, 'name', false, true)],
          const <__PR>[
            __PR(
              __TR<APIRequestMethod>(APIRequestMethod),
              'method',
              true,
              false,
            ),
          ],
          null,
          null,
        );
      case 'getroutehandlerbyrequest':
        return MethodReflection<VaultModule, APIRouteHandler<dynamic>?>(
          this,
          APIModule,
          'getRouteHandlerByRequest',
          const __TR<APIRouteHandler<dynamic>>(APIRouteHandler, <__TR>[
            __TR.tDynamic,
          ]),
          true,
          (o) => o!.getRouteHandlerByRequest,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          const <__PR>[__PR(__TR.tString, 'routeName', true, false)],
          null,
          null,
        );
      case 'resolveroute':
        return MethodReflection<VaultModule, String>(
          this,
          APIModule,
          'resolveRoute',
          __TR.tString,
          false,
          (o) => o!.resolveRoute,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          null,
        );
      case 'call':
        return MethodReflection<VaultModule, FutureOr<APIResponse<dynamic>>>(
          this,
          APIModule,
          'call',
          const __TR<FutureOr<APIResponse>>(FutureOr, <__TR>[
            __TR<APIResponse<dynamic>>(APIResponse, <__TR>[__TR.tDynamic]),
          ]),
          false,
          (o) => o!.call,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'request', false, true),
          ],
          null,
          null,
          null,
        );
      case 'acceptsrequest':
        return MethodReflection<VaultModule, bool>(
          this,
          APIModule,
          'acceptsRequest',
          __TR.tBool,
          false,
          (o) => o!.acceptsRequest,
          obj,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'apiRequest', false, true),
          ],
          null,
          null,
          null,
        );
      case 'apiinfo':
        return MethodReflection<VaultModule, APIModuleInfo>(
          this,
          APIModule,
          'apiInfo',
          const __TR<APIModuleInfo>(APIModuleInfo),
          false,
          (o) => o!.apiInfo,
          obj,
          null,
          const <__PR>[
            __PR(__TR<APIRequest>(APIRequest), 'apiRequest', true, false),
          ],
          null,
          null,
        );
      case 'ensureinitialized':
        return MethodReflection<VaultModule, FutureOr<InitializationResult>>(
          this,
          Initializable,
          'ensureInitialized',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.ensureInitialized,
          obj,
          null,
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      case 'ensureinitializedasync':
        return MethodReflection<VaultModule, FutureOr<InitializationResult>>(
          this,
          Initializable,
          'ensureInitializedAsync',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.ensureInitializedAsync,
          obj,
          null,
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      case 'doinitialization':
        return MethodReflection<VaultModule, FutureOr<InitializationResult>>(
          this,
          Initializable,
          'doInitialization',
          const __TR<FutureOr<InitializationResult>>(FutureOr, <__TR>[
            __TR<InitializationResult>(InitializationResult),
          ]),
          false,
          (o) => o!.doInitialization,
          obj,
          null,
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      case 'initializedependencies':
        return MethodReflection<VaultModule, FutureOr<List<Initializable>>>(
          this,
          Initializable,
          'initializeDependencies',
          const __TR<FutureOr<List<Initializable>>>(FutureOr, <__TR>[
            __TR<List<Initializable>>(List, <__TR>[
              __TR<Initializable>(Initializable),
            ]),
          ]),
          false,
          (o) => o!.initializeDependencies,
          obj,
          null,
          null,
          null,
          null,
        );
      case 'checkinitialized':
        return MethodReflection<VaultModule, void>(
          this,
          Initializable,
          'checkInitialized',
          __TR.tVoid,
          false,
          (o) => o!.checkInitialized,
          obj,
          null,
          null,
          const <String, __PR>{
            'allowInProgress': __PR(
              __TR.tBool,
              'allowInProgress',
              false,
              false,
              true,
            ),
          },
          null,
        );
      case 'executeinitialized':
        return MethodReflection<VaultModule, FutureOr<dynamic>>(
          this,
          Initializable,
          'executeInitialized',
          __TR.tFutureOrDynamic,
          false,
          (o) => o!.executeInitialized,
          obj,
          const <__PR>[
            __PR(
              __TR<ExecuteInitializedCallback<dynamic>>(
                ExecuteInitializedCallback,
                <__TR>[__TR.tDynamic],
              ),
              'callback',
              false,
              true,
            ),
          ],
          null,
          const <String, __PR>{
            'parent': __PR(
              __TR<Initializable>(Initializable),
              'parent',
              true,
              false,
            ),
          },
          null,
        );
      default:
        return null;
    }
  }

  static const List<String> _staticMethodsNames = const <String>[];

  @override
  List<String> get staticMethodsNames => _staticMethodsNames;

  @override
  StaticMethodReflection<VaultModule, R>? staticMethod<R>(String methodName) =>
      null;
}

extension GetOnlyModule$reflectionExtension on GetOnlyModule {
  /// Returns a [ClassReflection] for type [GetOnlyModule]. (Generated by [ReflectionFactory])
  ClassReflection<GetOnlyModule> get reflection =>
      GetOnlyModule$reflection(this);

  /// Returns a JSON for type [GetOnlyModule]. (Generated by [ReflectionFactory])
  Object? toJson({bool duplicatedEntitiesAsID = false}) =>
      reflection.toJson(null, null, duplicatedEntitiesAsID);

  /// Returns a JSON [Map] for type [GetOnlyModule]. (Generated by [ReflectionFactory])
  Map<String, dynamic>? toJsonMap({bool duplicatedEntitiesAsID = false}) =>
      reflection.toJsonMap(duplicatedEntitiesAsID: duplicatedEntitiesAsID);

  /// Returns an encoded JSON [String] for type [GetOnlyModule]. (Generated by [ReflectionFactory])
  String toJsonEncoded({
    bool pretty = false,
    bool duplicatedEntitiesAsID = false,
  }) => reflection.toJsonEncoded(
    pretty: pretty,
    duplicatedEntitiesAsID: duplicatedEntitiesAsID,
  );

  /// Returns a JSON for type [GetOnlyModule] using the class fields. (Generated by [ReflectionFactory])
  Object? toJsonFromFields({bool duplicatedEntitiesAsID = false}) => reflection
      .toJsonFromFields(duplicatedEntitiesAsID: duplicatedEntitiesAsID);
}

extension VaultModule$reflectionExtension on VaultModule {
  /// Returns a [ClassReflection] for type [VaultModule]. (Generated by [ReflectionFactory])
  ClassReflection<VaultModule> get reflection => VaultModule$reflection(this);

  /// Returns a JSON for type [VaultModule]. (Generated by [ReflectionFactory])
  Object? toJson({bool duplicatedEntitiesAsID = false}) =>
      reflection.toJson(null, null, duplicatedEntitiesAsID);

  /// Returns a JSON [Map] for type [VaultModule]. (Generated by [ReflectionFactory])
  Map<String, dynamic>? toJsonMap({bool duplicatedEntitiesAsID = false}) =>
      reflection.toJsonMap(duplicatedEntitiesAsID: duplicatedEntitiesAsID);

  /// Returns an encoded JSON [String] for type [VaultModule]. (Generated by [ReflectionFactory])
  String toJsonEncoded({
    bool pretty = false,
    bool duplicatedEntitiesAsID = false,
  }) => reflection.toJsonEncoded(
    pretty: pretty,
    duplicatedEntitiesAsID: duplicatedEntitiesAsID,
  );

  /// Returns a JSON for type [VaultModule] using the class fields. (Generated by [ReflectionFactory])
  Object? toJsonFromFields({bool duplicatedEntitiesAsID = false}) => reflection
      .toJsonFromFields(duplicatedEntitiesAsID: duplicatedEntitiesAsID);
}

extension GetOnlyModuleProxy$reflectionProxy on GetOnlyModuleProxy {
  Future<String> describe(String text) {
    var ret = onCall(this, 'describe', <String, dynamic>{
      'text': text,
    }, __TR.tFutureString);
    return __retFut$<String>(ret);
  }

  Future<String> open(String combination) {
    var ret = onCall(
      this,
      'open',
      <String, dynamic>{'combination': combination},
      __TR.tFutureString,
      methodInfo: const ClassProxyMethodInfo(
        parametersAnnotations: <String, Set<String>>{
          'combination': <String>{'APISensitive'},
        },
      ),
    );
    return __retFut$<String>(ret);
  }
}

extension VaultModuleProxy$reflectionProxy on VaultModuleProxy {
  Future<String> open(int id, String? combination) {
    var ret = onCall(
      this,
      'open',
      <String, dynamic>{'id': id, 'combination': combination},
      __TR.tFutureString,
      methodInfo: const ClassProxyMethodInfo(
        parametersAnnotations: <String, Set<String>>{
          'combination': <String>{'APISensitive'},
        },
      ),
    );
    return __retFut$<String>(ret);
  }

  Future<String> change(String current, String next) {
    var ret = onCall(
      this,
      'change',
      <String, dynamic>{'current': current, 'next': next},
      __TR.tFutureString,
      methodInfo: const ClassProxyMethodInfo(
        annotations: <String>{'APISensitive'},
      ),
    );
    return __retFut$<String>(ret);
  }

  Future<String> describe(int id, String text) {
    var ret = onCall(this, 'describe', <String, dynamic>{
      'id': id,
      'text': text,
    }, __TR.tFutureString);
    return __retFut$<String>(ret);
  }

  Future<String> openFail(int id, String combination, String password) {
    var ret = onCall(
      this,
      'openFail',
      <String, dynamic>{
        'id': id,
        'combination': combination,
        'password': password,
      },
      __TR.tFutureString,
      methodInfo: const ClassProxyMethodInfo(
        parametersAnnotations: <String, Set<String>>{
          'combination': <String>{'APISensitive'},
        },
      ),
    );
    return __retFut$<String>(ret);
  }

  Future<String> changeFail(String current, int? attempts) {
    var ret = onCall(
      this,
      'changeFail',
      <String, dynamic>{'current': current, 'attempts': attempts},
      __TR.tFutureString,
      methodInfo: const ClassProxyMethodInfo(
        annotations: <String>{'APISensitive'},
      ),
    );
    return __retFut$<String>(ret);
  }

  Future<String> describeFail(int id, String password) {
    var ret = onCall(this, 'describeFail', <String, dynamic>{
      'id': id,
      'password': password,
    }, __TR.tFutureString);
    return __retFut$<String>(ret);
  }

  Future<String> registerFail(Map<String, Object?> user) {
    var ret = onCall(this, 'registerFail', <String, dynamic>{
      'user': user,
    }, __TR.tFutureString);
    return __retFut$<String>(ret);
  }

  Future<String?> find(String? code) {
    var ret = onCall(
      this,
      'find',
      <String, dynamic>{'code': code},
      __TR.tFutureString,
      methodInfo: const ClassProxyMethodInfo(
        annotations: <String>{'APISensitive'},
      ),
    );
    return __retFut$<String?>(ret);
  }
}

List<Reflection> _listSiblingsReflection() => <Reflection>[
  GetOnlyModule$reflection(),
  VaultModule$reflection(),
];

List<Reflection>? _siblingsReflectionList;
List<Reflection> _siblingsReflection() => _siblingsReflectionList ??=
    List<Reflection>.unmodifiable(_listSiblingsReflection());

bool _registerSiblingsReflectionCalled = false;
void _registerSiblingsReflection() {
  if (_registerSiblingsReflectionCalled) return;
  _registerSiblingsReflectionCalled = true;
  var length = _listSiblingsReflection().length;
  assert(length > 0);
}
