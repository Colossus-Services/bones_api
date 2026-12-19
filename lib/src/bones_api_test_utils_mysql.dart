import 'dart:io' show pid;

import 'package:async_extension/async_extension.dart';
import 'package:docker_commander/docker_commander_vm.dart';

import 'bones_api_entity_db_mysql.dart';
import 'bones_api_extension.dart';
import 'bones_api_test_utils_config.dart';
import 'bones_api_test_utils_freeport.dart' as freeport;

/// A [APITestConfigDockerDB] for `MySQL`.
class APITestConfigDockerMySQL
    extends APITestConfigDockerDBSQL<MySQLContainer> {
  @override
  String get runtimeTypeNameSafe => 'APITestConfigDockerMySQL';

  final bool forceNativePasswordAuthentication;

  /// Further server settings, each passed as `--key=value`.
  final Map<String, String>? settings;

  /// A throwaway database: durability off and the data directory in memory.
  /// See [MySQLContainerConfig.ephemeral].
  final bool ephemeral;

  /// More environment variables for the container.
  final Map<String, String>? extraEnvironment;

  final String version;

  APITestConfigDockerMySQL(
    Map<String, dynamic> apiConfig, {
    DockerHost? dockerHost,
    super.containerNamePrefix,
    this.forceNativePasswordAuthentication = true,
    this.settings,
    this.ephemeral = false,
    this.extraEnvironment,
    this.version = 'latest',
    super.cleanContainer,
    super.dockerChosenPort,
    super.runOptions,
    super.shared,
  }) : super(dockerHost ?? DockerHostLocal(), 'MySQL', apiConfig) {
    DBMySQLAdapter.boot();
  }

  /// The `max-connections` of a [shared] container without one in
  /// [settings]: every test file of the run opens its own connections to it.
  static const int sharedMaxConnections = 1000;

  @override
  Map<String, dynamic> get dbConfig =>
      apiConfigMap.getAsMap('db')?['mysql'] ?? <String, dynamic>{};

  @override
  int get processId => pid;

  /// If [shared]: the container is [ephemeral], with [sharedMaxConnections]
  /// unless [settings] has a `max-connections`.
  @override
  MySQLContainerConfig createDBContainerConfig(int dbPort) =>
      MySQLContainerConfig(
        version: version,
        dbUser: dbUser,
        dbPassword: dbPass,
        dbName: dbName,
        hostPort: dbPort,
        forceNativePasswordAuthentication: forceNativePasswordAuthentication,
        settings: shared
            ? {'max-connections': '$sharedMaxConnections', ...?settings}
            : settings,
        ephemeral: ephemeral || shared,
        extraEnvironment: extraEnvironment,
        options: containerRunOptions,
      );

  @override
  Future<bool> createSharedDatabase(MySQLContainer container, String name) =>
      container.createDatabase(name);

  @override
  Future<bool> dropSharedDatabase(MySQLContainer container, String name) =>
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
    var res = await runSQL('SHOW TABLES');
    if (res == null || res.isEmpty) return <String>[];

    var parts = res.split(RegExp(r'[\r\n]'));

    if (parts.isNotEmpty) {
      // The header: `Tables_in_<database>`.
      if (parts[0].trim().startsWith('Tables_in_')) {
        parts.removeAt(0);
      }

      parts = parts.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }

    return parts;
  }
}
