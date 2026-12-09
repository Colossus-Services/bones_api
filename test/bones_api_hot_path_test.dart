@TestOn('vm')
@Timeout(Duration(seconds: 60))
library;

import 'package:bones_api/bones_api.dart';
import 'package:test/test.dart';

import 'bones_api_entity_field_encryption_tests_base.dart';
import 'bones_api_test_entities.dart';

/// Guards for the paths that run on every query, store, call or log line,
/// from the `EntityField.encrypted()` (1.40.0) and `@APISensitive` (1.41.0)
/// features: each must cost a lookup, not a search, an exception or a
/// re-check per call.
///
/// They count the work done (calls of an instantiator, lookups entering a
/// provider, re-checks) as the calls repeat, instead of timing it: a
/// regression shows as a count growing with the calls, on any machine and
/// with no flakiness. The timings are in `bones_api_hot_path_benchmark_test`
/// (tag `benchmark`) and `benchmark/`.
///
/// Also the behavior around them: what is known, cached, masked or found,
/// and when it's checked again.

/// The calls of each operation in the tests: well above the bounds they
/// check (a count per call would reach it).
const _calls = 200;

/// A [GenericEntityHandler] counting the calls of [createDefault] (its
/// [instantiatorDefault], if any) and of [inspectObject] with no instance:
/// what each check of the fields costs while they're unknown.
class _CountingGenericEntityHandler<O extends Entity>
    extends GenericEntityHandler<O> {
  int createDefaultCalls = 0;

  int inspectNullCalls = 0;

  /// The calls of [fieldsTypes]: one per traversal of this entity's
  /// references (`hasEncryptedFieldsDeepIfKnown`).
  int fieldsTypesCalls = 0;

  @override
  Map<String, TypeInfo> fieldsTypes([O? o]) {
    ++fieldsTypesCalls;
    return super.fieldsTypes(o);
  }

  _CountingGenericEntityHandler({
    super.instantiatorDefault,
    super.instantiatorFromMap,
    super.sampleEntity,
  });

  @override
  FutureOr<O?> createDefault() {
    ++createDefaultCalls;
    return super.createDefault();
  }

  @override
  void inspectObject(O? o) {
    if (o == null) ++inspectNullCalls;
    super.inspectObject(o);
  }
}

/// An entity with no encrypted field.
class _Plain extends Entity {
  int? id;
  String text;

  _Plain({this.id, this.text = ''});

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

  @override
  String toString() => 'Plain${toJson()}';
}

/// Types of their own for handlers (one per type is registered globally):
class _PlainA extends _Plain {
  _PlainA({super.id, super.text});
}

class _PlainB extends _Plain {
  _PlainB({super.id});
}

class _PlainC extends _Plain {
  _PlainC({super.id});
}

class _PlainD extends _Plain {}

class _PlainE extends _Plain {
  _PlainE({super.id, super.text});
}

class _CardA extends EncryptedCard {
  _CardA({super.id, super.holder, super.secret});
}

class _CardB extends EncryptedCard {
  _CardB({super.id, super.holder, super.secret});
}

class _CardC extends EncryptedCard {
  _CardC({super.id, super.holder, super.secret});
}

/// An entity referencing another ([ref], of type [R]): for
/// [EntityHandler.hasEncryptedFieldsDeep] through a reference.
class _Holder<R> extends Entity {
  int? id;
  R? ref;

  _Holder({this.id, this.ref});

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'ref'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'ref' => ref as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'ref' => TypeInfo.fromType(R),
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'ref':
        ref = value as R?;
    }
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'ref': ref};
}

class _HolderOfPlainC extends _Holder<_PlainC> {
  _HolderOfPlainC({super.id, super.ref});
}

class _HolderOfCardC extends _Holder<_CardC> {
  _HolderOfCardC({super.id, super.ref});
}

class _PlainF extends _Plain {
  _PlainF({super.id});
}

class _HolderOfPlainF extends _Holder<_PlainF> {
  _HolderOfPlainF({super.id});
}

/// An entity with a field whose type it can't tell (`getFieldType` returns
/// `null` for `extra`): its handler's inspection fails partway.
class _Untyped extends Entity {
  int? id;

  _Untyped({this.id});

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'extra'];

  @override
  V? getField<V>(String key) => key == 'id' ? id as V? : null;

  @override
  TypeInfo? getFieldType(String key) => key == 'id' ? TypeInfo.tInt : null;

  @override
  void setField<V>(String key, V? value) {}

  @override
  Map<String, dynamic> toJson() => {'id': id};

  @override
  String toString() => 'Untyped${toJson()}';
}

/// Two entities referencing each other (a cycle), with no encrypted field.
class _CycleA extends Entity {
  int? id;
  _CycleB? b;

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'b'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'b' => b as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'b' => TypeInfo.fromType(_CycleB),
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {}

