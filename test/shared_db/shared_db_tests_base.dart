// The tests of `shared_db_file_a.dart` and `shared_db_file_b.dart`: run
// together by `bones_api_test_utils_shared_test.dart`, in one `dart test`
// process, to check that they share one database container per database
// type, each test file with a database of its own.
//
// Not test files themselves (no `_test.dart` suffix): they print lines
// (`SHARED_DB ...`) read by the driver test.
import 'dart:io';

import 'package:bones_api/bones_api_test_mysql.dart';
import 'package:bones_api/bones_api_test_postgres.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

/// Runs the shared-container checks of the test file [fileTag] (`a`, `b`),
/// for PostgreSQL and MySQL.
void runSharedDBTests(String fileTag) {
  group('shared database container ($fileTag)', () {
    test('PostgreSQL', () async {
      var config = APITestConfigDockerPostgreSQL({
        'db': {
          'postgres': {
            'port': 0,
            'database': 'shared_test',
            'username': 'postgres',
            'password': '123456',
          },
        },
      }, shared: true);

      await _checkSharedConfig(
        config,
        fileTag,
        // No `serial`: its sequence would be listed too.
        'CREATE TABLE "table_$fileTag" ("id" int PRIMARY KEY, "name" text);',
      );
    });

    test('MySQL', () async {
      var config = APITestConfigDockerMySQL(
        {
          'db': {
            'mysql': {
              'port': 0,
              'database': 'shared_test',
              'username': 'mysql',
              'password': '123456',
            },
          },
        },
        // The `mysql1` driver needs the native password authentication:
        version: '8.0.37',
        shared: true,
      );

      await _checkSharedConfig(
        config,
        fileTag,
        'CREATE TABLE `table_$fileTag` (`id` int PRIMARY KEY, `name` text);',
      );
    });
  });
}

/// Starts [config] through an [APIRootStarter], connects with the
/// configuration the API sees, creates a table of this test file and
/// checks that only that table is listed. Prints a `SHARED_DB` line for the
/// driver test: `SHARED_DB <type> <file> <pid> <container> <database>`.
Future<void> _checkSharedConfig(
  APITestConfigDockerDBSQL config,
  String fileTag,
  String createTableSQL,
) async {
  var starter = config.createAPIRootStarter((apiConfig) => _TestAPI(apiConfig));

  // The start's log records: a shared container's output isn't dumped.
  var startLogs = <String>[];
  var logSubscription = Logger.root.onRecord.listen(
    (r) => startLogs.add(r.message),
  );

  try {
    expect(await starter.start(), isTrue);
  } finally {
    await logSubscription.cancel();
  }

  try {
    var container = config.container!;
    var database = config.sharedDatabaseName!;

    expect(container.isShared, isTrue);
    expect(config.dbName, equals(database));

    expect(startLogs, isNot(contains(contains('[LOGS STDOUT]'))));
    expect(startLogs, contains(contains('output not logged')));

    // The output kept per configuration is bounded (every configuration of
    // the run follows the same container):
    expect(
      config.stdout?.limit,
      equals(APITestConfigDockerDB.sharedOutputLimit),
    );
    expect(
      config.stderr?.limit,
      equals(APITestConfigDockerDB.sharedOutputLimit),
    );

    // The API connects to this file's database, on the shared container:
    var api = starter.apiRoot!;
    var adapter = await DBSQLAdapter.fromConfig(api.apiConfig['db']);
    var connection = await adapter.createPoolElement();
    expect(connection, isNotNull);
    expect(adapter.disposePoolElement(connection!), isTrue);

    var results = await config.createTableSQL(createTableSQL);
    expect(results, everyElement(isNotNull));

    // Only this file's table, though the other file creates its own in the
    // same container at the same time:
    expect(await config.listTables(), equals(['table_$fileTag']));

    print(
      'SHARED_DB ${config.dbType} $fileTag $pid ${container.name} $database',
    );
  } finally {
    expect(await starter.stop(), isTrue);
  }

  // Dropped on stop, and the container still running (for the other file).
  // Through `docker exec`: the released container object no longer runs
  // commands.
  var container = config.container!;
  var database = config.dbName;
  var query = config is APITestConfigDockerPostgreSQL
      ? [
          'psql',
          '-U',
          'postgres',
          '-d',
          'shared_test',
          '-At',
          '-c',
          "SELECT count(*) FROM pg_database WHERE datname = '$database'",
        ]
      : [
          'env',
          'MYSQL_PWD=123456',
          'mysql',
          '-uroot',
          '-N',
          '-e',
          "SELECT count(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = '$database'",
        ];

  var result = await Process.run('docker', ['exec', container.name, ...query]);
  expect(result.exitCode, equals(0), reason: '${result.stderr}');
  expect('${result.stdout}'.trim(), equals('0'));
}

class _TestAPI extends APIRoot {
  _TestAPI(APIConfig? apiConfig) : super('test', '1.0', apiConfig: apiConfig);

  @override
  Set<APIModule> loadModules() => {};
}
