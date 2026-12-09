@TestOn('vm')
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:bones_api/bones_api.dart';
import 'package:bones_api/bones_api_db_sqlite.dart';
import 'package:test/test.dart';

import 'bones_api_entity_field_encryption_tests_base.dart';

/// `EntityField.encrypted()` (encrypted by `DBRepositoryAdapter`, decrypted
/// by `DBEntityRepository.resolveEntities`) and `EntityFieldCipherAESGCM`.

/// An [APIRoot] with the `card` repository ([EncryptedCardProvider]) and
/// [apiConfig].
class _Root extends APIRoot {
  _Root(String name, Map<String, dynamic> apiConfig)
    : super(name, '1.0', apiConfig: apiConfig);

  @override
  FutureOr<List<EntityRepositoryProvider>> loadEntityRepositoryProviders() => [
    EncryptedCardProvider(
      (p) => DBSQLMemoryAdapter(parentRepositoryProvider: p),
    ),
  ];

  @override
  Set<APIModule> loadModules() => {};
}

/// An [APIRoot] with an [APIDBModule] (its `dump`) over [provider] (the
/// `card` repository).
class _DumpRoot extends APIRoot {
  final EncryptedCardProvider provider = EncryptedCardProvider(
    (p) => DBSQLMemoryAdapter(parentRepositoryProvider: p),
  );

  _DumpRoot(String name, Map<String, dynamic> apiConfig)
    : super(name, '1.0', apiConfig: apiConfig);

  @override
  FutureOr<List<EntityRepositoryProvider>> loadEntityRepositoryProviders() => [
    provider,
  ];

  @override
  Set<APIModule> loadModules() => {APIDBModule(this, onlyOnDevelopment: false)};
}

/// An entity referencing a [EncryptedCard] (its encrypted field reached by a
/// reference path: `card.secret`).
class _Wallet extends Entity {
  int? id;
  String name;
  EncryptedCard? card;

  _Wallet({this.id, this.name = '', this.card});

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'name', 'card'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'name' => name as V?,
    'card' => card as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'name' => TypeInfo.tString,
    'card' => TypeInfo<EncryptedCard>.fromType(EncryptedCard),
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'name':
        name = value as String;
      case 'card':
        card = value as EncryptedCard?;
    }
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'card': card?.id};

  /// With its [card] (as often done): its plain secret (never to be logged).
  @override
  String toString() => 'Wallet{id: $id, name: $name, card: $card}';
}

/// A provider with the `card` and `wallet` repositories (SQL memory).
class _WalletProvider extends EntityRepositoryProvider {
  late final DBSQLMemoryAdapter adapter;
  late final DBSQLEntityRepository<EncryptedCard> cardRepository;
  late final DBSQLEntityRepository<_Wallet> walletRepository;

  _WalletProvider() {
    adapter = DBSQLMemoryAdapter(parentRepositoryProvider: this);

    cardRepository = DBSQLEntityRepository<EncryptedCard>(
      adapter,
      'card',
      GenericEntityHandler<EncryptedCard>(
        instantiatorDefault: EncryptedCard.new,
        sampleEntity: EncryptedCard(),
      ),
    );

    walletRepository = DBSQLEntityRepository<_Wallet>(
      adapter,
      'wallet',
      GenericEntityHandler<_Wallet>(
        instantiatorDefault: _Wallet.new,
        sampleEntity: _Wallet(),
      ),
    );

    addTearDown(() {
      adapter.close();
      close();
    });
  }
}

/// An entity with no encrypted field.
class _Note extends Entity {
  int? id;
  String text;

  _Note({this.id, this.text = ''});

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'text'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'text' => text as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'text' => TypeInfo.tString,
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'text':
        text = value as String;
    }
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'text': text};
}

/// An [APIRoot] with only a `note` repository ([_Note], no encrypted field)
/// whose `GenericEntityHandler` has no `sampleEntity`: its fields are not
/// known until an entity is seen.
class _PlainRoot extends APIRoot {
  _PlainRoot(String name, Map<String, dynamic> apiConfig)
    : super(name, '1.0', apiConfig: apiConfig);

  @override
  FutureOr<List<EntityRepositoryProvider>> loadEntityRepositoryProviders() => [
    _NoteProvider(),
  ];

  @override
  Set<APIModule> loadModules() => {};
}

