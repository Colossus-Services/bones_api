import 'dart:math' show Random;

import 'package:async_extension/async_extension.dart';
import 'package:docker_commander/docker_commander.dart';
import 'package:logging/logging.dart' as logging;

import 'bones_api_base.dart';
import 'bones_api_config.dart';
import 'bones_api_entity.dart';
import 'bones_api_entity_db_memory.dart';
import 'bones_api_entity_db_sql.dart';
import 'bones_api_extension.dart';
import 'bones_api_root_starter.dart';
import 'bones_api_utils.dart';
import 'bones_api_utils_collections.dart';

final _log = logging.Logger('APITestConfig');

/// An [APIRoot] test configuration.
class APITestConfig {
  final Map<String, dynamic> apiConfigMap;

  APITestConfig(Map<String, dynamic> apiConfig)
    : apiConfigMap = deepCopyMap<String, dynamic>(apiConfig)!;

  /// Resolves if this configuration test is supported.
  /// See [isSupported].
  FutureOr<bool> resolveSupported() => true;

  /// Returns `true` if this test configuration is supported.
  /// See [isUnsupported].
  bool get isSupported => true;

  /// Alias to ![isSupported];
  bool get isUnsupported => !isSupported;

  /// If [isUnsupported] is `true` should return a reason message.
  /// This can be used in tests to show the `skip` reason.
  String? get unsupportedReason => isUnsupported ? 'Unsupported: $this' : null;

  /// Returns `true` if already started.
  bool get isStarted => true;

  /// Returns `true` if starting.
  bool get isStarting => false;

  /// The start operation.
  FutureOr<bool> start() => true;

  /// Returns `true` if stopped.
  bool get isStopped => false;

  /// The stop operation.
  FutureOr<bool> stop() => true;

  @override
  String toString() => '$runtimeTypeNameUnsafe$apiConfigMap';

  /// Creates an [APIRootStarter] using this [APITestConfig] as pre-initialization and stopper.
  APIRootStarter<A> createAPIRootStarter<A extends APIRoot>(
    A Function(APIConfig? apiConfig) apiRootInstantiator,
  ) {
    return APIRootStarter.fromInstantiator(
      apiRootInstantiator,
      apiConfig: () => APIConfig(apiConfigMap),
      preInitializer: () => start(), // ignore: discarded_futures
      stopper: () => stop(), // ignore: discarded_futures
    );
  }
}

extension APITestConfigExtension on Iterable<APITestConfig> {
  FutureOr<List<bool>> resolveSupported() =>
      map((e) => e.resolveSupported()).resolveAll();
}

/// A base implementation of an [APITestConfig]. See [startImpl] and [stopImpl].
mixin APITestConfigBase on APITestConfig {
  bool? _supported;

  /// Resolves if this configuration test is supported.
  /// See [isSupported].
  @override
  FutureOr<bool> resolveSupported() {
    var supported = _supported;
    if (supported != null) return supported;

    return resolveSupportedImpl().resolveMapped((ok) {
      _supported = ok;
      return ok;
    });
  }

  /// The [resolveSupported] implementation.
  FutureOr<bool> resolveSupportedImpl() => true;

  @override
  bool get isSupported => _supported ?? false;

  @override
  bool get isStarted => _started ?? false;

  @override
  bool get isStarting {
    var started = _started;
    return started != null && !started;
  }

  bool? _started;

  @override
  FutureOr<bool> start() {
    if (isStarted) {
      throw StateError("Already started!");
    } else if (isStarting) {
      throw StateError("Already starting!");
    }

    return startImpl();
  }

  /// The [start] implementation.
  FutureOr<bool> startImpl();

  @override
  bool get isStopped => _stopped;

  bool _stopped = false;

  @override
  FutureOr<bool> stop() async {
    if (_started == null) return false;
    if (_stopped) return true;

    bool ok = await stopImpl();

    _stopped = true;

    _log.info('** STOPPED[$ok]> $this');
    return ok;
  }

  /// The [stop] implementation.
  FutureOr<bool> stopImpl();
}

