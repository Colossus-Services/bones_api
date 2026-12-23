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

part of 'bones_api_sensitive_test.dart';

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
    case r"code":
      return const Symbol(r"code");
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

// ignore: non_constant_identifier_names
SensitiveModule SensitiveModule$fromJson(Map<String, Object?> map) =>
    SensitiveModule$reflection.staticInstance.fromJson(map);
// ignore: non_constant_identifier_names
SensitiveModule SensitiveModule$fromJsonEncoded(String jsonEncoded) =>
    SensitiveModule$reflection.staticInstance.fromJsonEncoded(jsonEncoded);

class SensitiveModule$reflection
    extends __ClassReflectionBase<SensitiveModule> {
  static final Expando<SensitiveModule$reflection> _objectReflections =
      Expando();

  factory SensitiveModule$reflection([SensitiveModule? object]) {
    if (object == null) return staticInstance;
    return _objectReflections[object] ??= SensitiveModule$reflection._(object);
  }

  SensitiveModule$reflection._([SensitiveModule? object])
    : super(SensitiveModule, r'SensitiveModule', object);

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
  SensitiveModule$reflection withObject([SensitiveModule? obj]) =>
      SensitiveModule$reflection(obj)..setupInternalsWith(this);

  static SensitiveModule$reflection? _withoutObjectInstance;
  @override
  SensitiveModule$reflection withoutObjectInstance() => staticInstance;

  @override
  Symbol? getSymbol(String? key) => _getSymbol(key);

  static SensitiveModule$reflection get staticInstance =>
      _withoutObjectInstance ??= SensitiveModule$reflection._();

  @override
  SensitiveModule$reflection getStaticInstance() => staticInstance;

  static bool _boot = false;
  static void boot() {
    if (_boot) return;
    _boot = true;
    SensitiveModule$reflection.staticInstance;
  }

  @override
  bool get hasDefaultConstructor => false;
  @override
  SensitiveModule? createInstanceWithDefaultConstructor() => null;

  @override
  bool get hasEmptyConstructor => false;
  @override
  SensitiveModule? createInstanceWithEmptyConstructor() => null;
  @override
  bool get hasNoRequiredArgsConstructor => false;
  @override
  SensitiveModule? createInstanceWithNoRequiredArgsConstructor() => null;

  static const List<String> _constructorsNames = const <String>[''];

  @override
  List<String> get constructorsNames => _constructorsNames;

  @override
  ConstructorReflection<SensitiveModule>? constructorImpl(
    String constructorName,
  ) {
    var lc = constructorName.trim().toLowerCase();

    switch (lc) {
      case '':
        return ConstructorReflection<SensitiveModule>(
          this,
          SensitiveModule,
          '',
          () => SensitiveModule.new,
          const <__PR>[__PR(__TR<APIRoot>(APIRoot), 'apiRoot', false, true)],
          null,
          null,
          null,
          invoker: (a) => SensitiveModule(a[0] as APIRoot),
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
  Object? callMethodToJson([SensitiveModule? obj]) => null;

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
  FieldReflection<SensitiveModule, dynamic>? fieldImpl(
    String fieldName,
    SensitiveModule? obj,
  ) {
    obj ??= object;

    var lc = fieldName.trim().toLowerCase();

    switch (lc) {
      case 'apiroot':
        return FieldReflection<SensitiveModule, APIRoot>.direct(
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
        return FieldReflection<SensitiveModule, String>.direct(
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
        return FieldReflection<SensitiveModule, String?>.direct(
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
        return FieldReflection<SensitiveModule, APIConfig>.direct(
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
        return FieldReflection<SensitiveModule, String?>.direct(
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
        return FieldReflection<SensitiveModule, List<APICronJob>>.direct(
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
        return FieldReflection<SensitiveModule, Set<String>>.direct(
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
          SensitiveModule,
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
        return FieldReflection<SensitiveModule, String>.direct(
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
        return FieldReflection<SensitiveModule, APISecurity?>.direct(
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
        return FieldReflection<SensitiveModule, int>.direct(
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
        return FieldReflection<SensitiveModule, InitializationStatus>.direct(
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
        return FieldReflection<SensitiveModule, bool>.direct(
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
        return FieldReflection<SensitiveModule, bool>.direct(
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
        return FieldReflection<SensitiveModule, bool>.direct(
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
        return FieldReflection<SensitiveModule, List<Initializable>>.direct(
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
    SensitiveModule? obj, {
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
  StaticFieldReflection<SensitiveModule, T>? staticField<T>(String fieldName) =>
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
    'doInitialization',
    'echo',
    'ensureConfigured',
    'ensureInitialized',
    'ensureInitializedAsync',
    'executeInitialized',
    'getRouteHandler',
    'getRouteHandlerByRequest',
    'getRoutesHandlersNames',
    'initialize',
    'initializeDependencies',
    'register',
    'resolveRoute',
    'storeCard',
  ];

  @override
  List<String> get methodsNames => _methodsNames;

  @override
  MethodReflection<SensitiveModule, dynamic>? methodImpl(
    String methodName,
    SensitiveModule? obj,
  ) {
    obj ??= object;

    var lc = methodName.trim().toLowerCase();

    switch (lc) {
      case 'configure':
        return MethodReflection<SensitiveModule, void>(
          this,
          SensitiveModule,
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
      case 'register':
        return MethodReflection<SensitiveModule, APIResponse<String>>(
          this,
          SensitiveModule,
          'register',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.register,
          obj,
          const <__PR>[
            __PR(__TR.tInt, 'customerId', false, true),
            __PR(__TR.tString, 'cardNumber', false, true, null, const [
              APISensitive(),
            ]),
            __PR(__TR.tString, 'cvv', false, true, null, const [
              APISensitive(),
            ]),
          ],
          null,
          null,
          null,
        );
      case 'echo':
        return MethodReflection<SensitiveModule, APIResponse<String>>(
          this,
          SensitiveModule,
          'echo',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.echo,
          obj,
          const <__PR>[__PR(__TR.tString, 'name', false, true)],
          null,
          const <String, __PR>{
            'code': __PR(__TR.tString, 'code', true, false, null, const [
              APISensitive(),
            ]),
          },
          null,
        );
      case 'storecard':
        return MethodReflection<SensitiveModule, APIResponse<String>>(
          this,
          SensitiveModule,
          'storeCard',
          const __TR<APIResponse<String>>(APIResponse, <__TR>[__TR.tString]),
          false,
          (o) => o!.storeCard,
          obj,
          const <__PR>[
            __PR(__TR<EncryptedCard>(EncryptedCard), 'card', false, true),
          ],
          null,
          null,
          null,
        );
      case 'addcronjob':
        return MethodReflection<SensitiveModule, void>(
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
        return MethodReflection<SensitiveModule, void>(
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
        return MethodReflection<
          SensitiveModule,
          FutureOr<InitializationResult>
        >(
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
        return MethodReflection<SensitiveModule, Iterable<String>>(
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
        return MethodReflection<SensitiveModule, APIModule>(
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
        return MethodReflection<SensitiveModule, APIModule>(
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
        return MethodReflection<SensitiveModule, APIRouteHandler<dynamic>?>(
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
        return MethodReflection<SensitiveModule, APIRouteHandler<dynamic>?>(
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
        return MethodReflection<SensitiveModule, String>(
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
        return MethodReflection<
          SensitiveModule,
          FutureOr<APIResponse<dynamic>>
        >(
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
        return MethodReflection<SensitiveModule, bool>(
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
        return MethodReflection<SensitiveModule, APIModuleInfo>(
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
        return MethodReflection<
          SensitiveModule,
          FutureOr<InitializationResult>
        >(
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
        return MethodReflection<
          SensitiveModule,
          FutureOr<InitializationResult>
        >(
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
        return MethodReflection<
          SensitiveModule,
          FutureOr<InitializationResult>
        >(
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
        return MethodReflection<SensitiveModule, FutureOr<List<Initializable>>>(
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
        return MethodReflection<SensitiveModule, void>(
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
        return MethodReflection<SensitiveModule, FutureOr<dynamic>>(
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
  StaticMethodReflection<SensitiveModule, R>? staticMethod<R>(
    String methodName,
  ) => null;
}

extension SensitiveModule$reflectionExtension on SensitiveModule {
  /// Returns a [ClassReflection] for type [SensitiveModule]. (Generated by [ReflectionFactory])
  ClassReflection<SensitiveModule> get reflection =>
      SensitiveModule$reflection(this);

  /// Returns a JSON for type [SensitiveModule]. (Generated by [ReflectionFactory])
  Object? toJson({bool duplicatedEntitiesAsID = false}) =>
      reflection.toJson(null, null, duplicatedEntitiesAsID);

  /// Returns a JSON [Map] for type [SensitiveModule]. (Generated by [ReflectionFactory])
  Map<String, dynamic>? toJsonMap({bool duplicatedEntitiesAsID = false}) =>
      reflection.toJsonMap(duplicatedEntitiesAsID: duplicatedEntitiesAsID);

  /// Returns an encoded JSON [String] for type [SensitiveModule]. (Generated by [ReflectionFactory])
  String toJsonEncoded({
    bool pretty = false,
    bool duplicatedEntitiesAsID = false,
  }) => reflection.toJsonEncoded(
    pretty: pretty,
    duplicatedEntitiesAsID: duplicatedEntitiesAsID,
  );

  /// Returns a JSON for type [SensitiveModule] using the class fields. (Generated by [ReflectionFactory])
  Object? toJsonFromFields({bool duplicatedEntitiesAsID = false}) => reflection
      .toJsonFromFields(duplicatedEntitiesAsID: duplicatedEntitiesAsID);
}

List<Reflection> _listSiblingsReflection() => <Reflection>[
  SensitiveModule$reflection(),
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
