import 'dart:collection';
import 'dart:convert' as dart_convert;
import 'dart:typed_data';

import 'package:async_events/async_events.dart';
import 'package:async_extension/async_extension.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart' show sha256, sha384, sha512;
import 'package:logging/logging.dart' as logging;
import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:meta/meta_meta.dart';
import 'package:reflection_factory/reflection_factory.dart';
import 'package:shared_map/shared_map.dart';
import 'package:statistics/statistics.dart';
import 'package:swiss_knife/swiss_knife.dart' show MimeType;

import 'bones_api_authentication.dart';
import 'bones_api_config.dart';
import 'bones_api_cron.dart';
import 'bones_api_cron_scheduler.dart';
import 'bones_api_cron_store.dart';
import 'bones_api_entity.dart';
import 'bones_api_entity_cipher.dart';
import 'bones_api_entity_rules.dart';
import 'bones_api_error_zone.dart';
import 'bones_api_extension.dart';
import 'bones_api_initializable.dart';
import 'bones_api_logging.dart';
import 'bones_api_mixin.dart';
import 'bones_api_module.dart';
import 'bones_api_security.dart';
import 'bones_api_utils_arguments.dart';
import 'bones_api_utils_call.dart';
import 'bones_api_utils_fast_checksum.dart';
import 'bones_api_utils_json.dart';

final _log = logging.Logger('APIRoot');

/// An [APIRoot] [APIRequest] handler.
///
/// See [APIRoot.preApiRequestHandlers] and [APIRoot.posApiRequestHandlers].
typedef APIRequestHandler = FutureOr<APIResponse<T>?> Function<T>(
  APIRoot apiRoot,
  APIRequest request,
);

/// An [APIRoot] logger function.
typedef APILogger = void Function(
  APIRoot apiRoot,
  String type,
  String? message, [
  Object? error,
  StackTrace? stackTrace,
]);

/// Bones API Library class.
class BonesAPI {
  // ignore: constant_identifier_names
  static const String VERSION = '1.44.0';

  static bool _boot = false;

  static void boot() {
    if (_boot) return;
    _boot = true;

    AsyncEvent.boot();
    Json.boot();
  }
}

/// Root class of an API.
abstract class APIRoot with Initializable, Closable {
  static bool _boot = false;

  static void boot() {
    if (_boot) return;
    _boot = true;

    BonesAPI.boot();

    APIModuleProxyCaller.registerTargetResolver(<T>(
      target,
      moduleName,
      responsesAsJson,
      errorHandler,
    ) {
      if (target is APIRoot) {
        return APIModuleProxyDirectCaller<T>(
          target,
          moduleName: moduleName ?? '',
          responsesAsJson: responsesAsJson,
          errorHandler: errorHandler,
        );
      }
      return null;
    });
  }

  static final Map<String, APIRoot> _instances = <String, APIRoot>{};

  /// Returns the last [APIRoot] if instantiated.
  ///
  /// - If [singleton] is `true` and multiple instances exists throws an [StateError].
  static APIRoot? get({bool singleton = true}) {
    if (_instances.isEmpty) {
      return null;
    } else if (_instances.length == 1) {
      return _instances.values.first;
    } else if (_instances.length == 2) {
      if (singleton) {
        throw StateError(
          "Multiple APIRoot instances> singleton: $singleton ; length: ${_instances.length} ; names: ${_instances.keys.toList()}",
        );
      }
      return _instances.values.last;
    } else {
      return null;
    }
  }

  /// Returns the [APIRoot] by associated [APIRequest] [zone].
  static ({APIRoot? apiRoot, APIRequest? apiRequest}) getByAPIRequestZone(
    Zone zone,
  ) {
    var lng = _instances.length;

    if (lng == 1) {
      var apiRoot = _instances.values.first;
      var apiRequest = apiRoot.getCurrentAPIRequest(zone);
      if (apiRequest != null) {
        return (apiRoot: apiRoot, apiRequest: apiRequest);
      }
    } else if (lng > 1) {
      for (var apiRoot in _instances.values) {
        var apiRequest = apiRoot.getCurrentAPIRequest(zone);
        if (apiRequest != null) {
          return (apiRoot: apiRoot, apiRequest: apiRequest);
        }
      }
    }

    return (apiRoot: null, apiRequest: null);
  }

  /// Returns an [APIRoot] instance with [name].
  ///
  /// - If [caseSensitive] is `false` will ignore [name] case.
  static APIRoot? getByName(
    String name, {
    bool caseSensitive = false,
    bool lastAsDefault = false,
  }) {
    var apiRoot = _instances[name];
    if (apiRoot != null) return apiRoot;

    if (!caseSensitive) {
      var nameLC = name.toLowerCase();
      for (var n in _instances.keys) {
        if (n.toLowerCase() == nameLC) {
          return _instances[n];
        }
      }
    }

    return lastAsDefault ? get(singleton: false) : null;
  }

  /// Returns an [APIRoot] instance by [type].
  static A? getByType<A extends APIRoot>({
    Type? type,
    bool lastAsDefault = false,
  }) {
    type ??= A;

    var apiRoot = _instances.values.firstWhereOrNull(
      (e) => e.runtimeType == type,
    );
    if (apiRoot != null) return apiRoot as A;

    apiRoot = _instances.values.firstWhereOrNull((e) => e is A);
    if (apiRoot != null) return apiRoot as A;

    return lastAsDefault ? get(singleton: false) as A? : null;
  }

  /// Returns the first [APIRoot] matched by [matcher].
  static APIRoot? getWhere(
    bool Function(APIRoot apiRoot) matcher, {
    bool lastAsDefault = false,
  }) =>
      _instances.values.firstWhereOrNull(matcher) ??
      (lastAsDefault ? get(singleton: false) : null);

  static APIRoot? getWithinName(
    String part, {
    bool lastAsDefault = false,
    bool caseSensitive = false,
  }) {
    if (!caseSensitive) {
      part = part.toLowerCase();
    }

    return getWhere((apiRoot) {
      var n = caseSensitive ? apiRoot.name : apiRoot.name.toLowerCase();
      return n.contains(part);
    }, lastAsDefault: lastAsDefault);
  }

  static int _instanceIdCount = 0;

  /// An instance ID to help with debug.
  final int _instanceId = ++_instanceIdCount;

  /// API name.
  final String name;

  /// API version.
  final String version;

  /// The API Configuration.
  APIConfig apiConfig;

  /// [APIRequestHandler] list to try before attempt an API call.
  ///
  /// - The first [APIRequestHandler] to return an [APIResponse] will defined the [APIRequest] response.
  /// - This [APIRequestHandler] list is ALWAYS called.
  /// - An API call will be attempted ONLY if NO [APIRequestHandler] returns an [APIResponse].
  final Set<APIRequestHandler> preApiRequestHandlers;

  /// [APIRequestHandler] list to try after attempt an API call.
  ///
  /// - This [APIRequestHandler] list is ONLY called if there's no successful API call.
  final Set<APIRequestHandler> posApiRequestHandlers;

  /// The logger of this [APIRoot] instance. See [APILogger].
  APILogger? logger;

  /// The [apiConfig] key of [refuseSensitiveQueryParameters].
  static const String refuseSensitiveQueryParametersConfigKey =
      'refuse_sensitive_query_parameters';

  /// If `true`, an HTTP request with a sensitive parameter
  /// ([APIRouteHandler.isSensitiveParameter], e.g. [APISensitive]) in its URL
  /// query string is refused (`400`), before the route is called. If `false`
  /// (the default) it's only logged as a warning.
  ///
  /// Also a password or a token in the URL of the [authenticationRoute]
  /// ([refuseAuthenticationQueryParameters]). Not a token in the URL of
  /// another route, e.g. to open a link.
  ///
  /// From the [apiConfig] key `refuse_sensitive_query_parameters`. Set it once
  /// no client still sends them by `GET` (e.g. an app built with an older
  /// proxy, in a browser cache).
  bool get refuseSensitiveQueryParameters =>
      TypeParser.parseBool(
        apiConfig.get(refuseSensitiveQueryParametersConfigKey),
        false,
      ) ??
      false;

  /// The `400` response for an HTTP [request] to the [authenticationRoute]
  /// with a credential (e.g. `password`: [APIRequest.isSensitiveName]) in its
  /// URL query string, if [refuseSensitiveQueryParameters]. Otherwise `null`.
  ///
  /// The authentication isn't an [APIRouteHandler], which does this check for
  /// the other routes. Used by [APIRoot] and [APIModule], before calling
  /// [APISecurity.doRequestAuthentication].
  @internal
  APIResponse<T>? refuseAuthenticationQueryParameters<T>(APIRequest request) {
    if (request.originalRequest == null || !refuseSensitiveQueryParameters) {
      return null;
    }

    var refuse = request.requestedUri.queryParameters.keys.any(
      APIRequest.isSensitiveName,
    );
    if (!refuse) return null;

    // Not with the names: they are the client's text. The authentication
    // doesn't read a JSON body (`APISecurity.getRequestParameterPassword`).
    return APIResponse<T>.badRequest(
      error:
          'Credentials in the URL query string. Send them in the '
          '`Authorization` header, or in a form body '
          '(`application/x-www-form-urlencoded`).',
    );
  }

  APIRoot(
    this.name,
    this.version, {
    dynamic apiConfig,
    APIConfigProvider? apiConfigProvider,
    Iterable<APIRequestHandler>? preApiRequestHandlers,
    Iterable<APIRequestHandler>? posApiRequestHandlers,
  }) : preApiRequestHandlers = LinkedHashSet.from(
         preApiRequestHandlers ?? <APIRequestHandler>{},
       ),
       posApiRequestHandlers = LinkedHashSet.from(
         posApiRequestHandlers ?? <APIRequestHandler>{},
       ),
       apiConfig =
           APIConfig.fromSync(apiConfig, apiConfigProvider) ?? APIConfig() {
    _setupInstance();
  }

  /// The global ID of the [sharedStore].
  String get sharedStoreID => 'SharedStore[$name/$version]';

  late final SharedStoreField _sharedStoreField = SharedStoreField(
    sharedStoreID,
  );

  /// The [SharedStore] of this [APIRoot]. This [SharedStore] will be
  /// automatically shared among `Isolate` copies.
  ///
  /// See [isIsolateCopy].
  SharedStore get sharedStore => _sharedStoreField.sharedStore;

  /// Returns `true` if this instance is a copy passed to another `Isolate` (usually through [APIServerWorker]).
  bool get isAuxiliaryInstance => _sharedStoreField.isAuxiliaryInstance;

  void _setupInstance() {
    var prev = _instances[name];
    if (identical(prev, this)) {
      return;
    }

    _sharedStoreField.sharedStore;
    _instances[name] = this;

    boot();
    _setupLogger();
    _setupEntityFieldCipher();
  }

  /// Registers the [EntityFieldCipher.global] of the `EntityField.encrypted()`
  /// fields from the [apiConfig] key `entity_field_encryption`
  /// ([EntityFieldCipherAESGCM.fromConfig]). Called by [_setupInstance] (the
  /// constructor), and in another `Isolate` with a copy of this root (e.g. an
  /// `APIServer` worker) by [initializeIsolateCopy]: the registry is static,
  /// per `Isolate`, and a copy doesn't run the constructor.
  /// - Without the key, the registered cipher (if any) is kept: checked by
  ///   [_checkEntityFieldsEncryption].
  /// - Throws an [ArgumentError] for an invalid configuration.
  void _setupEntityFieldCipher() {
    var config = apiConfig.get(EntityFieldCipherAESGCM.configKey);
    if (config == null) return;

    if (config is! Map) {
      throw ArgumentError(
        'Invalid `${EntityFieldCipherAESGCM.configKey}` config: not a map',
      );
    }

    EntityFieldCipher.global = EntityFieldCipherAESGCM.fromConfig(config);
  }

  /// In development ([APIConfig.development]) without a cipher: sets
  /// [EntityFieldCipher.allowPlainStorage] (the encrypted fields stored plain,
  /// with warnings), for every repository. Called by
  /// [_checkEntityFieldsEncryption] (at [initialize]) and, in another
  /// `Isolate` with a copy of this root, by [initializeIsolateCopy]: not by
  /// the constructor (a root only constructed doesn't change it).
  void _allowPlainStorageInDevelopment() {
    if (EntityFieldCipher.global == null && apiConfig.development) {
      EntityFieldCipher.allowPlainStorage = true;
    }
  }

  /// The [EntityRepositoryProvider]s loaded by [initializeDependencies]
  /// ([loadEntityRepositoryProviders]): their repositories are checked by
  /// [_checkEntityFieldsEncryption] at [initialize], which then clears it:
  /// a repository isn't sendable, and this root is copied to the
  /// `APIServer` workers' `Isolate`s ([prepareForIsolateCopy]).
  List<EntityRepositoryProvider>? _entityRepositoryProvidersResolved;

  /// Checks that the `EntityField.encrypted()` fields of the repositories of
  /// this API can be encrypted (an [EntityFieldCipher.global]). Without a
  /// cipher, in development ([APIConfig.development]) a warning is logged and
  /// [EntityFieldCipher.allowPlainStorage] is set (their values are stored
  /// NOT encrypted); otherwise it throws a [StateError] (the API doesn't
  /// start). Both explain how to configure it.
  ///
  /// A repository whose entity's fields are not known yet (a
  /// `GenericEntityHandler` that has seen no entity) can't be checked: it's
  /// skipped. Storing its encrypted fields still fails without a cipher
  /// (outside development), see `DBEntityFieldsEncryption.encryptFields`.
  void _checkEntityFieldsEncryption() {
    // Only needed here (and not sendable): see the field.
    var providers = _entityRepositoryProvidersResolved;
    _entityRepositoryProvidersResolved = null;

    if (EntityFieldCipher.global != null) return;

    // In development without a key: stored plain (with warnings), for every
    // repository (also those not checked below).
    _allowPlainStorageInDevelopment();

    if (providers == null || providers.isEmpty) return;

    var traversed = <EntityRepositoryProvider>{};
    var repositories = <Type, EntityRepository>{};
    for (var p in providers) {
      p.allRepositories(
        allRepositories: repositories,
        traversedProviders: traversed,
      );
    }

    var encryptedFields = <String>[];
    for (var r in repositories.values) {
      Set<String> fields;
      try {
        fields = r.entityHandler.encryptedFields();
      } on StateError {
        // The entity's fields are not known yet: not checked.
        continue;
      }
      encryptedFields.addAll(fields.map((f) => '${r.name}.$f'));
    }
    if (encryptedFields.isEmpty) return;

    var configKey = EntityFieldCipherAESGCM.configKey;
    var instructions =
        'No `EntityFieldCipher` to encrypt the fields '
        '(`EntityField.encrypted()`): ${encryptedFields.join(', ')}.\n'
        'Add to the API config (a base64 key of 32 random bytes, generated '
        'with `openssl rand -base64 32`):\n'
        '\n'
        '  $configKey:\n'
        '    current: k1\n'
        '    keys:\n'
        '      k1: <base64 key>\n'
        '\n'
        'Keep a backup of the key: the values it encrypted can\'t be read '
        'without it. To rotate it, add a new key and make it `current` '
        '(keep the old one to read the values it encrypted).';

    if (apiConfig.development) {
      _log.warning(
        '[DEVELOPMENT] $instructions\n'
        'Development mode: these fields will be stored NOT ENCRYPTED.',
      );
    } else {
      _log.severe(instructions);
      throw StateError(instructions);
    }
  }

  void _setupLogger() {
    var apiConfig = this.apiConfig;

    apiConfig.applyProperties();

    if (LoggerHandler.getLogAllTo() == null) {
      var logAllDestiny = apiConfig.getPath('log', 'all');
      if (logAllDestiny != null) {
        var db = apiConfig.getPath('log', 'all', 'db');
        logAllTo(
          logDestiny: logAllDestiny,
          includeDBLogs: TypeParser.parseBool(db) ?? false,
        );
      }
    }

    var loggerHandlerRoot = LoggerHandler.rootLogger.handler;

    if (loggerHandlerRoot.getLogErrorTo() == null) {
      var logErrorDestiny = apiConfig.getPath('log', 'error');
      if (logErrorDestiny != null) {
        logErrorTo(logDestiny: logErrorDestiny);
      }
    }

    var logConsole =
        TypeParser.parseBool(apiConfig.getPath('log', 'console')) ?? false;
    if (logConsole) {
      logToConsole();
    }

    if (loggerHandlerRoot.getLogDbTo() == null) {
      var logSqlDestiny = apiConfig.getPath('log', 'db');
      if (logSqlDestiny != null) {
        logDbTo(logDestiny: logSqlDestiny);
      }
    }
  }

