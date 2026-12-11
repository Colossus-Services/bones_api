import 'package:async_extension/async_extension.dart';
import 'package:bones_api/bones_api.dart';
import 'package:bones_api/src/bones_api_entity_db_object.dart';
import 'package:collection/collection.dart';
import 'package:logging/logging.dart' as logging;
import 'package:meta/meta.dart';
import 'package:statistics/statistics.dart' hide IterableIntExtension;

import 'bones_api_mixin.dart';

final _log = logging.Logger('DBAdapter');

typedef PasswordProvider = FutureOr<String> Function(String user);

class DBDialect {
  final String name;

  const DBDialect(this.name);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is DBDialect && name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() {
    return '$runtimeTypeNameUnsafe{name: $name}';
  }
}

/// The [DBAdapterCapability.connectivity].
enum DBAdapterCapabilityConnectivity {
  none,
  unsecure,
  secure,
  secureAndUnsecure,
}

/// [DBAdapter] capabilities.
class DBAdapterCapability implements WithRuntimeTypeNameSafe {
  /// The dialect of the DB.
  final DBDialect dialect;

  /// `true` if the DB supports transactions.
  final bool transactions;

  /// `true` if the DB supports abortion of transactions.
  final bool transactionAbort;

  /// `true` if the DB fully supports [transactions] and [transactionAbort].
  bool get fullTransaction => transactions && transactionAbort;

  /// `true` if the DB supports constraints.
  final bool constraintSupport;

  /// `true` if the [DBAdapter] supports execution in multiple [Isolate]s.
  /// - If an adapter tries to initialize inside an auxiliary [Isolate] ([DBAdapter.auxiliaryMode]), it will fail.
  final bool multiIsolateSupport;

  /// The supported connection types.
  final DBAdapterCapabilityConnectivity connectivity;

  const DBAdapterCapability({
    required this.dialect,
    required this.transactions,
    required this.transactionAbort,
    required this.constraintSupport,
    required this.multiIsolateSupport,
    required this.connectivity,
  });

  String get info =>
      'transactions: $transactions, '
      'transactionAbort: $transactionAbort, '
      'constraintSupport: $constraintSupport, '
      'multiIsolateSupport: $multiIsolateSupport, '
      'connectivity: ${connectivity.name}';

  @override
  String get runtimeTypeNameSafe => 'DBAdapterCapability';

  @override
  String toString() => 'DBAdapterCapability[${dialect.name}]{$info}@$dialect';
}

typedef DBAdapterInstantiator<C extends Object, A extends DBAdapter<C>> =
    FutureOr<A?> Function(
      Map<String, dynamic> config, {
      int? minConnections,
      int? maxConnections,
      EntityRepositoryProvider? parentRepositoryProvider,
      String? workingPath,
    });

typedef PreFinishDBOperation<T, R> = FutureOr<R> Function(T result);

/// The [DBAdapter.connectivity] type.
enum DBAdapterConnectivity {
  any,
  secure,
  insecure,
  secureAndInsecure;

  bool get allowSecure =>
      this == any || this == secure || this == secureAndInsecure;

  bool get allowInsecure =>
      this == any || this == insecure || this == secureAndInsecure;
}

