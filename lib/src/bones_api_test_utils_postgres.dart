import 'dart:io' show pid;

import 'package:async_extension/async_extension.dart';
import 'package:docker_commander/docker_commander_vm.dart';

import 'bones_api_entity_db_postgres.dart';
import 'bones_api_extension.dart';
import 'bones_api_test_utils_config.dart';
import 'bones_api_test_utils_freeport.dart' as freeport;

/// A [APITestConfigDockerDB] for `PostgreSQL`.
class APITestConfigDockerPostgreSQL
    extends APITestConfigDockerDBSQL<PostgreSQLContainer> {
  @override
  String get runtimeTypeNameSafe => 'APITestConfigDockerPostgreSQL';

  /// Runtime Postgres configuration: `-c port=$postgresPort`
  int? postgresPort;

  /// Runtime Postgres configuration: `-c max_connections=$maxConnections`
  int? maxConnections;

  /// Runtime Postgres configuration: `-c log_statement=$logStatement`.
  ///
  /// Ignored if [shared]: the container runs the statements of every test
  /// file of the run, and every configuration follows its output, so
  /// `log_statement=all` would make each of them receive (and keep) the
  /// statements of all the others. To log statements anyway, pass
  /// `log_statement` in [settings].
  String? logStatement;

  /// Further runtime settings, each passed as `-c key=value`.
  final Map<String, String>? settings;

  /// Arguments to `initdb` (`POSTGRES_INITDB_ARGS`).
  final String? initdbArgs;

  /// A throwaway database: durability off and the data directory in memory.
  /// See [PostgreSQLContainerConfig.ephemeral].
  final bool ephemeral;

  /// More environment variables for the container.
  final Map<String, String>? extraEnvironment;

  /// The `postgres` image tag (default: `latest`).
  ///
  /// If [shared], a numeric tag (e.g. `12`, `12.4`, `12-alpine`) must be at
  /// least [sharedMinimumVersion]; `latest` and other non-numeric tags are
  /// accepted as they are.
  final String version;

  /// Creates the configuration.
  ///
  /// Throws an [ArgumentError] if [shared] and [version] is a numeric tag
  /// below [sharedMinimumVersion]: see [sharedMinimumVersion].
  APITestConfigDockerPostgreSQL(
    Map<String, dynamic> apiConfig, {
    DockerHost? dockerHost,
    super.containerNamePrefix,
    this.postgresPort,
    this.maxConnections,
    this.logStatement,
    this.settings,
    this.initdbArgs,
    this.ephemeral = false,
    this.extraEnvironment,
    this.version = 'latest',
    super.cleanContainer,
    super.dockerChosenPort,
    super.runOptions,
    super.shared,
  }) : super(dockerHost ?? DockerHostLocal(), 'PostgreSQL', apiConfig) {
    // Checked here, not at `start`: a configuration that can't be stopped
    // fails before any container is started.
    if (shared) {
      var major = parseMajorVersion(version);
      if (major != null && major < sharedMinimumVersion) {
        throw ArgumentError.value(
          version,
          'version',
          '`shared` requires PostgreSQL $sharedMinimumVersion+ '
              '(`DROP DATABASE ... WITH (FORCE)`, used to drop each '
              "configuration's database at `stop`)",
        );
      }
    }

    DBPostgreSQLAdapter.boot();
  }

  /// The minimum PostgreSQL major version of a [shared] container: each
  /// configuration's database is dropped at `stop` with
  /// `DROP DATABASE ... WITH (FORCE)` (PostgreSQL 13+), which closes the
  /// connections still open to it (e.g. the ones of a test that failed).
  static const int sharedMinimumVersion = 13;

  /// The major version of a `postgres` image [tag] (`12` for `12`, `12.4`,
  /// `12-alpine` or `12.4-bookworm`), or `null` if it isn't numeric (e.g.
  /// `latest`, `alpine`). Used by the [shared] version check of the
  /// constructor.
  static int? parseMajorVersion(String tag) {
    var match = RegExp(r'^(\d+)(?:[.\-]|$)').firstMatch(tag.trim());
    return match == null ? null : int.parse(match.group(1)!);
  }

  /// The `max_connections` of a [shared] container without [maxConnections]:
  /// every test file of the run opens its own connections to it.
  static const int sharedMaxConnections = 500;

  @override
  Map<String, dynamic> get dbConfig =>
      apiConfigMap.getAsMap('db')?['postgres'] ?? <String, dynamic>{};

  @override
  int get processId => pid;

  /// If [shared]: the container is [ephemeral], with [sharedMaxConnections]
  /// unless [maxConnections] is set, and without [logStatement].
  @override
  PostgreSQLContainerConfig createDBContainerConfig(int dbPort) =>
      PostgreSQLContainerConfig(
        version: version,
        pgUser: dbUser,
        pgPassword: dbPass,
        pgDatabase: dbName,
        hostPort: dbPort,
        postgresPort: postgresPort,
        maxConnections:
            maxConnections ?? (shared ? sharedMaxConnections : null),
        // Not if shared: see [logStatement].
        logStatement: shared ? null : logStatement,
        settings: settings,
        initdbArgs: initdbArgs,
        ephemeral: ephemeral || shared,
        extraEnvironment: extraEnvironment,
        options: containerRunOptions,
      );

  @override
  Future<bool> createSharedDatabase(
    PostgreSQLContainer container,
    String name,
  ) => container.createDatabase(name);

  @override
  Future<bool> dropSharedDatabase(PostgreSQLContainer container, String name) =>
      container.dropDatabase(name, force: true);

  @override
  Future<int> resolveFreePort(int port) => freeport.resolveFreePort(port);

  /// Runs in this configuration's database ([sharedDatabaseName] if
  /// [shared]).
  @override
  Future<String?> runSQL(String sqlInline) =>
      container!.runSQL(sqlInline, database: sharedDatabaseName);

  @override
  Future<List<String>> listTables() async {
    var res = await runSQL(r'\d');
    if (res == null || res.isEmpty) return <String>[];

    var body = res.split(RegExp(r'--+\+--+\+--+\+'))[1];
    var parts = body.split(RegExp(r'[\r\n]'));

    var names = parts
        .where((p) => p.contains(RegExp(r'\s+\|\s+\w+\s+\|')))
        .map((p) => p.split(RegExp(r'\s+\|\s+'))[1].trim())
        .toList();

    return names;
  }
}