  @override
  Map<String, dynamic> toJson() => {'id': id};
}

class _CycleB extends Entity {
  int? id;
  _CycleA? a;

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id', 'a'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'a' => a as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'a' => TypeInfo.fromType(_CycleA),
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {}

  @override
  Map<String, dynamic> toJson() => {'id': id};
}

/// A provider with a [DBSQLMemoryAdapter] (and its [repositories]), counting
/// the repository lookups that enter it ([lookups]): as the global provider
/// knows every provider, a lookup that misses everywhere enters it too.
/// Closed at the test's end.
class _CountingProvider extends EntityRepositoryProvider {
  late final DBSQLMemoryAdapter adapter;

  int lookups = 0;

  _CountingProvider({
    List<DBSQLEntityRepository> Function(DBSQLMemoryAdapter adapter)?
    repositories,
  }) {
    adapter = DBSQLMemoryAdapter(parentRepositoryProvider: this);
    repositories?.call(adapter);

    addTearDown(() {
      adapter.close();
      close();
    });
  }

  @override
  EntityRepository<O>? getEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
    Set<EntityRepositoryProvider>? traversed,
  }) {
    ++lookups;
    return super.getEntityRepository<O>(
      obj: obj,
      type: type,
      name: name,
      traversed: traversed,
    );
  }

  @override
  EntityRepository<O>? getEntityRepositoryByType<O extends Object>(
    Type type, {
    Set<EntityRepositoryProvider>? traversed,
  }) {
    ++lookups;
    return super.getEntityRepositoryByType<O>(type, traversed: traversed);
  }
}

/// A handler of an [EncryptedCard] subtype [O] that knows its fields.
GenericEntityHandler<O> _cardHandler<O extends EncryptedCard>(
  O Function() create,
) => GenericEntityHandler<O>(
  instantiatorDefault: create,
  sampleEntity: create(),
);

/// Entity types that no test registers a handler of: route parameters that
/// stay pending.
class _NeverRegistered extends _Plain {}

class _NeverRegistered2 extends _Plain {}

/// Entity types whose handlers are registered by a test (after its route's
/// first use).
class _LateSecret extends EncryptedCard {
  _LateSecret({super.id, super.holder, super.secret});
}

class _LatePlain extends _Plain {
  _LatePlain({super.id, super.text});
}

class _LateUnknown extends _Plain {
  _LateUnknown({super.id});
}

class _PendingModule extends APIModule {
  _PendingModule(APIRoot apiRoot) : super(apiRoot, 'pending');

  @override
  void configure() {
    routes.any(
      'never',
      (request) => APIResponse.ok('never'),
      parameters: {'item': TypeInfo.fromType(_NeverRegistered)},
      config: const APIRouteConfig(log: false),
    );

    routes.any(
      'secret',
      (request) => APIResponse.ok('secret'),
      parameters: {'card': TypeInfo.fromType(_LateSecret)},
      config: const APIRouteConfig(log: false),
    );

    routes.any(
      'plain',
      (request) => APIResponse.ok('plain'),
      parameters: {'item': TypeInfo.fromType(_LatePlain)},
      config: const APIRouteConfig(log: false),
    );

    routes.any(
      'unknown',
      (request) => APIResponse.ok('unknown'),
      parameters: {'item': TypeInfo.fromType(_LateUnknown)},
      config: const APIRouteConfig(log: false),
    );

    routes.any(
      'two',
      (request) => APIResponse.ok('two'),
      parameters: {
        'item': TypeInfo.fromType(_NeverRegistered2),
        'card': TypeInfo.fromType(_LateSecret),
      },
      config: const APIRouteConfig(log: false),
    );

    routes.any(
      'untyped',
      (request) => APIResponse.ok('untyped'),
      parameters: {'item': TypeInfo.fromType(_UntypedParam)},
      config: const APIRouteConfig(log: false),
    );

    // Its entity parameter's handler is registered (by `setUpAll`): not
    // pending, never checked again.
    routes.any(
      'known',
      (request) => APIResponse.ok('known'),
      parameters: {'card': TypeInfo.fromType(EncryptedCard)},
      config: const APIRouteConfig(log: false),
    );
  }
}

class _PendingRoot extends APIRoot {
  _PendingRoot(String name) : super(name, '1.0');

  @override
  Set<APIModule> loadModules() => {_PendingModule(this)};
}

/// An initialized [_PendingRoot], closed at the test's end.
Future<_PendingRoot> _pendingRoot(String name) async {
  var root = _PendingRoot(name);
  addTearDown(root.close);
  await root.ensureInitialized();
  return root;
}