/// An [APITestConfig] for `Docker` containers.
abstract class APITestConfigDocker<C extends DockerContainer>
    extends APITestConfig
    with APITestConfigBase {
  /// The [DockerHost] for [DockerCommander].
  DockerHost dockerHost;

  APITestConfigDocker(this.dockerHost, Map<String, dynamic> apiConfigMap)
    : super(apiConfigMap);

  /// The [DockerContainer] that was started.
  C? container;

  @override
  FutureOr<bool> resolveSupportedImpl() =>
      DockerHost.isDaemonRunning(dockerHost);

  @override
  String? get unsupportedReason =>
      isUnsupported ? 'Docker Daemon NOT running!' : null;

  @override
  Future<bool> startImpl() async {
    _started = false;

    var dockerCommander = DockerCommander(dockerHost);

    await dockerCommander.ensureInitialized();

    var daemonOk = await dockerCommander.isDaemonRunning();
    if (!daemonOk) {
      throw StateError("Docker Daemon not running!");
    }

    _log.info('** Creating container... >> $this');

    var container = this.container = await createContainer(dockerCommander);

    var ready = await container.waitReady();
    if (!ready) {
      // The output is what explains a container that isn't ready, shared
      // or not:
      _logContainerOutput(container, logging.Level.SEVERE);
      throw StateError("Container not ready!");
    }

    _started = true;

    if (container.isShared) {
      // A shared container (see `DockerRunOptions.reuse`) serves every
      // configuration of the run: dumping its output on each start would
      // log the same (and, as the other configurations use it, growing)
      // output once per configuration.
      _log.info(
        'Container $container: shared${container.isReused ? ' (attached)' : ''}'
        ', output not logged (STDOUT: ${container.stdout?.entriesLength ?? 0}'
        ' entries, STDERR: ${container.stderr?.entriesLength ?? 0} entries)',
      );
    } else {
      _logContainerOutput(container, logging.Level.INFO);
    }

    _log.info('** STARTED> $this');

    return true;
  }

  /// Logs the whole STDOUT and STDERR of [container] at [level]. Used by
  /// [startImpl]: on every start of a container of its own, and on a
  /// container that isn't ready (also a shared one), for the diagnosis.
  void _logContainerOutput(C container, logging.Level level) {
    var logsStdout = container.stdout?.asString;
    var logsStderr = container.stderr?.asString;

    _log.log(
      level,
      'Container $container LOGS:\n'
      '<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<< [LOGS STDOUT]\n'
      '$logsStdout\n'
      '======================================================== [LOGS STDERR]\n'
      '$logsStderr\n'
      '>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>> [LOGS END]',
    );
  }

  /// [DockerContainer] creation implementation.
  Future<C> createContainer(DockerCommander dockerCommander);

  @override
  FutureOr<bool> stopImpl() => stopContainer();

  /// The timeout to stop the [container].
  Duration get stopContainerTimeout => Duration(seconds: 60);

  /// Stops the [container]. Called by [stopImpl].
  FutureOr<bool> stopContainer() {
    var container = this.container;
    if (container == null) return false;
    return container.stop(timeout: stopContainerTimeout);
  }

  /// The STDOUT [Output] of the [container].
  Output? get stdout => container?.stdout;

  /// The [stdout] as [String].
  String get stdoutAsString => stdout?.asString ?? '';

  /// The STDERR [Output] of the [container].
  Output? get stderr => container?.stderr;

  /// The [stderr] as [String].
  String get stderrAsString => stderr?.asString ?? '';
}

