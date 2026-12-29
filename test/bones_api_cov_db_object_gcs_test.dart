@TestOn('vm')
@Tags(['entities'])
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bones_api/bones_api.dart';
import 'package:bones_api/src/bones_api_entity_db_object_gcs.dart';
import 'package:bones_api/src/bones_api_extension_io.dart';
import 'package:logging/logging.dart' as logging;
import 'package:statistics/statistics.dart' show Decimal;
import 'package:test/test.dart';

import 'bones_api_test_entities.dart';
import 'bones_api_test_fake_gcs.dart';

class _GCSProvider extends DBEntityRepositoryProvider<DBObjectGCSAdapter> {
  final FakeGCS gcs;
  final Directory? cacheDirectory;
  final bool cacheDevelopment;
  final int? cacheLimit;
  final int? cacheFilesLimit;

  _GCSProvider(
    this.gcs, {
    this.cacheDirectory,
    this.cacheDevelopment = false,
    this.cacheLimit,
    this.cacheFilesLimit,
  });

  @override
  Map<String, dynamic> get adapterConfig => {};

  @override
  FutureOr<DBObjectGCSAdapter> buildAdapter() => DBObjectGCSAdapter(
    gcs.client,
    'cov-project',
    gcs.bucket,
    cacheDirectory: cacheDirectory,
    cacheDevelopment: cacheDevelopment,
    cacheLimit: cacheLimit,
    cacheFilesLimit: cacheFilesLimit,
    parentRepositoryProvider: this,
  );

  @override
  List<EntityRepository<Object>> buildRepositories(
    DBObjectGCSAdapter adapter,
  ) => [
    DBEntityRepository<Store>(
      adapter,
      'store',
      Store$reflection().entityHandler,
    ),
    DBEntityRepository<Role>(adapter, 'role', Role$reflection().entityHandler),
  ];

  DBEntityRepository<Store> get storeRepo =>
      getEntityRepositoryByType(Store) as DBEntityRepository<Store>;

  DBEntityRepository<Role> get roleRepo =>
      getEntityRepositoryByType(Role) as DBEntityRepository<Role>;
}

/// An adapter with a populate that stores an object (a cache write, over the
/// limit) and then takes a while: calls [onPopulated] before completing it.
class _SlowPopulateGCSAdapter extends DBObjectGCSAdapter {
  final void Function() onPopulated;

  _SlowPopulateGCSAdapter(
    super.client,
    super.projectName,
    super.bucketName, {
    required this.onPopulated,
    super.cacheDirectory,
    super.cacheFilesLimit,
    super.populateSource,
    super.parentRepositoryProvider,
  });

  @override
  FutureOr<InitializationResult> populateImpl() async {
    var result = await super.populateImpl();
    await Future<void>.delayed(Duration(milliseconds: 200));
    onPopulated();
    return result;
  }
}

class _SlowPopulateProvider extends _GCSProvider {
  final void Function() onPopulated;

  _SlowPopulateProvider(
    super.gcs, {
    required this.onPopulated,
    this.populateCount = 1,
    super.cacheDirectory,
    super.cacheFilesLimit,
  });

  /// The number of stores to populate, with ids from 1000.
  final int populateCount;

  @override
  FutureOr<DBObjectGCSAdapter> buildAdapter() => _SlowPopulateGCSAdapter(
    gcs.client,
    'cov-project',
    gcs.bucket,
    onPopulated: onPopulated,
    cacheDirectory: cacheDirectory,
    cacheFilesLimit: cacheFilesLimit,
    populateSource: {
      'store': [
        for (var id = 1000; id < 1000 + populateCount; ++id)
          {'id': id, 'name': 'populated', 'number': id},
      ],
    },
    parentRepositoryProvider: this,
  );
}

/// The `[CACHE]` messages of the adapters (the limit checks), while the test
/// runs.
class _CacheLogs {
  final List<String> messages = [];

  /// Called with each message, synchronously.
  void Function(String message)? onMessage;

  _CacheLogs() {
    var subscription = logging.Logger.root.onRecord.listen((record) {
      var message = record.message;
      if (!message.contains('[CACHE]')) return;
      messages.add(message);
      onMessage?.call(message);
    });
    addTearDown(subscription.cancel);
  }