  /// Logs to [logger], if present.
  void log(
    String type,
    String? message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    var logger = this.logger;
    if (logger != null) {
      logger(this, type, message, error, stackTrace);
    }

    if (error != null) {
      _log.severe(message, error, stackTrace);
    } else if (type == 'WARN') {
      _log.warning(message);
    } else {
      _log.info(message);
    }
  }

  @override
  FutureOr<List<Initializable>> initializeDependencies() {
    _setupInstance();

    var lAsync1 = loadEntityProviders();
    var lAsync2 = loadEntityRepositoryProviders().resolveMapped(
      (providers) => _entityRepositoryProvidersResolved = providers,
    );
    var lAsync3 = loadDependencies();

    var lAsyncAll = [lAsync1, lAsync2, lAsync3];

    return lAsyncAll.resolveAll().resolveMapped((l) {
      var inits = l.expand((e) => e).whereType<Initializable>().toList();
      return inits;
    });
  }

  /// Gracefully loads the [Initializable] dependencies for this [APIRoot].
  FutureOr<List<Initializable>> loadDependencies() => <Initializable>[];

  @override
  FutureOr<InitializationResult> initialize() {
    // After the dependencies (the repositories) are initialized.
    _checkEntityFieldsEncryption();

    return _ensureReady().resolveMapped((result) {
      if (result.ok) _scheduleCronSchedulerStart();
      return result;
    });
  }

  Completer<APICronScheduler?>? _cronSchedulerReady;

  bool _cronSchedulerStartScheduled = false;

  /// `true` if the [cronScheduler] should be started (cron enabled, not
  /// closed nor an auxiliary instance).
  bool get _cronSchedulerEnabled =>
      !isClosed && !isAuxiliaryInstance && cronConfig.enabled;

  /// Completes with the [cronScheduler] once started after [initialize]
  /// (also if requested before it), or `null` if not enabled, if it couldn't
  /// start, or after [close].
  Future<APICronScheduler?> get cronSchedulerReady {
    var ready = _cronSchedulerReady;
    if (ready != null) return ready.future;

    var scheduler = _cronScheduler;
    if (scheduler != null || !_cronSchedulerEnabled) {
      return Future.value(scheduler);
    }

    // Requested before `initialize`: completed when started.
    return (_cronSchedulerReady = Completer<APICronScheduler?>()).future;
  }

  /// Starts the [cronScheduler] after this API is fully initialized.
  ///
  /// The modules (and their repositories) are dependencies of this root,
  /// initialized only after [initialize] returns: the scheduler is started
  /// outside of it (in the root `Zone`, where [ensureInitialized] waits for
  /// the whole initialization instead of seeing a cyclic call), so no job
  /// runs before the modules are ready.
  ///
  /// Never fails the initialization of the API (an error is logged).
  void _scheduleCronSchedulerStart() {
    try {
      if (_cronSchedulerStartScheduled || _cronScheduler != null) return;
      if (!_cronSchedulerEnabled) return;
      _cronSchedulerStartScheduled = true;
    } catch (e, s) {
      _log.severe("Can't schedule the `APICronScheduler` start", e, s);
      return;
    }

    var ready = _cronSchedulerReady ??= Completer<APICronScheduler?>();

    Zone.root.run(() {
      Timer.run(() async {
        APICronScheduler? scheduler;
        try {
          var init = await ensureInitialized();
          if (init.ok) {
            scheduler = await startCronScheduler();
          } else {
            _log.severe(
              "API initialization failed: `APICronScheduler` not started",
            );
          }
        } catch (e, s) {
          _log.severe("Can't start the `APICronScheduler`", e, s);
        }
        if (!ready.isCompleted) ready.complete(scheduler);
      });
    });
  }

  /// The [APICronJob]s declared by this API in code (besides the routes
  /// annotated with [APICron] and the `cron.jobs` config). See
  /// [APICronScheduler].
  FutureOr<List<APICronJob>> loadCronJobs() => <APICronJob>[];

  /// The [APICronStore] of the [cronScheduler]. Default: an [APICronStoreDB]
  /// if its repositories are registered ([APICronStoreDB.buildRepositories]),
  /// otherwise an [APICronStoreMemory] (single instance only).
  FutureOr<APICronStore> loadCronStore() =>
      APICronStoreDB.tryResolve() ?? APICronStoreMemory();

  /// The `cron` config of this API. See [APICronConfig].
  ///
  /// A map is the full config; a boolean is `enabled` (`cron: true`);
  /// anything else (an app's own `cron` key) is disabled.
  APICronConfig get cronConfig {
    var config = apiConfig.get('cron');
    if (config is Map) return APICronConfig.fromMap(config);
    var enabled = config is bool
        ? config
        : (config is String ? TypeParser.parseBool(config) : null);
    return APICronConfig(enabled: enabled ?? false);
  }

  APICronScheduler? _cronScheduler;

  /// The [APICronScheduler] of this API, if started (the config
  /// `cron.enabled` is `true`).
  APICronScheduler? get cronScheduler => _cronScheduler;

  Future<APICronScheduler?>? _cronSchedulerStarting;

  /// Starts the [cronScheduler] if the config `cron.enabled` is `true`
  /// (called once [initialize] completes, see [cronSchedulerReady]). Not
  /// started in an auxiliary instance (a worker `Isolate` copy, see
  /// [isAuxiliaryInstance]): one scheduler per process.
  FutureOr<APICronScheduler?> startCronScheduler() {
    var current = _cronScheduler;
    if (current != null) {
      // Stopped manually (`cronScheduler.stop()`): started again.
      if (!current.isStarted && !isClosed) current.start();
      return current;
    }
    if (isClosed || isAuxiliaryInstance) return null;

    var config = cronConfig;
    if (!config.enabled) return null;

    return _cronSchedulerStarting ??= _startCronSchedulerImpl(config);
  }

  Future<APICronScheduler?> _startCronSchedulerImpl(
    APICronConfig config,
  ) async {
    try {
      var moduleJobs = <APICronJob>[
        for (var m in modules) ...(m..ensureConfigured()).cronJobs,
      ];

      var codeJobs = await loadCronJobs();

      var jobs = APICronScheduler.mergeJobs([
        moduleJobs,
        codeJobs,
      ], config.jobs);

      var store = await loadCronStore();

      if (store is APICronStoreMemory) {
        _log.warning(
          '`APICronScheduler` with an in-memory store: for a single instance '
          'of the API only (with more instances, each one runs every job). '
          'Register `APICronStoreDB.buildRepositories` for a shared store.',
        );
      }

      var scheduler = APICronScheduler(
        this,
        jobs,
        store: store,
        checkInterval: config.checkInterval,
        historyDays: config.historyDays,
      );

      if (isClosed) return null;

      _cronScheduler = scheduler;
      scheduler.start();
      return scheduler;
    } catch (e, s) {
      _log.severe("Can't start the `APICronScheduler`", e, s);
      return null;
    } finally {
      _cronSchedulerStarting = null;
    }
  }

  /// The default module to use when request module doesn't match.
  String? get defaultModuleName => null;

  /// Gracefully loads the [EntityProvider] needed for this [APIRoot].
  FutureOr<List<EntityProvider>> loadEntityProviders() => <EntityProvider>[];

  /// Gracefully loads the [EntityRepositoryProvider] needed for this [APIRoot].
  FutureOr<List<EntityRepositoryProvider>> loadEntityRepositoryProviders() =>
      <EntityRepositoryProvider>[];

  /// Loads the modules of this API.
  FutureOr<Set<APIModule>> loadModules();

  @override
  bool close() {
    // ignore: discarded_futures
    if (!(super.close() as bool)) return false;

    EntityRulesResolver.unregisterContextProvider(_entityRulesContextProvider);

    _cronScheduler?.stop();
    _cronScheduler = null;

    var cronReady = _cronSchedulerReady;
    _cronSchedulerReady = null;
    if (cronReady != null && !cronReady.isCompleted) cronReady.complete(null);

    tryCallSync(() => onClose());

    _instances.removeWhere((name, api) => identical(api, this));

    return true;
  }

  /// Called when this instance is closed.
  void onClose() {}

  Map<String, APIModule>? _modules;

  /// Returns the names of the modules of this API.
  Set<String> get modulesNames {
    _ensureReadySync('modulesNames');
    return _modules!.keys.toSet();
  }

  /// Returns the modules of this API.
  Set<APIModule> get modules {
    _ensureReadySync('modules');
    return _modules!.values.toSet();
  }

  late final _APIRootEntityRulesContextProvider _entityRulesContextProvider =
      _APIRootEntityRulesContextProvider(this);

  Future<InitializationResult>? _modulesLoading;

  FutureOr<InitializationResult> _ensureReady() {
    _setupInstance();
    _initializeInternals();

    if (_modules != null) {
      return InitializationResult.ok(this, dependencies: _modules!.values);
    }

    var modulesLoading = _modulesLoading;
    if (modulesLoading != null) {
      return modulesLoading;
    }

    var ret = loadModules().resolveMapped((modules) {
      _modules ??= Map.fromEntries(modules.map((e) => MapEntry(e.name, e)));
      _modulesLoading = null;
      return InitializationResult.ok(this, dependencies: modules);
    });

    if (ret is Future<InitializationResult>) {
      _modulesLoading = ret;
    }

    return ret;
  }

  void _ensureReadySync(String caller) {
    // ignore: discarded_futures
    var ret = _ensureReady();
    if (ret is Future) {
      _log.warning(
        "Accessing `$caller` before fully load modules! "
        "Ensure that `initialize` is completed before acces the list of modules. "
        "`APIRoot`: $this",
        null,
        StackTrace.current,
      );
    }
  }

  /// Returns a module with [name].
  APIModule? getModule(String name) {
    _ensureReadySync('getModule');
    var module = _modules![name];
    if (module != null) {
      module.ensureConfigured();
    }
    return module;
  }

  /// Returns an [APIModule] based in the [request].
  ///
  /// Calls [resolveModule] to determine the module name.
  APIModule? getModuleByRequest(APIRequest request) {
    _ensureReadySync('getModuleByRequest');
    var moduleName = resolveModule(request);
    return _modules![moduleName];
  }

  /// Resolves the module name of a [request].
  String resolveModule(APIRequest request) {
    var moduleName = request.pathPart(0);
    return moduleName;
  }