/// Base class for DB adapters.
///
/// A [DBAdapter] implementation is responsible to connect to the database and
/// perform operations.
///
/// All [DBAdapter]s comes with a built-in connection pool.
abstract class DBAdapter<C extends Object> extends SchemeProvider
    with Initializable, Pool<C>, Closable
    implements EntityRepositoryProvider {
  static bool _boot = false;

  static void boot() {
    if (_boot) return;
    _boot = true;

    DBRelationalAdapter.boot();
    DBObjectAdapter.boot();
  }

  static final DBAdapterRegister<Object, DBAdapter<Object>> adapterRegister =
      DBAdapterRegister();

  static List<String> get registeredAdaptersNames =>
      adapterRegister.registeredAdaptersNames;

  static List<Type> get registeredAdaptersTypes =>
      adapterRegister.registeredAdaptersTypes;

  static void registerAdapter<C extends Object, A extends DBAdapter<C>>(
    List<String> names,
    Type type,
    DBAdapterInstantiator<C, A> adapterInstantiator,
  ) => adapterRegister.registerAdapter(names, type, adapterInstantiator);

  static DBAdapterInstantiator<C, A>?
  getAdapterInstantiator<C extends Object, A extends DBAdapter<C>>({
    String? name,
    Type? type,
  }) => adapterRegister.getAdapterInstantiator<C, A>(name: name, type: type);

  static List<MapEntry<DBAdapterInstantiator<C, A>, Map<String, dynamic>>>
  getAdapterInstantiatorsFromConfig<C extends Object, A extends DBAdapter<C>>(
    Map<String, dynamic> config,
  ) => adapterRegister.getAdapterInstantiatorsFromConfig<C, A>(config);

  static final WeakList<DBAdapter> _instances = WeakList<DBAdapter>();

  static List<DBAdapter> get instances => _instances.toList();

  static bool _auxiliaryMode = false;

  /// Returns `true` if auxiliary mode is enabled.
  ///
  /// This mode is activated when an auxiliary isolate is spawned. In this state,
  /// the DBAdapters within this `Isolate` exclusively function as auxiliary adapters.
  /// Operations, such as table creation and "populate" ([populateImpl]),
  /// are exclusively managed by the adapters in the main isolate.
  ///
  /// See `APIServerWorker`.
  static bool get auxiliaryMode => _auxiliaryMode;

  static bool enableAuxiliaryMode() {
    if (_auxiliaryMode) {
      return true;
    }

    _auxiliaryMode = true;
    _log.info("Enabled `DBAdapter` auxiliary mode.");

    return true;
  }

  /// The name of the adapter.
  final String name;

  /// The minimum number of connections in the pool of this adapter.
  final int minConnections;

  /// The maximum number of connections in the pool of this adapter.
  final int maxConnections;

  /// The [DBAdapter] capability.
  final DBAdapterCapability capability;

  /// The DB dialect of this adapter.
  DBDialect get dialect => capability.dialect;

  /// The DB dialect name of this adapter.
  String get dialectName => capability.dialect.name;

  /// The type of connectivity.
  final DBAdapterConnectivity connectivity;

  final EntityRepositoryProvider? parentRepositoryProvider;

  static int _instanceIDCount = 0;

  @override
  final int instanceID = ++_instanceIDCount;

  DBAdapter(
    this.name,
    this.minConnections,
    this.maxConnections,
    this.capability, {
    this.parentRepositoryProvider,
    this.connectivity = DBAdapterConnectivity.any,
    this._populateSource,
    this._populateSourceVariables,
    this._workingPath,
  }) {
    boot();

    _instances.add(this);

    parentRepositoryProvider?.notifyKnownEntityRepositoryProvider(this);
  }

  static FutureOr<A> fromConfig<C extends Object, A extends DBAdapter<C>>(
    Map<String, dynamic> config, {
    int minConnections = 1,
    int maxConnections = 3,
    EntityRepositoryProvider? parentRepositoryProvider,
    String? workingPath,
  }) {
    boot();

    var instantiators = getAdapterInstantiatorsFromConfig(config);

    if (instantiators.isEmpty) {
      throw StateError(
        "Can't find `$A` instantiator for `config` keys: ${config.keys.toList()}",
      );
    }

    return instantiateAdaptor<Object, DBAdapter<Object>>(
      instantiators,
      config,
      minConnections: minConnections,
      maxConnections: maxConnections,
      parentRepositoryProvider: parentRepositoryProvider,
      workingPath: workingPath,
    ).resolveMapped((adapter) => adapter as A);
  }

  static FutureOr<A>
  instantiateAdaptor<C extends Object, A extends DBAdapter<C>>(
    List<MapEntry<DBAdapterInstantiator<C, A>, Map<String, dynamic>>>
    instantiators,
    Map<String, dynamic> config, {
    int minConnections = 1,
    int maxConnections = 3,
    EntityRepositoryProvider? parentRepositoryProvider,
    String? workingPath,
  }) {
    if (instantiators.isEmpty) {
      throw StateError(
        "No `$A` instantiator for `config` keys: ${config.keys.toList()}",
      );
    }

    // A `DBAdapterInstantiator` returns a `FutureOr<A?>`: an `async` one, a
    // `Future<A?>` (a `Future<A>` is also a `Future<A?>`).
    var asyncInstantiators = <Future<A?>>[];

    for (var e in instantiators) {
      var f = e.key;
      var conf = e.value;

      var ret = f(
        conf,
        minConnections: minConnections,
        maxConnections: maxConnections,
        parentRepositoryProvider: parentRepositoryProvider,
        workingPath: workingPath,
      );

      if (ret == null) {
        continue;
      } else if (ret is A) {
        return ret;
      } else if (ret is Future<A?>) {
        asyncInstantiators.add(ret);
      }
    }

    List<DBAdapterInstantiator> functions() =>
        instantiators.map((e) => e.key).toList();

    if (asyncInstantiators.isNotEmpty) {
      return Future.wait(asyncInstantiators).then((l) {
        // The first instantiated (an async instantiator can return `null`):
        var adapter = l.nonNulls.firstOrNull;
        if (adapter != null) {
          return adapter;
        }

        var fs = functions();

        throw StateError(
          "Can't async instantiate an `$A` for `config`: $config\nInstantiators:\n-- ${fs.join('\n-- ')}",
        );
      });
    }

    var fs = functions();

    throw StateError(
      "Can't instantiate an `$A` for `config`: $config\nInstantiators:\n-- ${fs.join('\n-- ')}",
    );
  }

  @override
  FutureOr<InitializationResult> initialize() {
    if (auxiliaryMode && !capability.multiIsolateSupport) {
      _log.severe(
        "Can't initialize adapter in `DBAdapter.auxiliaryMode`: $this",
      );
      return InitializationResult.error(this);
    }

    return checkDB().resolveMapped((dbOK) {
      if (!dbOK) {
        throw StateError("Can't initialize `DBAdapter`: Table check failed!");
      }

      if (auxiliaryMode) {
        _disposePopulateData();
        return _initializationResultOK(withEntityRepositories: false);
      }

      return populateImpl();
    });
  }

  final StreamController<DBAdapter<C>> _onCloseController = StreamController();

  /// On [close] events.
  late final Stream<DBAdapter<C>> onClose = _onCloseController.stream;

  @override
  bool close() {
    // ignore: discarded_futures
    if (!(super.close() as bool)) return false;

    // ignore: discarded_futures
    clearPool();

    // Its repositories are no longer found through it (also by the caches
    // of other adapters: `isEncryptedField`).
    EntityRepositoryProvider.notifyRegistryChanged();

    _onCloseController.add(this);

    return true;
  }

  Map<String, dynamic> information({bool extended = false, String? table}) =>
      <String, dynamic>{};

  final String? _workingPath;

  FutureOr<bool> checkDB() => true;

  Object? _populateSource;
  Object? _populateSourceVariables;

  FutureOr<InitializationResult> populateImpl() =>
      _populateSourceImpl(_populateSource, _populateSourceVariables);

  FutureOr<InitializationResult> _populateSourceImpl(
    Object? populateSource,
    Object? populateSourceVariables,
  ) {
    _disposePopulateData();

    if (populateSource == null) {
      return _initializationResultOK(withEntityRepositories: false);
    }

    return populateFromSource(
      populateSource,
      workingPath: _workingPath,
      resolutionRules: EntityResolutionRules(allowReadFile: true),
      variables: populateSourceVariables,
    ).resolveMapped(
      (val) => _initializationResultOK(withEntityRepositories: true),
    );
  }

  void _disposePopulateData() {
    _populateSource = null;
    _populateSourceVariables = null;
  }

  InitializationResult _initializationResultOK({
    required bool withEntityRepositories,
  }) => InitializationResult.ok(
    this,
    dependencies: [
      ?parentRepositoryProvider,
      if (withEntityRepositories) ...entityRepositories,
    ],
  );

  @override
  FutureOr<O?> getEntityByID<O>(
    dynamic id, {
    Type? type,
    bool sync = false,
    EntityResolutionRules? resolutionRules,
  }) {
    if (id == null || type == null) return null;

    var entityRepository = getEntityRepositoryByType(type);
    if (entityRepository != null) {
      if (sync) return null;
      return entityRepository
          .selectByID(id, resolutionRules: resolutionRules)
          .resolveMapped((o) => o as O?);
    }

    var enumReflection = ReflectionFactory().getRegisterEnumReflection(type);
    if (enumReflection != null) {
      return null;
    }

    _log.warning(
      "Can't get entity by ID($id). Can't find `EntityRepository` for type: $type @ $this",
    );

    return null;
  }

  @override
  Map<EntityRepository, Object> get registeredEntityRepositoriesInformation =>
      _entityRepositories.values
          .map((e) => MapEntry(e, e.information(extended: true)))
          .toMapFromEntries();

  @Deprecated("Renamed to `getEntityRepositoriesTables` (typo)")
  FutureOr<Map<EntityRepository, String>> getEntityRepositoresTables() =>
      getEntityRepositoriesTables();

  /// The table of each registered [EntityRepository].
  FutureOr<Map<EntityRepository, String>> getEntityRepositoriesTables() =>
      entityRepositories
          .map(
            (r) => MapEntry<EntityRepository, String>(
              r,
              getTableForEntityRepository(r),
            ),
          )
          .toMapFromEntries();

  @override
  String? getTableForType(TypeInfo type) {
    if (type.hasArguments) {
      if (type.isEntityReferenceBaseType) {
        type = type.arguments0!;
      } else if (type.isMap) {
        type = type.arguments[1];
      } else if (type.isIterable || type.isList || type.isSet) {
        type = type.arguments0!;
      }
    }

    var entityType = type.type;

    var entityRepository = getEntityRepositoryByType(entityType);

    if (entityRepository != null) {
      return getTableForEntityRepository(entityRepository);
    } else {
      return null;
    }
  }

  EntityRepository? _getAdapterEntityRepository({
    String? entityName,
    String? tableName,
    Type? entityType,
  }) {
    EntityRepository? entityRepository;

    if (entityName != null) {
      entityRepository = getEntityRepository(name: entityName);
    }

    if (entityRepository == null &&
        tableName != null &&
        tableName != entityName) {
      entityRepository = getEntityRepository(tableName: tableName);
    }

    if (entityRepository == null && entityType != null) {
      entityRepository = getEntityRepositoryByType(entityType);
    }

    return entityRepository;
  }

  @override
  FutureOr<TypeInfo?> getFieldType(
    String field, {
    String? entityName,
    String? tableName,
    Type? entityType,
  }) {
    var entityRepository = _getAdapterEntityRepository(
      entityName: entityName,
      tableName: tableName,
      entityType: entityType,
    );

    if (entityRepository != null) {
      var type = entityRepository.entityHandler.getFieldType(
        null,
        field,
        resolveFiledName: true,
      );
      return type;
    }

    return null;
  }

  @override
  Object? getEntityID(
    Object entity, {
    String? entityName,
    String? tableName,
    Type? entityType,
    EntityHandler? entityHandler,
  }) {
    if (entity is num) {
      return entity;
    }

    entityType ??= entity.runtimeType;

    entityHandler ??= getEntityHandler(
      entityName: entityName,
      tableName: tableName,
      entityType: entityType,
    );

    if (entityHandler == null) return null;

    if (entity is Map) {
      var idFieldsName = entityHandler.idFieldName();
      return entity[idFieldsName];
    } else {
      return entityHandler.getID(entity);
    }
  }

  EntityHandler<T>? getEntityHandler<T>({
    String? entityName,
    String? tableName,
    Type? entityType,
  }) {
    var entityRepository = _getAdapterEntityRepository(
      entityName: entityName,
      tableName: tableName,
      entityType: entityType,
    );

    var entityHandler = entityRepository?.entityHandler;
    return entityHandler as EntityHandler<T>?;
  }

  void checkEntityFields<O>(
    O o,
    String entityName,
    String table, {
    EntityHandler<O>? entityHandler,
  }) {}

  /// Finishes the operation [op] with the result [res] of its transaction
  /// execution: applies [preFinish] (if any) and calls `op.finish`.
  ///
  /// Called after the execution, not inside it: a [preFinish] can issue other
  /// operations in the same transaction (e.g. selecting the sub-entities),
  /// that are executed after it.
  ///
  /// An error in [preFinish] is notified to the transaction, as an error in
  /// the execution ([Transaction.notifyExecutionError], with
  /// [errorResolver]): the transaction is aborted, and the error rethrown.
  /// (Otherwise `op` would never be finished: the transaction neither
  /// committed nor aborted.)
  FutureOr<R> finishOperation<T, R>(
    TransactionOperation op,
    T res,
    PreFinishDBOperation<T, R>? preFinish, {
    TransactionErrorResolver? errorResolver,
  }) {
    if (preFinish == null) {
      return op.finish<R>(res as R);
    }

    FutureOr<R> onError(Object e, StackTrace s) =>
        op.transaction.notifyExecutionError<R>(
          e,
          s,
          errorResolver: errorResolver,
          operation: op,
        );

    FutureOr<R> res2;
    try {
      res2 = preFinish(res);
    } catch (e, s) {
      return onError(e, s);
    }

    if (res2 is Future<R>) {
      return res2.then((r) => op.finish<R>(r), onError: onError);
    } else {
      return op.finish<R>(res2);
    }
  }

  FutureOr<int> doCount(
    TransactionOperation op,
    String entityName,
    String table, {
    EntityMatcher? matcher,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    PreFinishDBOperation<int, int>? preFinish,
  });

  FutureOr<List<I>> doExistIDs<I extends Object>(
    TransactionOperation op,
    String entityName,
    String table,
    List<I> ids,
  );

  FutureOr<R?> doSelectByID<R>(
    TransactionOperation op,
    String entityName,
    String table,
    Object id, {
    PreFinishDBOperation<Map<String, dynamic>?, R?>? preFinish,
  });

  /// {@macro bones_api.select_pagination}
  FutureOr<List<R>> doSelectByIDs<R>(
    TransactionOperation op,
    String entityName,
    String table,
    List<Object> ids, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, List<R>>? preFinish,
  });

  /// {@macro bones_api.select_pagination}
  FutureOr<List<R>> doSelectAll<R>(
    TransactionOperation op,
    String entityName,
    String table, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, List<R>>? preFinish,
  });

  FutureOr<dynamic> doInsert<O>(
    TransactionOperation op,
    String entityName,
    String table,
    O o,
    Map<String, dynamic> fields, {
    String? idFieldName,
    PreFinishDBOperation<dynamic, dynamic>? preFinish,
  });

  FutureOr<dynamic> doUpdate<O>(
    TransactionOperation op,
    String entityName,
    String table,
    O o,
    Object id,
    Map<String, dynamic> fields, {
    String? idFieldName,
    PreFinishDBOperation<dynamic, dynamic>? preFinish,
    bool allowAutoInsert = false,
  });

  FutureOr<R> doDelete<R>(
    TransactionOperation op,
    String entityName,
    String table,
    EntityMatcher matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, R>? preFinish,
  });

  bool isTransactionWithSingleOperation(TransactionOperation op) {
    var transaction = op.transaction;

    return transaction.length == 1 &&
        !transaction.canPropagate &&
        !op.canPropagate &&
        !transaction.isExecuting;
  }

  FutureOr<C> openTransaction(Transaction transaction);

  bool get cancelTransactionResultWithError;

  bool get throwTransactionResultWithError;

  FutureOr<dynamic> resolveTransactionResult(
    dynamic result,
    Transaction transaction,
    C? connection,
  ) async {
    // When aborted `_transactionCompleter.complete` will be called
    // with the error (not calling `completeError`), since it's
    // running in another error zone (won't reach `onError`):
    if (result is TransactionAbortedError) {
      if (cancelTransactionResultWithError) {
        await cancelTransaction(
          transaction,
          connection,
          result,
          result.stackTrace,
        );

        if (throwTransactionResultWithError) {
          throw result;
        } else {
          return result;
        }
      } else if (throwTransactionResultWithError) {
        throw result;
      }
    }

    return result;
  }

  FutureOr<bool> cancelTransaction(
    Transaction transaction,
    C? connection,
    Object? error,
    StackTrace? stackTrace,
  );

  bool get callCloseTransactionRequired;

  FutureOr<void> closeTransaction(Transaction transaction, C? connection);

  /// Returns the URL of the [connection].
  String getConnectionURL(C connection);

  /// Creates a connection [C] for this adapte
  FutureOr<C> createConnection();

  /// The maximum allowed duration of inactivity for a connection in the pool.
  /// Default: 15min
  Duration connectionInactivityLimit = Duration(minutes: 15);

  /// Returns `true` if [connection] is valid for usage.
  FutureOr<bool> isConnectionValid(C connection, {bool checkUsage = true});

  FutureOr<bool> closeConnection(C connection);

  /// Checks the connections of the pool. Defaults: calls [removeInvalidElementsFromPool].
  FutureOr<bool> checkConnections() => removeInvalidElementsFromPool();

  /// Defaults: calls [isConnectionValid].
  @override
  FutureOr<bool> isPoolElementValid(C o, {bool checkUsage = true}) =>
      isConnectionValid(o, checkUsage: checkUsage);

  /// Checks the pool connections and limits.
  @override
  FutureOr<bool> checkPool() =>
      checkPoolSize(minConnections, maxConnections, 30000);

  @override
  int get poolSizeDesiredLimit => maxConnections;

  int _creatingConnectionsYieldCount = 0;

  /// Defaults: calls [createConnection].
  @override
  FutureOr<C?> createPoolElement({bool force = false}) {
    if (poolAliveElementsSize < maxConnections || force) {
      if (_creatingConnectionsCount > 3) {
        var yield1 = _yieldByCreatingConnections();
        var yield2 = _yieldByCreatingConnectionsYield();
        final yieldMs = yield1 + yield2;

        ++_creatingConnectionsYieldCount;

        return Future.delayed(Duration(milliseconds: yieldMs), () {
          --_creatingConnectionsYieldCount;

          var conn = catchFromPopulatedPool();
          if (conn == null) {
            //print('!!! yieldMs: $yield1 + $yield2 = $yieldMs >> _creatingConnectionsCount: $_creatingConnectionsCount > _creatingConnectionsYeldCount: $_creatingConnectionsYieldCount');
            if (poolAliveElementsSize < maxConnections || force) {
              super.createPoolElement(force: force);
              return _createPoolElementImpl();
            } else {
              return null;
            }
          }

          return conn.resolveMapped((conn) {
            if (conn != null) return conn;

            if (poolAliveElementsSize < maxConnections || force) {
              super.createPoolElement(force: force);
              return _createPoolElementImpl();
            } else {
              return null;
            }
          });
        });
      } else {
        super.createPoolElement(force: force);
        return _createPoolElementImpl();
      }
    } else {
      return null;
    }
  }

  int _yieldByCreatingConnectionsYield() {
    final count = _creatingConnectionsYieldCount;
    if (count > 20) {
      return 2000;
    } else if (count > 10) {
      return count * 50;
    } else {
      return count * 20;
    }
  }

  int _yieldByCreatingConnections() {
    final count = _creatingConnectionsCount;
    if (count > 20) {
      return 2000;
    } else if (count > 10) {
      return count * 50;
    } else {
      return count * 20;
    }
  }

  FutureOr<C?> _createPoolElementImpl() {
    var ret = createConnection();
    if (ret is! Future) {
      return ret;
    }

    return _createPoolElementAsync(ret);
  }

  int _creatingConnectionsCount = 0;

  FutureOr<C> _createPoolElementAsync(FutureOr<C> connAsync) async {
    try {
      ++_creatingConnectionsCount;

      var conn = await connAsync;
      return conn;
    } finally {
      --_creatingConnectionsCount;
      assert(_creatingConnectionsCount >= 0);
    }
  }

  /// Defaults: calls [closeConnection].
  @override
  FutureOr<bool> closePoolElement(C o) {
    super.closePoolElement(o);
    return closeConnection(o);
  }

  final Map<String, DBRepositoryAdapter> _repositoriesAdapters =
      <String, DBRepositoryAdapter>{};

  DBRepositoryAdapter<O>? createRepositoryAdapter<O>(
    String name, {
    String? tableName,
    Type? type,
  }) {
    if (isClosed) {
      return null;
    }

    return _repositoriesAdapters.putIfAbsent(
      name,
      () => instantiateRepositoryAdapter<O>(name, tableName, type),
    ) as DBRepositoryAdapter<O>;
  }

  DBRepositoryAdapter<O> instantiateRepositoryAdapter<O>(
    String name,
    String? tableName,
    Type? type,
  ) {
    return DBRepositoryAdapter<O>(this, name, tableName: tableName, type: type);
  }

  DBRepositoryAdapter<O>? getRepositoryAdapterByName<O>(String name) {
    if (isClosed) return null;
    return _repositoriesAdapters[name] as DBRepositoryAdapter<O>?;
  }

  DBRepositoryAdapter<O>? getRepositoryAdapterByType<O>(Type type) {
    if (isClosed) return null;
    return _repositoriesAdapters.values.firstWhereOrNull((e) => e.type == type)
        as DBRepositoryAdapter<O>?;
  }

  DBRepositoryAdapter<O>? getRepositoryAdapterByTableName<O>(String tableName) {
    if (isClosed) return null;
    return _repositoriesAdapters.values.firstWhereOrNull(
      (e) => e.tableName == tableName,
    ) as DBRepositoryAdapter<O>?;
  }

  final Map<Type, EntityRepository> _entityRepositories =
      <Type, EntityRepository>{};

  final Map<String, EntityRepository> _entityRepositoriesByName =
      <String, EntityRepository>{};

  final Map<String, EntityRepository> _entityRepositoriesByNameSimplified =
      <String, EntityRepository>{};

  final Map<String, EntityRepository> _entityRepositoriesByDBTableName =
      <String, EntityRepository>{};

  List<EntityRepository> get entityRepositories =>
      _entityRepositories.values.toList();

  List<EntityRepository> get entityRepositoriesBuildOrder => entityRepositories;

  @override
  void registerEntityRepository<O extends Object>(
    EntityRepository<O> entityRepository,
  ) {
    checkNotClosed();

    _entityRepositories[entityRepository.type] = entityRepository;

    _entityRepositoriesByName[entityRepository.name] = entityRepository;
    _entityRepositoriesByNameSimplified[entityRepository.nameSimplified] =
        entityRepository;

    if (entityRepository is DBSQLEntityRepository<O>) {
      _entityRepositoriesByDBTableName[entityRepository.tableName] =
          entityRepository;
    }

    EntityRepositoryProvider.notifyRegistryChanged();
  }

  @override
  List<EntityRepository> get registeredEntityRepositories =>
      _entityRepositories.values.toList();

  /// See [EntityRepositoryProvider.lookupEntityRepository] (the
  /// [parentRepositoryProvider] asked first).
  @override
  EntityRepository<O>? getEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
    String? tableName,
    Set<EntityRepositoryProvider>? traversed,
  }) => EntityRepositoryProvider.lookupEntityRepository<O>(
    this,
    knownProviders: _knownEntityRepositoryProviders,
    parentProvider: parentRepositoryProvider,
    type: type,
    traversed: traversed,
    local: () => _getLocalEntityRepository<O>(
      obj: obj,
      type: type,
      name: name,
      tableName: tableName,
    ),
    ask: (p, traversed) => p.getEntityRepository<O>(
      obj: obj,
      type: type,
      name: name,
      traversed: traversed,
    ),
  );

  @override
  bool isEncryptedField(String entityOrTableName, String field) {
    var entityRepository = _encryptedFieldRepository(entityOrTableName);
    if (entityRepository == null) return false;

    var fieldsEncryption = entityRepository.repositoryAdapter.fieldsEncryption;
    return fieldsEncryption?.encryptedFieldOf(field) != null;
  }

  /// Cache of [_encryptedFieldRepository]: the [DBEntityRepository] of each
  /// entity or table name, or `null` for a name with none (also cached: a
  /// miss searches every known provider). Valid for
  /// [_encryptedFieldRepositoriesCacheGeneration].
  final Map<String, DBEntityRepository?> _encryptedFieldRepositoriesCache =
      <String, DBEntityRepository?>{};

  /// The [EntityRepositoryProvider.registryGeneration] of
  /// [_encryptedFieldRepositoriesCache]: cleared when it changes (a
  /// repository registered or closed, a provider known or closed).
  int _encryptedFieldRepositoriesCacheGeneration = -1;

  /// The [DBEntityRepository] of [entityOrTableName] (as
  /// [getEntityRepository] by `name` or `tableName`), for
  /// [isEncryptedField], which `ConditionSQLEncoder` calls for every field
  /// condition it encodes (the SQL isn't cached): one map lookup, instead of
  /// a [getEntityRepository] at each call (closures and name
  /// simplifications; for a miss, a search of every known provider).
  DBEntityRepository? _encryptedFieldRepository(String entityOrTableName) {
    if (isClosed) return null;

    var cache = _encryptedFieldRepositoriesCache;

    var generation = EntityRepositoryProvider.registryGeneration;
    if (generation != _encryptedFieldRepositoriesCacheGeneration) {
      cache.clear();
      _encryptedFieldRepositoriesCacheGeneration = generation;
    }

    var entityRepository = cache[entityOrTableName];
    if (entityRepository != null) {
      // Closing it, or its provider (e.g. another adapter), changes the
      // generation: checked anyway, as a lookup skips them.
      if (!entityRepository.isClosed && !entityRepository.provider.isClosed) {
        return entityRepository;
      }
    } else if (cache.containsKey(entityOrTableName)) {
      return null;
    }

    var found = getEntityRepository(
      name: entityOrTableName,
      tableName: entityOrTableName,
    );
    entityRepository = found is DBEntityRepository ? found : null;

    // The lookup itself may change the generation (e.g. a provider
    // initializing): cached only for the generation it ran at.
    if (EntityRepositoryProvider.registryGeneration == generation) {
      cache[entityOrTableName] = entityRepository;
    }

    return entityRepository;
  }

  /// This adapter's own repository (not the parent's or known providers').
  EntityRepository<O>? _getLocalEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
    String? tableName,
  }) {
    if (!isClosed) {
      var entityRepository = _entityRepositories[O];
      if (entityRepository != null && !entityRepository.isClosed) {
        return entityRepository as EntityRepository<O>;
      }

      if (obj != null) {
        entityRepository = _entityRepositories[obj.runtimeType];
        if (entityRepository != null && !entityRepository.isClosed) {
          return entityRepository as EntityRepository<O>;
        }
      }

      if (type != null) {
        entityRepository = _entityRepositories[type];
        if (entityRepository != null && !entityRepository.isClosed) {
          return entityRepository as EntityRepository<O>;
        }
      }

      if (name != null) {
        entityRepository =
            _entityRepositoriesByName[name] ??
            _entityRepositoriesByNameSimplified[EntityAccessor.simplifiedName(
              name,
            )];

        if (entityRepository != null && !entityRepository.isClosed) {
          return entityRepository as EntityRepository<O>;
        }
      }

      if (tableName != null) {
        entityRepository =
            _entityRepositoriesByDBTableName[tableName] ??
            _entityRepositoriesByName[tableName] ??
            _entityRepositoriesByNameSimplified[EntityAccessor.simplifiedName(
              tableName,
            )];

        if (entityRepository != null && !entityRepository.isClosed) {
          return entityRepository as EntityRepository<O>;
        }
      }
    }

    return null;
  }

  @override
  EntityRepository<O>? getEntityRepositoryByTypeInfo<O extends Object>(
    TypeInfo typeInfo,
  ) {
    var entityType = typeInfo.entityType;
    if (entityType == null) return null;

    return getEntityRepositoryByType(entityType);
  }

  /// See [EntityRepositoryProvider.lookupEntityRepository] (the
  /// [parentRepositoryProvider] asked first).
  @override
  EntityRepository<O>? getEntityRepositoryByType<O extends Object>(
    Type type, {
    Set<EntityRepositoryProvider>? traversed,
  }) => EntityRepositoryProvider.lookupEntityRepository<O>(
    this,
    knownProviders: _knownEntityRepositoryProviders,
    parentProvider: parentRepositoryProvider,
    type: type,
    traversed: traversed,
    local: () => _getLocalEntityRepositoryByType<O>(type),
    ask: (p, traversed) =>
        p.getEntityRepositoryByType<O>(type, traversed: traversed),
  );

  /// This adapter's own repository (not the parent's or known providers').
  EntityRepository<O>? _getLocalEntityRepositoryByType<O extends Object>(
    Type type,
  ) {
    if (isClosed) return null;

    var entityRepository = _entityRepositories[type];
    if (entityRepository != null && !entityRepository.isClosed) {
      return entityRepository as EntityRepository<O>;
    }

    return null;
  }

  final Set<EntityRepositoryProvider> _knownEntityRepositoryProviders =
      <EntityRepositoryProvider>{};

  @override
  void notifyKnownEntityRepositoryProvider(EntityRepositoryProvider provider) {
    if (_knownEntityRepositoryProviders.add(provider)) {
      EntityRepositoryProvider.notifyRegistryChanged();
    }
  }

  @override
  Map<Type, EntityRepository> allRepositories({
    Map<Type, EntityRepository>? allRepositories,
    Set<EntityRepositoryProvider>? traversedProviders,
  }) {
    allRepositories ??= <Type, EntityRepository>{};
    traversedProviders ??= <EntityRepositoryProvider>{};

    if (traversedProviders.contains(this)) {
      return allRepositories;
    }

    traversedProviders.add(this);

    for (var repo in entityRepositoriesBuildOrder) {
      allRepositories.putIfAbsent(repo.type, () => repo);
    }

    for (var e in _knownEntityRepositoryProviders) {
      e.allRepositories(
        allRepositories: allRepositories,
        traversedProviders: traversedProviders,
      );
    }

    return allRepositories;
  }
}

