/// The `EntityField.encrypted()` tests of a `DBAdapter`
/// ([runEncryptedFieldAdapterTests]): run by
/// `bones_api_entity_field_encryption_test.dart` (memory and SQLite) and by
/// the PostgreSQL and MySQL tests (a Docker database, in their CI jobs).
library;

import 'dart:typed_data';

import 'package:bones_api/bones_api.dart';
import 'package:logging/logging.dart' as logging;
import 'package:test/test.dart';

/// An entity with an encrypted field ([secret]) and a plain one ([holder]).
class EncryptedCard extends Entity {
  int? id;
  String holder;
  String? secret;

  EncryptedCard({this.id, this.holder = '', this.secret});

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'holder', 'secret'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'holder' => holder as V?,
    'secret' => secret as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'holder' || 'secret' => TypeInfo.tString,
    _ => null,
  };

  @override
  List<EntityAnnotation>? getFieldEntityAnnotations(String key) =>
      key == 'secret' ? const [EntityField.encrypted()] : null;

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'holder':
        holder = value as String;
      case 'secret':
        secret = value as String?;
    }
  }

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'holder': holder,
    'secret': secret,
  };

  /// Its JSON, as often done: with the plain [secret] (never to be logged).
  @override
  String toString() => 'Card${toJson()}';
}

/// A provider with the `card` repository ([EncryptedCard]) of [adapter].
/// Closed (with its adapter) at the end of the test that creates it.
class EncryptedCardProvider extends EntityRepositoryProvider {
  late final DBAdapter adapter;
  late final DBEntityRepository<EncryptedCard> cardRepository;

  EncryptedCardProvider(
    DBAdapter Function(EncryptedCardProvider p) adapterFactory,
  ) {
    adapter = adapterFactory(this);

    var entityHandler = GenericEntityHandler<EncryptedCard>(
      instantiatorDefault: EncryptedCard.new,
      sampleEntity: EncryptedCard(),
    );

    cardRepository = adapter is DBSQLAdapter
        ? DBSQLEntityRepository<EncryptedCard>(
            adapter as DBSQLAdapter,
            'card',
            entityHandler,
          )
        : DBEntityRepository<EncryptedCard>(adapter, 'card', entityHandler);

    addTearDown(() {
      adapter.close();
      close();
    });
  }
}

/// A 32-byte key: every byte [seed].
Uint8List encryptionTestKey(int seed) =>
    Uint8List.fromList(List.generate(32, (i) => seed));

/// A cipher with the single key [keyId] ([encryptionTestKey] of [seed]).
EntityFieldCipherAESGCM encryptionTestCipher({
  String keyId = 'k1',
  int seed = 1,
}) => EntityFieldCipherAESGCM(
  keys: {keyId: encryptionTestKey(seed)},
  currentKeyId: keyId,
);

/// An [EntityFieldCipher] counting the [encryptions] of [cipher]: to check
/// that an unchanged value isn't encrypted again.
class _CountingCipher extends EntityFieldCipher {
  final EntityFieldCipher cipher;

  int encryptions = 0;

  _CountingCipher(this.cipher);

  @override
  String encrypt(String plain, {required String aad}) {
    ++encryptions;
    return cipher.encrypt(plain, aad: aad);
  }

  @override
  String decrypt(String value, {required String aad}) =>
      cipher.decrypt(value, aad: aad);
}

/// An [EntityFieldCipherException], also wrapped by an adapter's exception
/// (e.g. `DBSQLMemoryAdapterException`, with it as the parent error).
final throwsEntityFieldCipherError = throwsA(
  predicate(
    (e) =>
        e is EntityFieldCipherException ||
        '$e'.contains('EntityFieldCipherException'),
    'an EntityFieldCipherException',
  ),
);

/// The log records (their messages and errors), of every level, while
/// running [f]: to check that no secret is logged.
Future<String> capturedLogs(Future<void> Function() f) async {
  var logs = StringBuffer();

  // Every level (e.g. the transactions' `INFO` logs, with their results):
  var rootLevel = logging.Logger.root.level;
  logging.Logger.root.level = logging.Level.ALL;

  var subscription = logging.Logger.root.onRecord.listen((r) {
    logs
      ..writeln(r.message)
      ..writeln(r.error ?? '');
  });
  try {
    await f();
  } finally {
    await subscription.cancel();
    logging.Logger.root.level = rootLevel;
  }
  return '$logs';
}