  /// Perform an API call.
  FutureOr<APIResponse<T>> doCall<T>(
    APIRequestMethod method,
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
  }) {
    var request = APIRequest(
      method,
      path,
      parameters: parameters,
      headers: headers,
      payload: payload,
    );
    return call(request);
  }

  /// Attempt to process [request] using an [APIRequestHandler] at [handlers].
  FutureOr<APIResponse<T>?> callHandlers<T>(
    Iterable<APIRequestHandler> handlers,
    APIRequest request, [
    String handlersType = 'external',
  ]) {
    if (handlers.isEmpty) return null;

    Iterator<APIRequestHandler> handlersIterator = handlers.iterator;

    while (handlersIterator.moveNext()) {
      var handler = handlersIterator.current;

      try {
        var response = handler<T>(this, request);

        if (response == null) continue;

        if (response is APIResponse) {
          return response;
        } else if (response is Future<APIResponse<T>?>) {
          // The type argument is explicit on both branches: `onError` takes an
          // untyped `(e, s)` closure, so there is no return context to infer
          // from and `_callHandlersAsync` resolved to `dynamic` — which is not
          // assignable to what `then` expects here.
          return response.then<APIResponse<T>?>(
            (resp) {
              if (resp != null) return resp;
              return _callHandlersAsync<T>(
                handlersIterator,
                request,
                handlersType,
              );
            },
            onError: (e, s) {
              _logCallHandlersError(handlersType, handler, e, s);
              return _callHandlersAsync<T>(
                handlersIterator,
                request,
                handlersType,
              );
            },
          );
        } else {
          continue;
        }
      } catch (e, s) {
        _logCallHandlersError(handlersType, handler, e, s);
        continue;
      }
    }

    return null;
  }

  void _logCallHandlersError(
    String handlersType,
    APIRequestHandler handler,
    error,
    stackTrace,
  ) => log(
    'APIRoot',
    'Error calling `APIRequestHandler` ($handlersType): $handler',
    error,
    stackTrace,
  );

  Future<APIResponse<T>?> _callHandlersAsync<T>(
    Iterator<APIRequestHandler> handlersIterator,
    APIRequest request,
    String handlersType,
  ) async {
    while (handlersIterator.moveNext()) {
      var handler = handlersIterator.current;

      try {
        var response = handler<T>(this, request);
        if (response == null) continue;

        if (response is APIResponse) {
          // Awaited rather than returned bare: the declared type is a
          // `FutureOr`, so the analyzer cannot rule out a future here, and a
          // future returned from inside this `try` would carry its error past
          // the `catch` below instead of into it.
          return await response;
        } else if (response is Future<APIResponse<T>?>) {
          var resp = await response;
          if (resp != null) {
            return resp;
          }
        } else {
          continue;
        }
      } catch (e, s) {
        _logCallHandlersError(handlersType, handler, e, s);
        continue;
      }
    }

    return null;
  }

  /// Calls the API.
  FutureOr<APIResponse<T>> call<T>(
    APIRequest request, {
    bool externalCall = false,
  }) {
    if (request.method == APIRequestMethod.OPTIONS) {
      throw ArgumentError(
        "Can't perform a call with an `OPTIONS` method. "
        "Requests with method `OPTIONS` are reserved for CORS or other informational requests.",
      );
    }

    var modulesLoadAsync = _ensureReady();

    if (modulesLoadAsync is Future<InitializationResult>) {
      return modulesLoadAsync.then((_) => _callZoned<T>(request, externalCall));
    } else {
      return _callZoned<T>(request, externalCall);
    }
  }

  // The `currentAPIRequest` of this `Isolate` (the fast path: a field). Its
  // parent `Zone` (of the calls' zones): the `Zone` of the constructor.
  //
  // A `ZoneField` holds its parent `Zone`, that is unsendable (except
  // `Zone.root`): `null` while this instance is sent to (copied into) other
  // isolates (see `prepareForIsolateCopy`), and in a copy until initialized.
  ZoneField<APIRequest>? _currentAPIRequest = ZoneField(Zone.current);

  // While this instance is being copied (between `prepareForIsolateCopy` and
  // `finishIsolateCopy`): the `currentAPIRequest` of this `Isolate`, out of
  // the instance (a static: not copied).
  static final Expando<ZoneField<APIRequest>> _currentAPIRequestWhileCopied =
      Expando<ZoneField<APIRequest>>();

  // Whether the internals are initialized in this `Isolate` (reset for a
  // copy: see `prepareForIsolateCopy`).
  bool _internalsInitialized = false;

  /// Returns the current [APIRequest] of the current [call].
  ///
  /// Its parent [Zone] (of the calls' zones) is the [Zone] where this
  /// instance was created, or, in another `Isolate` (a copy of it), where
  /// [initializeIsolateCopy] was called (else where it's first used there).
  ZoneField<APIRequest> get currentAPIRequest =>
      _currentAPIRequest ?? _resolveCurrentAPIRequest();

  ZoneField<APIRequest> _resolveCurrentAPIRequest() =>
      // This `Isolate` while being copied (not put back in the instance:
      // until `finishIsolateCopy`):
      _currentAPIRequestWhileCopied[this] ??
      // A copy (in another `Isolate`) not initialized yet:
      (_currentAPIRequest = ZoneField(Zone.current));

  /// Returns the [APIRequest] of the [contextZone] (or of the current [call]),
  /// or `null` if none.
  APIRequest? getCurrentAPIRequest([Zone? contextZone]) =>
      (_currentAPIRequest ?? _currentAPIRequestWhileCopied[this])?.get(
        contextZone,
      );

  /// Initializes the internals of this instance in the current `Isolate`
  /// (idempotent; not for a closed instance).
  void _initializeInternals() {
    if (_internalsInitialized || isClosed) return;
    _internalsInitialized = true;

    // Registered per `Isolate` (also by a copy with the modules loaded):
    EntityRulesResolver.registerContextProvider(_entityRulesContextProvider);
  }

  /// Initializes this instance in the current `Isolate`, when it's a copy
  /// from another one (e.g. by an auxiliary `APIServerWorker`, before its
  /// start): its [currentAPIRequest] (with the [Zone.current] as the parent
  /// of the calls' zones) and its internals (idempotent).
  void initializeIsolateCopy() {
    // (Not in this `Isolate` while being copied: kept out of the instance.)
    if (_currentAPIRequest == null &&
        _currentAPIRequestWhileCopied[this] == null) {
      _currentAPIRequest = ZoneField(Zone.current);
    }

    // The static (per `Isolate`) `EntityFieldCipher` registry: set here, not
    // only at the first `call` (`_setupInstance` is idempotent). The copy is
    // of an initialized root: also its development plain storage.
    _setupInstance();
    _allowPlainStorageInDevelopment();

    _initializeInternals();
  }

  /// Prepares this instance to be sent to (copied into) other `Isolate`s,
  /// like the auxiliary `APIServerWorker`s (called by the `APIServer` before
  /// spawning them): its unsendable internals (a [Zone]) are moved out of the
  /// instance (the same [currentAPIRequest] in this `Isolate`), until
  /// [finishIsolateCopy]. A copy is initialized in its `Isolate` by
  /// [initializeIsolateCopy].
  ///
  /// Throws a [StateError] if the modules are being loaded (a [Future]: not
  /// sendable).
  void prepareForIsolateCopy() {
    if (_modulesLoading != null) {
      throw StateError(
        "Can't prepare `APIRoot` `$name` for an `Isolate` copy while "
        "loading its modules.",
      );
    }

    var currentAPIRequest = _currentAPIRequest;
    if (currentAPIRequest != null) {
      _currentAPIRequestWhileCopied[this] = currentAPIRequest;
      _currentAPIRequest = null;
    }

    // A copy initializes its internals in its `Isolate`:
    _internalsInitialized = false;
  }

  /// Finishes the copies prepared by [prepareForIsolateCopy] (called by the
  /// `APIServer` after spawning the workers): its internals back in the
  /// instance (the fast path).
  void finishIsolateCopy() {
    var currentAPIRequest = _currentAPIRequestWhileCopied[this];
    if (currentAPIRequest != null) {
      _currentAPIRequest ??= currentAPIRequest;
      _currentAPIRequestWhileCopied[this] = null;
    }
  }

  static void _uncaughtAsynchronousError(
    Zone self,
    ZoneDelegate parent,
    Zone zone,
    Object error,
    StackTrace stackTrace,
  ) {
    var request = zone['APIRequest'];
    _log.severe(
      "Uncaught asynchronous error while calling: $request",
      error,
      stackTrace,
    );
  }

  static final _callZoneSpecification = ZoneSpecification(
    handleUncaughtError: _uncaughtAsynchronousError,
  );

  FutureOr<APIResponse<T>> _callZoned<T>(
    APIRequest request,
    bool externalCall,
  ) {
    var callZone = currentAPIRequest.createSafeContextZone(
      zoneSpecification: _callZoneSpecification,
      zoneValues: {'APIRequest': request},
    );

    return callZone.run<FutureOr<APIResponse<T>>>(() {
      currentAPIRequest.set(request, contextZone: callZone);

      try {
        var response = _preCall<T>(request, externalCall);

        // Any thrown error won't be passed to the previous `Zone`.
        // Then the erros will be wrapped into a `APIResponse.error`,
        // to be rethrown by the previous `Zone`.

        if (response is Future<APIResponse<T>>) {
          // Explicit type arguments: `onError` takes an untyped `(e, s)`
          // closure, so there is no return context to infer `T` from and both
          // helpers resolved to `dynamic`, which `then` will not accept here.
          return response.then<APIResponse<T>>(
            (response) => _callZonedReturn<T>(callZone, request, response),
            onError: (e, s) => _callZonedReturn<T>(
              callZone,
              request,
              _resolveErrorAPIResponse<T>(e, s),
            ),
          );
        } else {
          return _callZonedReturn(callZone, request, response);
        }
      } catch (e, s) {
        return _callZonedReturn(
          callZone,
          request,
          _resolveErrorAPIResponse(e, s),
        );
      }
    });
  }

  APIResponse<T> _resolveErrorAPIResponse<T>(Object e, StackTrace s) {
    return e is APIResponse
        ? e.cast<T>()
        : APIResponse<T>.error(error: e, stackTrace: s);
  }

  FutureOr<APIResponse<T>> _callZonedReturn<T>(
    Zone callZone,
    APIRequest request,
    APIResponse<T> response,
  ) {
    currentAPIRequest.disposeContextZone(callZone);

    response._apiRequest = request;

    // Its errors can only be listened in `callZone` (see `payloadZone`):
    if (response.payload is Future) {
      response._payloadZone = callZone;
    }

    return response;
  }

  FutureOr<APIResponse<T>> _preCall<T>(APIRequest request, bool externalCall) {
    if (!externalCall && request.originalCredential != null) {
      var original = identical(request.credential, request.originalCredential);

      if (original) {
        var credential = request.credential = request.credential?.copy(
          withUsernameEntity: false,
        );

        request.originalCredential = credential;
      } else {
        request.originalCredential = request.originalCredential?.copy(
          withUsernameEntity: false,
        );
      }
    }

    var preResponse = callHandlers<T>(
      preApiRequestHandlers,
      request,
      'preApiRequestHandlers',
    );

    if (preResponse != null) {
      return preResponse.resolveMapped(
        (response) => response ?? _callAPI(request),
      );
    } else {
      return _callAPI(request);
    }
  }

  FutureOr<APIResponse<T>> _callAPI<T>(APIRequest request) {
    var apiSecurity = security;

    if (apiSecurity != null &&
        request.credential != null &&
        request.authentication == null) {
      return apiSecurity.authenticateByRequest(request).resolveWith(() {
        return _callImpl<T>(request, apiSecurity);
      });
    } else {
      return _callImpl<T>(request, apiSecurity);
    }
  }

  static final MimeType _mimeTypeJson = MimeType.parse(MimeType.json)!;

  FutureOr<APIResponse<T>> _callImpl<T>(
    APIRequest apiRequest,
    APISecurity? apiSecurity,
  ) {
    // `pathParts` copies the backing list on every read; this only needs the
    // first part.
    var pathPartRoot = apiRequest.pathPartFirst;

    if (pathPartRoot == apiInfoRoute) {
      var info = apiInfo(apiRequest);
      return APIResponse.ok(info as T, mimeType: _mimeTypeJson);
    }

    var module = getModuleByRequest(apiRequest);

    if (module == null && apiSecurity != null) {
      if (apiRequest.pathPartAt(0) == authenticationRoute ||
          apiRequest.pathPartAt(1) == authenticationRoute) {
        return refuseAuthenticationQueryParameters<T>(apiRequest) ??
            apiSecurity.doRequestAuthentication(apiRequest);
      }
    }

    return _callModule<T>(module, apiRequest);
  }

  Future<APIAuthentication?> callAuthenticate(
    String email,
    String password,
  ) async {
    var auth = await call(
      APIRequest.get(
        '/authenticate',
        parameters: {'email': email, 'password': password},
      ),
    );
    if (auth.isNotOK) return null;

    var authentication = APIAuthentication.fromJson(auth.payload);
    return authentication;
  }

  /// Returns `true` if [apiRequest] is an accepted route/call.
  bool acceptsRequest(APIRequest apiRequest) {
    var module = _resolveModuleOrDefault(getModuleByRequest(apiRequest));

    if (module == null) {
      if (apiRequest.pathPartAt(0) == authenticationRoute ||
          apiRequest.pathPartAt(1) == authenticationRoute) {
        return true;
      }

      return false;
    }

    return module.acceptsRequest(apiRequest);
  }

  /// Returns a [APIRootInfo].
  APIRootInfo apiInfo([APIRequest? apiRequest]) =>
      APIRootInfo(this, apiRequest);

  FutureOr<APIResponse<T>> _callModule<T>(
    APIModule? module,
    APIRequest request,
  ) {
    module = _resolveModuleOrDefault(module);

    if (module == null) {
      return onNoRouteForPath<T>(request);
    }

    return module.call(request);
  }

  /// Returns [module] (the module matched by the request path), or the
  /// [defaultModuleName] module when no module matched.
  /// Shared by [acceptsRequest] and [_callModule], so both resolve a request
  /// to the same module. It takes the already matched module (not the
  /// request) because `_callImpl` checks the authentication route between
  /// matching and this fallback.
  APIModule? _resolveModuleOrDefault(APIModule? module) {
    if (module != null) return module;

    var def = defaultModuleName;
    return def != null ? _modules![def] : null;
  }

  /// The start of the `404` payload of [onNoRouteForPath]. An
  /// [APIModuleProxyHttpCaller] uses it to tell this `404` from one returned by
  /// a route.
  static const String noRouteForPathMessage = 'NOT FOUND: No route for path';

  FutureOr<APIResponse<T>> onNoRouteForPath<T>(APIRequest request) {
    var posResponse = callHandlers<T>(
      posApiRequestHandlers,
      request,
      'posApiRequestHandlers',
    );

    if (posResponse != null) {
      return posResponse.resolveMapped((response) {
        return response ?? _responseNotFoundNoRouteForPath<T>(request);
      });
    }

    return _responseNotFoundNoRouteForPath<T>(request);
  }

  /// The route that returns the [APIRootInfo]/[APIModuleInfo] of an API.
  static const String apiInfoRoute = 'API-INFO';

  /// The default [authenticationRoute] (of [APIRoot] and [APIModule]).
  static const String defaultAuthenticationRoute = 'authenticate';

  String get authenticationRoute => defaultAuthenticationRoute;

  String? get securityModuleName => null;

  APIModule? get securityModule => _securityModuleImpl();

  /// Cache of the module named [securityModuleName], resolved by
  /// [_securityModuleImpl] (a lookup in the modules map), so that each
  /// [securityModule] read doesn't repeat the lookup.
  APIModule? _securityModuleCache;

  APIModule? _securityModuleImpl() {
    if (_securityModuleCache != null) return _securityModuleCache;

    var securityModuleName = this.securityModuleName;
    if (securityModuleName != null) {
      var module = getModule(securityModuleName);
      if (module != null) {
        return _securityModuleCache = module;
      } else {
        throw StateError(
          "Can't find security module with name: $securityModuleName",
        );
      }
    }

    return null;
  }

  APISecurity? get security => _securityImpl();

  /// Cache of the [APISecurity] of the [securityModule] (possibly `null`),
  /// filled by [_securityImpl]: [security] is read on every call.
  APISecurity? _securityCache;

  /// Whether [_securityCache] was resolved: needed because `null` is a valid
  /// (cached) [security].
  bool _securityCacheResolved = false;

  APISecurity? _securityImpl() {
    if (_securityCacheResolved) return _securityCache;
    _securityCacheResolved = true;

    var securityModule = this.securityModule;
    return _securityCache = securityModule?.security;
  }

  @override
  bool operator ==(Object other) => identical(this, other);

  @override
  int get hashCode => name.hashCode ^ version.hashCode;

  @override
  String toString({bool withModulesNames = true}) {
    var modulesNames = '';
    if (withModulesNames) {
      modulesNames = _modules?.keys.toSet().toString() ?? '{loading...}';
    }

    var isolateInfo = isAuxiliaryInstance ? '(auxiliary)' : '';
    return '$name[$version]#$_instanceId$isolateInfo$modulesNames';
  }
}

class _APIRootEntityRulesContextProvider implements EntityRulesContextProvider {
  final APIRoot apiRoot;

  _APIRootEntityRulesContextProvider(this.apiRoot);

  @override
  EntityResolutionRules? getContextEntityResolutionRules({
    Zone? contextZone,
    Object? contextIdentifier,
  }) {
    var request =
        apiRoot.getCurrentAPIRequest(contextZone) ??
        apiRoot.getCurrentAPIRequest();
    if (request == null) return null;

    var routeHandler = request.routeHandler;
    if (routeHandler == null) return null;

    var entityResolutionRules = routeHandler.entityResolutionRules;
    return entityResolutionRules.isInnocuous ? null : entityResolutionRules;
  }
}

/// The [APIRoot] information.
///
/// Returned by `API-INFO`.
class APIRootInfo {
  final APIRoot apiRoot;
  final APIRequest? apiRequest;

  APIRootInfo(this.apiRoot, [this.apiRequest]);

  /// Returns the name of the [apiRoot].
  String get name => apiRoot.name;

  /// Returns the version of the [apiRoot].
  String get version => apiRoot.version;

  /// Returns the optional selected [module] to generate info.
  /// - The selected module is defined by the [apiRequest] path at index `1`.
  String? get selectedModule {
    var moduleName = apiRequest?.pathPartAt(1);
    return moduleName != null && moduleName.isNotEmpty ? moduleName : null;
  }

  /// Returns the modules of the [apiRoot].
  List<APIModuleInfo> get modules {
    Iterable<APIModule> modules = apiRoot.modules;

    var selectedModule = this.selectedModule;
    if (selectedModule != null) {
      modules = modules.where((e) => e.name == selectedModule);
    }

    return modules.map((e) => e.apiInfo(apiRequest)).toList();
  }

  Map<String, dynamic> toJson() {
    var modules = this.modules;
    var selectedModule = this.selectedModule;

    return {
      'name': name,
      'version': version,
      if (selectedModule != null && modules.isNotEmpty)
        'selectedModule': selectedModule,
      if (modules.isNotEmpty)
        'modules': modules.map((e) => e.toJson()).toList(growable: false),
      if (selectedModule != null && modules.isEmpty)
        'error': "Can't find selected module: `$selectedModule`",
    };
  }
}

/// Marks a route's parameter as sensitive (e.g. a card number, a password or
/// a token), or a whole route (its method): all its parameters are sensitive.
///
/// - The value is never logged ([APIRequest.toString] shows `<sensitive>`).
/// - The [APIModuleProxy] clients send the call by `POST`: a value in a `GET`
///   URL is kept in access logs. They also mask it in their errors
///   ([APIModuleProxyCallerResponseError.parameters]).
/// - Receiving it in the URL query string logs a warning, or is refused
///   ([APIRoot.refuseSensitiveQueryParameters]).
///
/// See [APIRouteHandler.sensitiveParameters].
///
/// ```dart
/// Future<APIResponse<Card>> register(
///   int customerId,
///   @APISensitive() String cardNumber,
/// ) async { ... }
///
/// @APISensitive()
/// Future<APIResponse<User>> changePassword(
///   String current,
///   String password,
/// ) async { ... }
/// ```
///
/// The module's reflection, and its proxies, must be regenerated
/// (`build_runner`) after adding it. A route with a sensitive parameter must
/// accept `POST` (e.g. not registered with [APIRouteBuilder.getFrom]) to be
/// called by a proxy. For a route added without reflection, see
/// [APIRouteConfig.sensitiveParameters] and [APIRouteConfig.sensitive].
@Target({TargetKind.parameter, TargetKind.method})
class APISensitive {
  /// The name of this annotation in a proxy's [ClassProxyMethodInfo] (not
  /// `'$APISensitive'`: a type's name can be minified in a compiled app).
  static const String annotationName = 'APISensitive';

  const APISensitive();

  @override
  String toString() => 'APISensitive';
}

/// An API route config.
class APIRouteConfig {
  static const APIRouteConfig defaultConfig = APIRouteConfig();

  /// If `true` logs calls to the route.
  final bool log;

  /// If `true` marks the route as a slow call,
  /// and won't warn if the call response is slow.
  final bool slowCall;

  /// The names of the route's sensitive parameters (as [APISensitive]),
  /// for a route added without reflection (also merged with the
  /// [APISensitive] parameters of a reflected route's method). See
  /// [APIRouteHandler.sensitiveParameters].
  ///
  /// Only for the server: in the method of a reflected route use
  /// [APISensitive], since an [APIModuleProxy] client doesn't know this config
  /// and would still send the values in a `GET` URL.
  final Set<String> sensitiveParameters;

  /// If `true` the whole route is sensitive: all its parameters are, also
  /// the ones it doesn't declare. Set by an [APISensitive] in the route's
  /// method.
  ///
  /// Only for the server, as [sensitiveParameters]: in a method use
  /// [APISensitive].
  final bool sensitive;

  const APIRouteConfig({
    this.log = true,
    this.slowCall = false,
    this.sensitiveParameters = const <String>{},
    this.sensitive = false,
  });

  /// This config with [sensitiveParameters] also having [names].
  APIRouteConfig withSensitiveParameters(Iterable<String> names) {
    if (names.isEmpty) return this;
    return APIRouteConfig(
      log: log,
      slowCall: slowCall,
      sensitiveParameters: {...sensitiveParameters, ...names},
      sensitive: sensitive,
    );
  }

  /// This config with [sensitive] `true`.
  APIRouteConfig asSensitive() {
    if (sensitive) return this;
    return APIRouteConfig(
      log: log,
      slowCall: slowCall,
      sensitiveParameters: sensitiveParameters,
      sensitive: true,
    );
  }

  @override
  String toString() {
    return 'APIRouteConfig{log: $log, slowCall: $slowCall'
        '${sensitive ? ', sensitive: true' : ''}'
        '${sensitiveParameters.isNotEmpty ? ', sensitiveParameters: $sensitiveParameters' : ''}}';
  }
}

/// An API route handler
typedef APIRouteFunction<T> = FutureOr<APIResponse<T>> Function(
  APIRequest request,
);

/// A route handler, with its [function] and [rules].
abstract class APIRouteHandler<T> {
  final APIModule module;
  final APIRequestMethod? requestMethod;
  final String routeName;