/// Base class for a [DBAdapter] connection.
abstract class DBConnectionWrapper<C extends Object>
    implements WithRuntimeTypeNameSafe {
  static final Map<Type, int> _idCounter = {};

  static int _nextID(Type type) {
    var count = _idCounter[type] ?? 1;
    var id = _idCounter[type] = count + 1;
    return id;
  }

  late final int id = _nextID(runtimeType);

  final C nativeConnection;

  DBConnectionWrapper(this.nativeConnection);

  final DateTime creationTime = DateTime.now();

  late DateTime _lastAccessTime = creationTime;

  DateTime get lastAccessTime => _lastAccessTime;

  void updateLastAccessTime({DateTime? now}) {
    _lastAccessTime = now ?? DateTime.now();
  }

  Duration timeSinceAccess({DateTime? now}) {
    now ??= DateTime.now();
    return now.difference(_lastAccessTime);
  }

  bool isInactive(Duration inactivityLimit, {DateTime? now}) {
    return timeSinceAccess(now: now) > inactivityLimit;
  }

  String get connectionURL;

  bool _closed = false;

  bool get isClosed {
    if (_closed) {
      return true;
    } else {
      var connClosed = isClosedImpl();
      if (connClosed) {
        _closed = connClosed;
      }
      return connClosed;
    }
  }

  bool isClosedImpl();

  void close() {
    if (_closed) return;
    _closed = true;
    closeImpl();
  }

  void closeImpl();

  String get info => 'closed: $isClosed';

  @override
  String toString() {
    return '$runtimeTypeNameSafe#$id{$info}@$nativeConnection';
  }
}