/// Mixin for [APITestConfig] with DB configuration.
mixin APITestConfigDBMixin {
  /// The DB type/name.
  String get dbType;

  /// The database configuration [Map].
  Map<String, dynamic> get dbConfig;

  /// The [dbConfig] `username`.
  String get dbUser => dbConfig['username'] ?? dbConfig['user'];

  /// The [dbConfig] `password`.
  String get dbPass =>
      (dbConfig['password'] ?? dbConfig['pass'] ?? '').toString();

  /// The [dbConfig] `database` name.
  String get dbName => dbConfig['database'] ?? dbConfig['db'];

  /// The [dbConfig] `port` (database exposed port for connections).
  FutureOr<int> get dbPort {
    var port = dbConfig['port'];

    if (port is String) {
      port = int.tryParse(port.trim()) ?? 0;
    }

    if (port is int) {
      if (port > 0) return port;

      if (port > -1000) {
        port = 5000;
      } else {
        port = -port;
      }

      return resolveFreePort(port).then((p) {
        dbConfig['port'] = p;
        return p;
      });
    } else if (port == null || port == '?' || port == '*') {
      return resolveFreePort(5000).then((p) {
        dbConfig['port'] = p;
        return p;
      });
    }

    throw StateError("Can't resolve `dbPort`: $port");
  }

  /// Resolves the database port.
  FutureOr<int> resolveDbPort(int port) =>
      resolveFreePort(port).resolveMapped((p) {
        dbConfig['port'] = p;
        return p;
      });

  /// Resolves a free-port to use for the database.
  FutureOr<int> resolveFreePort(int port);

  /// List the database tables names.
  FutureOr<List<String>> listTables() =>
      throw UnsupportedError("`listTables` not implemented");
}

/// A base class for [APITestConfig] with database.
abstract class APITestConfigDB extends APITestConfig with APITestConfigDBMixin {
  @override
  final String dbType;

  APITestConfigDB(this.dbType, Map<String, dynamic> apiConfig)
    : super(apiConfig);
}

@Deprecated("Renamed to 'APITestConfigDBSQLMemory'")
typedef APITestConfigDBMemory = APITestConfigDBSQLMemory;

/// A [APITestConfig] with in-memory database.
class APITestConfigDBSQLMemory extends APITestConfigDB with APITestConfigBase {
  final EntityRepositoryProvider? parentRepositoryProvider;

  APITestConfigDBSQLMemory(
    Map<String, dynamic> apiConfig, {
    this.parentRepositoryProvider,
  }) : super('memory', apiConfig);

  @override
  Map<String, dynamic> get dbConfig =>
      apiConfigMap.getAsMap('db')?['sql.memory'];

  @override
  FutureOr<int> resolveFreePort(int port) => 5000;

  DBSQLMemoryAdapter? sqlAdapter;

  @override
  FutureOr<bool> startImpl() {
    _started = false;

    sqlAdapter = DBSQLMemoryAdapter(
      parentRepositoryProvider: parentRepositoryProvider,
    );

    _log.info('** STARTED> $this');

    _started = true;

    return true;
  }

  @override
  FutureOr<bool> stopImpl() {
    var sqlAdapter = this.sqlAdapter;
    if (sqlAdapter == null) return true;

    this.sqlAdapter = null;

    return sqlAdapter.close().resolveWithValue(true);
  }

  @override
  Future<List<String>> listTables() async {
    var sqlAdapter = this.sqlAdapter!;

    var allRepositories = sqlAdapter.allRepositories().values.toList();

    var tables = allRepositories.map((e) => e.name).toList();

    var tablesSchemes = await tables
        .map((t) => sqlAdapter.getTableScheme(t))
        .toList()
        .resolveAll();

    var relationshipTables = tablesSchemes.nonNulls.expand(
      (e) => e.tableRelationshipReference.values.expand((e) => e),
    );

    var allTables = [
      ...tables,
      ...relationshipTables.map((e) => e.relationshipTable),
    ];

    return allTables;
  }
}

/// Mixin for [APITestConfig] with DB configuration + SQL.
mixin APITestConfigDBSQLMixin on APITestConfigDBMixin {
  /// Runs a SQL in the DB. The SQL shouldn't have multiple lines.
  Future<String?> runSQL(String sqlInline);

  /// Perform a create table SQL.
  Future<List<String?>> createTableSQL(String sqls) async {
    var list = DBSQLAdapter.extractTableSQLs(sqls);
    if (list.isEmpty) return <String>[];

    var results = Future.wait(list.map(runSQL));
    return results;
  }
}