/// An object adapter: a SQL adapter generating its tables needs the entity's
/// fields at start (an inspected handler), unrelated to the encryption check.
class _NoteProvider extends EntityRepositoryProvider {
  _NoteProvider() {
    var adapter = DBObjectMemoryAdapter(parentRepositoryProvider: this);

    DBEntityRepository<_Note>(
      adapter,
      'note',
      GenericEntityHandler<_Note>(
        instantiatorFromMap: (m) => _Note(id: m['id'], text: m['text'] ?? ''),
      ),
    );

    addTearDown(() {
      adapter.close();
      close();
    });
  }
}

/// Initializes [root]: `true` if OK, `false` if it failed (a result not OK
/// or an error).
Future<bool> _initializeRoot(APIRoot root) async {
  addTearDown(root.close);
  try {
    var result = await root.ensureInitialized();
    return result.ok;
  } catch (_) {
    return false;
  }
}

void main() {
  // The cipher and `allowPlainStorage` are globals: restored after each test.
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

  group('EntityFieldCipherAESGCM', () {
    test('round trip', () {
      var cipher = encryptionTestCipher();
      var plain = '{"card_number":"4111111111111111","cvv":"123"}';

      var encrypted = cipher.encrypt(plain, aad: 'card.secret');
      expect(encrypted, startsWith('enc:v1:k1:'));
      expect(encrypted, isNot(contains('4111')));
      expect(EntityFieldCipher.isEncrypted(encrypted), isTrue);
      expect(EntityFieldCipher.isEncrypted(plain), isFalse);

      expect(cipher.decrypt(encrypted, aad: 'card.secret'), equals(plain));

      // A random nonce: never the same encrypted value.
      expect(cipher.encrypt(plain, aad: 'card.secret'), isNot(encrypted));

      // Not ASCII:
      expect(
        cipher.decrypt(cipher.encrypt('ção €', aad: 'a'), aad: 'a'),
        equals('ção €'),
      );
    });

    test('another `aad`, key or a tampered value: not decrypted', () {
      var cipher = encryptionTestCipher();
      var encrypted = cipher.encrypt('secret', aad: 'card.secret');

      expect(
        () => cipher.decrypt(encrypted, aad: 'card.holder'),
        throwsA(isA<EntityFieldCipherException>()),
      );

      expect(
        () =>
            encryptionTestCipher(seed: 2)
                .decrypt(encrypted, aad: 'card.secret'),
        throwsA(isA<EntityFieldCipherException>()),
      );

      expect(
        () =>
            encryptionTestCipher(keyId: 'k2')
                .decrypt(encrypted, aad: 'card.secret'),
        throwsA(
          isA<EntityFieldCipherException>().having(
            (e) => e.message,
            'message',
            contains('Unknown key `k1`'),
          ),
        ),
      );

      var last = encrypted[encrypted.length - 2];
      var tampered =
          '${encrypted.substring(0, encrypted.length - 2)}'
          '${last == 'A' ? 'B' : 'A'}'
          '${encrypted[encrypted.length - 1]}';
      expect(
        () => cipher.decrypt(tampered, aad: 'card.secret'),
        throwsA(isA<EntityFieldCipherException>()),
      );

      expect(
        () => cipher.decrypt('enc:v9:k1:AAAA', aad: 'card.secret'),
        throwsA(isA<EntityFieldCipherException>()),
      );

      expect(
        () => cipher.decrypt('plain', aad: 'card.secret'),
        throwsA(isA<EntityFieldCipherException>()),
      );
    });

    test('key rotation', () {
      var cipher1 = encryptionTestCipher();
      var encrypted1 = cipher1.encrypt('old', aad: 'a');

      var cipher2 = EntityFieldCipherAESGCM(
        keys: {'k1': encryptionTestKey(1), 'k2': encryptionTestKey(2)},
        currentKeyId: 'k2',
      );

      expect(cipher2.decrypt(encrypted1, aad: 'a'), equals('old'));

      var encrypted2 = cipher2.encrypt('new', aad: 'a');
      expect(encrypted2, startsWith('enc:v1:k2:'));
      expect(cipher2.decrypt(encrypted2, aad: 'a'), equals('new'));
    });

    test('invalid keys', () {
      expect(
        () => EntityFieldCipherAESGCM(
          keys: {'k1': Uint8List(16)},
          currentKeyId: 'k1',
        ),
        throwsArgumentError,
      );
      expect(
        () => EntityFieldCipherAESGCM(keys: {}, currentKeyId: 'k1'),
        throwsArgumentError,
      );
      expect(
        () => EntityFieldCipherAESGCM(
          keys: {'k:1': encryptionTestKey(1)},
          currentKeyId: 'k:1',
        ),
        throwsArgumentError,
      );
      expect(
        () => EntityFieldCipherAESGCM(
          keys: {'k1': encryptionTestKey(1)},
          currentKeyId: 'x',
        ),
        throwsArgumentError,
      );
    });

    test('fromConfig', () {
      var k1 = base64.encode(encryptionTestKey(1));
      var k2 = base64.encode(encryptionTestKey(2));

      var cipher = EntityFieldCipherAESGCM.fromConfig({
        'current': 'k2',
        'keys': {'k1': k1, 'k2': k2},
      });
      expect(cipher.currentKeyId, equals('k2'));
      expect(cipher.keys.keys, unorderedEquals(['k1', 'k2']));

      // A single key: `current` optional.
      expect(
        EntityFieldCipherAESGCM.fromConfig({
          'keys': {'k1': k1},
        }).currentKeyId,
        equals('k1'),
      );

      expect(
        () => EntityFieldCipherAESGCM.fromConfig({
          'keys': {'k1': k1, 'k2': k2},
        }),
        throwsArgumentError,
      );
      expect(
        () => EntityFieldCipherAESGCM.fromConfig({'keys': {}}),
        throwsArgumentError,
      );
      expect(
        () => EntityFieldCipherAESGCM.fromConfig({
          'keys': {'k1': '#not-base64#'},
        }),
        throwsArgumentError,
      );
      expect(
        () => EntityFieldCipherAESGCM.fromConfig({
          'keys': {'k1': base64.encode(Uint8List(8))},
        }),
        throwsArgumentError,
      );
    });

    test('encryptedLength', () {
      var cipher = encryptionTestCipher(
        keyId: 'k' * EntityFieldCipherAESGCM.keyIdMaxLength,
      );
      for (var n in [0, 1, 10, 100, 255]) {
        var plain = '€' * n; // 3 bytes per character.
        expect(
          cipher.encrypt(plain, aad: 'a').length,
          lessThanOrEqualTo(EntityFieldCipherAESGCM.encryptedLength(n)),
        );
      }
    });
  });

  group('EntityField.encrypted()', () {
    test('annotation', () {
      const f = EntityField.encrypted();
      expect(f.isEncrypted, isTrue);
      expect(const EntityField.hidden().isEncrypted, isFalse);
      expect([f].hasEncrypted, isTrue);
      expect(<EntityAnnotation>[f].encrypted, equals([f]));

      // The invalid value of an encrypted field is masked:
      const fMax = EntityField(encrypted: true, maximum: 3);
      var invalid = fMax.validateValue('secret-value', fieldName: 'secret');
      expect(invalid, isNotNull);
      expect(invalid!.value, equals(EntityField.encryptedValueMask));
      expect(invalid.toString(), isNot(contains('secret-value')));
    });

    test('encryptedFields', () {
      var entityHandler = GenericEntityHandler<EncryptedCard>(
        instantiatorDefault: EncryptedCard.new,
        sampleEntity: EncryptedCard(),
      );
      expect(entityHandler.encryptedFields(), equals({'secret'}));
    });
  });

  group('APIRoot: `entity_field_encryption`', () {
    test('the cipher from the config', () async {
      EntityFieldCipher.global = null;

      var root = _Root('enc-config', {
        'entity_field_encryption': {
          'current': 'k1',
          'keys': {'k1': base64.encode(encryptionTestKey(1))},
        },
      });

      expect(await _initializeRoot(root), isTrue);

      var cipher = EntityFieldCipher.global;
      expect(cipher, isA<EntityFieldCipherAESGCM>());
      expect((cipher as EntityFieldCipherAESGCM).currentKeyId, equals('k1'));
    });

    test('the keys are masked in the config\'s `toString`', () {
      var key = base64.encode(encryptionTestKey(7));
      var config = APIConfig({
        'entity_field_encryption': {
          'current': 'k7',
          'keys': {'k7': key},
        },
        'name': 'x',
      });
      expect('$config', isNot(contains(key)));
      expect('$config', contains('entity_field_encryption'));
    });

    test('an invalid config: not started', () {
      EntityFieldCipher.global = null;

      expect(
        () => _Root('enc-invalid', {
          'entity_field_encryption': {
            'keys': {'k1': base64.encode(Uint8List(8))},
          },
        }),
        throwsArgumentError,
      );
      expect(EntityFieldCipher.global, isNull);
    });

    test('no key, in production: not started', () async {
      EntityFieldCipher.global = null;

      var root = _Root('enc-production', {});
      expect(await _initializeRoot(root), isFalse);
    });

    test('no key, in development: started (a warning)', () async {
      EntityFieldCipher.global = null;
      EntityFieldCipher.allowPlainStorage = false;

      var root = _Root('enc-development', {'development': true});
      expect(await _initializeRoot(root), isTrue);
      expect(EntityFieldCipher.global, isNull);
      expect(EntityFieldCipher.allowPlainStorage, isTrue);
    });

    test('`APIDBModule.dump`: encrypted fields kept encrypted', () async {
      EntityFieldCipher.global = null;

      var root = _DumpRoot('enc-dump', {
        'entity_field_encryption': {
          'current': 'k1',
          'keys': {'k1': base64.encode(encryptionTestKey(1))},
        },
      });
      expect(await _initializeRoot(root), isTrue);

      var repo = root.provider.cardRepository;
      await repo.store(
        EncryptedCard(id: 1, holder: 'Joe', secret: 'TOPSECRET'),
      );
      await repo.store(EncryptedCard(id: 2, holder: 'Ann'));

      var module = root.getModule('db') as APIDBModule;

      Future<List<Map>> dumpCards() async {
        var response = await module.dump(false);
        var dump = response.payload as Map;
        return (dump['card'] as List).cast<Map>()
          ..sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
      }

      var cards = await dumpCards();
      expect(cards.map((c) => c['holder']), equals(['Joe', 'Ann']));
      expect(cards[1]['secret'], isNull);

      var secret = cards[0]['secret'] as String;
      expect(secret, startsWith('enc:v1:k1:'));
      expect(
        EntityFieldCipher.global!.decrypt(secret, aad: 'card.secret'),
        equals('TOPSECRET'),
      );

      // Without a cipher the encrypted values can't be loaded: no dump.
      var cipher = EntityFieldCipher.global;
      EntityFieldCipher.global = null;
      await expectLater(dumpCards, throwsEntityFieldCipherError);

      // (Its encrypted value deleted with the cipher: it's loaded.)
      EntityFieldCipher.global = cipher;
      await repo.deleteByQuery('id == ?', parameters: [1]);

      // Development, no cipher, a value stored plain: removed (not in clear).
      EntityFieldCipher.global = null;
      EntityFieldCipher.allowPlainStorage = true;
      await repo.store(
        EncryptedCard(id: 3, holder: 'Bob', secret: 'PLAINSECRET'),
      );
      var cards2 = await dumpCards();
      expect(cards2.map((c) => c['secret']), equals([null, null]));
      expect('$cards2', isNot(contains('PLAINSECRET')));
    });

    test('a copy in another `Isolate` (a worker): its cipher set', () async {
      EntityFieldCipher.global = null;

      var root = _Root('enc-isolate-copy', {
        'entity_field_encryption': {
          'current': 'k1',
          'keys': {'k1': base64.encode(encryptionTestKey(1))},
        },
      });
      // Not initialized: an initialized root with repositories isn't
      // sendable (its initialization result holds them).
      addTearDown(root.close);

      var encrypted = EntityFieldCipher.global!.encrypt('s1', aad: 'card.s');

      root.prepareForIsolateCopy();
      try {
        // As an `APIServerWorker`: a copy, initialized before any request.
        var copyResult = await Isolate.run(() {
          var before = EntityFieldCipher.global;
          root.initializeIsolateCopy();
          var decrypted = EntityFieldCipher.global?.decrypt(
            encrypted,
            aad: 'card.s',
          );
          return '$before|$decrypted';
        });
        expect(copyResult, equals('null|s1'));
      } finally {
        root.finishIsolateCopy();
      }
    });

    test(
      'a copy in another `Isolate`, in development: plain storage',
      () async {
        EntityFieldCipher.global = null;
        EntityFieldCipher.allowPlainStorage = false;

        var root = _Root('enc-isolate-copy-dev', {'development': true});
        addTearDown(root.close);
        // Not set by the constructor (only at `initialize`):
        expect(EntityFieldCipher.allowPlainStorage, isFalse);

        root.prepareForIsolateCopy();
        try {
          var copyResult = await Isolate.run(() {
            var before = EntityFieldCipher.allowPlainStorage;
            root.initializeIsolateCopy();
            return '$before|${EntityFieldCipher.global}|'
                '${EntityFieldCipher.allowPlainStorage}';
          });
          expect(copyResult, equals('false|null|true'));
        } finally {
          root.finishIsolateCopy();
        }
      },
    );

    test(
      'no key, no encrypted fields, an entity not seen yet: started',
      () async {
        // A `GenericEntityHandler` with no `sampleEntity`: its fields are not
        // known before an entity is seen (they can't be checked).
        EntityFieldCipher.global = null;

        var root = _PlainRoot('enc-plain-not-seen', {});
        expect(await _initializeRoot(root), isTrue);
      },
    );
  });

  test('an entity referencing encrypted fields: masked in logs', () async {
    var p = _WalletProvider();
    await p.adapter.ensureInitialized();

    var wallet = _Wallet(
      id: 7,
      name: 'w1',
      card: EncryptedCard(id: 1, holder: 'Joe', secret: 'TOPSECRET'),
    );
    expect('$wallet', contains('TOPSECRET'));

    // No encrypted field of its own, but its `card`'s:
    var walletHandler = p.walletRepository.entityHandler;
    expect(walletHandler.encryptedFields(), isEmpty);
    expect(walletHandler.hasEncryptedFieldsDeep(), isTrue);
    expect(walletHandler.describeEntity(wallet), equals('_Wallet#7'));
    expect(EntityHandler.describeEntityOf([wallet]), equals('[_Wallet#7]'));

    // A sub-entity's `EntityFieldInvalid`: its value masked in its message.
    var invalid = EntityFieldInvalid('entity(_Wallet) field(card)', wallet);
    expect(invalid.message, isNot(contains('TOPSECRET')));
    expect('$invalid', isNot(contains('TOPSECRET')));

    // An entity with no (referenced) encrypted field: its `toString`.
    var noteHandler = GenericEntityHandler<_Note>(
      instantiatorDefault: _Note.new,
      sampleEntity: _Note(),
    );
    var note = _Note(id: 3, text: 'hello');
    expect(noteHandler.hasEncryptedFieldsDeep(), isFalse);
    expect(noteHandler.describeEntity(note), equals('$note'));

    // A store error (no cipher): the wallet (with its card) not logged.
    EntityFieldCipher.global = null;
    EntityFieldCipher.allowPlainStorage = false;

    Object? error;
    var logs = await capturedLogs(() async {
      try {
        await p.walletRepository.store(wallet);
      } catch (e) {
        error = e;
      }
    });
    expect(error, isNotNull);
    expect('$error', isNot(contains('TOPSECRET')));
    expect(logs, isNot(contains('TOPSECRET')));
  });

  test('through a reference (`card.secret`): only by null or empty', () async {
    EntityFieldCipher.global = encryptionTestCipher();

    var p = _WalletProvider();
    await p.adapter.ensureInitialized();

    var card = EncryptedCard(holder: 'Joe', secret: 's1');
    await p.walletRepository.store(_Wallet(name: 'w1', card: card));

    var card2 = EncryptedCard(holder: 'Ann');
    await p.walletRepository.store(_Wallet(name: 'w2', card: card2));

    Future<List<String>> walletsBy(String query, [List? parameters]) async =>
        (await p.walletRepository.selectByQuery(
          query,
          parameters: parameters,
        )).map((w) => w.name).toList()..sort();

    expect(await walletsBy('card.secret == null'), equals(['w2']));
    expect(await walletsBy('card.secret == ?', [null]), equals(['w2']));
    expect(await walletsBy('card.secret != null'), equals(['w1']));
    expect(await walletsBy('card.secret =~ [null, ""]'), equals(['w2']));

    // A plain field through the reference: OK.
    expect(
      (await p.walletRepository.selectByQuery(
        'card.holder == ?',
        parameters: ['Joe'],
      )).map((w) => w.name),
      equals(['w1']),
    );

    // Loaded through the reference: decrypted.
    var wallet = (await p.walletRepository.selectAll()).first;
    expect(wallet.card!.secret, equals('s1'));

    await expectLater(
      () async => await p.walletRepository.selectByQuery(
        'card.secret == ?',
        parameters: ['s1'],
      ),
      throwsA(
        isA<ConditionEncodingError>().having(
          (e) => e.toString(),
          'message',
          allOf(contains('encrypted field'), isNot(contains('s1'))),
        ),
      ),
    );
  });

  // The adapter tests (shared with the PostgreSQL and MySQL tests):
  runEncryptedFieldAdapterTests(
    'DBSQLMemoryAdapter',
    (p) => DBSQLMemoryAdapter(parentRepositoryProvider: p),
  );
  runEncryptedFieldAdapterTests(
    'DBSQLiteAdapter',
    (p) => DBSQLiteAdapter(
      sqliteMemoryPath,
      parentRepositoryProvider: p,
      generateTables: true,
    ),
  );
  runEncryptedFieldAdapterTests(
    'DBObjectMemoryAdapter',
    (p) => DBObjectMemoryAdapter(parentRepositoryProvider: p),
  );
}
