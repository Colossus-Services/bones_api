import 'dart:io';
import 'dart:typed_data';

import 'package:bones_api/bones_api.dart';

import 'src/bench_runner.dart';

/// Benchmarks for the DB entity path, against `DBSQLMemoryAdapter`.
///
/// ```
/// dart run benchmark/db_benchmark.dart
/// ```
///
/// The memory adapter keeps I/O out of the picture, so most of what is left is
/// framework: condition parsing, SQL generation, and mapping rows to and from
/// entities.
///
/// One exception, and it is easy to misread: the memory adapter answers a
/// non-ID condition by *scanning* the table and evaluating the condition per
/// row, which a real SQL adapter does not do. `selectByQuery` is therefore
/// linear in the row count — see `--rows=N` below and `README.md`.
Future<void> main(List<String> args) async {
  var provider = _BenchProvider();
  await provider.ensureInitialized();

  var adapter = await provider.adapter;
  var repository = provider.userRepository;

  // `DBSQLMemoryAdapter` answers a non-ID condition with a full scan of the
  // table `Map`, so the row count is a parameter of the result, not a detail.
  // Vary it with `--rows=N` to separate per-row cost from fixed cost.
  var rows =
      int.tryParse(
        args
            .firstWhere((a) => a.startsWith('--rows='), orElse: () => '')
            .split('=')
            .last,
      ) ??
      50;

  for (var i = 1; i <= rows; ++i) {
    await repository.store(
      BenchUser('user$i', 'user$i@example.com', i, id: null),
    );
  }

  print('-- table rows: $rows');

  var runner = BenchRunner();

  // -----------------------------------------------------------------------
  // Entity <-> Map, the row mapping every adapter performs.
  // -----------------------------------------------------------------------

  var entity = BenchUser('joe', 'joe@example.com', 42, id: 1);
  var row = <String, dynamic>{
    'id': 1,
    'name': 'joe',
    'email': 'joe@example.com',
    'level': 42,
  };

  runner.run('Entity.toJson', () => entity.toJson());

  await runner.runAsync(
    'EntityHandler.createFromMap',
    () => benchUserEntityHandler.createFromMap(row),
  );

  // -----------------------------------------------------------------------
  // Query parsing (cached by `ConditionParseCache`) and SQL generation.
  // -----------------------------------------------------------------------

  // A `ConditionParser` builds its PetitParser grammar lazily on first use,
  // which costs ~125us. `bones_api` holds it in a `static final`, so that is a
  // one-off; re-creating one per query would not be.
  var parser = ConditionParser();
  parser.parse(' email == ? '); // build the grammar outside the measurement.

  runner.run(
    'ConditionParser.parse (shared parser)',
    () => parser.parse(' email == ? '),
  );

  var parseCache = ConditionParseCache<BenchUser>();

  runner.run(
    'ConditionParseCache.parseQuery (cached)',
    () => parseCache.parseQuery(' email == ? '),
  );

  var transaction = Transaction.autoCommit();
  var condition = parseCache.parseQuery(' email == ? ');

  await runner.runAsync(
    'generateSelectSQL: email == ?',
    () => adapter.generateSelectSQL(
      transaction,
      'BenchUser',
      'bench_user',
      condition,
      parameters: {'email': 'user7@example.com'},
    ),
  );

  // -----------------------------------------------------------------------
  // Repository operations, end to end through the adapter.
  //
  // `selectByID` is a keyed lookup and so is flat in the row count.
  // `selectByQuery` is not: it is roughly a fixed cost plus a per-row scan,
  // and only the fixed part is shared with a real SQL adapter.
  // -----------------------------------------------------------------------

  await runner.runAsync(
    'Transaction.executeBlock (empty)',
    () => Transaction.executeBlock((t) => 1),
  );

  await runner.runAsync(
    'repository.selectByID',
    () => repository.selectByID(7),
  );

  await runner.runAsync(
    'repository.selectByQuery: email == ?',
    () => repository.selectByQuery(
      ' email == ? ',
      parameters: {'email': 'user7@example.com'},
    ),
  );

  await runner.runAsync(
    'repository.selectAll (all rows)',
    () => repository.select(ConditionANY()),
  );

  // -----------------------------------------------------------------------
  // The `EntityField.encrypted()` checks (1.40.0+) on paths that every
  // query, store and log line takes, also for entities without encrypted
  // fields: each should cost a lookup, not a search or an exception.
  // -----------------------------------------------------------------------

  // `ConditionSQLEncoder` asks it for each field condition it encodes.
  runner.run(
    'DBAdapter.isEncryptedField (local table)',
    () => adapter.isEncryptedField('bench_user', 'email'),
  );

  // A table with no repository: a lookup that misses everywhere (its
  // parent, the known providers and the global one).
  runner.run(
    'DBAdapter.isEncryptedField (no repository)',
    () => adapter.isEncryptedField('bench_nope', 'email'),
  );

  // A `GenericEntityHandler` with no `instantiatorDefault` nor
  // `sampleEntity`: its fields are unknown until it sees an entity, as a
  // repository that only reads (e.g. data written by another service).
  var unknownProvider = _BenchUnknownFieldsProvider();
  await unknownProvider.ensureInitialized();
  var unknownRepository = unknownProvider.repository;
  var unknownAdapter = unknownRepository.repositoryAdapter;

  runner.run(
    'DBRepositoryAdapter.fieldsEncryption [fields known]',
    () => repository.repositoryAdapter.fieldsEncryption,
  );

  runner.run(
    'DBRepositoryAdapter.fieldsEncryption [fields unknown]',
    () => unknownAdapter.fieldsEncryption,
  );

  // An entity's `toString` in the logs (e.g. a transaction's commit log, at
  // `INFO`). A handler that doesn't know its own fields learns them from the
  // entity described (from the first call on), but not those of an entity
  // it references: `BenchHolder` references a `BenchUnknownRef`, whose
  // handler never sees one (masked, as it may have encrypted fields).
  GenericEntityHandler<BenchUnknownRef>(
    instantiatorFromMap: (m) => BenchUnknownRef(m['id'] as int?, ''),
  );
  var holderHandler = GenericEntityHandler<BenchHolder>(
    instantiatorDefault: BenchHolder.new,
  );
  var holder = BenchHolder(id: 1);
  runner.run(
    'EntityHandler.describeEntity [fields known]',
    () => benchUserEntityHandler.describeEntity(entity),
  );
  runner.run(
    'EntityHandler.describeEntity [referenced fields unknown]',
    () => holderHandler.describeEntity(holder),
  );

  // (A select can't run without the entity's fields: see
  // `DBEntityRepository.hasReferencedEntities`.)
  await runner.runAsync(
    'repository.count (empty table) [fields unknown]',
    () => unknownRepository.count(),
  );

  // -----------------------------------------------------------------------
  // The cost of an encrypted field itself (AES-GCM), vs the same operation
  // on an entity without one.
  // -----------------------------------------------------------------------

  var cipherBefore = EntityFieldCipher.global;
  EntityFieldCipher.global = EntityFieldCipherAESGCM(
    keys: {'k1': Uint8List.fromList(List.generate(32, (i) => i))},
    currentKeyId: 'k1',
  );

  var secretProvider = _BenchSecretProvider();
  await secretProvider.ensureInitialized();
  var secretRepository = secretProvider.repository;

  var secretID = await secretRepository.store(
    BenchSecret('joe', 'a secret value of a typical length'),
  );

  await runner.runAsync(
    'repository.selectByID [plain]',
    () => repository.selectByID(7),
  );

  await runner.runAsync(
    'repository.selectByID [encrypted field]',
    () => secretRepository.selectByID(secretID),
  );

  var storedUser = (await repository.selectByID(7))!;
  var storedSecret = (await secretRepository.selectByID(secretID))!;
  var updates = 0;

  // An update of one changed field: encrypted (a new nonce) when it's the
  // encrypted one.
  await runner.runAsync('repository.store (update) [plain]', () {
    storedUser.name = 'user7-${++updates}';
    return repository.store(storedUser);
  });

  await runner.runAsync('repository.store (update) [encrypted field]', () {
    storedSecret.secret = 'a secret value ${++updates}';
    return secretRepository.store(storedSecret);
  });

  EntityFieldCipher.global = cipherBefore;

  runner.report(baseline: _baseline);

  if (args.contains('--emit-baseline')) {
    print('const _baseline = <String, double>{');
    runner.asBaseline().forEach((k, v) {
      print("  '$k': ${v.toStringAsFixed(0)},");
    });
    print('};');
  }

  provider.close();
  unknownProvider.close();
  secretProvider.close();
  exit(0);
}