  Map<String, TypeInfo>? parameters;

  List<APIRouteRule> rules;

  APIRouteConfig config;

  APIRouteHandler(
    this.module,
    this.requestMethod,
    this.routeName,
    this.parameters,
    Iterable<APIRouteRule>? rules,
    APIRouteConfig? config,
  ) : rules = List<APIRouteRule>.unmodifiable(rules ?? <APIRouteRule>[]),
      config = config ?? APIRouteConfig.defaultConfig;

  /// Cache of [sensitiveParameters]: resolved at its first use (a call),
  /// when the entities' handlers are registered.
  Set<String>? _sensitiveParametersResolved;

  /// The parameters (lowercase) of an entity type with no handler registered
  /// yet when [sensitiveParameters] was resolved (unknown if it has encrypted
  /// fields), by entity type: checked again until registered, instead of
  /// caching them as not sensitive.
  Map<String, Type>? _sensitiveParametersPendingCache;

  /// The [EntityHandlerProvider.registryGeneration] at which
  /// [_sensitiveParametersPendingCache] was last checked: a pending entity
  /// type can only resolve once a handler is registered, so it's checked
  /// again only after one is (a new generation), not at each use. Without
  /// it, a parameter of a type that never gets a handler would cost a copy
  /// and a lookup per call, forever (an `APIServer` request reads
  /// [sensitiveParameters] on every call).
  int _sensitiveParametersPendingCacheGeneration = -1;

  /// How many times [_sensitiveParametersPendingCache] was checked again
  /// (see [_sensitiveParametersPendingCacheGeneration]): for the tests that
  /// guard it from being checked at each call.
  int _sensitiveParametersPendingChecksCount = 0;

  /// See [_sensitiveParametersPendingChecksCount].
  @visibleForTesting
  int get sensitiveParametersPendingChecksCount =>
      _sensitiveParametersPendingChecksCount;

  /// If the whole route is sensitive ([APIRouteConfig.sensitive], or an
  /// [APISensitive] in its method): any parameter it receives is.
  bool get isSensitive => config.sensitive;

  /// If the parameter [name] (ignoring case) is sensitive in this route:
  /// one of [sensitiveParameters], or any if the route [isSensitive].
  bool isSensitiveParameter(String name) =>
      isSensitive || sensitiveParameters.contains(name.toLowerCase());

  /// The names (lowercase: matched ignoring case, as the parameters are
  /// read) of this route's sensitive parameters:
  /// - all the declared ones, if the route [isSensitive];
  /// - [APIRouteConfig.sensitiveParameters] (with the [APISensitive]
  ///   parameters of a reflected route's method);
  /// - a parameter whose type is an entity with encrypted fields
  ///   (`EntityField.encrypted()`, also referenced:
  ///   [EntityHandler.hasEncryptedFieldsDeep]).
  ///
  /// Used by [APIRequest.isSensitiveParameter] (its `toString`) and to warn
  /// when one is received in the URL query string.
  Set<String> get sensitiveParameters {
    var resolved = _sensitiveParametersResolved ??=
        _resolveSensitiveParameters();

    var pending = _sensitiveParametersPendingCache;
    if (pending == null || pending.isEmpty) return resolved;

    // No handler registered since the last check: nothing can resolve.
    if (EntityHandlerProvider.registryGeneration ==
        _sensitiveParametersPendingCacheGeneration) {
      return resolved;
    }
    ++_sensitiveParametersPendingChecksCount;

    // Entity parameters whose handler wasn't registered yet: checked again.
    Set<String>? added;
    for (var e in pending.entries.toList()) {
      var encrypted = _entityHasEncryptedFields(e.value);
      if (encrypted == null) continue;

      pending.remove(e.key);
      if (encrypted) (added ??= {}).add(e.key);
    }

    // The generation after the check: checking a handler may make it learn
    // its fields (`EntityHandler.knowsFields`), already reflected here.
    _sensitiveParametersPendingCacheGeneration =
        EntityHandlerProvider.registryGeneration;

    if (added != null) {
      resolved = _sensitiveParametersResolved = Set<String>.unmodifiable({
        ...resolved,
        ...added,
      });
    }

    return resolved;
  }

  /// The types of a route method's parameters given by the request itself,
  /// not received from the client by name. Used by
  /// [_resolveSensitiveParameters].
  static const Set<Type> _requestParametersTypes = {
    APIRequest,
    APICredential,
    APIAuthentication,
  };

  Set<String> _resolveSensitiveParameters() {
    var names = <String>{
      for (var p in config.sensitiveParameters) p.toLowerCase(),
    };

    var parameters = this.parameters;
    if (parameters != null) {
      for (var e in parameters.entries) {
        var nameLC = e.key.toLowerCase();

        if (isSensitive) {
          // Not the ones that aren't received from the client:
          if (!_requestParametersTypes.contains(e.value.type)) {
            names.add(nameLC);
          }
          continue;
        }

        var entityType = e.value.entityType;
        if (entityType == null) continue;

        var encrypted = _entityHasEncryptedFields(entityType);
        if (encrypted == null) {
          (_sensitiveParametersPendingCache ??= {})[nameLC] = entityType;
        } else if (encrypted) {
          names.add(nameLC);
        }
      }
    }

    // The pending ones are checked again only once a handler is registered
    // after this (see `_sensitiveParametersPendingCacheGeneration`). Read
    // after the checks above, which may make a handler learn its fields.
    _sensitiveParametersPendingCacheGeneration =
        EntityHandlerProvider.registryGeneration;

    return Set<String>.unmodifiable(names);
  }

  /// If the entity [entityType] (a parameter's type, or its `List`/reference
  /// element) has encrypted fields: its values (e.g. from the payload) are
  /// the plain secrets. `null` if it has no handler registered (yet), e.g.
  /// not an entity.
  static bool? _entityHasEncryptedFields(Type entityType) {
    var handler = EntityHandlerProvider.globalProvider.getEntityHandler(
      type: entityType,
    );
    if (handler == null) return null;

    // Its fields (or a referenced entity's) not known yet: may have them.
    return handler.hasEncryptedFieldsDeepIfKnown() ?? true;
  }

  /// The sensitive parameters (lowercase) already warned about by
  /// [_checkSensitiveQueryParameters]: once per route and parameter, not per
  /// request. All the undeclared ones share the entry
  /// [_undeclaredParameterWarnedKey].
  final Set<String> _sensitiveQueryParametersWarnedCache = <String>{};

  /// See [_sensitiveQueryParametersWarnedCache]. Not a parameter name.
  static const String _undeclaredParameterWarnedKey = '';

  /// Logs a warning (once per parameter) when a sensitive parameter
  /// ([isSensitiveParameter]) is received in the URL query string of an HTTP
  /// request: a URL is kept in access logs (servers, proxies, load
  /// balancers), where it can't be masked. Never with the value.
  ///
  /// In a sensitive route any parameter is sensitive, but only a declared name
  /// ([sensitiveParameters]) is logged or sent back: another one is the
  /// client's text, and may be a secret itself (`?secret`), or a forged log
  /// line.
  ///
  /// Returns the `400` response if it should be refused
  /// ([APIRoot.refuseSensitiveQueryParameters]), otherwise `null`.
  ///
  /// A request built in code (no [APIRequest.originalRequest]) has its
  /// parameters in a built URI: not checked. Called by [call].
  APIResponse<T>? _checkSensitiveQueryParameters(APIRequest request) {
    if (request.originalRequest == null) return null;
    if (!isSensitive && sensitiveParameters.isEmpty) return null;

    var received = false;
    var known = <String>[];

    for (var name in request.requestedUri.queryParameters.keys) {
      if (!isSensitiveParameter(name)) continue;

      received = true;

      var nameLC = name.toLowerCase();
      var declared = sensitiveParameters.contains(nameLC);
      if (declared) known.add(name);

      if (!_sensitiveQueryParametersWarnedCache.add(
        declared ? nameLC : _undeclaredParameterWarnedKey,
      )) {
        continue;
      }

      _log.warning(
        "Sensitive parameter ${declared ? '`$name`' : '(undeclared)'} of route "
        "`${module.name}.$routeName` received in the URL query string: send "
        "it in the request body (a URL is kept in access logs).",
      );
    }

    if (!received || !module.apiRoot.refuseSensitiveQueryParameters) {
      return null;
    }

    return APIResponse<T>.badRequest(
      error:
          'Sensitive parameters in the URL query string'
          '${known.isNotEmpty ? ': ${known.join(', ')}' : ''}. '
          'Send them in the request body.',
    );
  }

  EntityResolutionRules? _entityResolutionRules;

  /// Returns the [EntityResolutionRules] defined by [APIEntityResolutionRules] annotations.
  EntityResolutionRules get entityResolutionRules =>
      _entityResolutionRules ??= _entityResolutionRulesIml();

  EntityResolutionRules _entityResolutionRulesIml() {
    var resolutionRules1 = rules
        .whereType<APIEntityResolutionRules>()
        .map((e) => e.resolutionRules)
        .toList();

    var resolutionRules2 = rules
        .whereType<APIEntityRules>()
        .expand((e) => e.entityResolutionRules)
        .toList();

    if (resolutionRules1.isEmpty && resolutionRules2.isEmpty) {
      return EntityResolutionRules.innocuous;
    }

    var resolutionRules = [...resolutionRules1, ...resolutionRules2];

    var allRules = resolutionRules.reduce((r, e) => r.merge(e));
    return allRules;
  }

  static final Map<EntityAccessRules, EntityAccessRules>
  _entityAccessRulesCached = {};

  EntityAccessRules? _entityAccessRules;

  /// Returns the [EntityAccessRules] defined by [APIEntityAccessRules] annotations.
  EntityAccessRules get entityAccessRules =>
      _entityAccessRules ??= _entityAccessRulesImpl();

  EntityAccessRules _entityAccessRulesImpl() {
    var accessRules1 = rules
        .whereType<APIEntityAccessRules>()
        .map((e) => e.accessRules)
        .toList();

    var accessRules2 = rules
        .whereType<APIEntityRules>()
        .expand((e) => e.entityAccessRules)
        .toList();

    if (accessRules1.isEmpty && accessRules2.isEmpty) {
      return EntityAccessRules.innocuous;
    }

    var accessRules = [...accessRules1, ...accessRules2];

    var allRules = accessRules.reduce((r, e) => r.merge(e));

    allRules = allRules.simplified();
    if (allRules.isInnocuous) return EntityAccessRules.innocuous;

    return _entityAccessRulesCached.putIfAbsent(
      allRules,
      () => allRules.cached,
    );
  }

  Map<String, TypeInfo>? _logMessagesParameters;
  String? _callLogMessage;
  String? _responseLogPrefix;

  /// The `CALL>` log message, built once per handler.
  ///
  /// [module], [routeName] and [parameters] are fixed once a route is
  /// registered, so interpolating this on every request (which includes
  /// stringifying the [parameters] `Map`) was pure per-request cost. Rebuilt
  /// if [parameters] is replaced; an in-place mutation of that `Map` is not
  /// tracked, and would only stale this log line.
  String get _callLogMessageCached {
    var params = parameters;
    var cached = _callLogMessage;
    if (cached != null && identical(params, _logMessagesParameters)) {
      return cached;
    }
    _logMessagesParameters = params;
    _responseLogPrefix = null;
    return _callLogMessage = "CALL> ${module.name}.$routeName( $params )";
  }

  String get _responseLogPrefixCached =>
      _responseLogPrefix ??= "RESPONSE> ${module.name}.$routeName: ";

  /// Calls this route.
  ///
  /// If a rule refuses [request] ([checkRules]), the response is
  /// [APIResponseStatus.UNAUTHORIZED]:
  /// - Not authenticated for any of its [APIRouteAuthenticatedRule]s (no
  ///   credential, or an invalid or expired token), whatever the order of
  ///   the rules ([isUnauthenticatedRefusal]): it requires authentication
  ///   ([APIResponse.requireAuthentication], `Bearer`), so an HTTP server
  ///   answers `401` with `WWW-Authenticate`. A client can tell a lost login
  ///   from a refused access.
  /// - Otherwise (authenticated, but refused): `403` in an HTTP server.
  FutureOr<APIResponse<T>> call(APIRequest request) {
    request._routeHandler = this;

    var sensitiveQueryRefusal = _checkSensitiveQueryParameters(request);
    if (sensitiveQueryRefusal != null) return sensitiveQueryRefusal;

    if (!checkRules(request)) {
      _log.warning(
        "UNAUTHORIZED CALL> ${module.name}.$routeName( $parameters ) > rules: $rules",
      );

      if (isUnauthenticatedRefusal(request)) {
        return APIResponse<T>.unauthorized(
          error: 'UNAUTHORIZED: Not authenticated',
        ).requireAuthentication(type: 'Bearer', realm: 'API');
      }

      return APIResponse.unauthorized(
        payloadDynamic: 'UNAUTHORIZED: Rules issues $rules',
      );
    }

    if (config.log && _log.isLoggable(logging.Level.INFO)) {
      _log.info(_callLogMessageCached);
    }

    final initTime = DateTime.now();

    return callImpl(request)
        .resolveMapped((response) => callResponse(response, initTime));
  }

  FutureOr<APIResponse<T>> callImpl(APIRequest request);

  APIResponse<T> callResponse(APIResponse<T> response, DateTime initTime) {
    if (config.log && _log.isLoggable(logging.Level.INFO)) {
      final time = DateTime.now().difference(initTime);

      if (time.inMilliseconds > 1000 && !config.slowCall) {
        _log.warning(
          "SLOW RESPONSE> ${module.name}.$routeName: ${response.status.name} (${time.inMilliseconds} ms)",
        );
      } else {
        _log.info(
          "$_responseLogPrefixCached${response.status.name} "
          "(${time.inMilliseconds} ms)",
        );
      }
    }

    return response;
  }

  /// Check the rules of this route.
  bool checkRules(APIRequest request) {
    if (rules.isEmpty) return true;

    for (var rule in rules) {
      if (!rule.validate(request)) {
        return false;
      }
    }

    return true;
  }

  /// Returns `true` if [request] is refused because it is not authenticated:
  /// not authenticated ([APIRouteAuthenticatedRule.isAuthenticated]) and
  /// refused by an [APIRouteAuthenticatedRule] of this route. All the rules
  /// are checked, not only the first one refusing it: a route's own rules
  /// come before the global ones of its module.
  bool isUnauthenticatedRefusal(APIRequest request) {
    if (APIRouteAuthenticatedRule.isAuthenticated(request)) return false;

    return rules.any(
      (rule) => rule is APIRouteAuthenticatedRule && !rule.validate(request),
    );
  }

  APIRouteInfo apiInfo([APIRequest? apiRequest]) =>
      APIRouteInfo(this, apiRequest);

  @override
  String toString() {
    return 'APIRouteHandler${requestMethod != null ? '[${requestMethod!.name}]' : ''}'
        '{routeName: $routeName'
        '${rules.isNotEmpty ? ', rules: $rules' : ''}'
        '}';
  }
}

/// `APIRouteHandler` implementation that calls [function].
class APIRouteHandlerFunction<T> extends APIRouteHandler<T> {
  final APIRouteFunction<T> function;

  APIRouteHandlerFunction(
    super.module,
    super.requestMethod,
    super.routeName,
    this.function,
    super.parameters,
    super.rules,
    super.config,
  ) : super();

  @override
  FutureOr<APIResponse<T>> callImpl(APIRequest request) => function(request);
}

/// A route information.
///
/// Returned by `API-INFO`.
class APIRouteInfo {
  final APIRouteHandler routeHandler;
  final APIRequest? apiRequest;

  APIRouteInfo(this.routeHandler, [this.apiRequest]);

  /// Returns the name of the route.
  String get name => routeHandler.routeName;

  /// Returns the module of the route.
  APIModule get module => routeHandler.module;

  /// Returns the method of the route.
  APIRequestMethod? get method => routeHandler.requestMethod;

  /// Returns the parameters of the route.
  Map<String, TypeInfo>? get parameters => routeHandler.parameters;

  /// Returns `true` if this route has parameters.
  bool get hasParameters => parameters != null && parameters!.isNotEmpty;

  /// Returns the [Uri] of the route.
  Uri get uri {
    var baseUri = apiRequest != null
        ? Uri.tryParse(apiRequest!.origin) ?? Uri.base
        : Uri.base;
    var module = routeHandler.module;
    var path = '${module.name}/$name';

    var parameters = hasParameters ? parametersAsJson : null;

    var scheme = baseUri.scheme;

    var uri = Uri(
      scheme: scheme,
      host: baseUri.host,
      port: baseUri.port,
      userInfo: baseUri.userInfo,
      path: path,
      queryParameters: parameters,
    );

    return uri;
  }