/// A base class for [APITestConfig] with database with SQL.
abstract class APITestConfigDBSQL extends APITestConfigDB {
  APITestConfigDBSQL(super.dbType, super.apiConfig);

  /// Runs a SQL in the DB. The SQL shouldn't have multiple lines.
  Future<String?> runSQL(String sqlInline);

  /// Perform a create table SQL.
  Future<List<String?>> createTableSQL(String sqls) async {
    var list = DBSQLAdapter.extractTableSQLs(sqls);
    if (list.isEmpty) return <String>[];

    var results = Future.wait(list.map(runSQL));
    return results;
  }
}

/// A base class for [APITestConfig] `Docker` database containers.
abstract class APITestConfigDockerDB<C extends DockerContainer>
    extends APITestConfigDocker<C>
    with APITestConfigDBMixin
    implements APITestConfigDB, WithRuntimeTypeNameSafe {
  /// The DB type/name.
  @override
  final String dbType;

  /// The container name prefix.
  final String containerNamePrefix;

  /// If `true` will clean the container after stop. (`docker run --rm`)
  final bool cleanContainer;

  /// If `true`, Docker chooses a free host port for the database when the
  /// container starts, and it is written to the `port` of [dbConfig].
  /// Free of races between tests running in parallel, unlike a port
  /// resolved before starting the container (see [dbPort]).
  final bool dockerChosenPort;

  /// Further `docker run` options for the container: tmpfs, labels,
  /// resources, health check...
  final DockerRunOptions? runOptions;

  /// If `true`, the test files of a `dart test` run share one database
  /// container, each with a database of its own, instead of each starting
  /// a container (and waiting for it).
  ///
  /// - `dart test` runs every test file in one process: the container is
  ///   identified by that process ([processId]) and the configuration
  ///   (image, user, password, settings...), started by the first [start]
  ///   (exactly one, even when files start at the same moment) and found by
  ///   the others. See `DockerRunOptions.reuse`.
  /// - It's removed when the process exits, even if killed: see
  ///   `DockerRunOptions.stopWhenProcessExits`.
  /// - Each [start] creates a database with a unique name
  ///   ([sharedDatabaseName]) and points [dbConfig] at it (`database` and
  ///   `port`). [stop] drops it (closing its connections) and releases the
  ///   container, without stopping it.
  /// - The host port is chosen by Docker; [cleanContainer],
  ///   [containerNamePrefix] and [dockerChosenPort] don't apply. Subclasses
  ///   raise the server's connection limit and make the database ephemeral.
  /// - The container's output isn't logged on each start (only when it
  ///   isn't ready), and each configuration keeps at most
  ///   [sharedOutputLimit] lines of it (see [stdout] and [stderr]).
  ///   `APITestConfigDockerPostgreSQL` also ignores `logStatement`.
  /// - `APITestConfigDockerPostgreSQL` requires PostgreSQL 13+ (a numeric
  ///   `version` below it throws an [ArgumentError]): see its
  ///   `sharedMinimumVersion`.
  final bool shared;

  /// The most lines of the [shared] container's output (STDOUT and STDERR,
  /// each) that a configuration keeps (docker_commander's default: 1000).
  /// Every configuration of the run follows the same container, which logs
  /// for all of them: this bounds the memory per configuration. Enough for
  /// the start-up output read to detect the container ready.
  static const int sharedOutputLimit = 200;

  APITestConfigDockerDB(
    DockerHost dockerHost,
    this.dbType,
    Map<String, dynamic> apiConfig, {
    String? containerNamePrefix,
    this.cleanContainer = true,
    this.dockerChosenPort = false,
    this.runOptions,
    this.shared = false,
  }) : containerNamePrefix =
           containerNamePrefix ?? 'api_test_${dbType.trim().toLowerCase()}',
       super(dockerHost, apiConfig);

  static int _containerCounter = 0;

  /// Label of a [shared] container, with the [processId] of the run.
  static const String labelSharedProcess = 'bones_api.test.shared_process';

  /// The ID (`pid`) of this process: the `dart test` run that shares a
  /// container (see [shared]). Implemented by the subclasses, where
  /// `dart:io` is available.
  int get processId =>
      throw UnsupportedError('`shared` requires `processId` (`dart:io` `pid`)');

  /// The [runOptions] for the container, with, if [shared], the options
  /// that share it within this process (see [shared]). Used by the
  /// subclasses' [createDBContainerConfig].
  DockerRunOptions? get containerRunOptions {
    if (!shared) return runOptions;

    var pid = processId;
    return (runOptions ?? DockerRunOptions()).merge(
      DockerRunOptions(
        reuse: true,
        stopWhenProcessExits: pid,
        labels: {labelSharedProcess: '$pid'},
      ),
    );
  }

  /// A random token per isolate (statics aren't shared between isolates,
  /// and each test file of a `dart test` run is an isolate), so isolates of
  /// the same process don't create the same database name. See
  /// [newSharedDatabaseName].
  static final String _isolateToken = Random.secure()
      .nextInt(1 << 32)
      .toRadixString(36);

  /// Counts the databases created by this isolate (see
  /// [newSharedDatabaseName]).
  static int _sharedDatabaseCounter = 0;

  /// Returns a new database name for a [shared] container, unique among the
  /// isolates of this process: `<prefix>_<pid>_<isolate token>_<counter>`.
  /// Only lowercase letters, digits and `_` (a valid name for
  /// `PostgreSQLContainer.createDatabase` and `MySQLContainer.createDatabase`).
  String newSharedDatabaseName() {
    var prefix = containerNamePrefix
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]'), '_')
        .replaceFirst(RegExp(r'^[0-9_]+'), '');
    if (prefix.isEmpty) prefix = 'api_test';
    if (prefix.length > 30) prefix = prefix.substring(0, 30);

    return '${prefix}_${processId}_${_isolateToken}_${++_sharedDatabaseCounter}';
  }

  /// The database of this configuration in the [shared] container, created
  /// by [start] and dropped by [stop], or `null` if not [shared] or not
  /// started.
  String? get sharedDatabaseName => _sharedDatabaseName;
  String? _sharedDatabaseName;

  /// Creates the database [name] in the [shared] [container].
  Future<bool> createSharedDatabase(C container, String name) =>
      throw UnsupportedError(
        '`shared` not supported by $runtimeTypeNameUnsafe',
      );

  /// Drops the database [name] of the [shared] [container], closing its
  /// connections.
  Future<bool> dropSharedDatabase(C container, String name) =>
      throw UnsupportedError(
        '`shared` not supported by $runtimeTypeNameUnsafe',
      );

  @override
  Future<C> createContainer(DockerCommander dockerCommander) async {
    if (shared) {
      return _createSharedContainer(dockerCommander);
    } else if (dockerChosenPort) {
      return _createContainerWithDockerChosenPort(dockerCommander);
    }

    var dbPort = await this.dbPort;

    _log.info(
      'Initializing $dbType container at port: $dbPort (cleanContainer: $cleanContainer)',
    );

    var containerConfig = createDBContainerConfig(dbPort);

    var container = await containerConfig.run(
      dockerCommander,
      name: '${containerNamePrefix}_$dbPort',
      cleanContainer: cleanContainer,
    );

    _log.info('Container initialized: $container');

    return container;
  }

  Future<C> _createContainerWithDockerChosenPort(
    DockerCommander dockerCommander,
  ) async {
    _log.info(
      'Initializing $dbType container at a port chosen by Docker (cleanContainer: $cleanContainer)',
    );

    var containerConfig = createDBContainerConfig(0);

    // Unique, unlike `prefix_port`: a container left by an interrupted run
    // can't take the name.
    var container = await containerConfig.run(
      dockerCommander,
      name:
          '${containerNamePrefix}_${dockerCommander.session}_${++_containerCounter}',
      cleanContainer: cleanContainer,
    );

    var containerPort = containerConfig.containerPorts?.firstOrNull;
    var hostPort = containerPort != null
        ? container.hostPortFor(containerPort)
        : null;

    if (hostPort == null) {
      throw StateError(
        "Can't resolve the host port chosen by Docker for $dbType: $container",
      );
    }

    dbConfig['port'] = hostPort;

    _log.info('Container initialized at port $hostPort: $container');

    return container;
  }

  /// Starts or attaches to the [shared] container, and creates this
  /// configuration's database in it (see [shared]).
  Future<C> _createSharedContainer(DockerCommander dockerCommander) async {
    _log.info('Initializing shared $dbType container (process: $processId)');

    // Before [dbConfig] points at the new database: the container's own
    // database is the configured one, the same for every test file.
    var containerConfig = createDBContainerConfig(0);

    // No name: derived from the configuration, so every test file of this
    // run competes for (and finds) the same container.
    var container = await containerConfig.run(
      dockerCommander,
      outputLimit: sharedOutputLimit,
    );

    var containerPort = containerConfig.containerPorts?.firstOrNull;
    var hostPort = containerPort != null
        ? container.hostPortFor(containerPort)
        : null;

    if (hostPort == null) {
      await container.release();
      throw StateError(
        "Can't resolve the host port of the shared $dbType container: $container",
      );
    }

    var databaseName = newSharedDatabaseName();

    var t0 = DateTime.now();
    if (!await createSharedDatabase(container, databaseName)) {
      // For the diagnosis (the server's errors), before releasing it:
      _logContainerOutput(container, logging.Level.SEVERE);
      await container.release();
      throw StateError(
        "Can't create database `$databaseName` in the shared $dbType container: $container",
      );
    }

    _sharedDatabaseName = databaseName;
    dbConfig['port'] = hostPort;
    dbConfig['database'] = databaseName;

    _log.info(
      'Shared $dbType container ${container.isReused ? 'attached' : 'started'} '
      '(port $hostPort), database `$databaseName` created in '
      '${DateTime.now().difference(t0).inMilliseconds} ms: $container',
    );

    return container;
  }

  /// Stops the [container]; if [shared], drops this configuration's
  /// database and releases the container instead, which keeps running for
  /// the other test files of the run.
  @override
  FutureOr<bool> stopContainer() async {
    var container = this.container;
    if (container == null) return false;

    if (!shared) {
      return container.stop(timeout: stopContainerTimeout);
    }

    var databaseName = _sharedDatabaseName;
    var dropped =
        databaseName == null ||
        await dropSharedDatabase(container, databaseName);
    if (!dropped) {
      _log.warning("Can't drop database `$databaseName` of $container");
    }

    var released = await container.release();
    return dropped && released;
  }

  /// The [DockerContainerConfig] instantiator. A [dbPort] of `0` lets
  /// Docker choose the host port (see [dockerChosenPort]).
  ///
  /// Implementations pass [containerRunOptions] as the options, and apply
  /// their [shared] defaults.
  DockerContainerConfig<C> createDBContainerConfig(int dbPort);
}

/// A base class for [APITestConfigDockerDB] with SQL support.
abstract class APITestConfigDockerDBSQL<C extends DockerContainer>
    extends APITestConfigDockerDB<C>
    with APITestConfigDBSQLMixin
    implements APITestConfigDBSQL, WithRuntimeTypeNameSafe {
  APITestConfigDockerDBSQL(
    super.dockerHost,
    super.dbType,
    super.apiConfig, {
    super.containerNamePrefix,
    super.cleanContainer,
    super.dockerChosenPort,
    super.runOptions,
    super.shared,
  });
}