/// See the note on `_baseline` in `bones_api_benchmark.dart`.
const _baseline = <String, double>{};

final benchUserEntityHandler = GenericEntityHandler<BenchUser>(
  instantiatorDefault: BenchUser.empty,
  instantiatorFromMap: BenchUser.fromMap,
  type: BenchUser,
  typeName: 'BenchUser',
);

class BenchUser extends Entity {
  int? id;
  String name;
  String email;
  int level;

  BenchUser(this.name, this.email, this.level, {this.id});

  BenchUser.empty() : this('', '', 0);

  static BenchUser fromMap(Map<String, dynamic> map) => BenchUser(
    map.getAsString('name') ?? '',
    map.getAsString('email') ?? '',
    map.getAsInt('level') ?? 0,
    id: map['id'] as int?,
  );

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const <String>[
    'id',
    'name',
    'email',
    'level',
  ];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'name' => name as V?,
    'email' => email as V?,
    'level' => level as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'name' => TypeInfo.tString,
    'email' => TypeInfo.tString,
    'level' => TypeInfo.tInt,
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'name':
        name = (value as String?) ?? '';
      case 'email':
        email = (value as String?) ?? '';
      case 'level':
        level = (value as int?) ?? 0;
    }
  }

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'email': email,
    'level': level,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is BenchUser && id == other.id);

  @override
  int get hashCode => id.hashCode;
}

