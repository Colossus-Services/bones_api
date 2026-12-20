@TestOn('vm')
@Timeout(Duration(minutes: 8))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bones_api/bones_api_test_mysql.dart';
import 'package:bones_api/bones_api_test_postgres.dart';
import 'package:docker_commander/docker_commander_vm.dart';
import 'package:test/test.dart';

const Map<String, dynamic> _apiConfigPostgres = {
  'db': {
    'postgres': {
      'port': 0,
      'database': 'shared_test',
      'username': 'postgres',
      'password': '123456',
    },
  },
};

const Map<String, dynamic> _apiConfigMySQL = {
  'db': {
    'mysql': {
      'port': 0,
      'database': 'shared_test',
      'username': 'mysql',
      'password': '123456',
    },
  },
};

Future<void> main() async {
  group('APITestConfigDockerDB.shared (no Docker)', () {
    test('defaults: not shared, options unchanged', () {
      var config = APITestConfigDockerPostgreSQL(_apiConfigPostgres);
      expect(config.shared, isFalse);
      expect(config.containerRunOptions, isNull);
      expect(config.sharedDatabaseName, isNull);

      var containerConfig = config.createDBContainerConfig(0);
      expect(containerConfig.ephemeral, isFalse);
      expect(containerConfig.maxConnections, isNull);
      expect(containerConfig.options, isNull);
    });

    test('postgres: container config', () {
      var config = APITestConfigDockerPostgreSQL(
        _apiConfigPostgres,
        shared: true,
        runOptions: DockerRunOptions(memory: '512m'),
      );

      var containerConfig = config.createDBContainerConfig(0);
      expect(containerConfig.hostPorts, equals([0]));
      expect(containerConfig.ephemeral, isTrue);
      expect(
        containerConfig.maxConnections,
        equals(APITestConfigDockerPostgreSQL.sharedMaxConnections),
      );

      var options = containerConfig.options!;
      expect(options.reuse, isTrue);
      expect(options.stopWhenProcessExits, equals(pid));
      expect(options.memory, equals('512m'));
      expect(
        options.labels,
        containsPair(APITestConfigDockerDB.labelSharedProcess, '$pid'),
      );

      // `logStatement` is ignored when shared (each configuration would
      // receive the statements of all the others), not otherwise:
      expect(
        APITestConfigDockerPostgreSQL(
          _apiConfigPostgres,
          shared: true,
          logStatement: 'all',
        ).createDBContainerConfig(0).logStatement,
        isNull,
      );
      expect(
        APITestConfigDockerPostgreSQL(
          _apiConfigPostgres,
          logStatement: 'all',
        ).createDBContainerConfig(0).logStatement,
        equals('all'),
      );

      // An explicit `maxConnections` wins:
      expect(
        APITestConfigDockerPostgreSQL(
          _apiConfigPostgres,
          shared: true,
          maxConnections: 50,
        ).createDBContainerConfig(0).maxConnections,
        equals(50),
      );
    });

    test('postgres: shared requires PostgreSQL 13+', () {
      expect(APITestConfigDockerPostgreSQL.parseMajorVersion('12'), equals(12));
      expect(
        APITestConfigDockerPostgreSQL.parseMajorVersion('12.4-bookworm'),
        equals(12),
      );
      expect(
        APITestConfigDockerPostgreSQL.parseMajorVersion('9.6-alpine'),
        equals(9),
      );
      expect(APITestConfigDockerPostgreSQL.parseMajorVersion('17'), equals(17));
      expect(APITestConfigDockerPostgreSQL.parseMajorVersion('latest'), isNull);
      expect(APITestConfigDockerPostgreSQL.parseMajorVersion('alpine'), isNull);
      expect(APITestConfigDockerPostgreSQL.parseMajorVersion('13beta'), isNull);

      // `DROP DATABASE ... WITH (FORCE)` (at `stop`) is PostgreSQL 13+:
      for (var version in ['12', '12.4', '12-alpine', '9.6']) {
        expect(
          () => APITestConfigDockerPostgreSQL(
            _apiConfigPostgres,
            shared: true,
            version: version,
          ),
          throwsA(
            isA<ArgumentError>()
                .having((e) => e.name, 'name', equals('version'))
                .having((e) => e.invalidValue, 'invalidValue', equals(version)),
          ),
          reason: version,
        );
      }

      // 13+, and non-numeric tags (as `latest`), are accepted:
      for (var version in ['13', '16.2-alpine', 'latest', 'alpine']) {
        var config = APITestConfigDockerPostgreSQL(
          _apiConfigPostgres,
          shared: true,
          version: version,
        );
        expect(config.version, equals(version));
      }

      // Not shared, any version:
      expect(
        APITestConfigDockerPostgreSQL(_apiConfigPostgres, version: '12').shared,
        isFalse,
      );
    });

    test('mysql: container config', () {
      var config = APITestConfigDockerMySQL(_apiConfigMySQL, shared: true);

      var containerConfig = config.createDBContainerConfig(0);
      expect(containerConfig.ephemeral, isTrue);
      expect(
        containerConfig.imageArgs,
        contains(
          '--max-connections=${APITestConfigDockerMySQL.sharedMaxConnections}',
        ),
      );
      expect(containerConfig.options!.reuse, isTrue);
      expect(containerConfig.options!.stopWhenProcessExits, equals(pid));

      // `settings` win:
      expect(
        APITestConfigDockerMySQL(
          _apiConfigMySQL,
          shared: true,
          settings: {'max-connections': '70'},
        ).createDBContainerConfig(0).imageArgs,
        allOf(
          contains('--max-connections=70'),
          isNot(contains('--max-connections=1000')),
        ),
      );
    });

    test('newSharedDatabaseName: valid and unique', () {
      var config = APITestConfigDockerPostgreSQL(
        _apiConfigPostgres,
        shared: true,
        containerNamePrefix: '9-My Prefix!',
      );

      var names = [for (var i = 0; i < 5; ++i) config.newSharedDatabaseName()];
      expect(names.toSet(), hasLength(5));

      for (var name in names) {
        expect(databaseNamePattern.hasMatch(name), isTrue, reason: name);
        expect(name, startsWith('my_prefix__${pid}_'));
      }
    });
  });

  group('APITestConfigDockerDB.shared (Docker)', () {
    test('two test files in one `dart test` run share one container per DB, '
        'removed when the run ends', () async {
      var dockerHost = DockerHostLocal();
      if (!await DockerHost.isDaemonRunning(dockerHost)) {
        markTestSkipped('Docker Daemon NOT running!');
        return;
      }

      // Both files at once, in one process (as `dart test` runs a suite):
      var process = await Process.start(Platform.resolvedExecutable, [
        'test',
        '--concurrency',
        '2',
        '-r',
        'expanded',
        'test/shared_db/shared_db_file_a.dart',
        'test/shared_db/shared_db_file_b.dart',
      ]);

      var output = StringBuffer();
      process.stderr.transform(utf8.decoder).listen(output.write);
      await process.stdout.transform(utf8.decoder).forEach(output.write);
      var exitCode = await process.exitCode;

      var outputText = output.toString();
      expect(exitCode, equals(0), reason: outputText);

      // `SHARED_DB <type> <file> <pid> <container> <database>`:
      var reports = RegExp(r'SHARED_DB (\S+) (\S+) (\d+) (\S+) (\S+)')
          .allMatches(outputText)
          .map((m) => m.groups([1, 2, 3, 4, 5]))
          .toList();

      expect(reports, hasLength(4), reason: outputText);

      // One test process for both files:
      var pids = reports.map((r) => r[2]).toSet();
      expect(pids, hasLength(1));

      for (var dbType in ['PostgreSQL', 'MySQL']) {
        var ofType = reports.where((r) => r[0] == dbType).toList();
        expect(ofType.map((r) => r[1]).toSet(), equals({'a', 'b'}));

        // One container, a database per file:
        expect(ofType.map((r) => r[3]).toSet(), hasLength(1));
        expect(ofType.map((r) => r[4]).toSet(), hasLength(2));
      }

      // Removed once the run ended:
      var dockerCommander = DockerCommander(dockerHost);
      await dockerCommander.initialize();

      var labels = {APITestConfigDockerDB.labelSharedProcess: pids.first!};

      List<String>? remaining;
      for (var i = 0; i < 80; ++i) {
        remaining = await dockerCommander.listContainersByLabel(labels);
        if (remaining != null && remaining.isEmpty) break;
        await Future.delayed(Duration(milliseconds: 250));
      }
      expect(remaining, isEmpty);
    }, tags: ['docker', 'slow']);
  });
}
