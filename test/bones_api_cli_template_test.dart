@TestOn('vm')
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:bones_api/src/template/bones_api_template_data.dart';
import 'package:project_template/project_template.dart';
import 'package:test/test.dart';

import '../bin/bones_api.dart'
    show
        DefaultTemplate,
        MyCommandCreate,
        MyCommandInfo,
        normalizeProjectDirectoryPath,
        resolveForwardedApiConfig,
        resolveForwardedDomains;

void main() {
  group('bones_api CLI template', () {
    tearDown(DefaultTemplate.resetConfiguration);

    test('embedded template bytes match bones_api_template.tar.gz on disk', () {
      var diskFile = File('lib/src/template/bones_api_template.tar.gz');
      expect(diskFile.existsSync(), isTrue);

      var diskBytes = diskFile.readAsBytesSync();
      expect(bonesApiTemplateTarGzBytes, equals(diskBytes));
    });

    test('embedded template archive loads valid project template', () async {
      var storage = StorageTarGzip.fromCompressed(bonesApiTemplateTarGzBytes);
      var template = await storage.loadTemplate();

      expect(template.entriesPaths, isNotEmpty);
      expect(
        template.entriesPaths,
        contains('___project_name_dir___/pubspec.yaml'),
      );
      expect(
        template.parseTemplateVariables(),
        containsAll(<String>[
          'project_name_dir',
          'project_name',
          'project_description',
          'homepage',
        ]),
      );
    });

    test(
      'info and create work without on-disk package URI resolution',
      () async {
        var logs = <String>[];
        void printer(Object? o) => logs.add('$o');

        DefaultTemplate.resetConfiguration();
        var commandInfo = MyCommandInfo('[Test]', printer);
        var commandCreate = MyCommandCreate('[Test]', printer);

        await commandInfo.configure(allowFileResolution: false);
        await commandCreate.configure(allowFileResolution: false);

        expect(commandInfo.defaultTemplate, equals(bonesApiTemplatePackageUri));
        expect(
          commandCreate.defaultTemplate,
          equals(bonesApiTemplatePackageUri),
        );

        var runner = CommandRunner<bool>('bones_api', 'Test CLI')
          ..addCommand(commandInfo)
          ..addCommand(commandCreate);

        var infoOk = await runner.run(<String>['info']);
        expect(infoOk, isTrue);
        expect(
          logs.join('\n'),
          contains('___project_name_dir___/pubspec.yaml'),
        );

        var template = await StorageTarGzip.fromCompressed(
          bonesApiTemplateTarGzBytes,
        ).loadTemplate();
        var vars = template.parseTemplateVariables();
        var propValues = <String, String>{
          for (var v in vars) v: 'sample_val',
          'project_name_dir': 'sample_api',
          'project_name': 'Sample API',
          'project_description': 'Sample API description.',
          'homepage': 'https://example.com',
        };

        var tempDir = Directory.systemTemp.createTempSync(
          'bones_api_tpl_test_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        var outDir = '${tempDir.path}/out';
        logs.clear();
        var createOk = await runner.run(<String>[
          'create',
          '-o',
          outDir,
          for (var e in propValues.entries) ...['-p', '${e.key}=${e.value}'],
        ]);

        expect(createOk, isTrue, reason: logs.join('\n'));
        var createdPubspec = File('$outDir/sample_api/pubspec.yaml');
        expect(createdPubspec.existsSync(), isTrue);
        expect(createdPubspec.readAsStringSync(), contains('name: sample_api'));
      },
    );

    test('normalizes forwarded relative paths for serve and console', () {
      var tempDir = Directory.systemTemp.createTempSync('bones_api_paths_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      var configFile = File('${tempDir.path}/api.yaml')
        ..writeAsStringSync('development: true\n');

      expect(
        normalizeProjectDirectoryPath('.'),
        equals(Directory.current.absolute.path),
      );
      expect(
        resolveForwardedApiConfig(configFile.path),
        equals(configFile.absolute.uri.toString()),
      );
      expect(
        resolveForwardedApiConfig('https://example.com/api.yaml'),
        equals('https://example.com/api.yaml'),
      );
      expect(
        resolveForwardedApiConfig('{"env":"prod"}'),
        equals('{"env":"prod"}'),
      );
      expect(
        resolveForwardedDomains(<String, String>{'site': '.'}),
        equals(<String, String>{'site': Directory('.').absolute.path}),
      );
    });
  });
}