  String get uriAsJson {
    var uri = this.uri;

    if (uri.scheme == 'file') {
      var path = uri.path;
      var query = uri.query;
      return query.isEmpty ? path : '$path?$query';
    } else {
      var uriStr = uri.toString();
      if (uriStr.endsWith('?')) {
        uriStr = uriStr.substring(0, uriStr.length - 1);
      }
      return uriStr;
    }
  }

  /// Returns the rules of the route.
  List<APIRouteRule> get rules => routeHandler.rules;

  /// The names of the route's sensitive parameters
  /// ([APIRouteHandler.sensitiveParameters], e.g. [APISensitive]): its
  /// [parameters] (with their declared names) and the configured ones.
  List<String> get sensitiveParameters {
    var sensitive = routeHandler.sensitiveParameters;
    if (sensitive.isEmpty) return const <String>[];

    var names = <String>[
      ...?parameters?.keys.where((k) => sensitive.contains(k.toLowerCase())),
    ];
    var namesLC = names.map((n) => n.toLowerCase()).toSet();

    // Configured, but not a declared parameter (e.g. a route without
    // reflection):
    names.addAll(
      routeHandler.config.sensitiveParameters.where(
        (n) => !namesLC.contains(n.toLowerCase()),
      ),
    );

    return names;
  }

  Map<String, dynamic> toJson() {
    var sensitiveParameters = this.sensitiveParameters;
    return {
      'name': name,
      if (method != null) 'method': method!.name,
      if (parameters != null && parameters!.isNotEmpty)
        'parameters': parametersAsJson,
      if (routeHandler.isSensitive) 'sensitive': true,
      if (sensitiveParameters.isNotEmpty)
        'sensitiveParameters': sensitiveParameters,
      'uri': uriAsJson,
      if (rules.isNotEmpty) 'rules': rules,
    };
  }

  Map<String, String> get parametersAsJson => Map<String, String>.fromEntries(
    parameters!.entries
        .where((e) => !e.value.isOf(APIRequest))
        .map((e) => MapEntry(e.key, e.value.toString(withT: false))),
  );
}

APIResponse<T> _responseNotFoundNoRouteForPath<T>(APIRequest request) {
  var payload = '${APIRoot.noRouteForPathMessage} "${request.path}"';
  return APIResponse.notFound(payloadDynamic: payload);
}

/// API Methods
enum APIRequestMethod {
  // ignore: constant_identifier_names
  GET,
  // ignore: constant_identifier_names
  POST,
  // ignore: constant_identifier_names
  PUT,
  // ignore: constant_identifier_names
  DELETE,
  // ignore: constant_identifier_names
  PATCH,
  // ignore: constant_identifier_names
  OPTIONS,
  // ignore: constant_identifier_names
  HEAD,
}

/// Extension of enum [APIRequestMethod].
extension APIRequestMethodExtension on APIRequestMethod {
  String get name {
    switch (this) {
      case APIRequestMethod.GET:
        return 'GET';
      case APIRequestMethod.POST:
        return 'POST';
      case APIRequestMethod.PUT:
        return 'PUT';
      case APIRequestMethod.DELETE:
        return 'DELETE';
      case APIRequestMethod.PATCH:
        return 'PATCH';
      case APIRequestMethod.OPTIONS:
        return 'OPTIONS';
      case APIRequestMethod.HEAD:
        return 'HEAD';
    }
  }
}

/// Returns the [APIRequestMethod] for [method].
APIRequestMethod? parseAPIRequestMethod(String? method) {
  if (method == null) return null;
  method = method.trim();

  switch (method) {
    case 'get':
    case 'GET':
      return APIRequestMethod.GET;
    case 'post':
    case 'POST':
      return APIRequestMethod.POST;
    case 'put':
    case 'PUT':
      return APIRequestMethod.PUT;
    case 'delete':
    case 'DELETE':
      return APIRequestMethod.DELETE;
    case 'patch':
    case 'PATCH':
      return APIRequestMethod.PATCH;
    case 'options':
    case 'OPTIONS':
      return APIRequestMethod.OPTIONS;
    case 'head':
    case 'HEAD':
      return APIRequestMethod.HEAD;
    default:
      return null;
  }
}

/// Base class for payload.
mixin APIPayload {
  static MimeType? resolveMimeType(Object? mimeType) {
    if (mimeType == null) return null;
    if (mimeType is MimeType) return mimeType;
    return MimeType.parse(mimeType.toString());
  }

  /// The payload.
  dynamic get payload;

  /// The payload MIME Type.
  MimeType? get payloadMimeType;

  /// The payload usual file name extension.
  String? get payloadFileExtension;

  /// Returns `true` if [payload] is not `null`.
  bool get hasPayload => payload != null;

  /// Returns the [payload] length.
  int get payloadLength {
    final payload = this.payload;
    if (payload == null) {
      return -1;
    } else if (payload is String) {
      return payload.length;
    } else if (payload is Iterable<Iterable>) {
      return _sum(payload);
    } else if (payload is Iterable) {
      return payload.length;
    } else {
      return '$payload'.length;
    }
  }

  static int _sum(Iterable<Iterable> itr) {
    var total = 0;
    for (var e in itr) {
      total += e.length;
    }
    return total;
  }
}

enum APIRequesterSource { internal, local, remote, unknown }

extension APIRequesterSourceExtension on APIRequesterSource {
  String get name {
    switch (this) {
      case APIRequesterSource.internal:
        return 'internal';
      case APIRequesterSource.local:
        return 'local';
      case APIRequesterSource.remote:
        return 'remote';
      case APIRequesterSource.unknown:
        return 'unknown';
    }
  }
}

/// An API metric.
///
/// - Used by [APIRequest] nad [APIResponse].
class APIMetric {
  final String name;

  final Duration? duration;

  final String? description;
  final int? n;

  APIMetric(this.name, {this.duration, this.description, this.n});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is APIMetric &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() =>
      'APIMetric[$name]{${[if (duration != null) 'duration: $duration', if (n != null) 'n: $n', if (description != null) 'description: "$description"'].join(', ')}';
}

/// Base class for an [APIMetric] set.
///
/// - Used by [APIRequest] nad [APIResponse].
abstract class APIMetricSet {
  Map<String, APIMetric>? _metrics;

  APIMetricSet({this._metrics});

  /// Returns `true` if any metric is set. See [metrics].
  bool get hasMetrics => _metrics != null && _metrics!.isNotEmpty;

  /// Returns the current metrics.
  Map<String, APIMetric> get metrics => _metrics ??= <String, APIMetric>{};

  /// Set a metric.
  ///
  /// This usually is transformed to a `Server-Timing` header.
  APIMetric setMetric(
    String name, {
    Duration? duration,
    String? description,
    int? n,
  }) => metrics[name] = APIMetric(
    name,
    duration: duration,
    description: description,
    n: n,
  );

  /// Returns a metric.
  APIMetric? getMetric(String name) => metrics[name];

  Map<String, ({DateTime start, String? description})>? _startedMetrics;

  void _copyStartedMetrics(APIResponse other) {
    var otherStartedMetrics = other._startedMetrics;

    if (otherStartedMetrics != null && otherStartedMetrics.isNotEmpty) {
      var startedMetrics = _startedMetrics ??= {};
      startedMetrics.addAll(otherStartedMetrics);
    }
  }

  /// Starts a metric chronometer.
  DateTime startMetric(String name, {String? description}) {
    var startedMetrics = _startedMetrics ??= {};

    var time = startedMetrics.putIfAbsent(
      name,
      () => (start: DateTime.now(), description: description),
    );
    return time.start;
  }

  /// Stops a metric previously started and adds it to [metrics].
  /// See [startMetric].
  Duration? stopMetric(String name, {DateTime? now}) {
    var metric = _startedMetrics?[name];
    if (metric == null) return null;

    now ??= DateTime.now();

    var duration = now.difference(metric.start);
    setMetric(name, duration: duration, description: metric.description);

    return duration;
  }

  void stopAllMetrics({DateTime? now}) {
    var startedMetrics = _startedMetrics;

    if (startedMetrics != null) {
      now ??= DateTime.now();

      for (var k in startedMetrics.keys) {
        stopMetric(k, now: now);
      }
    }
  }

  void dispose() {
    _startedMetrics = null;
    _metrics = null;
  }

  /// Asynchronous call to [dispose].
  Future<void> disposeAsync() => Future.microtask(dispose);
}

/// Represents an API request.
class APIRequest extends APIMetricSet with APIPayload {
  static final TypeInfo typeInfo = TypeInfo.from(APIRequest);

  static int _idCount = 0;

  /// The request ID (to help debugging and loggign).
  final int id = ++_idCount;

  /// The request protocol.
  final String? protocol;

  /// The request method.
  final APIRequestMethod method;

  /// The request path.
  final String path;

  /// The parameters of the request.
  final Map<String, dynamic> parameters;

  /// The headers of the request.
  final Map<String, dynamic> headers;

  /// If `true` the client accepts `Keep-Alive` connections.
  final bool keepAlive;

  /// The [DateTime] of this request.
  final DateTime time;

  /// The [Duration] to parse this request (optional).
  final Duration? parsingDuration;

  /// The payload/body of the request.
  @override
  final dynamic payload;

  /// The [payload] as bytes, or `null` when there is no payload.
  ///
  /// When the request came over HTTP with a text body (plain text or JSON),
  /// you get a copy of the body exactly as it arrived ([payloadBytes]). The
  /// decoded payload is not encoded again, because that would not give back
  /// the same bytes: a JSON object would lose its original spacing and key
  /// order, and text sent in another charset (such as `latin1`) would come
  /// back as UTF-8. It is a copy, so changing it can't change [payloadBytes]
  /// (which a signature check reads). Each call makes a new copy: for a
  /// large body, keep the result instead of calling it again, or read
  /// [payloadBytes] (read-only) directly.
  ///
  /// A binary payload (a [Uint8List]: a binary body, or a compressed one
  /// that isn't decompressed) is returned as it is, **not a copy**: for a
  /// received body it's the same buffer as [payloadBytes], so changing it
  /// changes what a signature check reads. Verify a signature before
  /// changing it, or copy it first. For a request built in code there are
  /// no received bytes, so the payload itself is encoded: a list of bytes is
  /// copied, a JSON payload (not already a `String` of JSON text) is encoded
  /// as JSON, and any other value becomes the UTF-8 of its `toString()`.
  Uint8List? get payloadAsBytes {
    var payload = this.payload;

    if (payload == null) {
      return null;
    }

    if (payload is Uint8List) {
      return payload;
    }

    if (payload is List<int>) {
      return Uint8List.fromList(payload);
    }

    final payloadBytes = this.payloadBytes;
    final payloadMimeType = this.payloadMimeType;

    // A body received as text: its bytes as received, not a re-encoding of
    // the decoded [payload]. A JSON `Map`'s `toString` isn't even JSON, and
    // a body decoded as `latin1` differs when re-encoded as UTF-8.
    if (payloadBytes != null) {
      // A text body, decoded to this `String`; or a JSON body (a decoded
      // `Map`/`List`/value), or another text MIME type:
      if (payload is String ||
          (payloadMimeType != null &&
              (payloadMimeType.isJSON || payloadMimeType.isText))) {
        return Uint8List.fromList(payloadBytes);
      }
    }

    // Built in code with a JSON MIME type: encoded as JSON (its `toString`
    // isn't JSON), with the library's encoder (entities, `DateTime`s,
    // `toJson` objects). A `String` is already the JSON text: encoding it
    // again would quote it. A payload that can't be encoded falls back to
    // its `toString`.
    if (payload is! String &&
        payloadMimeType != null &&
        payloadMimeType.isJSON) {
      try {
        return dart_convert.utf8.encode(Json.encode(payload));
      } catch (_) {}
    }

    var s = payload.toString();
    var bs = dart_convert.utf8.encode(s);

    return Uint8List.fromList(bs);
  }

  /// The body bytes as received, when this request was built from an HTTP
  /// request by the [APIServer]; otherwise `null`.
  ///
  /// These are the original bytes, not an encoding of the decoded [payload]
  /// (a JSON body is already a `Map` at this point): needed to verify a
  /// signature computed over the raw body, such as a webhook HMAC, since
  /// re-encoding changes whitespace, key order and number formats. Kept
  /// even when the JSON body fails to decode (then [payload] is `null`).
  /// [payloadAsBytes] returns a copy of them for a text body.
  ///
  /// - A compressed body (`Content-Encoding`) is decompressed here only when
  ///   the server decompresses payloads (`decompressPayload`); otherwise
  ///   these are the compressed bytes, as sent.
  /// - `null` also when the server didn't read a body: a request with
  ///   neither `Content-Length` nor `Content-Type` has no payload.
  /// - Read-only (an unmodifiable view): nothing in the request can change
  ///   them. A binary [payload] is the same buffer, so changing that
  ///   payload in place shows here too.
  /// - Kept for the life of the request, next to the decoded [payload]:
  ///   a large text or JSON body is held twice in memory meanwhile.
  final Uint8List? payloadBytes;

  MimeType? _payloadMimeType;

  /// The payload/body MIME Type.
  @override
  MimeType? get payloadMimeType => _payloadMimeType;

  set payloadMimeType(Object? value) {
    _payloadMimeType = APIPayload.resolveMimeType(value);
  }

  /// The payload usual file name extension.
  @override
  String? payloadFileExtension;

  /// The session ID (usually from a session cookie).
  final String? sessionID;

  /// If `true` indicates that [sessionID] is new (was created in this request).
  final bool newSession;

  /// The request credential.
  /// After the authentication process this credential maybe updated/resolved.
  /// See [originalCredential]
  APICredential? credential;

  /// The request original credential, before the authentication process.
  /// See [credential]
  APICredential? originalCredential;

  /// The authentication of this request, processed by [APISecurity].
  APIAuthentication? authentication;

  /// Returns `true` if this request is authenticated and the token is not expired.
  bool get isAuthenticated =>
      authentication != null && !authentication!.isExpired();

  final String? scheme;

  final APIRequesterSource requesterSource;
  final String? _requesterAddress;

  final Uri requestedUri;
  final Object? originalRequest;

  late final List<String> _pathParts;

  APIRouteHandler? _routeHandler;

  /// The [APIRouteHandler] used to call the route for this [APIRequest].
  APIRouteHandler? get routeHandler => _routeHandler;

  APIRequest(
    this.method,
    this.path, {
    this.protocol,
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    this.payload,
    Object? payloadMimeType,
    this.payloadFileExtension,
    Uint8List? payloadBytes,
    this.sessionID,
    this.newSession = false,
    this.credential,
    String? scheme,
    APIRequesterSource? requesterSource,
    String? requesterAddress,
    this.keepAlive = false,
    DateTime? time,
    this.parsingDuration,
    Uri? requestedUri,
    this.originalRequest,
    super.metrics,
  }) : parameters = parameters ?? <String, dynamic>{},
       _payloadMimeType = APIPayload.resolveMimeType(payloadMimeType),
       // Read-only, so a route can't change the bytes a signature check
       // reads (see [payloadBytes]).
       payloadBytes = payloadBytes?.asUnmodifiableView(),
       headers = headers ?? <String, dynamic>{},
       _pathParts = _buildPathParts(path),
       scheme = scheme?.trim(),
       originalCredential = credential,
       requesterSource = _resolveRestSource(requesterAddress),
       _requesterAddress = requesterAddress,
       requestedUri =
           requestedUri ??
           Uri(
             host: requesterSource == APIRequesterSource.local
                 ? 'localhost'
                 : null,
             path: path,
             queryParameters: parameters?.map(
               (key, value) => MapEntry(
                 key,
                 value is List ? value.map((e) => '$e').toList() : '$value',
               ),
             ),
           ),
       time = time ?? DateTime.now();

  static APIRequesterSource _resolveRestSource(String? requestAddress) {
    if (requestAddress == null) return APIRequesterSource.unknown;

    requestAddress = requestAddress.trim();
    if (requestAddress.isEmpty || requestAddress == '?') {
      return APIRequesterSource.unknown;
    }

    var requestAddressLC = requestAddress.toLowerCase();

    if (requestAddressLC == 'localhost' ||
        requestAddressLC == '127.0.0.1' ||
        requestAddressLC == '0.0.0.0' ||
        requestAddressLC == '::1' ||
        requestAddressLC == '::' ||
        requestAddressLC == '*') {
      return APIRequesterSource.local;
    }

    if (requestAddressLC == 'internal' || requestAddressLC == '.') {
      return APIRequesterSource.internal;
    }

    return APIRequesterSource.remote;
  }

  static List<String> _buildPathParts(String path) {
    var p = path.trim();

    if (p.startsWith('/')) {
      p = p.substring(1);
    }

    if (p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }

    return p.split('/');
  }