/// A request of [route] as received by `APIServer` (an
/// [APIRequest.originalRequest]): its query string is checked for sensitive
/// parameters at each call.
APIRequest _serverRequest(String route, Map<String, String> query) {
  var uri = Uri.parse('http://localhost/pending/$route')
      .replace(queryParameters: query);
  return APIRequest(
    APIRequestMethod.GET,
    '/pending/$route',
    parameters: query,
    requestedUri: uri,
    originalRequest: Object(),
  );
}

void main() {
  setUpAll(() {
    // The handler of `EncryptedCard` (`known` route), registered globally:
    _cardHandler(EncryptedCard.new);
  });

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

  group('EntityHandler.knowsFields', () {
    test('no instance: unknown, never throws, a default tried once', () {
      var h = _CountingGenericEntityHandler<_PlainA>(
        instantiatorFromMap: (m) => _PlainA(id: m['id']),
      );

      for (var i = 0; i < _calls; ++i) {
        expect(h.knowsFields, isFalse);
        expect(h.encryptedFieldsIfKnown(), isNull);
        expect(h.hasEncryptedFieldsDeepIfKnown(), isNull);
      }

      // Not at each check (`createDefault` has nothing to create):
      expect(h.inspectNullCalls, equals(1));
      expect(h.createDefaultCalls, equals(1));

      // The throwing variants still throw while unknown:
      expect(() => h.encryptedFields(), throwsStateError);
      expect(() => h.hasEncryptedFieldsDeep(), throwsStateError);
      expect(() => h.fieldsNames(), throwsStateError);

      // An instance seen: known, from then on.
      h.inspectObject(_PlainA(id: 1, text: 'a'));
      expect(h.knowsFields, isTrue);
      expect(h.encryptedFieldsIfKnown(), isEmpty);
      expect(h.encryptedFields(), isEmpty);
      expect(h.hasEncryptedFieldsDeepIfKnown(), isFalse);
      expect(h.hasEncryptedFieldsDeep(), isFalse);
      expect(h.fieldsNames(), equals(['id', 'text']));
    });

    test('an `instantiatorDefault`: learned from its instance', () {
      var h = _CountingGenericEntityHandler<_CardA>(
        instantiatorDefault: _CardA.new,
      );

      expect(h.knowsFields, isTrue);
      expect(h.createDefaultCalls, equals(1));

      for (var i = 0; i < _calls; ++i) {
        expect(h.encryptedFieldsIfKnown(), equals({'secret'}));
        expect(h.hasEncryptedFieldsDeepIfKnown(), isTrue);
      }
      expect(h.createDefaultCalls, equals(1));
    });

    test('a `sampleEntity`: known with no default instance', () {
      var h = _CountingGenericEntityHandler<_CardB>(
        instantiatorFromMap: (m) => _CardB(id: m['id']),
        sampleEntity: _CardB(),
      );

      expect(h.knowsFields, isTrue);
      expect(h.encryptedFieldsIfKnown(), equals({'secret'}));
      expect(h.createDefaultCalls, isZero);
    });

    test('an `instantiatorDefault` that throws: unknown, never throws', () {
      var calls = 0;
      var h = GenericEntityHandler<_PlainB>(
        instantiatorDefault: () {
          ++calls;
          throw StateError('no default');
        },
      );

      for (var i = 0; i < _calls; ++i) {
        expect(h.knowsFields, isFalse);
        expect(h.encryptedFieldsIfKnown(), isNull);
        expect(h.hasEncryptedFieldsDeepIfKnown(), isNull);
      }
      expect(calls, equals(1));

      // Its instance seen later: known.
      h.inspectObject(_PlainB(id: 1));
      expect(h.knowsFields, isTrue);
    });

    test('an asynchronous `instantiatorDefault`: unknown, tried once', () {
      var calls = 0;
      var h = GenericEntityHandler<_PlainD>(
        instantiatorDefault: () async {
          ++calls;
          return _PlainD();
        },
      );

      for (var i = 0; i < _calls; ++i) {
        expect(h.knowsFields, isFalse);
      }
      expect(calls, equals(1));
    });

    test('a reflection handler: always known', () {
      var h = Role$reflection.staticInstance.entityHandler;
      expect(h.knowsFields, isTrue);
      expect(h.encryptedFieldsIfKnown(), isEmpty);
      expect(h.hasEncryptedFieldsDeepIfKnown(), isFalse);
    });
  });

  group('EntityHandler.hasEncryptedFieldsDeep', () {
    test('a referenced entity unknown: not cached until known', () {
      var holder = GenericEntityHandler<_HolderOfPlainC>(
        instantiatorDefault: _HolderOfPlainC.new,
      );
      var referenced = GenericEntityHandler<_PlainC>(
        instantiatorFromMap: (m) => _PlainC(id: m['id']),
      );

      var entity = _HolderOfPlainC(id: 9);

      // Unknown: `null`, and `true` (it may have them) from the throwing
      // variant, as before, but not cached:
      expect(holder.hasEncryptedFieldsDeepIfKnown(), isNull);
      expect(holder.hasEncryptedFieldsDeep(), isTrue);
      expect(holder.hasEncryptedFieldsDeepIfKnown(), isNull);

      // Masked while unknown:
      expect(holder.describeEntity(entity), equals('_HolderOfPlainC#9'));

      // Known, with no encrypted field: no longer `true` (it was cached as
      // `true` forever).
      referenced.inspectObject(_PlainC(id: 1));
      expect(holder.hasEncryptedFieldsDeepIfKnown(), isFalse);
      expect(holder.hasEncryptedFieldsDeep(), isFalse);

      // Then its `toString`:
      expect(holder.describeEntity(entity), equals('$entity'));
    });

    test('a referenced entity unknown: not traversed again per call', () {
      var holder = _CountingGenericEntityHandler<_HolderOfPlainF>(
        instantiatorDefault: _HolderOfPlainF.new,
      );
      var referenced = GenericEntityHandler<_PlainF>(
        instantiatorFromMap: (m) => _PlainF(id: m['id']),
      );

      var entity = _HolderOfPlainF(id: 4);
      for (var i = 0; i < _calls; ++i) {
        expect(holder.hasEncryptedFieldsDeepIfKnown(), isNull);
        expect(holder.describeEntity(entity), equals('_HolderOfPlainF#4'));
      }
      // Its references traversed once (not at each call):
      expect(holder.fieldsTypesCalls, equals(1));

      // An unrelated handler registered: traversed once more, still unknown.
      GenericEntityHandler<_Unrelated6>(instantiatorDefault: _Unrelated6.new);
      for (var i = 0; i < _calls; ++i) {
        expect(holder.hasEncryptedFieldsDeepIfKnown(), isNull);
      }
      expect(holder.fieldsTypesCalls, equals(2));

      // The referenced entity's fields learned: known, and its `toString`.
      referenced.inspectObject(_PlainF(id: 1));
      expect(holder.hasEncryptedFieldsDeepIfKnown(), isFalse);
      expect(holder.describeEntity(entity), equals('$entity'));
      expect(holder.fieldsTypesCalls, equals(3));
    });

    test('an entity whose inspection fails partway: unknown, never throws', () {
      var h = GenericEntityHandler<_Untyped>(
        instantiatorFromMap: (m) => _Untyped(id: m['id']),
      );

      var entity = _Untyped(id: 8);

      // Its `getFieldType` has no type for `extra`: inspecting it fails
      // (only its names cached, as always).
      expect(() => h.inspectObject(entity), throwsA(isA<TypeError>()));

      for (var i = 0; i < _calls; ++i) {
        expect(h.knowsFields, isFalse);
        expect(h.encryptedFieldsIfKnown(), isNull);
        expect(h.hasEncryptedFieldsDeepIfKnown(), isNull);
        expect(h.describeEntity(entity), equals('_Untyped#8'));
        expect(
          EntityHandler.describeEntityOf(entity, entityHandler: h),
          equals('_Untyped#8'),
        );
      }

      // Its other accessors keep working (as before 1.41.2):
      expect(h.fieldsNames(), equals(['id', 'extra']));
      expect(h.getField(entity, 'id'), equals(8));
    });
  });

  group('EntityHandler.hasEncryptedFieldsDeep (cont.)', () {
    test('a referenced entity with encrypted fields: `true`, cached', () {
      var holder = GenericEntityHandler<_HolderOfCardC>(
        instantiatorDefault: _HolderOfCardC.new,
      );
      var referenced = GenericEntityHandler<_CardC>(
        instantiatorFromMap: (m) => _CardC(id: m['id']),
      );

      expect(holder.hasEncryptedFieldsDeepIfKnown(), isNull);

      referenced.inspectObject(_CardC(id: 1));
      expect(holder.hasEncryptedFieldsDeepIfKnown(), isTrue);
      expect(holder.hasEncryptedFieldsDeep(), isTrue);

      var described = holder.describeEntity(
        _HolderOfCardC(id: 3, ref: _CardC(id: 1, secret: 'TOPSECRET')),
      );
      expect(described, equals('_HolderOfCardC#3'));
    });

    test('a cycle of references with no encrypted field: `false`', () {
      var a = GenericEntityHandler<_CycleA>(instantiatorDefault: _CycleA.new);
      var b = GenericEntityHandler<_CycleB>(instantiatorDefault: _CycleB.new);

      expect(a.hasEncryptedFieldsDeepIfKnown(), isFalse);
      expect(b.hasEncryptedFieldsDeepIfKnown(), isFalse);
      expect(a.hasEncryptedFieldsDeep(), isFalse);
    });
  });

  group('EntityHandler.describeEntity', () {
    test('fields unknown: learned from the entity described', () {
      var h = _CountingGenericEntityHandler<_LateSecretDescribed>(
        instantiatorFromMap: (m) => _LateSecretDescribed(id: m['id']),
      );
      expect(h.knowsFields, isFalse);

      var card = _LateSecretDescribed(
        id: 5,
        holder: 'Joe',
        secret: 'TOPSECRET',
      );
      for (var i = 0; i < _calls; ++i) {
        expect(h.describeEntity(card), equals('_LateSecretDescribed#5'));
      }

      expect(h.knowsFields, isTrue);
      expect(h.encryptedFieldsIfKnown(), equals({'secret'}));
      expect(h.inspectNullCalls, equals(1));
    });

    test('fields unknown, no encrypted field: its `toString`', () {
      var h = GenericEntityHandler<_PlainE>(
        instantiatorFromMap: (m) => _PlainE(id: m['id']),
      );

      var plain = _PlainE(id: 2, text: 'hello');
      // Before 1.41.2: masked (`_PlainE#2`), its fields unknown.
      expect(h.describeEntity(plain), equals('$plain'));
      expect(
        EntityHandler.describeEntityOf([plain], entityHandler: h),
        equals('[$plain]'),
      );
    });

    test(
      'in a transaction log: masked, also before an entity is seen',
      () async {
        EntityFieldCipher.global = encryptionTestCipher();

        var p = _CountingProvider(
          repositories: (adapter) => [
            DBSQLEntityRepository<_LogCard>(
              adapter,
              'log_card',
              GenericEntityHandler<_LogCard>(
                instantiatorDefault: _LogCard.new,
                sampleEntity: _LogCard(),
              ),
            ),
          ],
        );
        await p.adapter.ensureInitialized();

        var repository = p.adapter.getEntityRepository<_LogCard>(
          type: _LogCard,
        )!;

        var logs = await capturedLogs(() async {
          for (var i = 0; i < 3; ++i) {
            await repository.store(
              _LogCard(holder: 'Joe', secret: 'TOPSECRET-$i'),
            );
          }
        });

        expect(logs, isNot(contains('TOPSECRET')));
      },
    );
  });

  group('DBRepositoryAdapter.fieldsEncryption', () {
    test('fields unknown: no default created at each call', () async {
      var h = _CountingGenericEntityHandler<_UnknownCard>(
        instantiatorFromMap: (m) => _UnknownCard(
          id: m['id'],
          holder: m['holder'] ?? '',
          secret: m['secret'],
        ),
      );

      var p = _ObjectProvider<_UnknownCard>('unknown_card', h);
      await p.adapter.ensureInitialized();
      var repositoryAdapter = p.repository.repositoryAdapter;

      for (var i = 0; i < _calls; ++i) {
        expect(repositoryAdapter.fieldsEncryption, isNull);
        expect(await p.repository.count(), isZero);
      }
      expect(h.inspectNullCalls, equals(1));
      expect(h.createDefaultCalls, equals(1));

      // A store sees the entity: resolved, with its encrypted field, and
      // cached.
      EntityFieldCipher.global = encryptionTestCipher();
      // (An object adapter: the ID is given.)
      var id = await p.repository.store(
        _UnknownCard(id: 1, holder: 'Joe', secret: 'TOPSECRET'),
      );

      var fieldsEncryption = repositoryAdapter.fieldsEncryption;
      expect(fieldsEncryption, isNotNull);
      expect(fieldsEncryption!.encryptedFields, equals({'secret'}));
      expect(
        identical(repositoryAdapter.fieldsEncryption, fieldsEncryption),
        isTrue,
      );

      var loaded = await p.repository.selectByID(id);
      expect(loaded!.secret, equals('TOPSECRET'));
    });

    test('no encrypted field: `null`, resolved once', () async {
      var h = _CountingGenericEntityHandler<_Plain>(
        instantiatorDefault: _Plain.new,
      );
      var p = _ObjectProvider<_Plain>('plain', h);
      await p.adapter.ensureInitialized();
      var repositoryAdapter = p.repository.repositoryAdapter;

      for (var i = 0; i < _calls; ++i) {
        expect(repositoryAdapter.fieldsEncryption, isNull);
      }
      expect(h.createDefaultCalls, equals(1));
    });
  });

  group('DBAdapter.isEncryptedField', () {
    test('a local table: no lookup outside the adapter', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = _CountingProvider(
        repositories: (adapter) => [
          DBSQLEntityRepository<_CardA>(
            adapter,
            'card_a',
            _cardHandler(_CardA.new),
          ),
        ],
      );
      await p.adapter.ensureInitialized();
      var other = _CountingProvider();

      p.lookups = 0;
      other.lookups = 0;

      for (var i = 0; i < _calls; ++i) {
        expect(p.adapter.isEncryptedField('card_a', 'secret'), isTrue);
        expect(p.adapter.isEncryptedField('card_a', 'holder'), isFalse);
        // Its column name (simplified):
        expect(p.adapter.isEncryptedField('card_a', 'SECRET'), isTrue);
      }

      expect(p.lookups, isZero);
      expect(other.lookups, isZero);
    });

    test('no repository: searched once, not at each call', () async {
      var p = _CountingProvider();
      await p.adapter.ensureInitialized();
      var other = _CountingProvider();

      // The first search: enters the providers (`p` as the adapter's
      // parent and through the global provider, `other` through the global
      // one).
      expect(p.adapter.isEncryptedField('nowhere', 'secret'), isFalse);
      expect(other.lookups, greaterThan(0));

      p.lookups = 0;
      other.lookups = 0;

      for (var i = 0; i < _calls; ++i) {
        expect(p.adapter.isEncryptedField('nowhere', 'secret'), isFalse);
      }

      // The miss is cached: not searched again.
      expect(other.lookups, isZero);
      expect(p.lookups, isZero);
    });

    test('a repository registered after a miss: found', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = _CountingProvider();
      await p.adapter.ensureInitialized();

      expect(p.adapter.isEncryptedField('late_card', 'secret'), isFalse);

      DBSQLEntityRepository<_CardB>(
        p.adapter,
        'late_card',
        _cardHandler(_CardB.new),
      );

      expect(p.adapter.isEncryptedField('late_card', 'secret'), isTrue);
    });

    test('a provider created after a miss: found through it', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = _CountingProvider();
      await p.adapter.ensureInitialized();

      expect(p.adapter.isEncryptedField('far_card', 'secret'), isFalse);

      // Another provider (known to the global one) with the repository:
      var far = _CountingProvider(
        repositories: (adapter) => [
          DBSQLEntityRepository<_FarCard>(
            adapter,
            'far_card',
            _cardHandler(_FarCard.new),
          ),
        ],
      );
      await far.adapter.ensureInitialized();

      expect(p.adapter.isEncryptedField('far_card', 'secret'), isTrue);
    });

    test('a repository closed after a hit: no longer found', () async {
      var p = _CountingProvider(
        repositories: (adapter) => [
          DBSQLEntityRepository<_CardC>(
            adapter,
            'closing_card',
            _cardHandler(_CardC.new),
          ),
        ],
      );
      await p.adapter.ensureInitialized();

      expect(p.adapter.isEncryptedField('closing_card', 'secret'), isTrue);

      p.adapter.getEntityRepository<_CardC>(type: _CardC)!.close();

      expect(p.adapter.isEncryptedField('closing_card', 'secret'), isFalse);
    });

    test('found in another adapter, then it is closed: not found', () async {
      var p = _CountingProvider();
      await p.adapter.ensureInitialized();

      var other = _CountingProvider(
        repositories: (adapter) => [
          DBSQLEntityRepository<_ClosedOtherCard>(
            adapter,
            'closed_other_card',
            _cardHandler(_ClosedOtherCard.new),
          ),
        ],
      );
      await other.adapter.ensureInitialized();

      // Through the global provider (another adapter's repository), cached:
      expect(p.adapter.isEncryptedField('closed_other_card', 'secret'), isTrue);
      expect(p.adapter.isEncryptedField('closed_other_card', 'secret'), isTrue);

      // Its adapter closed (not its repository): no longer found.
      other.adapter.close();
      expect(
        p.adapter.isEncryptedField('closed_other_card', 'secret'),
        isFalse,
      );
    });

    test('a closed adapter: `false`', () async {
      var p = _CountingProvider(
        repositories: (adapter) => [
          DBSQLEntityRepository<_ClosedAdapterCard>(
            adapter,
            'closed_adapter_card',
            _cardHandler(_ClosedAdapterCard.new),
          ),
        ],
      );
      await p.adapter.ensureInitialized();

      expect(
        p.adapter.isEncryptedField('closed_adapter_card', 'secret'),
        isTrue,
      );

      p.adapter.close();

      expect(
        p.adapter.isEncryptedField('closed_adapter_card', 'secret'),
        isFalse,
      );
    });

    test('encoding a condition: the same answer at each call', () async {
      EntityFieldCipher.global = encryptionTestCipher();

      var p = _CountingProvider(
        repositories: (adapter) => [
          DBSQLEntityRepository<_QueryCard>(
            adapter,
            'query_card',
            _cardHandler(_QueryCard.new),
          ),
        ],
      );
      await p.adapter.ensureInitialized();

      var repository = p.adapter.getEntityRepository<_QueryCard>(
        type: _QueryCard,
      )!;
      await repository.store(_QueryCard(holder: 'Joe', secret: 's1'));
      await repository.store(_QueryCard(holder: 'Ann'));

      for (var i = 0; i < 20; ++i) {
        // Allowed (`null`), and rejected (a value), every time:
        var nulls = await repository.selectByQuery('secret == null');
        expect(nulls.map((c) => c.holder), equals(['Ann']));

        // (Thrown synchronously, as encoded before any `await`.)
        await expectLater(
          () => repository.selectByQuery('secret == ?', parameters: ['s1']),
          throwsA(isA<EncryptedFieldConditionError>()),
        );

        var byHolder = await repository.selectByQuery(
          'holder == ?',
          parameters: ['Joe'],
        );
        expect(byHolder.single.secret, equals('s1'));
      }
    });

    test('the registry generation: changes on each registry change', () {
      var g0 = EntityRepositoryProvider.registryGeneration;

      var p = _CountingProvider();
      var g1 = EntityRepositoryProvider.registryGeneration;
      expect(g1, greaterThan(g0));

      // Already known: no change.
      EntityRepositoryProvider.globalProvider
          .notifyKnownEntityRepositoryProvider(p);
      p.adapter.notifyKnownEntityRepositoryProvider(p);
      var g2 = EntityRepositoryProvider.registryGeneration;
      expect(p.adapter.isEncryptedField('x', 'y'), isFalse);
      expect(EntityRepositoryProvider.registryGeneration, equals(g2));

      var other = _CountingProvider();
      p.adapter.notifyKnownEntityRepositoryProvider(other);
      var g3 = EntityRepositoryProvider.registryGeneration;
      expect(g3, greaterThan(g2));

      var repository = DBSQLEntityRepository<_GenCard>(
        p.adapter,
        'gen_card',
        _cardHandler(_GenCard.new),
      );
      var g4 = EntityRepositoryProvider.registryGeneration;
      expect(g4, greaterThan(g3));

      repository.close();
      var g5 = EntityRepositoryProvider.registryGeneration;
      expect(g5, greaterThan(g4));

      other.close();
      expect(EntityRepositoryProvider.registryGeneration, greaterThan(g5));
    });
  });

  group('APIRouteHandler.sensitiveParameters', () {
    test('a type never registered: not checked again at each call', () async {
      var root = await _pendingRoot('pending-never');
      var handler = root.getModule('pending')!.getRouteHandler('never')!;

      for (var i = 0; i < _calls; ++i) {
        expect(handler.sensitiveParameters, isEmpty);
        var response = await root.call(_serverRequest('never', {'p': '1'}));
        expect(response.payload, equals('never'));
      }

      // No handler registered meanwhile: never checked again.
      expect(handler.sensitiveParametersPendingChecksCount, isZero);

      // Another type's handler registered: checked once more, still pending.
      GenericEntityHandler<_Unrelated>(instantiatorDefault: _Unrelated.new);
      for (var i = 0; i < _calls; ++i) {
        expect(handler.sensitiveParameters, isEmpty);
      }
      expect(handler.sensitiveParametersPendingChecksCount, equals(1));
    });

    test('registered later with encrypted fields: sensitive', () async {
      var root = await _pendingRoot('pending-secret');
      var handler = root.getModule('pending')!.getRouteHandler('secret')!;

      expect(handler.sensitiveParameters, isEmpty);

      _cardHandler(_LateSecret.new);

      expect(handler.sensitiveParameters, equals({'card'}));
      expect(handler.sensitiveParametersPendingChecksCount, equals(1));

      // Resolved: no more checks, even as other handlers are registered.
      GenericEntityHandler<_Unrelated2>(instantiatorDefault: _Unrelated2.new);
      for (var i = 0; i < _calls; ++i) {
        expect(handler.sensitiveParameters, equals({'card'}));
      }
      expect(handler.sensitiveParametersPendingChecksCount, equals(1));

      // Masked in the logs, and warned about in the query string:
      var request = _serverRequest('secret', {'card': 'TOPSECRET'});
      var logs = await capturedLogs(() async {
        await root.call(request);
      });
      expect(logs, contains('Sensitive parameter `card`'));
      expect(logs, isNot(contains('TOPSECRET')));
      expect(request.isSensitiveParameter('card'), isTrue);
    });

    test('registered later without encrypted fields: not sensitive', () async {
      var root = await _pendingRoot('pending-plain');
      var handler = root.getModule('pending')!.getRouteHandler('plain')!;

      expect(handler.sensitiveParameters, isEmpty);

      GenericEntityHandler<_LatePlain>(
        instantiatorDefault: _LatePlain.new,
        sampleEntity: _LatePlain(),
      );

      expect(handler.sensitiveParameters, isEmpty);
      expect(handler.sensitiveParametersPendingChecksCount, equals(1));

      // No longer pending:
      GenericEntityHandler<_Unrelated3>(instantiatorDefault: _Unrelated3.new);
      expect(handler.sensitiveParameters, isEmpty);
      expect(handler.sensitiveParametersPendingChecksCount, equals(1));
    });

    test('registered later with unknown fields: sensitive', () async {
      var root = await _pendingRoot('pending-unknown');
      var handler = root.getModule('pending')!.getRouteHandler('unknown')!;

      expect(handler.sensitiveParameters, isEmpty);

      // No instance to know its fields from: it may have encrypted ones.
      GenericEntityHandler<_LateUnknown>(
        instantiatorFromMap: (m) => _LateUnknown(id: m['id']),
      );

      expect(handler.sensitiveParameters, equals({'item'}));
    });

    test('two pending: each resolved on its own', () async {
      var root = await _pendingRoot('pending-two');
      var handler = root.getModule('pending')!.getRouteHandler('two')!;

      // `_LateSecret`'s handler may already be registered (by another test):
      // `card` is sensitive either way once it is.
      _cardHandler(_LateSecret.new);
      expect(handler.sensitiveParameters, equals({'card'}));

      var checks = handler.sensitiveParametersPendingChecksCount;
      for (var i = 0; i < _calls; ++i) {
        expect(handler.sensitiveParameters, equals({'card'}));
      }
      // `item` still pending, but not checked again:
      expect(handler.sensitiveParametersPendingChecksCount, equals(checks));
    });

    test('a type whose inspection fails: sensitive, never throws', () async {
      var root = await _pendingRoot('pending-untyped');
      var handler = root.getModule('pending')!.getRouteHandler('untyped')!;

      expect(handler.sensitiveParameters, isEmpty);

      var entityHandler = GenericEntityHandler<_UntypedParam>(
        instantiatorFromMap: (m) => _UntypedParam(id: m['id']),
      );
      expect(
        () => entityHandler.inspectObject(_UntypedParam(id: 1)),
        throwsA(isA<TypeError>()),
      );

      // Its fields can't be known: it may have encrypted ones.
      for (var i = 0; i < _calls; ++i) {
        expect(handler.sensitiveParameters, equals({'item'}));
        var response = await root.call(_serverRequest('untyped', {'p': '1'}));
        expect(response.payload, equals('untyped'));
      }
    });

    test('a registered type: never pending', () async {
      var root = await _pendingRoot('pending-known');
      var handler = root.getModule('pending')!.getRouteHandler('known')!;

      expect(handler.sensitiveParameters, equals({'card'}));

      GenericEntityHandler<_Unrelated4>(instantiatorDefault: _Unrelated4.new);
      expect(handler.sensitiveParameters, equals({'card'}));
      expect(handler.sensitiveParametersPendingChecksCount, isZero);
    });

    test('the handlers registry generation: changes on each registration', () {
      var g0 = EntityHandlerProvider.registryGeneration;
      GenericEntityHandler<_Unrelated5>(instantiatorDefault: _Unrelated5.new);
      expect(EntityHandlerProvider.registryGeneration, greaterThan(g0));
    });
  });
}