/// An entity whose [GenericEntityHandler] never knows its fields (no
/// `instantiatorDefault` nor `sampleEntity`), in [_BenchUnknownFieldsProvider].
class BenchUnknown extends Entity {
  int? id;
  String name;

  BenchUnknown(this.id, this.name);

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const <String>['id', 'name'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'name' => name as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'name' => TypeInfo.tString,
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'name':
        name = (value as String?) ?? '';
    }
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// A [BenchUnknown] of another type, for a handler of its own: referenced by
/// [BenchHolder].
class BenchUnknownRef extends BenchUnknown {
  BenchUnknownRef(super.id, super.name);
}

/// An entity referencing a [BenchUnknownRef] (whose fields stay unknown).
class BenchHolder extends Entity {
  int? id;
  BenchUnknownRef? ref;

  BenchHolder({this.id});

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const <String>['id', 'ref'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'ref' => ref as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'ref' => TypeInfo.fromType(BenchUnknownRef),
    _ => null,
  };

  @override
  void setField<V>(String key, V? value) {
    switch (key) {
      case 'id':
        id = value as int?;
      case 'ref':
        ref = value as BenchUnknownRef?;
    }
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'ref': ref?.toJson()};
}

/// A read-only repository of [BenchUnknown], whose handler has seen no
/// entity: an object adapter, as a SQL one needs the fields to generate its
/// table.
class _BenchUnknownFieldsProvider extends EntityRepositoryProvider {
  late final DBEntityRepository<BenchUnknown> repository;

  _BenchUnknownFieldsProvider() {
    var adapter = DBObjectMemoryAdapter(parentRepositoryProvider: this);
    repository = DBEntityRepository<BenchUnknown>(
      adapter,
      'bench_unknown',
      GenericEntityHandler<BenchUnknown>(
        instantiatorFromMap: (m) =>
            BenchUnknown(m['id'] as int?, m['name'] as String? ?? ''),
      ),
    );
  }
}

/// An entity with an encrypted field ([secret]).
class BenchSecret extends Entity {
  int? id;
  String name;
  String? secret;

  BenchSecret(this.name, this.secret, {this.id});

  BenchSecret.empty() : this('', null);

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const <String>['id', 'name', 'secret'];

  @override
  V? getField<V>(String key) => switch (key) {
    'id' => id as V?,
    'name' => name as V?,
    'secret' => secret as V?,
    _ => null,
  };

  @override
  TypeInfo? getFieldType(String key) => switch (key) {
    'id' => TypeInfo.tInt,
    'name' || 'secret' => TypeInfo.tString,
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
      case 'name':
        name = (value as String?) ?? '';
      case 'secret':
        secret = value as String?;
    }
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'secret': secret};
}

class _BenchSecretProvider extends DBSQLEntityRepositoryProvider {
  late final DBSQLEntityRepository<BenchSecret> repository;

  @override
  Map<String, dynamic> get adapterConfig => {'sql.memory': {}};

  @override
  FutureOr<DBSQLAdapter> buildAdapter() =>
      DBSQLMemoryAdapter(parentRepositoryProvider: this);

  @override
  List<DBSQLEntityRepository> buildRepositories(DBSQLAdapter adapter) => [
    repository = DBSQLEntityRepository<BenchSecret>(
      adapter,
      'bench_secret',
      GenericEntityHandler<BenchSecret>(
        instantiatorDefault: BenchSecret.empty,
        instantiatorFromMap: (m) => BenchSecret(
          m['name'] as String? ?? '',
          m['secret'] as String?,
          id: m['id'] as int?,
        ),
        sampleEntity: BenchSecret.empty(),
      ),
    ),
  ];
}

class _BenchProvider extends DBSQLEntityRepositoryProvider {
  late final DBSQLEntityRepository<BenchUser> userRepository;

  @override
  Map<String, dynamic> get adapterConfig => {'sql.memory': {}};

  @override
  FutureOr<DBSQLAdapter> buildAdapter() =>
      DBSQLMemoryAdapter(parentRepositoryProvider: this);

  @override
  List<DBSQLEntityRepository> buildRepositories(DBSQLAdapter adapter) => [
    userRepository = DBSQLEntityRepository<BenchUser>(
      adapter,
      'bench_user',
      benchUserEntityHandler,
    ),
  ];
}