/// [DBAdapter] register.
/// Handles the implementation of:
/// - [DBAdapter.registerAdapter]
/// - [DBAdapter.getAdapterInstantiator]
/// - [DBAdapter.getAdapterInstantiatorsFromConfig]
class DBAdapterRegister<C extends Object, A extends DBAdapter<C>> {
  final DBAdapterRegister? superRegister;

  DBAdapterRegister({this.superRegister});

  /// Creates a child register.
  DBAdapterRegister<C2, A2>
  createRegister<C2 extends Object, A2 extends DBAdapter<C2>>() =>
      DBAdapterRegister<C2, A2>(superRegister: this);

  final Map<String, DBAdapterInstantiator<C, A>> _registeredAdaptersByName = {};
  final Map<Type, DBAdapterInstantiator<C, A>> _registeredAdaptersByType = {};

  List<String> get registeredAdaptersNames =>
      _registeredAdaptersByName.keys.toList();

  List<Type> get registeredAdaptersTypes =>
      _registeredAdaptersByType.keys.toList();

  void registerAdapter(
    List<String> names,
    Type type,
    DBAdapterInstantiator<C, A> adapterInstantiator,
  ) {
    for (var name in names) {
      _registeredAdaptersByName[name] = adapterInstantiator;
    }

    _registeredAdaptersByType[type] = adapterInstantiator;

    superRegister?.registerAdapter(names, type, adapterInstantiator);
  }

  DBAdapterInstantiator<C2, A2>? getAdapterInstantiator<
    C2 extends C,
    A2 extends DBAdapter<C2>
  >({String? name, Type? type}) {
    if (name == null && type == null) {
      throw ArgumentError(
        'One of the parameters `name` or `type` should NOT be null!',
      );
    }

    if (name != null) {
      var adapter = _registeredAdaptersByName[name];
      if (adapter is DBAdapterInstantiator<C2, A2>) {
        return adapter as DBAdapterInstantiator<C2, A2>;
      }
    }

    if (type != null) {
      var adapter = _registeredAdaptersByType[type];
      if (adapter is DBAdapterInstantiator<C2, A2>) {
        return adapter as DBAdapterInstantiator<C2, A2>;
      }
    }

    return null;
  }

  List<MapEntry<DBAdapterInstantiator<C2, A2>, Map<String, dynamic>>>
  getAdapterInstantiatorsFromConfig<C2 extends C, A2 extends DBAdapter<C2>>(
    Map<String, dynamic> config,
  ) => getAdapterInstantiatorsFromConfigImpl<C2, A2>(
    config,
    registeredAdaptersNames,
    getAdapterInstantiator,
  );

  static List<MapEntry<DBAdapterInstantiator<C, A>, Map<String, dynamic>>>
  getAdapterInstantiatorsFromConfigImpl<
    C extends Object,
    A extends DBAdapter<C>
  >(
    Map<String, dynamic> config,
    List<String> registeredAdaptersNames,
    DBAdapterInstantiator<C, A>? Function({String? name, Type? type})
    getAdapterInstantiator,
  ) =>
      registeredAdaptersNames
          .where((n) => config.containsKey(n))
          .map((n) {
            var instantiator = getAdapterInstantiator(name: n);
            if (instantiator == null) return null;
            var conf = config[n] ?? <String, dynamic>{};
            if (conf is! Map) return null;
            return MapEntry<DBAdapterInstantiator<C, A>, Map<String, dynamic>>(
              instantiator,
              conf.map(
                (key, value) =>
                    MapEntry<String, dynamic>(key.toString(), value as dynamic),
              ),
            );
          })
          .nonNulls
          .toList()
        ..sort((a, b) => a.value.length.compareTo(b.value.length));
}

/// An adapter for [EntityRepository] and [DBAdapter].
class DBRepositoryAdapter<O> with Initializable {
  final DBAdapter databaseAdapter;

  final String name;

  final String tableName;

  final Type type;

  DBRepositoryAdapter(
    this.databaseAdapter,
    this.name, {
    String? tableName,
    Type? type,
  }) : tableName = tableName ?? name,
       type = type ?? O;

  /// The [EntityHandler] of the stored entity, set by its
  /// [DBEntityRepository] (the first one): for [fieldsEncryption].
  EntityHandler<O>? _entityHandler;

  /// Cache of [fieldsEncryption] (`null`: the entity has no encrypted
  /// fields), valid once [_fieldsEncryptionIsResolved].
  DBEntityFieldsEncryption? _fieldsEncryptionResolved;

  /// If [_fieldsEncryptionResolved] was resolved: not before the
  /// [_entityHandler] is set and knows the entity's fields.
  bool _fieldsEncryptionIsResolved = false;

  /// The encryption of the entity's `EntityField.encrypted()` fields, or
  /// `null` if it has none: [doInsert] and [doUpdate] encrypt them, the
  /// single path into every [DBAdapter];
  /// [DBEntityRepository.resolveEntities] decrypts them.
  ///
  /// Resolved once the entity's fields are known. Until then (no
  /// [EntityHandler] set, or a `GenericEntityHandler` with no entity seen
  /// yet: no `sampleEntity`) it's `null` and not cached. A store always knows
  /// them (the entity's fields are read before [doInsert]/[doUpdate]). A
  /// select needs them anyway (`DBEntityRepository.hasReferencedEntities`):
  /// a `GenericEntityHandler` of an entity that is loaded before any is seen
  /// needs a `sampleEntity`.
  ///
  /// Called by every query (`DBAdapter.isEncryptedField`), store and load:
  /// while the fields are unknown, checking them is a field read
  /// ([EntityHandler.encryptedFieldsIfKnown]), not a thrown [StateError].
  DBEntityFieldsEncryption? get fieldsEncryption {
    if (_fieldsEncryptionIsResolved) return _fieldsEncryptionResolved;

    var entityHandler = _entityHandler;
    if (entityHandler == null) return null;

    // The entity's fields not known yet: resolved at a later call.
    var encryptedFields = entityHandler.encryptedFieldsIfKnown();
    if (encryptedFields == null) return null;

    var fieldsEncryption = encryptedFields.isEmpty
        ? null
        : DBEntityFieldsEncryption(tableName, encryptedFields);

    _fieldsEncryptionResolved = fieldsEncryption;
    _fieldsEncryptionIsResolved = true;
    return fieldsEncryption;
  }

  @override
  FutureOr<InitializationResult> initialize() =>
      databaseAdapter.ensureInitialized(parent: this);

  DBDialect get dialect => databaseAdapter.dialect;

  String get dialectName => databaseAdapter.dialectName;

  SchemeProvider get schemeProvider => databaseAdapter;

  FutureOr<TableScheme> getTableScheme() =>
      databaseAdapter.getTableScheme(tableName).resolveMapped((t) => t!);

  Map<String, dynamic> information({bool extended = false}) =>
      databaseAdapter.information(extended: extended, table: tableName);

  void checkEntityFields(O o, EntityHandler<O> entityHandler) => databaseAdapter
      .checkEntityFields<O>(o, name, tableName, entityHandler: entityHandler);

  FutureOr<int> doCount(
    TransactionOperation op, {
    EntityMatcher? matcher,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    PreFinishDBOperation<int, int>? preFinish,
  }) => databaseAdapter.doCount(
    op,
    name,
    tableName,
    matcher: matcher,
    parameters: parameters,
    positionalParameters: positionalParameters,
    namedParameters: namedParameters,
    preFinish: preFinish,
  );

  FutureOr<List<I>> doExistIDs<I extends Object>(
    TransactionOperation op,
    List<I> ids,
  ) => databaseAdapter.doExistIDs<I>(op, name, tableName, ids);

  FutureOr<R?> doSelectByID<R>(
    TransactionOperation op,
    Object id, {
    PreFinishDBOperation<Map<String, dynamic>?, R?>? preFinish,
  }) => databaseAdapter.doSelectByID<R>(
    op,
    name,
    tableName,
    id,
    preFinish: preFinish,
  );

  /// {@macro bones_api.select_pagination}
  FutureOr<List<R>> doSelectByIDs<R>(
    TransactionOperation op,
    List<Object> ids, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, List<R>>? preFinish,
  }) => databaseAdapter.doSelectByIDs<R>(
    op,
    name,
    tableName,
    ids,
    limit: limit,
    offset: offset,
    orderByID: orderByID,
    orderDirection: orderDirection,
    orderBy: orderBy,
    preFinish: preFinish,
  );

  /// {@macro bones_api.select_pagination}
  FutureOr<List<R>> doSelectAll<R>(
    TransactionOperation op, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, List<R>>? preFinish,
  }) => databaseAdapter.doSelectAll<R>(
    op,
    name,
    tableName,
    limit: limit,
    offset: offset,
    orderByID: orderByID,
    orderDirection: orderDirection,
    orderBy: orderBy,
    preFinish: preFinish,
  );

  FutureOr<dynamic> doInsert(
    TransactionOperation op,
    O o,
    Map<String, dynamic> fields, {
    String? idFieldName,
    PreFinishDBOperation<dynamic, dynamic>? preFinish,
  }) => databaseAdapter.doInsert(
    op,
    name,
    tableName,
    o,
    fieldsEncryption?.encryptFields(fields) ?? fields,
    idFieldName: idFieldName,
    preFinish: preFinish,
  );

  FutureOr<dynamic> doUpdate(
    TransactionOperation op,
    O o,
    Object id,
    Map<String, dynamic> fields, {
    String? idFieldName,
    PreFinishDBOperation<dynamic, dynamic>? preFinish,
    bool allowAutoInsert = false,
  }) => databaseAdapter.doUpdate(
    op,
    name,
    tableName,
    o,
    id,
    fieldsEncryption?.encryptFields(fields) ?? fields,
    idFieldName: idFieldName,
    preFinish: preFinish,
    allowAutoInsert: allowAutoInsert,
  );

  FutureOr<R> doDelete<R>(
    TransactionOperation op,
    EntityMatcher matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, R>? preFinish,
  }) => databaseAdapter.doDelete<R>(
    op,
    name,
    tableName,
    matcher,
    parameters: parameters,
    positionalParameters: positionalParameters,
    namedParameters: namedParameters,
    preFinish: preFinish,
  );

  @override
  String toString() =>
      'DBRepositoryAdapter{name: $name, tableName: $tableName, type: $type}';
}