  /// Constructs an [APIRequest] parsing [argsLine].
  factory APIRequest.fromArgsLine(String argsLine) {
    var args = Arguments.splitArgumentsLine(argsLine);
    return APIRequest.fromArgs(args);
  }

  static final RegExp _regexpHeaderPrefix = RegExp(
    r'^header[-_]',
    caseSensitive: false,
  );

  /// Constructs an [APIRequest] parsing [args].
  factory APIRequest.fromArgs(List<String> args) {
    var path = args.removeAt(0);

    var arguments = Arguments.parse(
      args,
      abbreviations: {
        'm': 'method',
        'q': 'query',
        'querystring': 'query',
        'body': 'payload',
      },
    );

    var query = arguments.parameters.remove('query');

    if (query != null) {
      var params = Uri.splitQueryString(query);
      arguments.parameters.addAll(params);
    }

    var methodVal = arguments.parameters.remove('method');
    var method = methodVal != null
        ? parseAPIRequestMethod(methodVal.toString().toLowerCase()) ??
              APIRequestMethod.GET
        : APIRequestMethod.GET;

    var payload = arguments.parameters.remove('payload');

    var parameters = Map.fromEntries(
      arguments.parameters.entries.where(
        (e) => !_regexpHeaderPrefix.hasMatch(e.key),
      ),
    );

    for (var f in arguments.flags) {
      parameters[f] = true;
    }

    var headers = Map.fromEntries(
      arguments.parameters.entries
          .where((e) => _regexpHeaderPrefix.hasMatch(e.key))
          .map((e) => MapEntry(e.key.substring(7), e.value)),
    );

    return APIRequest(
      method,
      path,
      parameters: parameters,
      headers: headers,
      payload: payload,
    );
  }

  /// Creates a request of `GET` method.
  factory APIRequest.get(
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
    APICredential? credential,
  }) {
    return APIRequest(
      APIRequestMethod.GET,
      path,
      parameters: parameters ?? <String, dynamic>{},
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      credential: credential,
    );
  }

  /// Creates a request of `POST` method.
  factory APIRequest.post(
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
    Object? payloadMimeType,
    APICredential? credential,
  }) {
    return APIRequest(
      APIRequestMethod.POST,
      path,
      parameters: parameters ?? <String, dynamic>{},
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadMimeType: payloadMimeType,
      credential: credential,
    );
  }

  /// Creates a request of `PUT` method.
  factory APIRequest.put(
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
    Object? payloadMimeType,
    APICredential? credential,
  }) {
    return APIRequest(
      APIRequestMethod.PUT,
      path,
      parameters: parameters ?? <String, dynamic>{},
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadMimeType: payloadMimeType,
      credential: credential,
    );
  }

  /// Creates a request of `DELETE` method.
  factory APIRequest.delete(
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
    Object? payloadMimeType,
    APICredential? credential,
  }) {
    return APIRequest(
      APIRequestMethod.DELETE,
      path,
      parameters: parameters ?? <String, dynamic>{},
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadMimeType: payloadMimeType,
      credential: credential,
    );
  }

  /// Creates a request of `PATCH` method.
  factory APIRequest.patch(
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
    Object? payloadMimeType,
    APICredential? credential,
  }) {
    return APIRequest(
      APIRequestMethod.PATCH,
      path,
      parameters: parameters ?? <String, dynamic>{},
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadMimeType: payloadMimeType,
      credential: credential,
    );
  }

  /// Creates a request of `HEAD` method.
  factory APIRequest.head(
    String path, {
    Map<String, dynamic>? parameters,
    Map<String, dynamic>? headers,
    dynamic payload,
    APICredential? credential,
  }) {
    return APIRequest(
      APIRequestMethod.HEAD,
      path,
      parameters: parameters ?? <String, dynamic>{},
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      credential: credential,
    );
  }

  /// The elapsed time of this request.
  ///
  /// Difference between [DateTime.now] and [time].
  Duration get elapsedTime => DateTime.now().difference(time);

  /// Returns the parts of the [path].
  List<String> get pathParts => _pathParts.toList();

  /// First of [pathParts].
  String get pathPartFirst => _pathParts.isEmpty ? '' : _pathParts.first;

  /// Returns the [path] part at [index] in [pathParts].
  /// - Negative [index] will return in reversed index order.
  String? pathPartAt(int index) {
    var idx = index >= 0 ? index : _pathParts.length + index;
    return idx >= 0 && idx < _pathParts.length ? _pathParts[idx] : null;
  }

  /// Last of [pathParts].
  String get pathPartLast => _pathParts.isEmpty ? '' : _pathParts.last;

  /// Returns a path part at [index].
  ///
  /// [reversed] if `true`, [index] is reversed.
  String pathPart(int index, {bool reversed = false}) {
    var length = _pathParts.length;

    int idx;
    if (reversed) {
      idx = length - (index + 1);
    } else {
      idx = index;
    }

    return idx >= 0 && idx < length ? _pathParts[idx] : '';
  }

  /// Sames as [pathPart] but with a reversed [index].
  String pathPartReversed(int index) {
    var length = _pathParts.length;

    var idx = length - (index + 1);
    return idx >= 0 && idx < length ? _pathParts[idx] : '';
  }

  /// A cache of [lastPathPart]: the request's path doesn't change, and the
  /// last path part is read on every routing of the request.
  String? _lastPathPart;

  /// Returns the last [pathParts]. Sames as [pathPartReversed] for index `0`.
  String get lastPathPart => _lastPathPart ??= pathPartReversed(0);

  /// Returns from [parameters] a value for [name1]. Defaults to [def] if defined.
  V? getParameter<V>(String name1, [V? def]) {
    var val = parameters[name1];
    return val ?? def;
  }

  /// Returns from [parameters] a value for the first defined name among
  /// [name1], [name2], [name3], [name4], [name5], or [name6].
  ///
  /// Returns `null` if none are found.
  V? getParameterFirstOf<V>(
    String name1, [
    String? name2,
    String? name3,
    String? name4,
    String? name5,
    String? name6,
  ]) {
    var val = parameters[name1];
    if (val != null) return val;

    if (name2 != null) {
      val = parameters[name2];
      if (val != null) return val;
    }

    if (name3 != null) {
      val = parameters[name3];
      if (val != null) return val;
    }

    if (name4 != null) {
      val = parameters[name4];
      if (val != null) return val;
    }

    if (name5 != null) {
      val = parameters[name5];
      if (val != null) return val;
    }

    if (name6 != null) {
      val = parameters[name6];
      if (val != null) return val;
    }

    return null;
  }

  /// Returns from [parameters] a value for [name] ignoring case. Defaults to [def] if defined.
  /// See [getParameter].
  V? getParameterIgnoreCase<V>(String name, [V? def]) {
    var val = parameters[name];
    if (val != null) return val;

    for (var k in parameters.keys) {
      if (equalsIgnoreAsciiCase(k, name)) return parameters[k];
    }

    return def;
  }

  V? getParameterIgnoreCaseFirstOf<V>(
    String name1, [
    String? name2,
    String? name3,
    String? name4,
    String? name5,
    String? name6,
  ]) {
    var val = getParameterFirstOf(name1, name2, name3, name4, name5);
    if (val != null) return val;

    for (var k in parameters.keys) {
      if (equalsIgnoreAsciiCase(k, name1)) return parameters[k];

      if (name2 != null && equalsIgnoreAsciiCase(k, name2)) {
        return parameters[k];
      }

      if (name3 != null && equalsIgnoreAsciiCase(k, name3)) {
        return parameters[k];
      }

      if (name4 != null && equalsIgnoreAsciiCase(k, name4)) {
        return parameters[k];
      }

      if (name5 != null && equalsIgnoreAsciiCase(k, name5)) {
        return parameters[k];
      }

      if (name6 != null && equalsIgnoreAsciiCase(k, name6)) {
        return parameters[k];
      }
    }

    return null;
  }

  /// Returns from [payload] (as [Map]) a value for [name1].  Defaults to [def] if defined.
  V? getPayloadParameter<V>(String name1, [V? def]) {
    var payload = this.payload;
    if (payload is! Map) return def;

    var val = payload[name1];
    return val ?? def;
  }

  /// Returns from [parameters] a value for [name] ignoring case. Defaults to [def] if defined.
  /// See [getPayloadParameter].
  V? getPayloadParameterIgnoreCase<V>(String name, [V? def]) {
    var payload = this.payload;
    if (payload is! Map) return def;

    var val = payload[name];
    if (val != null) return val;

    for (var k in payload.keys) {
      if (equalsIgnoreAsciiCase(k, name)) return payload[k];
    }

    return def;
  }

  String? getHeader(String key, {String? def}) {
    var val = headers[key];
    if (val != null) return val;

    key = key.trim();

    for (var k in headers.keys) {
      if (equalsIgnoreAsciiCase(k, key)) {
        return headers[k];
      }
    }

    return def;
  }

  String? getHeaderFirstOf(
    String key1, [
    String? key2,
    String? key3,
    String? key4,
    String? key5,
    String? key6,
  ]) {
    var val = _getHeaderFirstOf(key1, key2, key3, key4, key5, key6);
    if (val != null) return val;

    for (var k in headers.keys) {
      if (equalsIgnoreAsciiCase(k, key1)) return headers[k];

      if (key2 != null && equalsIgnoreAsciiCase(k, key2)) {
        return headers[k];
      }

      if (key3 != null && equalsIgnoreAsciiCase(k, key3)) {
        return headers[k];
      }

      if (key4 != null && equalsIgnoreAsciiCase(k, key4)) {
        return headers[k];
      }

      if (key5 != null && equalsIgnoreAsciiCase(k, key5)) {
        return headers[k];
      }

      if (key6 != null && equalsIgnoreAsciiCase(k, key6)) {
        return headers[k];
      }
    }

    return null;
  }

  String? _getHeaderFirstOf(
    String key1, [
    String? key2,
    String? key3,
    String? key4,
    String? key5,
    String? key6,
  ]) {
    var val = headers[key1];
    if (val != null) return val;

    if (key2 != null) {
      val = headers[key2];
      if (val != null) return val;
    }

    if (key3 != null) {
      val = headers[key3];
      if (val != null) return val;
    }

    if (key4 != null) {
      val = headers[key4];
      if (val != null) return val;
    }

    if (key5 != null) {
      val = headers[key5];
      if (val != null) return val;
    }

    if (key6 != null) {
      val = headers[key6];
      if (val != null) return val;
    }

    return null;
  }

  /// Returns `true` if [patterns] matches [hostname].
  bool matchesHostname(Pattern pattern) {
    var hostname = this.hostname;
    if (pattern is RegExp) {
      return pattern.hasMatch(hostname);
    } else {
      return hostname == pattern;
    }
  }

  /// Cache of [hostname], parsed from the `Host` header by [_hostnameImpl]
  /// on first read (the headers don't change during the request).
  String? _hostname;

  String get hostname => _hostname ??= _hostnameImpl();

  String _hostnameImpl() {
    var host = getHeader('host');
    if (host == null) {
      return 'localhost';
    }

    var idx = host.lastIndexOf(':');
    if (idx >= 0) {
      host = host.substring(0, idx);
    }

    host = host.trim();

    if (host.isEmpty) {
      return 'localhost';
    }

    return host;
  }

  /// Cache of [port], parsed from the `Port`/`Host` headers by [_portImpl]
  /// on first read.
  int? _port;

  int get port => _port ??= _portImpl();

  int _portImpl() {
    var port = getHeader('port');
    if (port != null) {
      var p = int.tryParse(port.trim());
      if (p != null) return p;
    }

    var host = getHeader('host');
    if (host == null) {
      return 0;
    }

    var idx = host.lastIndexOf(':');
    if (idx > 0) {
      port = host.substring(idx + 1);
      var p = int.tryParse(port.trim());
      if (p != null) return p;
    }

    return 0;
  }

  String get hostnameAndPort => '$hostname:$port';

  /// Cache of [requesterAddress], resolved by [_requesterAddressImpl]
  /// (the given address, or the `X-Forwarded-For`/`Remote-Address`
  /// headers). A `null` result isn't cached (it's re-resolved on each read).
  String? _requesterAddressResolved;

  String? get requesterAddress =>
      _requesterAddressResolved ??= _requesterAddressImpl();

  String? _requesterAddressImpl() {
    if (_requesterAddress != null) return _requesterAddress;

    String? client;

    var proxy = getHeader('x-forwarded-for');
    if (proxy != null) {
      var idx = proxy.indexOf(',');
      client = idx > 0 ? proxy.substring(0, idx) : proxy;
    } else {
      client = getHeader('remote-address') ?? '';
    }

    client = client.trim();
    if (client.isNotEmpty) {
      return client;
    }

    return null;
  }

  /// Cache of [origin], resolved by [_originImpl] (the `Origin` header, or
  /// built from [scheme] and [hostnameAndPort]) on first read.
  String? _origin;

  String get origin => _origin ??= _originImpl();

  String _originImpl() {
    var origin = getHeader('origin');
    if (origin != null) {
      origin = origin.trim();
      if (origin.isNotEmpty) {
        return origin;
      }
    }

    var host = hostnameAndPort;
    if (host.endsWith(':0')) {
      host = host.substring(0, host.length - 2);
    }

    var scheme = this.scheme ?? 'http';

    origin = "$scheme://$host/";
    return origin;
  }

  final List<Transaction> _transactions = [];

  /// Returns the transactions associated with this request.
  List<Transaction> get transactions => UnmodifiableListView(_transactions);

  /// Associate a [Transaction] to this request.
  void addTransaction(Transaction t) {
    if (!_transactions.contains(t)) {
      _transactions.add(t);
    }
  }

  /// Disassociate a [Transaction] from this request.
  bool removeTransaction(Transaction t) => _transactions.remove(t);

  /// Disposes the internals of this [APIResponse].
  @override
  void dispose() {
    super.dispose();

    for (var t in _transactions) {
      t.dispose();
    }

    _transactions.clear();
  }

  /// The parts of a name that make it sensitive (case-insensitive): a
  /// header or parameter whose name contains one of them has its value
  /// masked ([isSensitiveName]). Matched as parts, not words: also
  /// `x-apitoken` or `sessionid`. A harmless match (e.g. `sec-websocket-key`)
  /// only hides a value from the logs.
  static const List<String> sensitiveNameParts = [
    'token',
    'secret',
    'password',
    'passwd',
    'key',
    'auth',
    'session',
    'signature',
    'credential',
  ];

  /// Exact names (lowercase) also sensitive ([isSensitiveName]): the
  /// credentials headers and the short secrets' names not matched by
  /// [sensitiveNameParts] (too short to match as parts). An app can add its
  /// own.
  static final Set<String> sensitiveNames = <String>{
    'cookie',
    'set-cookie',
    'pin',
    'cvv',
    'cvc',
  };

  /// If a header or parameter [name] is sensitive (its value never logged):
  /// it contains one of [sensitiveNameParts], is one of [sensitiveNames], or
  /// is a standard masked JSON field (`Json.standardJsonMaskField`, e.g.
  /// `pass`).
  static bool isSensitiveName(String name) {
    var nameLC = name.trim().toLowerCase();
    if (sensitiveNames.contains(nameLC)) return true;
    if (sensitiveNameParts.any(nameLC.contains)) return true;
    return Json.standardJsonMaskField(nameLC);
  }

  /// If the parameter [name] is sensitive (its value never logged): in the
  /// [routeHandler] ([APIRouteHandler.isSensitiveParameter], e.g.
  /// [APISensitive]), or [isSensitiveName] (also before the route is
  /// resolved).
  bool isSensitiveParameter(String name) {
    if (isSensitiveName(name)) return true;
    return _routeHandler?.isSensitiveParameter(name) ?? false;
  }

  /// The [parameters] in [toString]: only their names, or, with
  /// [withValues], their values with the sensitive ones
  /// ([isSensitiveParameter]) masked as `<sensitive>`.
  String _parametersToString({required bool withValues}) {
    if (!withValues) return '${parameters.keys.toList()}';

    var masked = parameters.map(
      (k, v) => MapEntry(k, isSensitiveParameter(k) ? '<sensitive>' : v),
    );
    return '$masked';
  }

  /// The [headers] in [toString], with the sensitive ones masked
  /// ([maskHeaders]).
  String _headersToString() => '${maskHeaders(headers)}';

  /// [headers] (of a request or response) for logs: the sensitive ones
  /// ([isSensitiveName]) masked (`Authorization: Bearer <masked>`,
  /// `Cookie: <masked: a, b>`, otherwise `<masked>`). Used by [toString],
  /// `APIResponse.toInfos` and the `APIServer`'s error logs.
  static Map<String, Object?> maskHeaders(Map<String, Object?> headers) =>
      headers.map(
        (k, v) => MapEntry(k, isSensitiveName(k) ? _maskHeaderValue(k, v) : v),
      );

  /// [uri] for logs: its query string with only its parameters' names (a
  /// query value may be a secret, e.g. `access_token`), e.g.
  /// `http://host/path?[a, b]`. Used by the `APIServer`'s logs of a request.
  static String uriToLogString(Uri uri) {
    if (!uri.hasQuery) return '$uri';
    var names = uri.queryParametersAll.keys.toList();
    return '${uri.replace(query: '')}?$names'.replaceFirst('??', '?');
  }

  /// A sensitive header's value masked, keeping what helps debugging
  /// without the secret:
  /// - `Authorization`: its scheme (`Bearer <masked>`).
  /// - `Cookie` / `Set-Cookie`: the cookies' names (`<masked: a, b>`).
  /// - Otherwise: `<masked>`.
  ///
  /// A multi-value header (a `List`) is masked per value.
  static Object _maskHeaderValue(String name, Object? value) {
    if (value is List) {
      return value.map((v) => _maskHeaderValue(name, v)).toList();
    }

    var nameLC = name.toLowerCase();
    var str = value?.toString() ?? '';

    if (nameLC == 'authorization' || nameLC == 'proxy-authorization') {
      var idx = str.indexOf(' ');
      return idx > 0 ? '${str.substring(0, idx)} <masked>' : '<masked>';
    }

    if (nameLC == 'cookie' || nameLC == 'set-cookie') {
      // `Set-Cookie`: only its first part is the cookie (then attributes).
      var cookies = nameLC == 'set-cookie'
          ? [str.split(';').first]
          : str.split(';');
      var names = cookies
          .map((c) => c.split('=').first.trim())
          .where((n) => n.isNotEmpty)
          .toList();
      return names.isEmpty ? '<masked>' : '<masked: ${names.join(', ')}>';
    }

    return '<masked>';
  }

  /// This request described for logs:
  /// - its [parameters]: only their names, unless [withParameterValues]
  ///   (e.g. in development): then their values, the sensitive ones
  ///   ([isSensitiveParameter], e.g. [APISensitive]) masked;
  /// - its [headers] ([withHeaders]): the sensitive ones ([isSensitiveName],
  ///   e.g. `Authorization`, `Cookie`) masked;
  /// - its payload ([withPayload]): only its length and MIME type.
  @override
  String toString({
    bool withHeaders = true,
    bool withPayload = true,
    bool withParameterValues = false,
  }) {
    var headersStr = withHeaders ? ', headers: ${_headersToString()}' : '';
    var payloadStr = withPayload && hasPayload
        ? ', payloadLength: $payloadLength, payloadMimeType: $payloadMimeType'
        : '';

    return 'APIRequest#$id{ method: ${method.name}, '
        'path: $path, '
        'parameters: ${_parametersToString(withValues: withParameterValues)}, '
        'requester: ${requesterAddress != null ? '$requesterAddress ' : ''}(${requesterSource.name}), '
        'scheme: $scheme, '
        'origin: $origin'
        '$headersStr$payloadStr'
        ' }';
  }
}