/// Entity types of their own for the tests above (a handler each).
class _LateSecretDescribed extends EncryptedCard {
  _LateSecretDescribed({super.id, super.holder, super.secret});
}

class _LogCard extends EncryptedCard {
  _LogCard({super.id, super.holder, super.secret});
}

class _UnknownCard extends EncryptedCard {
  _UnknownCard({super.id, super.holder, super.secret});
}

class _FarCard extends EncryptedCard {
  _FarCard({super.id, super.holder, super.secret});
}

class _ClosedAdapterCard extends EncryptedCard {
  _ClosedAdapterCard({super.id, super.holder, super.secret});
}

class _QueryCard extends EncryptedCard {
  _QueryCard({super.id, super.holder, super.secret});
}

class _GenCard extends EncryptedCard {
  _GenCard({super.id, super.holder, super.secret});
}

class _Unrelated extends _Plain {}

class _Unrelated2 extends _Plain {}

class _Unrelated3 extends _Plain {}

class _Unrelated4 extends _Plain {}

class _Unrelated5 extends _Plain {}

class _Unrelated6 extends _Plain {}

/// An [_Untyped] of its own type: a route parameter.
class _UntypedParam extends _Untyped {
  _UntypedParam({super.id});
}

class _ClosedOtherCard extends EncryptedCard {
  _ClosedOtherCard({super.id, super.holder, super.secret});
}

/// A provider with a [DBObjectMemoryAdapter] and its [repository] (an object
/// adapter: a SQL one needs the fields to generate its table, so a handler
/// that doesn't know them couldn't start). Closed at the test's end.
class _ObjectProvider<O extends Object> extends EntityRepositoryProvider {
  late final DBObjectMemoryAdapter adapter;
  late final DBEntityRepository<O> repository;

  _ObjectProvider(String name, EntityHandler<O> entityHandler) {
    adapter = DBObjectMemoryAdapter(parentRepositoryProvider: this);
    repository = DBEntityRepository<O>(adapter, name, entityHandler);

    addTearDown(() {
      adapter.close();
      close();
    });
  }
}