  /// The number of directory scans (each logs its result once).
  int get scans =>
      messages.where((m) => m.toLowerCase().contains('limit check[')).length;

  /// Waits for a message with [text] (fails after a timeout).
  Future<void> waitFor(String text) async {
    for (var i = 0; i < 500; ++i) {
      if (messages.any((m) => m.contains(text))) return;
      await Future<void>.delayed(Duration(milliseconds: 20));
    }
    fail('Not logged: `$text`. Logged: $messages');
  }
}

/// A [File] whose read only completes with [unblock]: keeps its permit of a
/// [FileLimited].
class _BlockedFile implements File {
  final Completer<Uint8List> _completer = Completer();

  void unblock() => _completer.complete(Uint8List(0));

  @override
  Future<Uint8List> readAsBytes() => _completer.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('DBObjectGCSAdapter (fake GCS)', () {
    late FakeGCS gcs;
    late _GCSProvider provider;

    setUp(() async {
      gcs = FakeGCS('cov-bucket');
      provider = _GCSProvider(gcs);
      await provider.ensureInitialized();
    });

    tearDown(() => provider.close());

    // The stored object (in the bucket), its data fields:
    Map<String, dynamic>? stored(String file) {
      var bytes = gcs.objects[file];
      if (bytes == null) return null;
      var o = json.decode(utf8.decode(bytes)) as Map<String, dynamic>;
      return {
        for (var k in ['id', 'name', 'number'])
          if (o.containsKey(k)) k: o[k],
      };
    }

    test('store: insert, multiple and partial updates', () async {
      var storeRepo = provider.storeRepo;

      // Insert:
      var s = Store('g1', 1, id: 901);
      expect(await storeRepo.store(s), equals(901));
      expect(stored('store/901.json'), {'id': 901, 'name': 'g1', 'number': 1});

      // A partial update (only `name`): `number` kept.
      s.name = 'g2';
      expect(await storeRepo.store(s), equals(901));
      expect(stored('store/901.json'), {'id': 901, 'name': 'g2', 'number': 1});

      // A partial update (only `number`): `name` kept.
      s.number = 2;
      expect(await storeRepo.store(s), equals(901));
      expect(stored('store/901.json'), {'id': 901, 'name': 'g2', 'number': 2});

      // Unchanged:
      expect(await storeRepo.store(s), equals(901));
      expect(stored('store/901.json'), {'id': 901, 'name': 'g2', 'number': 2});

      // Another instance with the same ID (an updated copy):
      expect(await storeRepo.store(Store('g3', 3, id: 901)), equals(901));
      expect(stored('store/901.json'), {'id': 901, 'name': 'g3', 'number': 3});

      // Read back (a new instance):
      var s2 = (await storeRepo.selectByID(901))!;
      expect(s2, isNot(same(s)));
      expect(s2.name, equals('g3'));
      expect(s2.number, equals(3));

      expect(await storeRepo.count(), equals(1));
      expect(await storeRepo.existsID(901), isTrue);
      expect(await storeRepo.existsID(999), isFalse);
      expect(await storeRepo.selectByID(999), isNull);
    });

    test('update: a read error fails it (the stored object kept)', () async {
      var storeRepo = provider.storeRepo;

      var s = Store('e1', 10, id: 902);
      expect(await storeRepo.store(s), equals(902));

      // The bucket read of the stored object fails (not a "not found"):
      gcs.failingReads.add('store/902.json');

      // A partial update (only `name`) can't merge with the stored object:
      // it fails (previously: stored with only `name`, `number` lost).
      s.name = 'e2';
      Object? error;
      try {
        await storeRepo.store(s);
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
      expect('$error', contains('503'));

      // The stored object is unchanged (not overwritten):
      expect(stored('store/902.json'), {'id': 902, 'name': 'e1', 'number': 10});

      // Readable again: the update works.
      gcs.failingReads.clear();
      s.name = 'e3';
      expect(await storeRepo.store(s), equals(902));
      expect(stored('store/902.json'), {'id': 902, 'name': 'e3', 'number': 10});
    });

    test('a read error in a select: as not found', () async {
      var storeRepo = provider.storeRepo;

      expect(await storeRepo.store(Store('r1', 1, id: 903)), equals(903));

      gcs.failingReads.add('store/903.json');
      expect(await storeRepo.selectByID(903), isNull);

      gcs.failingReads.clear();
      expect((await storeRepo.selectByID(903))!.name, equals('r1'));
    });

    test('enum and Decimal fields (JSON encoded)', () async {
      var roleRepo = provider.roleRepo;

      var role = Role(RoleType.admin, id: 951, value: Decimal.parse('3.25'));
      expect(await roleRepo.store(role), equals(951));

      var json = jsonDecode(utf8.decode(gcs.objects['role/951.json']!)) as Map;
      expect(json['type'], equals('admin'));
      expect(json['value'], equals('3.25'));

      var role2 = (await roleRepo.selectByID(951))!;
      expect(role2.type, equals(RoleType.admin));
      expect(role2.value, equals(Decimal.parse('3.25')));
    });

    test('delete', () async {
      var storeRepo = provider.storeRepo;

      expect(await storeRepo.store(Store('d1', 1, id: 904)), equals(904));
      expect(gcs.objects.containsKey('store/904.json'), isTrue);

      var del = await storeRepo.deleteByID(904);
      expect(del?.name, equals('d1'));
      expect(gcs.objects.containsKey('store/904.json'), isFalse);
      expect(await storeRepo.deleteByID(904), isNull);
    });
  });

  group('DBObjectGCSAdapter cache', () {
    late Directory tmpDir;

    setUp(() => tmpDir = Directory.systemTemp.createTempSync('bones_api_gcs_'));
    tearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    List<File> cacheFiles(Directory dir) => dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();

    test('cacheDevelopment: the cache directory auto-created', () async {
      var gcs = FakeGCS('cov-dev');
      var cacheDir = Directory('${tmpDir.path}/not-yet/cache');
      expect(cacheDir.existsSync(), isFalse);

      var provider = _GCSProvider(
        gcs,
        cacheDirectory: cacheDir,
        cacheDevelopment: true,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      expect(await provider.storeRepo.store(Store('c1', 1, id: 1)), 1);

      // Created, and the object cached in it:
      expect(cacheDir.existsSync(), isTrue);
      expect(cacheFiles(cacheDir), hasLength(1));

      // Read from the cache (not the bucket):
      gcs.failingReads.add('store/1.json');
      expect((await provider.storeRepo.selectByID(1))!.name, equals('c1'));
    });

    test('the files limit: the oldest cached files removed', () async {
      var gcs = FakeGCS('cov-limit');

      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 3,
        cacheLimit: 1024 * 1024,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      for (var i = 1; i <= 8; ++i) {
        expect(await provider.storeRepo.store(Store('s$i', i, id: i)), i);
      }

      // The limit check is asynchronous (on a store): wait for it.
      for (var i = 0; i < 50 && cacheFiles(tmpDir).length > 3; ++i) {
        await Future.delayed(Duration(milliseconds: 20));
      }
      expect(cacheFiles(tmpDir).length, lessThanOrEqualTo(3));

      // All in the bucket, and readable (also the ones not cached):
      expect(gcs.objects.length, equals(8));
      for (var i = 1; i <= 8; ++i) {
        expect((await provider.storeRepo.selectByID(i))!.name, equals('s$i'));
      }
    });

    test('the files limit: a pending check after the cache directory is '
        'removed (logged, not an unhandled error)', () async {
      var gcs = FakeGCS('cov-limit-removed');
      var cacheDir = Directory('${tmpDir.path}/cache')..createSync();

      var provider = _GCSProvider(
        gcs,
        cacheDirectory: cacheDir,
        cacheFilesLimit: 2,
        cacheLimit: 1024 * 1024,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      // Over the limit: checks run (and are queued) after the stores.
      for (var round = 0; round < 3; ++round) {
        await Future.wait([
          for (var i = 1; i <= 6; ++i)
            Future.sync(
              () => provider.storeRepo.store(
                Store('r$round-$i', i, id: round * 10 + i),
              ),
            ),
        ]);
      }

      // Removed while checks may still be pending:
      cacheDir.deleteSync(recursive: true);
      await Future.delayed(Duration(milliseconds: 300));

      expect(gcs.objects.length, equals(18));
    });

    test('the files limit: parallel stores (one check at a time)', () async {
      var gcs = FakeGCS('cov-limit-parallel');

      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 3,
        cacheLimit: 1024 * 1024,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      // Each cache write over the limit starts a check: concurrent checks
      // deleted the same files (an unhandled `PathNotFoundException`).
      for (var round = 0; round < 5; ++round) {
        var ids = [for (var i = 1; i <= 12; ++i) round * 100 + i];
        await Future.wait(
          ids.map(
            (id) => Future.sync(
              () => provider.storeRepo.store(Store('p$id', id, id: id)),
            ),
          ),
        );
      }

      for (var i = 0; i < 50 && cacheFiles(tmpDir).length > 3; ++i) {
        await Future.delayed(Duration(milliseconds: 20));
      }
      expect(cacheFiles(tmpDir).length, lessThanOrEqualTo(3));
      expect(gcs.objects.length, equals(60));
    });

    // The bytes of the stored `Store` [id].
    Uint8List storeBytes(int id, {String? name}) => utf8.encode(
      json.encode({'id': id, 'name': name ?? 's$id', 'number': id}),
    );

    // The stores `1..count` in the bucket.
    void fillBucket(FakeGCS gcs, int count) {
      for (var id = 1; id <= count; ++id) {
        gcs.objects['store/$id.json'] = storeBytes(id);
      }
    }

    // The stores `1..count` in the cache, `1` the oldest file (or all with
    // the same time).
    void fillCache(int count, {bool sameTime = false}) {
      var dir = Directory('${tmpDir.path}/store')..createSync();
      var time = DateTime.utc(2024);
      for (var id = 1; id <= count; ++id) {
        File('${dir.path}/$id.json')
          ..writeAsBytesSync(storeBytes(id))
          ..setLastModifiedSync(
            sameTime ? time : time.add(Duration(seconds: id)),
          );
      }
    }

    // The ids in the cache, sorted.
    List<int> cachedIDs() => [
      for (var f in cacheFiles(tmpDir))
        int.parse(f.uri.pathSegments.last.split('.').first),
    ]..sort();

    List<int> idsRange(int from, int to) => [
      for (var id = from; id <= to; ++id) id,
    ];

    test('the purge: the oldest files removed, once', () async {
      var gcs = FakeGCS('cov-purge-oldest');
      fillCache(20);

      var logs = _CacheLogs();
      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 10,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      await logs.waitFor('Removed files');

      // Down to 80% of the limit:
      expect(cachedIDs(), equals(idsRange(13, 20)));
      expect(logs.scans, equals(1));

      // In the limit (9 files): the removed ones are not counted, no scan.
      expect(await provider.storeRepo.store(Store('new', 1, id: 100)), 100);
      await Future<void>.delayed(Duration(milliseconds: 200));
      expect(logs.scans, equals(1));
      expect(cachedIDs(), equals([...idsRange(13, 20), 100]));
    });

    test('the purge: by size, with files of the same time', () async {
      var gcs = FakeGCS('cov-purge-size');
      fillCache(9, sameTime: true);
      var fileSize = storeBytes(1).length;

      var logs = _CacheLogs();
      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheLimit: fileSize * 5,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      await logs.waitFor('Removed files');

      // Only the needed ones (80% of the limit), not all of that time:
      expect(cachedIDs(), hasLength(4));
    });

    test('the purge: a select meanwhile finds all the objects', () async {
      var gcs = FakeGCS('cov-purge-select');
      fillBucket(gcs, 300);
      fillCache(300);

      var logs = _CacheLogs();
      late _GCSProvider provider;
      Future<Iterable<Store>>? select;

      logs.onMessage = (message) {
        if (message.contains('Removing')) {
          select ??= Future.sync(() => provider.storeRepo.selectAll());
        }
      };

      provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 100,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      await logs.waitFor('Removing');

      // A file removed after the select listed it is read from the bucket:
      expect((await select!).map((s) => s.id), equals(idsRange(1, 300)));
    });

    test("the purge doesn't use the queue of the cache reads", () async {
      var gcs = FakeGCS('cov-purge-queue');
      fillCache(20);

      // The queue of the reads is full:
      var blocked = List.generate(
        FileLimited.global.getSemaphoreLimit(),
        (_) => _BlockedFile(),
      );
      var blockedReads = [
        for (var f in blocked) FileLimited.global.readAsBytes(f),
      ];
      addTearDown(() async {
        for (var f in blocked) {
          f.unblock();
        }
        await Future.wait(blockedReads);
      });

      var logs = _CacheLogs();
      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 10,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      await logs.waitFor('Removed files');
      expect(cachedIDs(), hasLength(8));
    });

    test('the limit check starts after the initialization', () async {
      var gcs = FakeGCS('cov-check-initialize');
      fillCache(20);

      var logs = _CacheLogs();
      List<String>? messagesWhilePopulating;

      var provider = _SlowPopulateProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 10,
        onPopulated: () => messagesWhilePopulating = logs.messages.toList(),
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      // The populate stored an object (with its cache write), with no check:
      expect(gcs.objects.keys, contains('store/1000.json'));
      expect(messagesWhilePopulating, isEmpty);

      await logs.waitFor('Removed files');
      expect(cachedIDs(), equals([...idsRange(14, 20), 1000]));
    });

    test('a cold select: limited downloads, and the cache limit', () async {
      var gcs = FakeGCS('cov-cold-select');
      fillBucket(gcs, 200);

      var logs = _CacheLogs();
      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 150,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      var all = await provider.storeRepo.selectAll();
      expect(all.map((s) => s.id), equals(idsRange(1, 200)));

      expect(gcs.maxSimultaneousMediaReads, inInclusiveRange(2, 50));

      // The reads' cache writes are over the limit (no store):
      await logs.waitFor('Removed files');
      for (var i = 0; i < 50 && cacheFiles(tmpDir).length > 150; ++i) {
        await Future<void>.delayed(Duration(milliseconds: 20));
      }
      expect(cacheFiles(tmpDir).length, lessThanOrEqualTo(150));

      // By IDs (cached or not), in order, without the not found:
      var some = await provider.storeRepo.selectByIDs([180, 3, 999, 90]);
      expect(some.map((s) => s?.id).nonNulls, equals([180, 3, 90]));
    });

    test('the cache cleaned externally, or not writable', () async {
      var gcs = FakeGCS('cov-cache-cleaned');
      fillBucket(gcs, 3);
      fillCache(3);

      var provider = _GCSProvider(gcs, cacheDirectory: tmpDir);
      await provider.ensureInitialized();
      addTearDown(provider.close);

      var storeRepo = provider.storeRepo;
      var storeDir = Directory('${tmpDir.path}/store');

      // Cleaned: read from the bucket, and cached again.
      storeDir.deleteSync(recursive: true);
      expect((await storeRepo.selectByID(1))!.name, equals('s1'));
      expect(cachedIDs(), equals([1]));

      // Not writable (the table's directory can't be created):
      storeDir.deleteSync(recursive: true);
      File(storeDir.path).writeAsStringSync('not a directory');

      expect((await storeRepo.selectByID(2))!.name, equals('s2'));
      expect(await storeRepo.store(Store('new', 4, id: 4)), equals(4));
      expect((await storeRepo.selectByID(4))!.name, equals('new'));
      expect((await storeRepo.deleteByID(4))!.name, equals('new'));
      expect(gcs.objects.keys, isNot(contains('store/4.json')));
    });

    test('a failed cache write: the old value is not read', () async {
      var gcs = FakeGCS('cov-cache-stale');
      fillBucket(gcs, 1);
      fillCache(1);

      var provider = _GCSProvider(gcs, cacheDirectory: tmpDir);
      await provider.ensureInitialized();
      addTearDown(provider.close);

      var storeRepo = provider.storeRepo;
      expect((await storeRepo.selectByID(1))!.name, equals('s1'));

      // Read-only: can't be rewritten, but can be deleted.
      await Process.run('chmod', ['444', '${tmpDir.path}/store/1.json']);

      expect(await storeRepo.store(Store('changed', 1, id: 1)), equals(1));
      expect((await storeRepo.selectByID(1))!.name, equals('changed'));
    }, testOn: '!windows');

    test('a large populate: the limit is checked meanwhile', () async {
      var gcs = FakeGCS('cov-populate-limit');

      var logs = _CacheLogs();
      int? scansWhilePopulating;

      var provider = _SlowPopulateProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 10,
        populateCount: 40,
        onPopulated: () => scansWhilePopulating = logs.scans,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      expect(gcs.objects, hasLength(40));
      expect(scansWhilePopulating, greaterThan(0));
    });

    test('parallel purges of the same directory: not emptied', () async {
      fillCache(40, sameTime: true);

      // As two processes (each with its own adapter):
      var logs = _CacheLogs();
      var providers = [
        for (var i = 0; i < 2; ++i)
          _GCSProvider(
            FakeGCS('cov-parallel-purge-$i'),
            cacheDirectory: tmpDir,
            cacheFilesLimit: 20,
          ),
      ];
      await Future.wait([
        for (var p in providers) Future.sync(p.ensureInitialized),
      ]);
      for (var p in providers) {
        addTearDown(p.close);
      }

      for (var i = 0; i < 250; ++i) {
        if (logs.messages.where((m) => m.contains('Removed')).length == 2) {
          break;
        }
        await Future<void>.delayed(Duration(milliseconds: 20));
      }

      // Both scanned before the removals. 80% of the limit is left:
      expect(logs.scans, equals(2));
      expect(cachedIDs(), hasLength(16));
    });

    Future<void> chmod(String mode, String path) =>
        Process.run('chmod', [mode, path]);

    test('an old cache file that stays: the store fails', () async {
      var gcs = FakeGCS('cov-cache-stale-denied');
      fillBucket(gcs, 1);
      fillCache(1);

      var provider = _GCSProvider(gcs, cacheDirectory: tmpDir);
      await provider.ensureInitialized();
      addTearDown(provider.close);

      // Can't be rewritten, nor deleted:
      var storeDir = '${tmpDir.path}/store';
      await chmod('444', '$storeDir/1.json');
      await chmod('555', storeDir);
      addTearDown(() => chmod('755', storeDir));

      // Not silent: the next reads would get the old value.
      await expectLater(
        Future.sync(() => provider.storeRepo.store(Store('changed', 1, id: 1))),
        throwsA(
          predicate(
            (e) => '$e'.contains('Permission denied'),
            'the write error',
          ),
        ),
      );
    }, testOn: '!windows');

    test('an unchanged object: not uploaded, its cache file fixed', () async {
      var gcs = FakeGCS('cov-cache-unchanged');

      var provider = _GCSProvider(gcs, cacheDirectory: tmpDir);
      await provider.ensureInitialized();
      addTearDown(provider.close);

      var storeRepo = provider.storeRepo;
      int uploads() => gcs.requests.where((r) => r.startsWith('POST')).length;

      expect(await storeRepo.store(Store('same', 1, id: 1)), equals(1));
      expect(uploads(), equals(1));

      var cacheFile = File('${tmpDir.path}/store/1.json');
      var content = cacheFile.readAsStringSync();

      expect(await storeRepo.store(Store('same', 1, id: 1)), equals(1));
      expect(uploads(), equals(1));

      // Other content, with the same length:
      cacheFile.writeAsStringSync(content.replaceFirst('same', 'SAME'));

      expect(await storeRepo.store(Store('same', 1, id: 1)), equals(1));
      expect(uploads(), equals(1));
      expect(cacheFile.readAsStringSync(), equals(content));
    });

    test('an empty object in the bucket: as not found', () async {
      var gcs = FakeGCS('cov-empty-object');
      gcs.objects['store/1.json'] = Uint8List(0);

      var provider = _GCSProvider(gcs, cacheDirectory: tmpDir);
      await provider.ensureInitialized();
      addTearDown(provider.close);

      expect(await provider.storeRepo.selectByID(1), isNull);
      expect(cachedIDs(), isEmpty);
    });

    test("files that can't be removed: no repeated scans", () async {
      var gcs = FakeGCS('cov-purge-denied');
      fillBucket(gcs, 300);

      // Old files, over the limit, in a directory without write permission:
      var deniedDir = Directory('${tmpDir.path}/denied')..createSync();
      for (var i = 0; i < 40; ++i) {
        File('${deniedDir.path}/$i.json')
          ..writeAsStringSync('{}')
          ..setLastModifiedSync(DateTime.utc(2024));
      }
      await chmod('555', deniedDir.path);
      addTearDown(() => chmod('755', deniedDir.path));

      var logs = _CacheLogs();
      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 20,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      await logs.waitFor("Can't remove some files");
      expect(logs.scans, equals(1));

      // Each of these reads writes to the cache, still over the limit:
      expect(await provider.storeRepo.selectAll(), hasLength(300));
      await Future<void>.delayed(Duration(milliseconds: 200));
      expect(logs.scans, equals(1));
    }, testOn: '!windows');

    test('a failed scan: checked again after the interval', () async {
      var interval = DBObjectGCSAdapter.cacheCheckRetryInterval;
      addTearDown(() => DBObjectGCSAdapter.cacheCheckRetryInterval = interval);
      DBObjectGCSAdapter.cacheCheckRetryInterval = Duration.zero;

      var gcs = FakeGCS('cov-scan-failed');
      fillCache(20);

      // Can't be listed:
      var deniedDir = Directory('${tmpDir.path}/denied')..createSync();
      await chmod('000', deniedDir.path);
      addTearDown(() => chmod('755', deniedDir.path));

      var logs = _CacheLogs();
      var provider = _GCSProvider(
        gcs,
        cacheDirectory: tmpDir,
        cacheFilesLimit: 10,
      );
      await provider.ensureInitialized();
      addTearDown(provider.close);

      await logs.waitFor('Limit check failed');
      expect(logs.scans, equals(0));

      await chmod('755', deniedDir.path);
      expect(await provider.storeRepo.store(Store('new', 1, id: 100)), 100);

      await logs.waitFor('Removed files');
      expect(cachedIDs(), equals([...idsRange(14, 20), 100]));
    }, testOn: '!windows');
  });

  group('DBObjectGCSAdapter.fromConfig', () {
    Future<Object?> fromConfigError(Map<String, dynamic> config) async {
      try {
        await DBObjectGCSAdapter.fromConfig(config);
        return null;
      } catch (e) {
        return e;
      }
    }

    test('required: credential, project and bucket', () async {
      expect(
        '${await fromConfigError({})}',
        contains('Config without `credential`'),
      );
      expect(
        '${await fromConfigError({'credential': {}})}',
        contains('Config without `project`'),
      );
      expect(
        '${await fromConfigError({'credential': {}, 'project': 'p'})}',
        contains('Config without `bucket`'),
      );
    });

    test('cache and populate options (an invalid credential)', () async {
      // The options are parsed before the client is created: an invalid
      // credential (not a service account) fails without network access.
      for (var limit in ['2k', '3m', '1g', '100', '0', 'x']) {
        var error = await fromConfigError({
          'credential': {'type': 'not_a_service_account'},
          'project': 'p',
          'bucket': 'b',
          'cache': {
            'path': '/tmp/bones_api_gcs_config_test',
            'limit': limit,
            'filesLimit': '10',
            'development': true,
          },
          'populate': {
            'generateTables': true,
            'tables': [],
            'source': null,
            'variables': {},
          },
        });
        expect(error, isNotNull, reason: limit);
        expect(error, isNot(isA<StateError>()), reason: limit);
      }

      var error = await fromConfigError({
        'credential': {'type': 'not_a_service_account'},
        'project': 'p',
        'bucket': 'b',
        'cache': {'files-limit': '0', 'limit': ''},
      });
      expect(error, isNotNull);
    });
  });
}