/// An [APIResponse] status.
enum APIResponseStatus {
  // ignore: constant_identifier_names
  OK,
  // ignore: constant_identifier_names
  NOT_FOUND,
  // ignore: constant_identifier_names
  NOT_MODIFIED,
  // ignore: constant_identifier_names
  UNAUTHORIZED,
  // ignore: constant_identifier_names
  REDIRECT,
  // ignore: constant_identifier_names
  BAD_REQUEST,
  // ignore: constant_identifier_names
  ERROR,

  /// The request conflicts with the current state of the resource (HTTP
  /// `409`): e.g. registering something that already exists.
  // ignore: constant_identifier_names
  CONFLICT,
}

/// Parses a [APIResponseStatus].
APIResponseStatus? parseAPIResponseStatus(Object o) {
  if (o is APIResponseStatus) return o;

  if (o is int) {
    switch (o) {
      case 200:
      case 201:
      case 202:
      case 204:
      case 205:
      case 206:
        return APIResponseStatus.OK;
      case 304:
        return APIResponseStatus.NOT_MODIFIED;
      case 400:
        return APIResponseStatus.BAD_REQUEST;
      case 401:
      case 402:
      case 403:
        return APIResponseStatus.UNAUTHORIZED;
      case 404:
      case 405:
      case 410:
        return APIResponseStatus.NOT_FOUND;
      case 409:
        return APIResponseStatus.CONFLICT;
      case 429:
      case 500:
      case 501:
      case 503:
        return APIResponseStatus.ERROR;
      default:
        return null;
    }
  }

  var s = o.toString().trim().toLowerCase();

  switch (s) {
    case 'ok':
      return APIResponseStatus.OK;
    case 'internalservererror':
    case 'internal server error':
    case 'internal_server_error':
    case 'error':
      return APIResponseStatus.ERROR;
    case 'notfound':
    case 'not found':
    case 'not_found':
      return APIResponseStatus.NOT_FOUND;
    case 'notmodified':
    case 'not modified':
    case 'not_modified':
      return APIResponseStatus.NOT_MODIFIED;
    case 'unauthorized':
      return APIResponseStatus.UNAUTHORIZED;
    case 'badrequest':
    case 'bad request':
    case 'bad_request':
      return APIResponseStatus.BAD_REQUEST;
    case 'conflict':
      return APIResponseStatus.CONFLICT;
    default:
      return null;
  }
}

/// A `Etag` of a file/payload identification.
/// See [WeakEtag] and [StrongEtag].
abstract class Etag {
  factory Etag.parse(String s) {
    if (s.isEmpty) return WeakEtag([]);

    s = s.trim();

    if (s.startsWith('W/')) {
      return WeakEtag.parse(s);
    } else {
      return StrongEtag.parse(s);
    }
  }

  Etag();

  String get tag;

  bool get isEmpty;

  bool equals(Object? other);

  @override
  String toString();
}

/// A strong [Etag], that fully identifies the file/payload bytes.
/// - Strong [Etag] requests can be cached (including range requests).
/// - See [WeakEtag].
class StrongEtag extends Etag {
  @override
  final String tag;

  @override
  bool get isEmpty => tag.isEmpty;

  StrongEtag(this.tag);

  factory StrongEtag.parse(String s) {
    if (s.isEmpty) return StrongEtag('');

    s = s.trim();

    if (s.startsWith('"') && s.endsWith('"')) {
      s = s.substring(1, s.length - 1);
    }

    if (s.isEmpty) return StrongEtag('');

    return StrongEtag(s);
  }

  factory StrongEtag.sha256(List<int> bytes) {
    if (bytes.isEmpty) return StrongEtag('');
    return StrongEtag(sha256.convert(bytes).toString());
  }

  factory StrongEtag.sha384(List<int> bytes) {
    if (bytes.isEmpty) return StrongEtag('');
    return StrongEtag(sha384.convert(bytes).toString());
  }

  factory StrongEtag.sha512(List<int> bytes) {
    if (bytes.isEmpty) return StrongEtag('');
    return StrongEtag(sha512.convert(bytes).toString());
  }

  @override
  bool equals(Object? other) {
    if (identical(this, other)) return true;

    if (other is StrongEtag) {
      return tag == other.tag;
    } else if (other is String) {
      return tag == StrongEtag.parse(other).tag;
    } else {
      return false;
    }
  }

  @override
  bool operator ==(Object other) => equals(other);

  @override
  int get hashCode => tag.hashCode;

  String? _str;

  @override
  String toString() => _str ??= '"$tag"';
}

/// A weak [Etag], that identifies the file/payload allowing tag collisions,
/// but easy to generate.
/// - Weak [Etag] requests can be cached, but prevents range requests caching.
/// - See [StrongEtag].
class WeakEtag extends Etag {
  final List<String> values;
  final String delimiter;

  WeakEtag(List<String> values, {this.delimiter = ','})
    : values = values.asUnmodifiableListView();

  factory WeakEtag.parse(String s, {String delimiter = ','}) {
    if (s.isEmpty) return WeakEtag([]);

    s = s.trim();

    if (s.startsWith('W/')) {
      s = s.substring(2);
    }

    if (s.startsWith('"') && s.endsWith('"')) {
      s = s.substring(1, s.length - 1);
    }

    if (s.isEmpty) return WeakEtag([]);

    var values = s.split(delimiter);

    return WeakEtag(values, delimiter: delimiter);
  }

  factory WeakEtag.adler32(List<int> bytes) {
    if (bytes.isEmpty) return WeakEtag([]);

    return WeakEtag(<String>[
      bytes.length.toString(),
      getAdler32Hex(bytes),
      _computeFragments(bytes),
    ]);
  }

  factory WeakEtag.crc32(List<int> bytes) {
    if (bytes.isEmpty) return WeakEtag([]);

    return WeakEtag(<String>[
      bytes.length.toString(),
      getCrc32Hex(bytes),
      _computeFragments(bytes),
    ]);
  }

  static String _computeFragments(List<int> bytes) {
    var length = bytes.length;

    switch (length) {
      case 0:
        {
          return '0';
        }
      case 1:
        {
          return bytes[0].toHex8();
        }
      case 2:
        {
          return bytes[0].toHex8() + bytes[1].toHex8();
        }
      case 3:
        {
          return bytes[0].toHex8() + bytes[1].toHex8() + bytes[2].toHex8();
        }
      default:
        {
          var center = length ~/ 2;
          return bytes[0].toHex8() +
              bytes[center - 1].toHex8() +
              bytes[center].toHex8() +
              bytes.last.toHex8();
        }
    }
  }

  @override
  bool get isEmpty => values.isEmpty;

  String? _tag;

  @override
  String get tag => _tag ??= values.join(delimiter);

  static final ListEquality<String> _valuesEquality = ListEquality<String>();

  @override
  bool equals(Object? other) {
    if (identical(this, other)) return true;

    if (other is WeakEtag) {
      return _valuesEquality.equals(values, other.values);
    } else if (other is String) {
      return _valuesEquality.equals(values, WeakEtag.parse(other).values);
    } else {
      return false;
    }
  }

  @override
  bool operator ==(Object other) => equals(other);

  @override
  int get hashCode => tag.hashCode;

  String? _str;

  @override
  String toString() => _str ??= 'W/"$tag"';
}

/// A [CacheControl] directive.
///
/// See:
/// - [CacheControl]
/// - [HTTP Header - Cache-Control](https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Cache-Control)
enum CacheControlDirective {
  private,
  public,
  noCache,
  noStore,
  noTransform,
  mustRevalidate,
  staleWhileRevalidate,
  staleIfError,
}

/// A cache control response.
///
/// See:
/// - [CacheControlDirective]
/// - [HTTP Header - Cache-Control](https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Cache-Control)
///
class CacheControl {
  static const CacheControl defaultCacheControl = CacheControl();

  final List<CacheControlDirective> directives;

  final Duration maxAge;
  final Duration staleAge;
  final Duration staleIfErrorAge;

  const CacheControl({
    this.directives = const <CacheControlDirective>[
      CacheControlDirective.private,
      CacheControlDirective.noTransform,
      CacheControlDirective.staleWhileRevalidate,
      CacheControlDirective.staleIfError,
    ],
    this.maxAge = const Duration(seconds: 10),
    this.staleAge = const Duration(minutes: 5),
    this.staleIfErrorAge = const Duration(minutes: 10),
  });

  bool hasDirective(CacheControlDirective directive) =>
      directives.contains(directive);

  static final ListEquality<Enum> _listEqualityEnum = ListEquality<Enum>();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CacheControl &&
          runtimeType == other.runtimeType &&
          _listEqualityEnum.equals(directives, other.directives) &&
          maxAge == other.maxAge;

  @override
  int get hashCode => _listEqualityEnum.hash(directives) ^ maxAge.hashCode;

  @override
  String toString() {
    List<String> values;

    if (hasDirective(CacheControlDirective.noCache)) {
      values = <String>[
        'no-cache',
        if (hasDirective(CacheControlDirective.noStore)) 'no-store',
        if (hasDirective(CacheControlDirective.noTransform)) 'no-transform',
        'max-age=0',
      ];
    } else {
      values = <String>[];

      if (hasDirective(CacheControlDirective.private)) {
        values.add('private');
      } else if (hasDirective(CacheControlDirective.public)) {
        values.add('public');
      }

      if (hasDirective(CacheControlDirective.noStore)) {
        values.add('no-store');
      }

      if (hasDirective(CacheControlDirective.noTransform)) {
        values.add('no-transform');
      }

      if (hasDirective(CacheControlDirective.mustRevalidate)) {
        values.add('must-revalidate');
      }

      var maxAgeSecs = maxAge.inSeconds;
      values.add('max-age=$maxAgeSecs');

      var staleAgeSecs = staleAge.inSeconds;
      if (staleAgeSecs < maxAgeSecs) {
        staleAgeSecs = maxAgeSecs;
      }

      var staleIfErrorAgeSecs = staleIfErrorAge.inSeconds;
      if (staleIfErrorAgeSecs < maxAgeSecs) {
        staleIfErrorAgeSecs = maxAgeSecs;
      }

      if (hasDirective(CacheControlDirective.staleWhileRevalidate)) {
        values.add('stale-while-revalidate=$staleAgeSecs');
      }

      if (hasDirective(CacheControlDirective.staleIfError)) {
        values.add('stale-if-error=$staleIfErrorAgeSecs');
      }
    }

    return values.join(', ');
  }
}

extension _IntExtension on int {
  String toHex8() => toRadixString(16).padLeft(2, '0');
}

/// Represents an API response.
class APIResponse<T> extends APIMetricSet with APIPayload {
  static final TypeInfo typeInfo = TypeInfo.from(APIResponse);

  /// The response status.
  final APIResponseStatus status;

  /// The response headers.
  final Map<String, dynamic> headers;

  /// The response payload/body/
  @override
  final T? payload;

  /// Returns [payload] cast to [E].
  E payloadAs<E>() {
    final payload = this.payload;
    if (payload is! E) {
      throw StateError("Can't cast `payload` to `$E`! payload: $payload");
    }
    return payload;
  }

  MimeType? _payloadMimeType;

  /// The payload/body MIME Type.
  @override
  MimeType? get payloadMimeType => _payloadMimeType;

  set payloadMimeType(Object? value) {
    _payloadMimeType = APIPayload.resolveMimeType(value);
  }

  /// The payload usual file name extension.
  @override
  String? payloadFileExtension;

  bool _requiresAuthentication = false;

  /// The [Etag] of the [payload].
  Etag? payloadETag;

  /// The response [CacheControl].
  CacheControl? cacheControl;

  /// The `Keep-Alive` timeout. Default: `10s`
  Duration keepAliveTimeout;

  /// The `Keep-Alive` maximum number of requests. Default: `1000`
  int keepAliveMaxRequests;

  /// If `true` this response should require `Authentication`.
  /// See [authenticationType] and [authenticationRealm].
  bool get requiresAuthentication => _requiresAuthentication;

  String? _authenticationType;

  /// The type of the required `Authentication`.
  String? get authenticationType => _authenticationType;

  String? _authenticationRealm;

  /// The real of the required `Authentication`.
  String? get authenticationRealm => _authenticationRealm;

  /// The response error.
  final dynamic error;

  final StackTrace? stackTrace;

  APIRequest? _apiRequest;

  /// Returns the [APIRequest] of this response.
  /// - Defined only at the end of an [APIRoot.call].
  APIRequest? get apiRequest => _apiRequest;

  Zone? _payloadZone;

  /// The [Zone] where a [Future] [payload] was created: the error [Zone] of
  /// the [APIRoot.call]. An error of that [Future] is only delivered to the
  /// listeners registered inside it (errors don't cross error [Zone]s), so
  /// listen to it with [runInPayloadZone].
  /// - Defined only at the end of an [APIRoot.call], for a [Future] [payload].
  Zone? get payloadZone => _payloadZone;

  /// Runs [f] in the [payloadZone] (or the current [Zone] if not defined).
  /// Use it to listen to a [Future] [payload], so its error is received.
  R runInPayloadZone<R>(R Function() f) {
    final zone = _payloadZone;
    return zone != null ? zone.run(f) : f();
  }

  /// Constructs an [APIResponse].
  ///
  /// - [payloadDynamic] is only used if [payload] is `null` and [T] accepts the [payloadDynamic] value.
  APIResponse(
    this.status, {
    Map<String, dynamic>? headers,
    T? payload,
    Object? payloadDynamic,
    Object? payloadMimeType,
    this.payloadETag,
    this.cacheControl,
    this.payloadFileExtension,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    this.error,
    this.stackTrace,
    super.metrics,
  }) : headers = headers ?? <String, dynamic>{},
       payload = _resolvePayload(payload, payloadDynamic),
       _payloadMimeType = APIPayload.resolveMimeType(payloadMimeType),
       keepAliveTimeout = keepAliveTimeout ?? const Duration(seconds: 10),
       keepAliveMaxRequests = keepAliveMaxRequests ?? 1000;