/// The `EntityField.encrypted()` tests of the adapter created by
/// [adapterFactory] (a new one per test), in a group named by [adapterName].
///
/// The adapter must generate its tables. A database that keeps its rows
/// between tests (PostgreSQL, MySQL, a SQLite file) needs [clearTable]: the
/// `card` table is emptied at the start of each test. The field queries are
/// only tested with a SQL adapter (an object adapter only queries by ID).
void runEncryptedFieldAdapterTests(
  String adapterName,
  DBAdapter Function(EncryptedCardProvider p) adapterFactory, {
  bool clearTable = false,
}) {
  group('$adapterName: encrypted field', () {
    // The cipher and `allowPlainStorage` are globals: restored after each
    // test.
    late EntityFieldCipher? cipherBefore;
    late bool allowPlainStorageBefore;
    setUp(() {
      cipherBefore = EntityFieldCipher.global;
      allowPlainStorageBefore = EntityFieldCipher.allowPlainStorage;
    });
    tearDown(() {
      EntityFieldCipher.global = cipherBefore;
      EntityFieldCipher.allowPlainStorage = allowPlainStorageBefore;
    });

    /// A new provider (and adapter), initialized, with an empty `card`
    /// table ([clearTable]).
    Future<EncryptedCardProvider> openProvider() async {
      var p = EncryptedCardProvider(adapterFactory);
      await p.adapter.ensureInitialized();

      if (clearTable) {
        var sqlAdapter = p.adapter as DBSQLAdapter;
        var q = sqlAdapter.dialect.elementQuote;
        var ok = await sqlAdapter.executeTableSQL('DELETE FROM ${q}card$q');
        expect(ok, isTrue, reason: "Can't clear table `card`");
      }

      return p;
    }

    test('stored encrypted, loaded decrypted', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      var repo = p.cardRepository;

      // Explicit IDs: the object adapters don't generate them.
      var id = await repo.store(
        EncryptedCard(id: 1, holder: 'Joe', secret: '4111-123'),
      );

      var card = await repo.selectByID(id);
      expect(card!.holder, equals('Joe'));
      expect(card.secret, equals('4111-123'));

      // An update encrypts again:
      card.secret = '5500-456';
      await repo.store(card);
      expect((await repo.selectByID(id))!.secret, equals('5500-456'));

      // `null` and empty: stored as is.
      var idNull = await repo.store(EncryptedCard(id: 2, holder: 'Ann'));
      var idEmpty = await repo.store(
        EncryptedCard(id: 3, holder: 'Bob', secret: ''),
      );
      expect((await repo.selectByID(idNull))!.secret, isNull);
      expect((await repo.selectByID(idEmpty))!.secret, isEmpty);

      // Stored encrypted: not loaded with another key, nor with no cipher.
      EntityFieldCipher.global = encryptionTestCipher(seed: 9);
      await expectLater(
        () async => await repo.selectByID(id),
        throwsEntityFieldCipherError,
      );

      EntityFieldCipher.global = null;
      await expectLater(
        () async => await repo.selectByID(id),
        throwsEntityFieldCipherError,
      );

      // A plain (unencrypted) field loads with no cipher:
      expect((await repo.selectByID(idNull))!.holder, equals('Ann'));
    });

    test('a long value: fits its column', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      var repo = p.cardRepository;

      // Multi-byte characters: the longest encrypted value of a length.
      var long = List.filled(500, 'çã€').join();
      var id = await repo.store(
        EncryptedCard(id: 1, holder: 'Joe', secret: long),
      );
      expect((await repo.selectByID(id))!.secret, equals(long));
    });

    test('no cipher: not stored (unless allowPlainStorage)', () async {
      EntityFieldCipher.global = null;
      EntityFieldCipher.allowPlainStorage = false;

      var p = await openProvider();
      var repo = p.cardRepository;

      await expectLater(
        () async =>
            await repo.store(EncryptedCard(id: 1, holder: 'Joe', secret: 's')),
        throwsEntityFieldCipherError,
      );

      // Nothing secret: stored.
      var id = await repo.store(EncryptedCard(id: 2, holder: 'Ann'));
      expect((await repo.selectByID(id))!.holder, equals('Ann'));
    });

    test('a plain value starting with `enc:`: encrypted', () async {
      var cipher = EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      var repo = p.cardRepository;

      // Looks encrypted (the prefix), but isn't: encrypted, and loaded.
      var id = await repo.store(
        EncryptedCard(id: 1, holder: 'Joe', secret: 'enc:my-secret-123'),
      );
      expect((await repo.selectByID(id))!.secret, 'enc:my-secret-123');
      expect((await repo.selectAll()).map((c) => c.secret), [
        'enc:my-secret-123',
      ]);

      // A value already encrypted for this field (e.g. another row's, from a
      // leaked dump, submitted by a client): encrypted again, so loaded back
      // as that opaque encrypted text (never as the other row's secret).
      var encrypted = cipher.encrypt('s2', aad: 'card.secret');
      var id2 = await repo.store(
        EncryptedCard(id: 2, holder: 'Ann', secret: encrypted),
      );
      expect((await repo.selectByID(id2))!.secret, equals(encrypted));
    });

    test('populateFromSource (a restore): encrypted values restored', () async {
      var cipher = EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      var repo = p.cardRepository;

      var encrypted = cipher.encrypt('s1', aad: 'card.secret');
      // Encrypted for another field: not decrypted (kept as an opaque value).
      var otherField = cipher.encrypt('s3', aad: 'other.secret');

      await p.populateFromSource({
        'card': [
          {'id': 1, 'holder': 'Joe', 'secret': encrypted},
          {'id': 2, 'holder': 'Ann', 'secret': 'plain2'},
          {'id': 3, 'holder': 'Bob', 'secret': otherField},
        ],
      });

      // The encrypted value restored (not encrypted twice), the plain one
      // encrypted:
      expect((await repo.selectByID(1))!.secret, equals('s1'));
      expect((await repo.selectByID(2))!.secret, equals('plain2'));
      expect((await repo.selectByID(3))!.secret, equals(otherField));
    });

    test('an unchanged loaded value: not encrypted again', () async {
      var cipher = _CountingCipher(encryptionTestCipher());
      EntityFieldCipher.global = cipher;

      var p = await openProvider();
      var repo = p.cardRepository;

      await repo.store(EncryptedCard(id: 1, holder: 'Joe', secret: 's1'));
      expect(cipher.encryptions, equals(1));

      // Loaded (decrypted, tracked) and stored with only a plain field
      // changed: its encrypted field is not in the update (not encrypted).
      var card = (await repo.selectByID(1))!;
      card.holder = 'Joseph';
      await repo.store(card);
      expect(cipher.encryptions, equals(1));

      // Stored unchanged: nothing updated.
      await repo.store(card);
      expect(cipher.encryptions, equals(1));

      // Its encrypted field changed: encrypted.
      card.secret = 's2';
      await repo.store(card);
      expect(cipher.encryptions, equals(2));

      var loaded = (await repo.selectByID(1))!;
      expect(loaded.holder, equals('Joseph'));
      expect(loaded.secret, equals('s2'));
    });

    test('plain values: loaded, then encryptPlainFields', () async {
      // No cipher (development): stored plain.
      EntityFieldCipher.global = null;
      EntityFieldCipher.allowPlainStorage = true;

      var p = await openProvider();
      var repo = p.cardRepository;

      var id1 = await repo.store(
        EncryptedCard(id: 1, holder: 'Joe', secret: 's1'),
      );
      var id2 = await repo.store(
        EncryptedCard(id: 2, holder: 'Ann', secret: 's2'),
      );
      var id3 = await repo.store(EncryptedCard(id: 3, holder: 'Bob'));

      await expectLater(
        () async => await repo.encryptPlainFields(),
        throwsStateError,
      );

      EntityFieldCipher.global = encryptionTestCipher();

      // The plain values load as is:
      expect((await repo.selectByID(id1))!.secret, equals('s1'));

      // A store of an unchanged entity doesn't encrypt it:
      await repo.store((await repo.selectByID(id1))!);

      expect(await repo.encryptPlainFields(batchSize: 1), equals(2));
      expect(await repo.encryptPlainFields(), equals(0));

      expect((await repo.selectByID(id1))!.secret, equals('s1'));
      expect((await repo.selectByID(id2))!.secret, equals('s2'));
      expect((await repo.selectByID(id3))!.secret, isNull);

      // Now stored encrypted:
      EntityFieldCipher.global = null;
      await expectLater(
        () async => await repo.selectByID(id1),
        throwsEntityFieldCipherError,
      );
    });

    test('a store error: the plain value not logged', () async {
      var p = await openProvider();
      var repo = p.cardRepository;

      // No cipher, not in development: the store fails.
      EntityFieldCipher.global = null;
      EntityFieldCipher.allowPlainStorage = false;

      Object? error;
      var logs = await capturedLogs(() async {
        try {
          await repo.store(
            EncryptedCard(id: 5, holder: 'Joe', secret: 'TOPSECRET'),
          );
        } catch (e) {
          error = e;
        }
      });

      expect(error, isNotNull);
      expect('$error', isNot(contains('TOPSECRET')));
      // Logged by the SQL repositories (masked: `EncryptedCard#5`), never
      // with the value (the object adapters don't log it):
      if (p.adapter is DBSQLAdapter) {
        expect(logs, contains('EncryptedCard#5'));
      }
      expect(logs, isNot(contains('TOPSECRET')));
    });

    test('loaded (decrypted): the plain value not logged', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      var repo = p.cardRepository;

      var logs = await capturedLogs(() async {
        await repo.store(
          EncryptedCard(id: 1, holder: 'Joe', secret: 'TOPSECRET'),
        );

        // The transactions' logs (`Committed> ... result: ...`):
        expect((await repo.selectByID(1))!.secret, equals('TOPSECRET'));
        expect((await repo.selectAll()).single.secret, equals('TOPSECRET'));
        expect(
          (await Transaction.executeBlock(
            (t) => repo.selectByID(1, transaction: t),
          ))!.secret,
          equals('TOPSECRET'),
        );
      });

      // Logged (with the results masked), never with the value:
      expect(logs, contains('Committed>'));
      expect(logs, isNot(contains('TOPSECRET')));
    });

    test('a rejected query in a transaction: not logged', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      if (p.adapter is! DBSQLAdapter) {
        markTestSkipped('No query by field in ${p.adapter.runtimeType}');
        return;
      }
      var repo = p.cardRepository;

      await repo.store(EncryptedCard(id: 1, holder: 'Joe', secret: 's1'));

      Object? error;
      var logs = await capturedLogs(() async {
        try {
          await Transaction.executeBlock(
            (t) => repo.selectByQuery('secret == "TOPSECRET"', transaction: t),
          );
        } catch (e) {
          error = e;
        }
      });

      // (Wrapped by a `TransactionAbortedError`.)
      expect('$error', contains('encrypted field'));
      expect('$error', isNot(contains('TOPSECRET')));
      // Also not in the transaction's logs of its operations:
      expect(logs, isNot(contains('TOPSECRET')));
    });

    test('a rejected query: the condition not logged', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      // An object adapter has no query by field (only by ID): skipped.
      if (p.adapter is! DBSQLAdapter) {
        markTestSkipped('No query by field in ${p.adapter.runtimeType}');
        return;
      }
      var repo = p.cardRepository;

      await repo.store(EncryptedCard(id: 1, holder: 'Joe', secret: 's1'));

      var queries = <Future<Object?> Function()>[
        () async => await repo.selectByQuery('secret == "TOPSECRET"'),
        () async =>
            await repo.selectByQuery('secret == ?', parameters: ['TOPSECRET']),
        () async => await repo.selectByQuery(
          'holder == "x" || secret == ?',
          parameters: ['TOPSECRET'],
        ),
        () async => await repo.selectIDsByQuery<int>(
          'secret == ?',
          parameters: ['TOPSECRET'],
        ),
        () async =>
            await repo.countByQuery('secret == ?', parameters: ['TOPSECRET']),
        () async =>
            await repo.deleteByQuery('secret == ?', parameters: ['TOPSECRET']),
      ];

      for (var query in queries) {
        Object? error;
        var logs = await capturedLogs(() async {
          try {
            await query();
          } catch (e) {
            error = e;
          }
        });
        expect(error, isA<EncryptedFieldConditionError>());
        expect('$error', isNot(contains('TOPSECRET')));
        expect(logs, isNot(contains('TOPSECRET')));
      }

      // Nothing deleted:
      expect((await repo.selectByID(1))?.secret, equals('s1'));
    });

    test('not orderable (orderBy), on any adapter', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      var repo = p.cardRepository;

      await repo.store(EncryptedCard(id: 1, holder: 'Joe', secret: 's1'));
      await repo.store(EncryptedCard(id: 2, holder: 'Ann', secret: 's2'));

      // Its ciphertext has no meaningful order: refused, also by the object
      // adapters (no SQL), for every select form.
      expect(() => repo.selectAll(orderBy: 'secret'), throwsArgumentError);
      expect(
        () => repo.select(ConditionIdIN([1, 2]), orderBy: 'secret'),
        throwsArgumentError,
      );
      expect(
        () => repo.selectIDsBy(ConditionIdIN([1, 2]), orderBy: 'secret'),
        throwsArgumentError,
      );

      // A plain field orders:
      expect(
        (await repo.selectAll(orderBy: 'holder')).map((c) => c.id).toList(),
        equals([2, 1]),
      );
    });

    test('queryable only by null or empty', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = await openProvider();
      // An object adapter has no query by field (only by ID): skipped.
      if (p.adapter is! DBSQLAdapter) {
        markTestSkipped('No query by field in ${p.adapter.runtimeType}');
        return;
      }
      var repo = p.cardRepository;

      await repo.store(EncryptedCard(id: 1, holder: 'Joe', secret: 's1'));
      await repo.store(EncryptedCard(id: 2, holder: 'Ann'));
      await repo.store(EncryptedCard(id: 3, holder: 'Bob', secret: ''));

      expect(
        (await repo.selectByQuery(
          'holder == ?',
          parameters: ['Joe'],
        )).map((c) => c.secret),
        equals(['s1']),
      );

      Future<List<int?>> idsBy(String query, [Object? parameters]) async =>
          (await repo.selectByQuery(
            query,
            parameters: parameters,
          )).map((c) => c.id).toList()..sort();

      expect(await idsBy('secret == null'), equals([2]));
      expect(await idsBy('secret == ?', [null]), equals([2]));
      expect(await idsBy('secret == ""'), equals([3]));
      expect(await idsBy('secret == ?', ['']), equals([3]));
      expect(await idsBy('secret != null'), equals([1, 3]));
      // A negated condition also matches a `NULL` (as for any field):
      expect(await idsBy('secret != ""'), equals([1, 2]));
      expect(await idsBy('secret =~ [null, ""]'), equals([2, 3]));
      expect(
        await idsBy('secret =~ ?', [
          [null, ''],
        ]),
        equals([2, 3]),
      );
      expect(await idsBy('secret !~ [null, ""]'), equals([1]));

      Matcher throwsEncryptedFieldError(String secret) => throwsA(
        isA<ConditionEncodingError>().having(
          (e) => e.toString(),
          'message',
          allOf(contains('encrypted field'), isNot(contains(secret))),
        ),
      );

      await expectLater(
        () async => await idsBy('secret == ?', ['s1']),
        throwsEncryptedFieldError('s1'),
      );
      await expectLater(
        () async => await idsBy('secret == "s1"'),
        throwsEncryptedFieldError('s1'),
      );
      await expectLater(
        () async => await idsBy('secret != ?', ['s1']),
        throwsEncryptedFieldError('s1'),
      );
      await expectLater(
        () async => await idsBy('secret =~ [null, "s1"]'),
        throwsEncryptedFieldError('s1'),
      );
      await expectLater(
        () async => await idsBy('secret =~ ?', [
          ['', 's1'],
        ]),
        throwsEncryptedFieldError('s1'),
      );
      // Only an equality, even with an empty value:
      await expectLater(
        () async => await idsBy('secret > ""'),
        throwsEncryptedFieldError('s1'),
      );
    });
  });
}