class DBEntityRepository<O extends Object> extends EntityRepository<O>
    with EntityFieldAccessor<O> {
  final DBRepositoryAdapter<O> repositoryAdapter;

  DBEntityRepository(
    DBAdapter super.adapter,
    super.name,
    super.entityHandler, {
    DBRepositoryAdapter<O>? repositoryAdapter,
    super.type,
  }) : repositoryAdapter =
           repositoryAdapter ?? adapter.createRepositoryAdapter<O>(name)! {
    // For its `fieldsEncryption` (the encrypted fields of the entity).
    this.repositoryAdapter._entityHandler ??= entityHandler;
  }

  @override
  FutureOr<InitializationResult> initialize() => provider
      .executeInitialized(
        () => repositoryAdapter.ensureInitialized(parent: this),
        parent: this,
      )
      // Its dependencies: the adapter and its repository adapter (not their
      // dependencies, e.g. all the repositories: already waited by the
      // adapter, and a clique of every repository waiting for every other).
      .resolveMapped(
        (_) => InitializationResult.ok(
          this,
          dependencies: [provider, repositoryAdapter],
        ),
      );

  DBDialect get dialect => repositoryAdapter.dialect;

  String get dialectName => repositoryAdapter.dialectName;

  String get tableName => repositoryAdapter.tableName;

  @override
  Map<String, dynamic> information({bool extended = false}) => {
    'dialect': dialectName,
    'table': name,
    if (extended) 'adapter': repositoryAdapter.information(extended: true),
  };

  @override
  FutureOr<bool> existsID(dynamic id, {Transaction? transaction}) {
    return count(
      matcher: ConditionID(id),
      transaction: transaction,
    ).resolveMapped((count) => count > 0);
  }

  @override
  FutureOr<Iterable<I>> existIDs<I extends Object>(
    List<I?> ids, {
    Transaction? transaction,
  }) {
    var idsNotNull = ids is List<I> ? ids : ids.nonNulls.toList();
    if (idsNotNull.isEmpty) return <I>[];

    var cachedEntityByIDs = transaction?.getCachedEntitiesByIDs(
      idsNotNull,
      type: type,
    );

    var cachedIDs = cachedEntityByIDs?.keys.whereType<I>().toList();

    List<I> notCachedIDs;
    if (cachedIDs != null) {
      notCachedIDs = idsNotNull.whereNotIn(cachedIDs).toList();
      if (notCachedIDs.isEmpty) {
        return idsNotNull;
      }
    } else {
      notCachedIDs = idsNotNull;
    }

    checkNotClosed();

    var op = TransactionOperationCount(
      name,
      operationExecutor,
      matcher: ConditionIdIN(notCachedIDs),
      transaction: transaction,
    );

    try {
      return repositoryAdapter.doExistIDs(op, notCachedIDs).resolveMapped((
        ids,
      ) {
        return [...?cachedIDs, ...ids];
      });
    } catch (e, s) {
      var message =
          'existIDs> '
          'cachedIDs: $cachedIDs ; '
          'notCachedIDs: $notCachedIDs ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  @override
  FutureOr<dynamic> ensureStored(
    o, {
    Transaction? transaction,
    TransactionOperation? operation,
  }) {
    checkNotClosed();

    var id = getID(o, entityHandler: entityHandler);

    if (id == null || entityHasChangedFields(o)) {
      return _ensureStoredImpl(o, transaction, operation);
    } else {
      if (isTrackingEntity(o)) {
        return onEnsureStoredExisting(o, id, transaction);
      }

      return existsID(id, transaction: transaction).resolveMapped((exists) {
        if (!exists) {
          return _ensureStoredImpl(o, transaction, operation);
        } else {
          return onEnsureStoredExisting(o, id, transaction);
        }
      });
    }
  }

  /// Called by [ensureStored] when [o] (with [id]) is already stored (and
  /// unchanged): returns the result of [ensureStored]. Default: [id].
  ///
  /// A relational repository overrides it to also ensure that the entities
  /// referenced by [o] are stored.
  @protected
  FutureOr<dynamic> onEnsureStoredExisting(
    O o,
    Object id,
    Transaction? transaction,
  ) => id;

  /// Stores [o] as a store of [ensureStored] (with [parentOperation], the
  /// operation that required it). Each repository implementation stores
  /// with its own `store` implementation.
  @protected
  FutureOr<dynamic> storeWithParentOperation(
    O o,
    Transaction? transaction,
    TransactionOperation? parentOperation,
  ) => _storeImpl(o, transaction, parentOperation);

  /// Stores [o] for [ensureStored], unless it's already being stored by
  /// [transaction] (then waits for that store, avoiding a recursive
  /// relationship loop). The store is [storeWithParentOperation].
  FutureOr<dynamic> _ensureStoredImpl(
    dynamic o,
    Transaction? transaction,
    TransactionOperation? parentOperation,
  ) {
    if (transaction != null) {
      var storeOp = transaction
          .firstOperationWithEntity<TransactionOperationStore>(o);

      if (storeOp != null) {
        return storeOp.waitFinish(parentOperation: parentOperation).then((ok) {
          var id = getEntityID(storeOp.entity) ?? getEntityID(o);
          if (id == null && !ok) {
            throw RecursiveRelationshipLoopError.fromTransaction(
              transaction,
              storeOp,
              parentOperation,
              o,
            );
          }
          return id;
        });
      }
    }

    return storeWithParentOperation(o, transaction, parentOperation);
  }

  @override
  FutureOr<bool> ensureReferencesStored(
    O o, {
    Transaction? transaction,
    TransactionOperation? operation,
  }) {
    throw UnsupportedError("Relationships not supported for: $this");
  }

  @override
  FutureOr<int> length({Transaction? transaction}) =>
      count(transaction: transaction);

  DBAdapter get operationExecutor => repositoryAdapter.databaseAdapter;

  @override
  FutureOr<int> count({
    EntityMatcher? matcher,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    checkNotClosed();

    var op = TransactionOperationCount(
      name,
      operationExecutor,
      matcher: matcher,
      transaction: transaction,
    );

    try {
      return repositoryAdapter.doCount(
        op,
        matcher: matcher,
        parameters: parameters,
        positionalParameters: positionalParameters,
        namedParameters: namedParameters,
      );
    } catch (e, s) {
      if (e is EncryptedFieldConditionError) {
        // The condition (and its parameters) may have a secret: not logged
        // (nor in the operation, logged by its transaction).
        op.redactMatcher = true;
        _log.severe('count> @ $name', e, s);
        rethrow;
      }

      var message =
          'count> '
          'matcher: $matcher ; '
          'parameters: $parameters ; '
          'positionalParameters: $positionalParameters ; '
          'namedParameters: $namedParameters ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  /// Resolves a single-row select against a requested [offset]: any positive
  /// offset skips the only row there is.
  List<O> _singleResult(O? res, int? offset) =>
      res != null && (offset == null || offset <= 0) ? <O>[res] : <O>[];

  /// Resolves the `orderBy` of a select of this repository: the entity field
  /// it names ([EntityHandler.resolveOrderByField]), refused (an
  /// [ArgumentError]) when it's an encrypted field of this repository
  /// (`EntityField.encrypted()`): its stored ciphertext has no meaningful
  /// order, on any adapter. `null` without [orderBy].
  ///
  /// Called by every select of this repository and of
  /// [DBRelationalEntityRepository] before the adapter: the adapters receive
  /// a valid entity field name.
  @protected
  String? resolveSelectOrderBy(String? orderBy) {
    if (orderBy == null) return null;

    var field = entityHandler.resolveOrderByField(orderBy);

    if (repositoryAdapter.fieldsEncryption?.encryptedFieldOf(field) != null) {
      throw ArgumentError.value(
        orderBy,
        'orderBy',
        "Can't order by the encrypted field `$field` "
            "(`EntityField.encrypted()`) of `$name`",
      );
    }

    return field;
  }

  /// {@macro bones_api.select_pagination}
  @override
  FutureOr<Iterable<O>> select(
    EntityMatcher matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  }) {
    offset = resolveSelectOffset(page: page, offset: offset, limit: limit);
    // Validated here, for every matcher (see [resolveSelectOrderBy]):
    orderBy = resolveSelectOrderBy(orderBy);

    if (matcher is ConditionID) {
      // A single row: only a positive `offset` can change the result.
      return _selectByID(
        transaction,
        matcher,
        parameters ?? namedParameters,
        resolutionRules,
      ).resolveMapped((res) => _singleResult(res, offset));
    }

    if (matcher is ConditionIdIN) {
      return _selectByIDs(
        transaction,
        matcher,
        parameters ?? namedParameters,
        resolutionRules,
        limit: limit,
        offset: offset,
        orderByID: orderByID,
        orderDirection: orderDirection,
        orderBy: orderBy,
      );
    }

    if (matcher is ConditionANY) {
      return _selectAll(
        transaction,
        matcher,
        resolutionRules,
        limit: limit,
        offset: offset,
        orderByID: orderByID,
        orderDirection: orderDirection,
        orderBy: orderBy,
      );
    }

    if (matcher is KeyConditionEQ) {
      var keys = matcher.keys;
      if (keys.length == 1) {
        var conditionKey = keys.first;

        if (conditionKey is ConditionKeyField) {
          var key = conditionKey.name;
          var idFieldName = entityHandler.idFieldName();

          if (idFieldName == key) {
            var idValue = matcher.value;
            var matcherID = ConditionID(idValue);

            return _selectByID(
              transaction,
              matcherID,
              parameters ?? namedParameters,
              resolutionRules,
            ).resolveMapped((res) => _singleResult(res, offset));
          }
        }
      }
    }

    throw UnsupportedError(
      "Relationship select not supported for: (${matcher.runtimeTypeNameUnsafe}) $matcher @ $tableName ($this)",
    );
  }

  @override
  FutureOr<Iterable<I>> selectIDsBy<I extends Object>(
    EntityMatcher matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    offset = resolveSelectOffset(page: page, offset: offset, limit: limit);
    // Validated for every matcher, as [select] does:
    orderBy = resolveSelectOrderBy(orderBy);

    if (matcher is ConditionID) {
      var id = matcher.resolveIDValue(
        parameters: parameters ?? namedParameters,
      );
      // A single ID: only a positive `offset` can change the result.
      return existsID(transaction: transaction, id).resolveMapped(
        (exists) => exists && (offset == null || offset <= 0) ? [id] : [],
      );
    }

    if (matcher is ConditionIdIN && orderBy != null) {
      // Ordering by a field needs its values: the entities are selected
      // (ordered and paginated by the adapter), then mapped to their IDs.
      return select(
        matcher,
        parameters: parameters,
        positionalParameters: positionalParameters,
        namedParameters: namedParameters,
        transaction: transaction,
        limit: limit,
        offset: offset,
        orderDirection: orderDirection,
        orderBy: orderBy,
      ).resolveMapped((os) => os.map((o) => getEntityID(o) as I).toList());
    }

    if (matcher is ConditionIdIN) {
      var ids = matcher.idsValues.whereType<I>().toList();
      // `existIDs` has no ordering/pagination hook, so it is applied here:
      return existIDs(ids, transaction: transaction).resolveMapped(
        (existing) => applySelectOrderAndPagination(
          existing,
          (id) => id,
          limit: limit,
          offset: offset,
          orderByID: orderByID,
          orderDirection: orderDirection,
        ).toList(),
      );
    }

    throw UnsupportedError(
      "Relationship select not supported for: (${matcher.runtimeTypeNameUnsafe}) $matcher @ $tableName ($this)",
    );
  }

  /// Creates the [TransactionOperationSelect] of a select of [matcher] (in
  /// [transaction]), and resolves its [resolutionRules].
  ///
  /// The operation can propagate (to the same transaction) only if the
  /// resolved rules select referenced entities: their selects are issued
  /// by the operation's `preFinish` (see [resolveEntities]).
  @protected
  (TransactionOperationSelect, EntityResolutionRulesResolved)
  newSelectOperation(
    Transaction? transaction,
    EntityMatcher matcher,
    EntityResolutionRules? resolutionRules,
  ) {
    final resolutionRulesResolved = resolveEntityResolutionRules(
      resolutionRules,
    );

    var canPropagate = hasReferencedEntities(resolutionRulesResolved);

    var op = TransactionOperationSelect(
      name,
      canPropagate,
      operationExecutor,
      matcher,
      transaction: transaction,
    );

    return (op, resolutionRulesResolved);
  }

  FutureOr<O?> _selectByID(
    Transaction? transaction,
    ConditionID matcher,
    Object? parameters,
    EntityResolutionRules? resolutionRules,
  ) {
    var id = matcher.resolveIDValue(parameters: parameters);

    if (id == null && parameters != null) {
      id = matcher.getID(parameters);
    }

    if (id == null) return null;

    final (op, resolutionRulesResolved) = newSelectOperation(
      transaction,
      matcher,
      resolutionRules,
    );

    try {
      return repositoryAdapter.doSelectByID<O?>(
        op,
        id,
        preFinish: (results) {
          return resolveEntities(
            op.transaction,
            [results],
            resolutionRules: resolutionRulesResolved,
          ).resolveMapped((os) => os.firstOrNull);
        },
      );
    } catch (e, s) {
      var message =
          '_selectByID> '
          'matcher: $matcher ; '
          'id: $id ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  FutureOr<List<O>> _selectByIDs(
    Transaction? transaction,
    ConditionIdIN matcher,
    Object? parameters,
    EntityResolutionRules? resolutionRules, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    var ids = matcher.idsValues.nonNulls.toList();
    if (ids.isEmpty) return <O>[];

    final (op, resolutionRulesResolved) = newSelectOperation(
      transaction,
      matcher,
      resolutionRules,
    );

    try {
      return repositoryAdapter.doSelectByIDs<O>(
        op,
        ids,
        limit: limit,
        offset: offset,
        orderByID: orderByID,
        orderDirection: orderDirection,
        orderBy: orderBy,
        preFinish: (results) {
          return resolveEntities(
            op.transaction,
            results,
            resolutionRules: resolutionRulesResolved,
          );
        },
      );
    } catch (e, s) {
      var message =
          '_selectByIDs> '
          'matcher: $matcher ; '
          'id: $ids ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  FutureOr<List<O>> _selectAll(
    Transaction? transaction,
    ConditionANY matcher,
    EntityResolutionRules? resolutionRules, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    final (op, resolutionRulesResolved) = newSelectOperation(
      transaction,
      matcher,
      resolutionRules,
    );

    try {
      return repositoryAdapter.doSelectAll<O>(
        op,
        limit: limit,
        offset: offset,
        orderByID: orderByID,
        orderDirection: orderDirection,
        orderBy: orderBy,
        preFinish: (results) {
          return resolveEntities(
            op.transaction,
            results,
            resolutionRules: resolutionRulesResolved,
          );
        },
      );
    } catch (e, s) {
      var message =
          '_selectAll> '
          'matcher: $matcher ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  @override
  FutureOr<Iterable<O>> selectAll({
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
    // NOTE: `transaction` is not forwarded, preserving the pre-existing
    // behavior of this method.
  }) => select(
    ConditionANY(),
    limit: limit,
    offset: offset,
    page: page,
    orderByID: orderByID,
    orderDirection: orderDirection,
    orderBy: orderBy,
    resolutionRules: resolutionRules,
  );

  @override
  bool hasReferencedEntities([EntityResolutionRulesResolved? resolutionRules]) {
    var hasRefBasic = _hasReferencedEntitiesBasic();
    if (hasRefBasic != null) return hasRefBasic;

    if (resolutionRules == null || resolutionRules.isInnocuous) return false;

    final fieldsEntityRef = _fieldsEntityRef;
    final fieldsListEntityRef = _fieldsListEntityRef;

    if (fieldsEntityRef.isEmpty && fieldsListEntityRef.isEmpty) return false;

    var allEager = resolutionRules.allEager ?? false;
    if (allEager) {
      var lazyEntityTypes = resolutionRules.lazyEntityTypes;
      if (lazyEntityTypes != null && lazyEntityTypes.isNotEmpty) {
        var anyEager =
            resolutionRules.isAnyEagerEntityTypeInfo(fieldsEntityRef.values) ||
            resolutionRules.isAnyEagerEntityTypeInfo(
              fieldsListEntityRef.values,
            );
        return anyEager;
      } else {
        return true;
      }
    }

    var eagerEntityTypes = resolutionRules.eagerEntityTypes;
    if (eagerEntityTypes != null && eagerEntityTypes.isNotEmpty) {
      var anyEager =
          resolutionRules.isAnyEagerEntityTypeInfo(fieldsEntityRef.values) ||
          resolutionRules.isAnyEagerEntityTypeInfo(fieldsListEntityRef.values);
      return anyEager;
    }

    return false;
  }

  (bool?,)? _hasReferencedEntitiesBasicCache;

  bool? _hasReferencedEntitiesBasic() {
    var cache = _hasReferencedEntitiesBasicCache;
    if (cache != null) {
      return cache.$1;
    }

    var r = _hasReferencedEntitiesBasicImpl();
    _hasReferencedEntitiesBasicCache = (r,);
    return r;
  }

  bool? _hasReferencedEntitiesBasicImpl() {
    final fieldsEntity = _fieldsEntity;
    final fieldsListEntity = _fieldsListEntity;
    if (fieldsEntity.isEmpty && fieldsListEntity.isEmpty) return false;

    if (_fieldsEntityNoRefLength > 0) return true;

    if (_fieldsListEntityNoRefLength > 0) return true;

    return null;
  }

  FutureOr<List<O>> resolveEntities(
    Transaction transaction,
    Iterable<Map<String, dynamic>?>? results, {
    EntityResolutionRules? resolutionRules,
  }) {
    if (results == null) return <O>[];

    if (results is List && results.isEmpty) return <O>[];

    final resolutionRulesResolved = resolveEntityResolutionRules(
      resolutionRules,
    );

    List<Map<String, dynamic>> entries;
    if (results is! Iterable<Map<String, dynamic>>) {
      entries = results.nonNulls.toList();
    } else {
      entries = results is List<Map<String, dynamic>>
          ? results
          : results.toList();
    }

    // The encrypted fields, decrypted before the entities are built (the
    // single path of the loaded rows; not `EntityHandler.createFromMap`,
    // also used for JSON input, never encrypted).
    var fieldsEncryption = repositoryAdapter.fieldsEncryption;
    if (fieldsEncryption != null) {
      entries = fieldsEncryption.decryptRows(entries);
    }

    var fieldsListEntity = _fieldsListEntity;

    if (fieldsListEntity.isNotEmpty) {
      var retTableScheme = repositoryAdapter.getTableScheme();
      var retRelationshipFields = _getRelationshipFields(
        fieldsListEntity,
        retTableScheme,
      );

      var ret = retTableScheme
          .resolveOther<List<O>, Map<String, TableRelationshipReference>>(
            retRelationshipFields,
            (tableScheme, relationshipFields) {
              if (relationshipFields.isNotEmpty) {
                var resolveRelationshipsFields = _resolveRelationshipFields(
                  transaction,
                  tableScheme,
                  entries,
                  relationshipFields,
                  fieldsListEntity,
                  resolutionRulesResolved,
                );

                return resolveRelationshipsFields.resolveWith(
                  () => _resolveEntitiesSubEntities(
                    transaction,
                    resolutionRulesResolved,
                    entries,
                  ),
                );
              } else {
                return _resolveEntitiesSubEntities(
                  transaction,
                  resolutionRulesResolved,
                  entries,
                );
              }
            },
          );

      return _resolveEntitiesFutures(transaction, ret);
    } else {
      var ret = _resolveEntitiesSubEntities(
        transaction,
        resolutionRulesResolved,
        entries,
      );
      return _resolveEntitiesFutures(transaction, ret);
    }
  }

  FutureOr<List<O>> _resolveEntitiesFutures(
    Transaction transaction,
    FutureOr<List<O>> entitiesAsync,
  ) {
    if (entitiesAsync is List<O>) {
      transaction.cacheEntities<O>(entitiesAsync, getEntityID);
      return trackEntities(entitiesAsync);
    }

    return entitiesAsync.resolveMapped(
      (e) => e.resolveAll().resolveMapped((entities) {
        transaction.cacheEntities<O>(entities, getEntityID);
        return trackEntities(entities);
      }),
    );
  }

  FutureOr<List<O>> _resolveEntitiesSimple(
    Transaction transaction,
    EntityResolutionRulesResolved resolutionRulesResolved,
    Iterable<Map<String, dynamic>> results,
  ) {
    final entityProvider = TransactionEntityProvider(
      transaction,
      provider,
      resolutionRulesResolved,
    );

    return results.forEachAsync((e) {
      // ignore: discarded_futures
      return entityHandler.createFromMap(
        e,
        entityProvider: entityProvider,
        entityCache: transaction,
        entityRepositoryProvider: provider,
        entityHandlerProvider: entityHandler.provider,
        resolutionRules: resolutionRulesResolved,
      );
    });
  }

  FutureOr<List<O>> _resolveEntitiesSubEntities(
    Transaction transaction,
    EntityResolutionRulesResolved resolutionRulesResolved,
    List<Map<String, dynamic>> results,
  ) {
    if (_fieldsEntity.isEmpty) {
      return _resolveEntitiesSimple(
        transaction,
        resolutionRulesResolved,
        results,
      );
    }

    if (results.length == 1) {
      return _resolveEntitiesSimple(
        transaction,
        resolutionRulesResolved,
        results,
      );
    }

    var fieldsEntityRepositories = _resolveFieldsEntityRepositories(
      resolutionRulesResolved,
    );

    if (fieldsEntityRepositories.isEmpty) {
      return _resolveEntitiesSimple(
        transaction,
        resolutionRulesResolved,
        results,
      );
    }

    var fieldsEntitiesAsync = _fieldsEntityColumnsAll().resolveMapped((
      fieldsColumns,
    ) {
      return fieldsEntityRepositories.entries
          .forEachAsync((e) {
            var field = e.key;
            var repo = e.value;

            var tableColumn = fieldsColumns[field]!;

            var ids = results.map((e) => e[tableColumn]).toList();
            var idsUniques = ids.nonNulls.toSet().toList();

            var entities = repo
                .selectByIDs(
                  idsUniques,
                  transaction: transaction,
                  resolutionRules: resolutionRulesResolved,
                )
                .resolveMapped(
                  (entities) => idsUniques
                      .mapIndexed((i, id) => MapEntry(id, entities[i]))
                      .toList(),
                );

            return MapEntry(tableColumn, entities);
          })
          .resolveMapped((l) => l.resolveAllValues());
    });

    return fieldsEntitiesAsync.resolveMapped((fieldsEntities) {
      for (var e in fieldsEntities) {
        var field = e.key;
        var fieldEntities = Map.fromEntries(e.value);

        var length = results.length;

        for (var i = 0; i < length; ++i) {
          var result = results[i];
          var entityId = result[field];
          var entity = fieldEntities[entityId];
          if (entity != null) {
            result[field] = entity;
          }
        }
      }

      return _resolveEntitiesSimple(
        transaction,
        resolutionRulesResolved,
        results,
      );
    });
  }

  Map<String, String>? _fieldsEntityColumnsAllCache;

  FutureOr<Map<String, String>> _fieldsEntityColumnsAll() {
    var fieldsColumns = _fieldsEntityColumnsAllCache;
    if (fieldsColumns != null) return fieldsColumns;

    return _fieldsEntityRepositoriesAll()
        .map((f, _) => MapEntry(f, _resolveEntityFieldToTableColumn(f)))
        .resolveAllValues()
        .resolveMapped((fieldsColumns) {
          _fieldsEntityColumnsAllCache = fieldsColumns;
          return fieldsColumns;
        });
  }

  Map<String, TypeInfo> get _fieldsEntity =>
      entityHandler.fieldsWithTypeEntityOrReference();

  Map<String, TypeInfo> get _fieldsEntityRef =>
      entityHandler.fieldsWithEntityReference();

  int? _fieldsEntityNoRefLengthCache;

  int get _fieldsEntityNoRefLength => _fieldsEntityNoRefLengthCache ??=
      _fieldsEntity.length - _fieldsEntityRef.length;

  Map<String, TypeInfo> get _fieldsListEntity =>
      entityHandler.fieldsWithTypeListEntityOrReference();

  Map<String, TypeInfo> get _fieldsListEntityRef =>
      entityHandler.fieldsWithEntityReferenceList();

  int? _fieldsListEntityNoRefLengthCache;

  int get _fieldsListEntityNoRefLength => _fieldsListEntityNoRefLengthCache ??=
      _fieldsListEntity.length - _fieldsListEntityRef.length;

  /// The [EntityRepository] of each entity field (by field name), for the
  /// fields whose repository resolves. The entity fields are fixed per
  /// [entityHandler], so the (provider lookup) resolution is done once and
  /// reused by every select that resolves the sub-entities.
  Map<String, EntityRepository<Object>>? _fieldsEntityRepositoriesCache;

  /// The [EntityRepository] of each entity field (see
  /// [_fieldsEntityRepositoriesCache]).
  Map<String, EntityRepository<Object>> _fieldsEntityRepositoriesAll() =>
      _fieldsEntityRepositoriesCache ??= _fieldsEntity.entries
          .map((e) {
            var repo = _resolveEntityRepository(e.value);
            return repo != null ? MapEntry(e.key, repo) : null;
          })
          .nonNulls
          .toMapFromEntries();

  Map<String, EntityRepository<Object>> _resolveFieldsEntityRepositories(
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    if (resolutionRulesResolved.isInnocuous && _fieldsEntityNoRefLength == 0) {
      return {};
    }

    final fieldsEntity = _fieldsEntity;

    return _fieldsEntityRepositoriesAll().entries
        .map((e) {
          var fieldType = fieldsEntity[e.key]!;
          if (fieldType.isEntityReferenceType) {
            var entityType = fieldType.arguments0!.type;
            var eagerEntityType = resolutionRulesResolved.isEagerEntityType(
              entityType,
            );
            if (!eagerEntityType) return null;
          }
          return e;
        })
        .nonNulls
        .toMapFromEntries();
  }

  FutureOr<List<bool>> _resolveRelationshipFields(
    Transaction transaction,
    TableScheme tableScheme,
    List<Map<String, dynamic>> results,
    Map<String, TableRelationshipReference> relationshipFields,
    Map<String, TypeInfo> fieldsListEntity,
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    var idFieldName = tableScheme.idFieldName!;
    var ids = results.map((e) => e[idFieldName]).toList();

    var databaseAdapter = repositoryAdapter.databaseAdapter;
    if (databaseAdapter.isClosed) {
      throw StateError("Closed `DBAdapter`: $databaseAdapter");
    }

    return relationshipFields.entries.forEachAsync((e) {
      final String fieldName = e.key;
      final TableRelationshipReference tableRelationshipReference = e.value;

      final fieldType = fieldsListEntity[fieldName]!;
      final targetTable = tableRelationshipReference.targetTable;

      final targetRepositoryAdapter =
          databaseAdapter.getRepositoryAdapterByTableName(targetTable) ??
          (throw StateError(
            "Can't find `DBRepositoryAdapter` for target table: $targetTable",
          ));

      final targetType = targetRepositoryAdapter.type;

      final targetEntityRepository =
          provider.getEntityRepositoryByType(targetType) ??
          (throw StateError(
            "Can't find `EntityRepository` for target type: $targetType (`$targetTable`)",
          ));

      final targetEntityHandler = targetEntityRepository.entityHandler;

      bool resolveRelationshipEntities(Map<dynamic, List> relationships) {
        for (var r in results) {
          var id = r[idFieldName];

          var values =
              relationships[id] ??
              targetEntityHandler.castList(<dynamic>[], targetType)!;

          r[fieldName] = values;
        }

        return true;
      }

      // ignore: discarded_futures
      var relationshipsAsync = selectRelationships(
        null,
        fieldName,
        oIds: ids,
        fieldType: fieldType,
        transaction: transaction,
      );

      // ignore: discarded_futures
      return relationshipsAsync.resolveMapped((relationships) {
        if (relationships.isEmpty) {
          return resolveRelationshipEntities({});
        }

        if (fieldType.isEntityReferenceListType &&
            !resolutionRulesResolved.isEagerEntityType(
              fieldType.arguments0!.type,
            )) {
          var relationshipsEntities = relationships.map(
            (key, value) => MapEntry(key, value.asList),
          );

          return resolveRelationshipEntities(relationshipsEntities);
        }

        var allTargetIds = relationships.values
            .expand((e) => e)
            .toSet()
            .toList();

        // ignore: discarded_futures
        var targetsAsync = targetEntityRepository.selectByIDs(
          allTargetIds,
          transaction: transaction,
          resolutionRules: resolutionRulesResolved,
        );

        // ignore: discarded_futures
        return targetsAsync.resolveMapped((targets) {
          var allTargetsById = Map.fromEntries(
            targets.nonNulls.map(
              (e) => MapEntry(targetEntityRepository.getEntityID(e)!, e),
            ),
          );

          var relationshipsEntities = relationships.map((id, targetIds) {
            var targetEntities = targetIds
                .map((id) => allTargetsById[id])
                .nonNulls
                .toList();

            var targetEntitiesCast = targetEntityHandler.castList(
              targetEntities,
              targetType,
            )!;

            return MapEntry(id, targetEntitiesCast);
          });

          return resolveRelationshipEntities(relationshipsEntities);
        });
      });
    });
  }

  // ignore: unused_element
  String _resolveTableColumnToEntityField(String tableField, [O? o]) {
    var fieldsNames = entityHandler.fieldsNames(o);
    var entityFieldName = entityHandler.resolveFiledName(
      fieldsNames,
      tableField,
    );
    if (entityFieldName == null) {
      throw StateError(
        "Can't resolve the table column `$tableField` to one of the entity `${entityHandler.type}` fields: $fieldsNames",
      );
    }
    return entityFieldName;
  }

  FutureOr<String> _resolveEntityFieldToTableColumn(
    String entityField,
  ) => repositoryAdapter.getTableScheme().resolveMapped((tableScheme) {
    var tableField = tableScheme.resolveTableFieldName(entityField);
    if (tableField == null) {
      throw StateError(
        "Can't resolve entity `${entityHandler.type}` field `$entityField` to one of the table `${tableScheme.name}` columns: ${tableScheme.fieldsNames}",
      );
    }
    return tableField;
  });

  /// The relationship of each list-of-entities field (see
  /// [_getRelationshipFieldsImpl]), by the [TableScheme] they were resolved
  /// from: the key is the `fieldsListEntity` map they were resolved for, and
  /// the value the relationships by field name.
  ///
  /// Resolving them looks up each field's target repository and searches the
  /// scheme's relationship tables; it's needed by every select/store of
  /// entities with list fields. Keyed by the
  /// [TableScheme] (an [Expando], weakly), so a reloaded scheme (e.g. after
  /// a schema change) resolves them again; the `fieldsListEntity` identity
  /// check ensures the cached entry is for the same fields.
  final Expando<
    MapEntry<Map<String, TypeInfo>, Map<String, TableRelationshipReference>>
  >
  _relationshipFieldsCache = Expando();

  FutureOr<Map<String, TableRelationshipReference>> _getRelationshipFields(
    Map<String, TypeInfo> fieldsListEntity, [
    FutureOr<TableScheme>? retTableScheme,
  ]) {
    retTableScheme ??= repositoryAdapter.getTableScheme();

    return retTableScheme.resolveMapped((tableScheme) {
      var cached = _relationshipFieldsCache[tableScheme];

      if (cached != null) {
        if (identical(cached.key, fieldsListEntity)) {
          return cached.value;
        }
      }

      var relationshipFields = _getRelationshipFieldsImpl(
        fieldsListEntity,
        tableScheme,
      );

      _relationshipFieldsCache[tableScheme] = MapEntry(
        fieldsListEntity,
        relationshipFields,
      );

      return relationshipFields;
    });
  }

  Map<String, TableRelationshipReference> _getRelationshipFieldsImpl(
    Map<String, TypeInfo<dynamic>> fieldsListEntity,
    TableScheme tableScheme,
  ) {
    var databaseAdapter = repositoryAdapter.databaseAdapter;

    var entries = fieldsListEntity.entries.map((e) {
      var fieldName = e.key;
      var targetType = e.value.arguments0!.type;

      var targetRepositoryAdapter = databaseAdapter.getRepositoryAdapterByType(
        targetType,
      );
      if (targetRepositoryAdapter == null) return null;

      var relationship = tableScheme.getTableRelationshipReference(
        sourceTable: tableName,
        sourceField: fieldName,
        targetTable: targetRepositoryAdapter.name,
      );
      if (relationship == null) return null;

      return MapEntry(e.key, relationship);
    }).nonNulls;

    var relationshipFields =
        Map<String, TableRelationshipReference>.fromEntries(entries);
    return relationshipFields;
  }

  @override
  bool isStored(O o, {Transaction? transaction}) {
    var id = entityHandler.getID(o);
    return id != null;
  }

  @override
  void checkEntityFields(O o) {
    entityHandler.checkAllFieldsValues(o);

    repositoryAdapter.checkEntityFields(o, entityHandler);
  }

  @override
  FutureOr<dynamic> store(O o, {Transaction? transaction}) =>
      _storeImpl(o, transaction, null);

  FutureOr<dynamic> _storeImpl(
    O o,
    Transaction? transaction,
    TransactionOperation? parentOperation,
  ) {
    checkNotClosed();

    checkEntityFields(o);

    if (isStored(o, transaction: transaction)) {
      return _update(o, transaction, parentOperation, true);
    }

    var canPropagate = hasReferencedEntities(
      resolveEntityResolutionRules(EntityResolutionRules.instanceAllEager),
    );

    var op = TransactionOperationStore(
      name,
      canPropagate,
      operationExecutor,
      o,
      transaction: transaction,
      parentOperation: parentOperation,
    );

    try {
      var idFieldsName = entityHandler.idFieldName(o);
      var fields = entityHandler.getFields(o);

      return repositoryAdapter.doInsert(
        op,
        o,
        fields,
        idFieldName: idFieldsName,
        preFinish: (id) {
          entityHandler.setID(o, id);

          trackEntity(o, stored: true);
          return id; // pre-finish
        },
      );
    } catch (e, s) {
      var message =
          'store> '
          'o: ${entityHandler.describeEntity(o)} ; '
          'transaction: $transaction ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  FutureOr<dynamic> _update(
    O o,
    Transaction? transaction,
    TransactionOperation? parentOperation,
    bool allowAutoInsert,
  ) {
    var canPropagate = hasReferencedEntities(
      resolveEntityResolutionRules(EntityResolutionRules.instanceAllEager),
    );

    var op = TransactionOperationUpdate(
      name,
      canPropagate,
      operationExecutor,
      o,
      transaction: transaction,
      parentOperation: parentOperation,
    );

    var idFieldsName = entityHandler.idFieldName(o);
    var id = entityHandler.getID(o);
    var fields = entityHandler.getFields(o);

    var changedFields = getEntityChangedFields(o);
    if (changedFields != null) {
      if (changedFields.isEmpty) {
        trackEntity(o);
        return op.finish(id);
      }

      fields.removeWhere((key, value) => !changedFields.contains(key));
    }

    return repositoryAdapter.doUpdate(
      op,
      o,
      id,
      fields,
      idFieldName: idFieldsName,
      allowAutoInsert: allowAutoInsert,
      preFinish: (id) {
        trackEntity(o, stored: true);
        return id; // pre-finish
      },
    );
  }

  /// The [entries] of a restore with their encrypted values decrypted
  /// (`DBEntityFieldsEncryption.decryptRestoredEntries`): stored, they're
  /// encrypted again.
  @override
  Iterable<Map<String, dynamic>> decryptRestoredEntries(
    Iterable<Map<String, dynamic>> entries,
  ) =>
      repositoryAdapter.fieldsEncryption?.decryptRestoredEntries(entries) ??
      entries;

  /// Encrypts the plain values stored in the `EntityField.encrypted()`
  /// fields: values stored before the field was encrypted (or with no
  /// [EntityFieldCipher], in development). Returns the number of entities
  /// updated (`0` when run again).
  ///
  /// A [store] doesn't encrypt them: loaded, a plain value is the entity's
  /// value, and an unchanged field is not stored again. So the rows are read
  /// as stored ([batchSize] per select, by ID), and only the plain fields of
  /// each entity are updated (encrypted by `DBRepositoryAdapter.doUpdate`).
  ///
  /// - Throws a [StateError] without an [EntityFieldCipher.global].
  Future<int> encryptPlainFields({int batchSize = 200}) async {
    checkNotClosed();

    var fieldsEncryption = repositoryAdapter.fieldsEncryption;
    if (fieldsEncryption == null) return 0;

    if (EntityFieldCipher.global == null) {
      throw StateError(
        "Can't encrypt the plain fields of `$name`: no `EntityFieldCipher` "
        "configured (`${EntityFieldCipherAESGCM.configKey}`)",
      );
    }

    if (batchSize < 1) batchSize = 1;

    var idFieldName = entityHandler.idFieldName();
    var tableScheme = await repositoryAdapter.getTableScheme();
    var idColumn = tableScheme.idFieldName ?? idFieldName;

    var updated = 0;

    for (var offset = 0; ; offset += batchSize) {
      final (op, _) = newSelectOperation(
        null,
        ConditionANY(),
        EntityResolutionRules.innocuous,
      );

      // The rows as stored: not `resolveEntities` (decrypts them).
      var rows = await repositoryAdapter.doSelectAll<Map<String, dynamic>>(
        op,
        limit: batchSize,
        offset: offset,
        orderByID: true,
        preFinish: (rows) => rows.map((r) => Map.of(r)).toList(),
      );

      for (var row in rows) {
        var plainFields = fieldsEncryption.plainFieldsOfRow(row);
        if (plainFields.isEmpty) continue;

        var id = row[idColumn] ?? row[idFieldName];
        if (id == null) continue;

        // Re-loaded (only this entity: `innocuous`), and its CURRENT values
        // stored, not the batch row's: a value changed since the batch was
        // read is not overwritten with the old one (and is encrypted again).
        var o = await selectByID(
          id,
          resolutionRules: EntityResolutionRules.innocuous,
        );
        if (o == null) continue;

        var currentFields = <String, dynamic>{
          for (var f in plainFields.keys) f: entityHandler.getField(o, f),
        };

        var opUpdate = TransactionOperationUpdate(
          name,
          false,
          operationExecutor,
          o,
        );

        await repositoryAdapter.doUpdate(
          opUpdate,
          o,
          id,
          currentFields,
          idFieldName: idFieldName,
          preFinish: (id) {
            trackEntity(o, stored: true);
            return id; // pre-finish
          },
        );

        ++updated;
      }

      if (rows.length < batchSize) break;
    }

    if (updated > 0) {
      _log.info(
        'Encrypted the plain fields of $updated `$name` entities: '
        '${fieldsEncryption.encryptedFields.toList()}',
      );
    }

    return updated;
  }

  @override
  FutureOr<bool> setRelationship<E extends Object>(
    O o,
    String field,
    List<E> values, {
    TypeInfo? fieldType,
    Transaction? transaction,
  }) {
    throw UnsupportedError("Relationship not supported for: $this");
  }

  @override
  FutureOr<Iterable<dynamic>> selectRelationship<E>(
    O? o,
    String field, {
    Object? oId,
    TypeInfo? fieldType,
    Transaction? transaction,
  }) => <dynamic>[];

  @override
  FutureOr<Map<dynamic, Iterable<dynamic>>> selectRelationships<E>(
    List<O>? os,
    String field, {
    List<dynamic>? oIds,
    TypeInfo? fieldType,
    Transaction? transaction,
  }) => <dynamic, Iterable<dynamic>>{};

  EntityRepository<E>? _resolveEntityRepository<E extends Object>(
    TypeInfo type,
  ) {
    var entityRepository = entityHandler.getEntityRepositoryByTypeInfo(
      type,
      entityRepositoryProvider: provider,
      entityHandlerProvider: entityHandler.provider,
    );
    if (entityRepository != null) {
      return entityRepository as EntityRepository<E>;
    }

    var entityType = type.entityType;
    if (entityType == null) return null;

    var typeEntityHandler = entityHandler.getEntityHandler(type: entityType);

    if (typeEntityHandler != null) {
      entityRepository = typeEntityHandler.getEntityRepositoryByType(
        entityType,
        entityRepositoryProvider: provider,
        entityHandlerProvider: entityHandler.provider,
      );
      if (entityRepository != null) {
        return entityRepository as EntityRepository<E>;
      }
    }

    return null;
  }

  @override
  FutureOr<List<dynamic>> storeAll(Iterable<O> os, {Transaction? transaction}) {
    checkNotClosed();

    return Transaction.executeBlock((transaction) {
      var result = os
          .map((o) => store(o, transaction: transaction))
          .toList(growable: false)
          .resolveAll();

      return result;
    }, transaction: transaction);
  }

  @override
  FutureOr<Iterable<O>> delete(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    checkNotClosed();

    var canPropagate = hasReferencedEntities(
      resolveEntityResolutionRules(null),
    );

    var op = TransactionOperationDelete(
      name,
      canPropagate,
      operationExecutor,
      matcher,
      transaction: transaction,
    );

    try {
      return repositoryAdapter.doDelete(
        op,
        matcher,
        parameters: parameters,
        positionalParameters: positionalParameters,
        namedParameters: namedParameters,
        preFinish: (results) {
          return resolveEntities(op.transaction, results).resolveMapped((
            entities,
          ) {
            untrackEntities(entities, deleted: true);
            return entities;
          });
        },
      );
    } catch (e, s) {
      if (e is EncryptedFieldConditionError) {
        // The condition (and its parameters) may have a secret: not logged
        // (nor in the operation, logged by its transaction).
        op.redactMatcher = true;
        _log.severe('delete> @ $name', e, s);
        rethrow;
      }

      var message =
          'delete> '
          'matcher: $matcher ; '
          'parameters: $parameters ; '
          'positionalParameters: $positionalParameters ; '
          'namedParameters: $namedParameters ; '
          'op: $op';
      _log.severe(message, e, s);
      rethrow;
    }
  }

  @override
  String toString() {
    var info = information();
    return '$runtimeTypeNameUnsafe[$name]@${provider.runtimeTypeNameUnsafe}$info';
  }
}

extension EntityRepositoryDBExtension on EntityRepository {
  bool isSameEntityManager(EntityRepository other) {
    return entityManager == other.entityManager;
  }

  Object get entityManager {
    final self = this;
    if (self is DBEntityRepository) {
      return self.repositoryAdapter.databaseAdapter;
    } else {
      return self.provider;
    }
  }
}

/// Base class for [EntityRepositoryProvider] with [DBAdapter]s.
abstract class DBEntityRepositoryProvider<A extends DBAdapter>
    extends EntityRepositoryProvider {
  String? get workingPath => null;

  Map<String, dynamic> get adapterConfig;

  A? _adapter;

  FutureOr<A> get adapter {
    var adapter = _adapter;
    if (adapter != null) return adapter;
    return buildAdapter().resolveMapped((adapter) {
      _adapter = adapter;
      return adapter;
    });
  }

  FutureOr<A> buildAdapter() => DBAdapter.fromConfig(
    adapterConfig,
    parentRepositoryProvider: this,
    workingPath: workingPath,
  );

  @override
  FutureOr<List<Initializable>> initializeDependencies() {
    return requiredEntityRepositoryProviders().resolveOther(
      requiredAdapters(),
      (requiredRepoProviders, requiredAdapters) {
        var dependencies = [...requiredRepoProviders, ...requiredAdapters];
        return dependencies;
      },
    );
  }

  @override
  FutureOr<InitializationResult> initialize() {
    return adapter.resolveMapped((adapter) {
      var repositories = buildRepositories(adapter);

      var duplicatedError = _checkDuplicatedRepositories(repositories);
      if (duplicatedError != null) return duplicatedError;

      return extraDependencies().resolveMapped((extraDependencies) {
        return InitializationResult.ok(
          this,
          dependencies: [adapter, ...repositories, ...extraDependencies],
        );
      });
    });
  }

  InitializationResult? _checkDuplicatedRepositories(
    List<EntityRepository<Object>> repositories,
  ) {
    var repositoriesByType = repositories.groupBy((r) => (r.type, r.name));

    var duplicatedRepositoriesGroups = repositoriesByType.entries
        .where((e) => e.value.length > 1)
        .toList();

    if (duplicatedRepositoriesGroups.isEmpty) return null;

    _log.warning("Duplicated repositores on: $this");

    for (var e in duplicatedRepositoriesGroups) {
      var repoType = e.key.$1;
      var repoName = e.key.$2;
      var repos = e.value;
      _log.warning(
        "Found duplicated repositores for `$repoType` (`$repoName`):\n  -- ${repos.join('\n  -- ')}",
      );
    }

    var duplicatedRepos = duplicatedRepositoriesGroups.expand((e) => e.value);

    return InitializationResult.error(
      this,
      "Duplicated repositories:\n  -- ${duplicatedRepos.join('\n  -- ')}",
    );
  }

  /// List of adapters that need to be initialized to [buildRepositories].
  FutureOr<List<DBAdapter>> requiredAdapters() => <DBAdapter>[];

  /// List of [EntityRepositoryProvider] that need to be initialized to [buildRepositories].
  FutureOr<List<EntityRepositoryProvider>>
  requiredEntityRepositoryProviders() => <EntityRepositoryProvider>[];

  /// Builds the [EntityRepository], called by [initialize].
  /// See [extraDependencies].
  List<EntityRepository> buildRepositories(A adapter);

  /// Some extra [Initializable] dependencies to be initialized after [initialize].
  /// See [initializeDependencies].
  FutureOr<List<Initializable>> extraDependencies() => <Initializable>[];

  @override
  bool close() {
    if (!super.close()) return false;

    _adapter?.close();
    _adapter = null;

    return true;
  }
}

/// A [DBAdapter] [Exception].
class DBAdapterException implements DBException, WithRuntimeTypeNameSafe {
  @override
  String get runtimeTypeNameSafe => 'DBAdapterException';

  /// The type of the exception.
  final String type;

  /// The exception message.
  @override
  final String message;

  /// The parent error/exception.
  /// Usually the native [Exception] or [Error] of the database.
  final Object? parentError;
  final StackTrace? parentStackTrace;

  /// The previous error in the same [Transaction].
  /// - Note: Not always detected or supported.
  final Object? previousError;

  /// The operation that caused the [Exception].
  @override
  final Object? operation;

  DBAdapterException(
    this.type,
    this.message, {
    this.parentError,
    this.parentStackTrace,
    this.operation,
    this.previousError,
  }) : super();

  String? resolveToString(Object? o, {String indent = '-- '}) {
    if (o == null) {
      return null;
    } else if (o is Iterable) {
      return '$indent${o.map(resolveToString).nonNulls.join('\n$indent')}';
    } else if (o is TransactionOperation) {
      return o.toString();
    } else if (o is Function()) {
      return resolveToString(o());
    } else {
      return o.toString();
    }
  }

  @override
  String toString() {
    var s = '$runtimeTypeNameSafe[$type]: $message';

    if (operation != null) {
      var operationStr = resolveToString(operation, indent: '    -- ');
      s += '\n  -- Operation>>\n$operationStr';
    }

    if (parentError != null) {
      s +=
          '\n  -- Parent ERROR>> [${parentError.runtimeTypeNameUnsafe}] $parentError';
    }

    if (previousError != null) {
      s +=
          '\n  -- Previous ERROR>> [${previousError.runtimeTypeNameUnsafe}] $previousError';
    }

    return s;
  }
}