  static T? _resolvePayload<T>(T? payload, Object? payloadDynamic) {
    if (payload != null) return payload;

    if (payloadDynamic is T) {
      return payloadDynamic;
    } else {
      return null;
    }
  }

  /// Copy this response casting the [payload] to [E].
  APIResponse<E> cast<E>({E? payload, Object? error}) {
    return APIResponse<E>(
        status,
        payload: payload ?? (this.payload as E?),
        payloadMimeType: payloadMimeType,
        payloadFileExtension: payloadFileExtension,
        payloadETag: payloadETag,
        cacheControl: cacheControl,
        headers: headers,
        keepAliveTimeout: keepAliveTimeout,
        keepAliveMaxRequests: keepAliveMaxRequests,
        error: error ?? this.error,
        stackTrace: stackTrace,
        metrics: _metrics,
      )
      .._requiresAuthentication = _requiresAuthentication
      .._authenticationType = _authenticationType
      .._authenticationRealm = _authenticationRealm
      .._copyStartedMetrics(this);
  }

  /// Copy this response.
  APIResponse<T> copy({
    APIResponseStatus? status,
    T? payload,
    Object? payloadDynamic,
    bool nullPayload = false,
    Etag? payloadETag,
    String? payloadFileExtension,
    CacheControl? cacheControl,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Object? error,
    StackTrace? stackTrace,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
        status ?? this.status,
        payload: nullPayload
            ? null
            : (payload ?? (payloadDynamic == null ? this.payload : null)),
        payloadDynamic: nullPayload ? null : payloadDynamic,
        payloadMimeType: mimeType ?? payloadMimeType,
        payloadFileExtension: payloadFileExtension,
        payloadETag: payloadETag ?? this.payloadETag,
        cacheControl: cacheControl ?? this.cacheControl,
        headers: headers ?? this.headers,
        keepAliveTimeout: keepAliveTimeout ?? this.keepAliveTimeout,
        keepAliveMaxRequests: keepAliveMaxRequests ?? this.keepAliveMaxRequests,
        error: error,
        stackTrace: stackTrace,
        metrics: metrics ?? _metrics,
      )
      .._requiresAuthentication = _requiresAuthentication
      .._authenticationType = _authenticationType
      .._authenticationRealm = _authenticationRealm
      .._copyStartedMetrics(this);
  }

  /// Creates a response of status `OK`.
  factory APIResponse.ok(
    T? payload, {
    Object? payloadDynamic,
    Etag? payloadETag,
    CacheControl? cacheControl,
    Map<String, dynamic>? headers,
    Object? mimeType,
    String? fileExtension,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.OK,
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadDynamic: payloadDynamic,
      payloadMimeType: mimeType,
      payloadFileExtension: fileExtension,
      payloadETag: payloadETag,
      cacheControl: cacheControl,
      keepAliveTimeout: keepAliveTimeout,
      keepAliveMaxRequests: keepAliveMaxRequests,
      metrics: metrics,
    );
  }

  /// Transform this response to an `OK` response.
  APIResponse<T> asOk({
    T? payload,
    Object? payloadDynamic,
    Map<String, dynamic>? headers,
    Object? mimeType,
    String? fileExtension,
    Etag? eTag,
    CacheControl? cacheControl,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.ok(
      payload ?? (payloadDynamic == null ? this.payload : null),
      payloadDynamic: payloadDynamic,
      headers: headers ?? this.headers,
      mimeType: mimeType ?? payloadMimeType,
      fileExtension: fileExtension ?? payloadFileExtension,
      payloadETag: eTag ?? payloadETag,
      cacheControl: cacheControl ?? this.cacheControl,
      keepAliveTimeout: keepAliveTimeout ?? this.keepAliveTimeout,
      keepAliveMaxRequests: keepAliveMaxRequests ?? this.keepAliveMaxRequests,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  /// Creates a response of status `NOT_FOUND`.
  factory APIResponse.notFound({
    Map<String, dynamic>? headers,
    T? payload,
    Object? payloadDynamic,
    Object? mimeType,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.NOT_FOUND,
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadDynamic: payloadDynamic,
      payloadMimeType: mimeType,
      keepAliveTimeout: keepAliveTimeout,
      keepAliveMaxRequests: keepAliveMaxRequests,
      metrics: metrics,
    );
  }

  /// Transform this response to a `NOT_FOUND` response.
  APIResponse<T> asNotFound({
    T? payload,
    Object? payloadDynamic,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.notFound(
      payload: payload ?? (payloadDynamic == null ? this.payload : null),
      payloadDynamic: payloadDynamic,
      headers: headers ?? this.headers,
      mimeType: mimeType ?? payloadMimeType,
      keepAliveTimeout: keepAliveTimeout ?? this.keepAliveTimeout,
      keepAliveMaxRequests: keepAliveMaxRequests ?? this.keepAliveMaxRequests,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  /// Creates a response of status `NOT_FOUND`.
  factory APIResponse.notModified({
    Map<String, dynamic>? headers,
    T? payload,
    Object? payloadDynamic,
    Object? mimeType,
    Etag? eTag,
    CacheControl? cacheControl,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.NOT_MODIFIED,
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadDynamic: payloadDynamic,
      payloadMimeType: mimeType,
      payloadETag: eTag,
      cacheControl: cacheControl,
      keepAliveTimeout: keepAliveTimeout,
      keepAliveMaxRequests: keepAliveMaxRequests,
      metrics: metrics,
    );
  }

  /// Transform this response to a `NOT_MODIFIED` response.
  APIResponse<T> asNotModified({
    T? payload,
    Object? payloadDynamic,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Etag? eTag,
    CacheControl? cacheControl,
    Duration? keepAliveTimeout,
    int? keepAliveMaxRequests,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.notModified(
      payload: payload ?? (payloadDynamic == null ? this.payload : null),
      payloadDynamic: payloadDynamic,
      headers: headers ?? this.headers,
      mimeType: mimeType ?? payloadMimeType,
      eTag: eTag ?? payloadETag,
      cacheControl: cacheControl ?? this.cacheControl,
      keepAliveTimeout: keepAliveTimeout ?? this.keepAliveTimeout,
      keepAliveMaxRequests: keepAliveMaxRequests ?? this.keepAliveMaxRequests,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  /// Creates a response of status `UNAUTHORIZED`.
  factory APIResponse.unauthorized({
    Map<String, dynamic>? headers,
    T? payload,
    Object? payloadDynamic,
    Object? mimeType,
    Object? error,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.UNAUTHORIZED,
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadDynamic: payloadDynamic,
      payloadMimeType: mimeType,
      error: error,
      metrics: metrics,
    );
  }

  /// Transform this response to an `UNAUTHORIZED` response.
  APIResponse<T> asUnauthorized({
    T? payload,
    Object? payloadDynamic,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.unauthorized(
      payload: payload ?? (payloadDynamic == null ? this.payload : null),
      payloadDynamic: payloadDynamic,
      headers: headers ?? this.headers,
      mimeType: mimeType ?? payloadMimeType,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  @Deprecated("Use `redirect`")
  factory APIResponse.redirecy(
    Uri location, {
    Map<String, dynamic>? headers,
    Object? mimeType,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.redirect(
      location,
      headers: headers,
      mimeType: mimeType,
      metrics: metrics,
    );
  }

  /// Creates a response of status `REDIRECT`.
  factory APIResponse.redirect(
    Uri location, {
    Map<String, dynamic>? headers,
    Object? mimeType,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.REDIRECT,
      headers: headers ?? <String, dynamic>{},
      payloadDynamic: location,
      payloadMimeType: mimeType,
      metrics: metrics,
    );
  }

  @Deprecated("Use `asRedirect`")
  APIResponse<T> asRedirecy({
    Uri? location,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Map<String, APIMetric>? metrics,
  }) {
    return asRedirect(
      location: location,
      headers: headers,
      mimeType: mimeType,
      metrics: metrics,
    );
  }

  /// Transform this response to an `REDIRECT` response.
  APIResponse<T> asRedirect({
    Uri? location,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.redirect(
      location ?? Uri.parse('$payload'.trim()),
      headers: headers ?? this.headers,
      mimeType: mimeType ?? payloadMimeType,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  /// Creates a response of status `BAD_REQUEST`.
  factory APIResponse.badRequest({
    Map<String, dynamic>? headers,
    T? payload,
    Object? payloadDynamic,
    Object? mimeType,
    Object? error,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.BAD_REQUEST,
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadDynamic: payloadDynamic,
      payloadMimeType: mimeType,
      error: error,
      metrics: metrics,
    );
  }

  /// Transform this response to an `BAD_REQUEST` response.
  APIResponse<T> asBadRequest({
    T? payload,
    Object? payloadDynamic,
    Map<String, dynamic>? headers,
    Object? mimeType,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.badRequest(
      payload: payload ?? (payloadDynamic == null ? this.payload : null),
      payloadDynamic: payloadDynamic,
      headers: headers ?? this.headers,
      mimeType: mimeType ?? payloadMimeType,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  /// Creates a response of status `CONFLICT` (HTTP `409`): the request
  /// conflicts with the resource's current state (e.g. it already exists).
  factory APIResponse.conflict({
    Map<String, dynamic>? headers,
    T? payload,
    Object? payloadDynamic,
    Object? mimeType,
    Object? error,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.CONFLICT,
      headers: headers ?? <String, dynamic>{},
      payload: payload,
      payloadDynamic: payloadDynamic,
      payloadMimeType: mimeType,
      error: error,
      metrics: metrics,
    );
  }

  /// Creates an error response.
  factory APIResponse.error({
    Map<String, dynamic>? headers,
    dynamic error,
    StackTrace? stackTrace,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse(
      APIResponseStatus.ERROR,
      headers: headers ?? <String, dynamic>{},
      error: error,
      stackTrace: stackTrace,
      metrics: metrics,
    );
  }

  /// Transform this response to an `ERROR` response.
  APIResponse<T> asError({
    Map<String, dynamic>? headers,
    dynamic error,
    StackTrace? stackTrace,
    Map<String, APIMetric>? metrics,
  }) {
    return APIResponse.error(
      headers: headers ?? this.headers,
      error: error ?? this.error,
      stackTrace: stackTrace ?? this.stackTrace,
      metrics: metrics ?? _metrics,
    ).._copyStartedMetrics(this);
  }

  /// Creates a response based into [o] value.
  factory APIResponse.from(dynamic o) {
    if (o == null) {
      return APIResponse.notFound();
    } else if (o is APIResponse) {
      if (o is APIResponse<T>) {
        return o;
      } else {
        return o.cast<T>();
      }
    } else if (o is Error) {
      return APIResponse.error(error: o, stackTrace: o.stackTrace);
    } else if (o is Exception) {
      return APIResponse.error(error: o);
    } else {
      return APIResponse.ok(o);
    }
  }

  /// Defines that this response requires authentication.
  ///
  /// Depending of the serve implementation (usually HTTP),
  /// it will send to the client the request for authentication
  /// (in HTTP is the headers `WWW-Authenticate`).
  APIResponse<T> requireAuthentication({
    bool require = true,
    String type = 'Basic',
    String realm = 'API',
  }) {
    _requiresAuthentication = require;
    _authenticationType = type;
    _authenticationRealm = realm;
    return this;
  }

  /// Returns `true` if [status] is a [APIResponseStatus.OK] or a [APIResponseStatus.NOT_FOUND].
  bool get isValid =>
      status == APIResponseStatus.OK || status == APIResponseStatus.NOT_FOUND;

  /// Alias to ![isValid].
  bool get isNotValid => !isValid;

  /// Returns `true` if [status] is a [APIResponseStatus.OK].
  bool get isOK => status == APIResponseStatus.OK;

  /// Alias to ![isNotOK].
  bool get isNotOK => !isOK;

  /// Returns `true` if [status] is a [APIResponseStatus.NOT_FOUND].
  bool get isNotFound => status == APIResponseStatus.NOT_FOUND;

  /// Returns `true` if [status] is a [APIResponseStatus.NOT_MODIFIED].
  bool get isNotModified => status == APIResponseStatus.NOT_MODIFIED;

  /// Returns `true` if [status] is a [APIResponseStatus.UNAUTHORIZED].
  bool get isUnauthorized => status == APIResponseStatus.UNAUTHORIZED;

  /// Returns `true` if [status] is a [APIResponseStatus.ERROR].
  bool get isError => status == APIResponseStatus.ERROR;

  /// Returns `true` if [status] is a [APIResponseStatus.BAD_REQUEST].
  bool get isBadRequest => status == APIResponseStatus.BAD_REQUEST;

  /// Returns `true` if [status] is a [APIResponseStatus.CONFLICT].
  bool get isConflict => status == APIResponseStatus.CONFLICT;

  String? getHeader(String headerKey, {String? def}) {
    var val = headers[headerKey];
    if (val != null) return val;

    headerKey = headerKey.trim().toLowerCase();

    val = headers[headerKey];
    if (val != null) return val;

    for (var k in headers.keys) {
      var kLC = k.toLowerCase();

      if (kLC == headerKey) {
        return headers[k];
      }
    }

    return def;
  }

  static final String headerXAccessToken = "X-Access-Token";
  static final String headerXAccessTokenExpiration =
      "X-Access-Token-Expiration";

  /// The header with the continuation token of a route with more work to do
  /// (another page, a cursor...). See [continuation].
  static final String headerXContinuation = "X-Continuation";

  static final String exposeHeaders =
      "Content-Length, Content-Type, Last-Modified, $headerXAccessToken, $headerXAccessTokenExpiration, $headerXContinuation";

  /// The continuation token of this response ([headerXContinuation]): the
  /// route has more work to do, and should be called again with it (as the
  /// `continuation` parameter). `null` when done.
  ///
  /// Followed by the `APICronScheduler` calls of an `APICronJob`.
  String? get continuation {
    var token = getHeader(headerXContinuation)?.trim();
    return token == null || token.isEmpty ? null : token;
  }

  set continuation(String? token) {
    var headerLC = headerXContinuation.toLowerCase();
    headers.removeWhere((k, _) => k.toLowerCase() == headerLC);
    token = token?.trim();
    if (token != null && token.isNotEmpty) {
      headers[headerXContinuation] = token;
    }
  }

  /// Returns `true` if this response has `CORS` (Cross-origin Resource Sharing) headers set.
  bool get hasCORS =>
      getHeader('Access-Control-Allow-Origin') != null ||
      getHeader('Access-Control-Allow-Methods') != null;

  /// Sets the `CORS` (Cross-origin Resource Sharing) headers of this response.
  void setCORS(
    APIRequest request, {
    bool allowCredentials = true,
    List<String>? allowMethods,
    List<String>? allowHeaders,
    List<String>? exposeHeaders,
  }) {
    var origin = request.origin;

    var localhost = false;

    if (origin.isEmpty) {
      headers["Access-Control-Allow-Origin"] = "*";
    } else {
      headers["Access-Control-Allow-Origin"] = origin;

      if (origin.contains("://localhost:") ||
          origin.contains("://127.0.0.1:") ||
          origin.contains("://::1")) {
        localhost = true;
      }
    }

    headers["Access-Control-Allow-Methods"] =
        allowMethods?.join(',') ?? 'GET,HEAD,PUT,POST,PATCH,DELETE,OPTIONS';

    headers["Access-Control-Allow-Credentials"] = allowCredentials
        ? 'true'
        : 'false';

    if (localhost) {
      headers["Access-Control-Allow-Headers"] =
          allowHeaders?.join(', ') ??
          'Content-Type, Access-Control-Allow-Headers, Authorization, x-ijt';
    } else {
      headers["Access-Control-Allow-Headers"] =
          allowHeaders?.join(', ') ??
          'Content-Type, Access-Control-Allow-Headers, Authorization';
    }

    headers["Access-Control-Expose-Headers"] =
        exposeHeaders?.join(', ') ?? APIResponse.exposeHeaders;
  }

  /// Response infos (its sensitive headers masked, e.g. `Set-Cookie`:
  /// [APIRequest.maskHeaders]).
  String toInfos() {
    return 'APIResponse{'
        ' status: $status, headers: ${APIRequest.maskHeaders(headers)}'
        '${hasPayload ? ', payloadLength: $payloadLength' : ''}'
        '${payloadMimeType != null ? ', payloadMimeType: $payloadMimeType' : ''}'
        '${error != null ? ', error: $error' : ''}'
        ' }';
  }

  /// Returns the [payload] or the [status] as [String].
  @override
  String toString() {
    if (payload != null) {
      return payload.toString();
    } else if (error != null) {
      return error.toString();
    } else {
      return status.toString();
    }
  }

  @override
  void dispose() {
    super.dispose();

    _apiRequest?.dispose();
    _apiRequest = null;
  }
}
