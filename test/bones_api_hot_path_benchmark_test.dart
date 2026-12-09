@TestOn('vm')
@Tags(['benchmark'])
library;

import 'package:bones_api/bones_api.dart';
import 'package:test/test.dart';

import 'bones_api_entity_field_encryption_tests_base.dart';

/// Timing guards of the hot paths of `bones_api_hot_path_test.dart`: each
/// compares an operation with its cheap counterpart (a ratio, so it holds on
/// any machine) and fails if the gap comes back. Measured before the fixes
/// of 1.41.2 (Apple M5) and after them:
///
/// | Ratio | 1.41.1 | 1.41.2 | Bound |
/// |---|--:|--:|--:|
/// | `isEncryptedField`: no repository / local | ~80x | ~1.3x | 4x |
/// | `fieldsEncryption`: fields unknown / known | ~195x | ~1.3x | 5x |
/// | `APIRoot.call`: pending entity param / none | 1.11x | 1.01x | 1.06x |
///
/// Skipped by default (`dart_test.yaml`): timings need an idle machine, so
/// run them alone, never with other tests or benchmarks:
///
/// ```
/// dart test -t benchmark --run-skipped
/// ```

/// Measured time per round: each guard runs [_rounds] alternated rounds of
/// both operations and compares their medians.
const _roundDuration = Duration(milliseconds: 300);

const _rounds = 7;

/// The microseconds per call of [body], run for [_roundDuration] (in
/// batches of 64, so that reading the clock doesn't dominate a cheap body).
double _usPerCallSync(Object? Function() body) {
  var sink = 0;
  var calls = 0;
  var watch = Stopwatch()..start();
  while (watch.elapsed < _roundDuration) {
    for (var i = 0; i < 64; ++i) {
      sink ^= body().hashCode;
    }
    calls += 64;
  }
  watch.stop();
  // Used, so the calls can't be optimized away:
  if (sink == 0x7fffffff) print(sink);
  return watch.elapsedMicroseconds / calls;
}

/// [_usPerCallSync] of a [body] that may be asynchronous (an
/// `APIRoot.call`): awaited only when it returns a `Future`, so a body that
/// completes synchronously isn't charged an `await`. Used by [_ratio]'s
/// callers for the `APIRoot.call` guard.
Future<double> _usPerCallAsync(FutureOr<Object?> Function() body) async {
  var sink = 0;
  var calls = 0;
  var watch = Stopwatch()..start();
  while (watch.elapsed < _roundDuration) {
    for (var i = 0; i < 64; ++i) {
      var r = body();
      sink ^= (r is Future ? await r : r).hashCode;
    }
    calls += 64;
  }
  watch.stop();
  if (sink == 0x7fffffff) print(sink);
  return watch.elapsedMicroseconds / calls;
}

/// The median of [values] (not changed): [_ratio] compares the medians of
/// its rounds, so one round disturbed by the machine doesn't decide it.
double _median(List<double> values) {
  var sorted = values.toList()..sort();
  return sorted[sorted.length ~/ 2];
}

/// The ratio of the medians of [slow] and [fast], measured alternately in
/// [_rounds] rounds (after a warm-up round of each), printed with them.
Future<double> _ratio(
  String name,
  FutureOr<double> Function() slow,
  FutureOr<double> Function() fast,
) async {
  await slow();
  await fast();

  var slowTimes = <double>[];
  var fastTimes = <double>[];
  for (var i = 0; i < _rounds; ++i) {
    slowTimes.add(await slow());
    fastTimes.add(await fast());
  }

  var slowMedian = _median(slowTimes);
  var fastMedian = _median(fastTimes);
  var ratio = slowMedian / fastMedian;
  print(
    '-- $name: ${slowMedian.toStringAsFixed(4)} us vs '
    '${fastMedian.toStringAsFixed(4)} us: ${ratio.toStringAsFixed(2)}x',
  );
  return ratio;
}

/// An [EncryptedCard] subtype for a handler of its own that never knows its
/// fields.
class _UnknownCard extends EncryptedCard {
  _UnknownCard({super.id});
}

class _KnownCard extends EncryptedCard {
  _KnownCard();
}

/// An entity type that never gets a handler (the `pending` route).
class _NeverRegistered extends Entity {
  int? id;

  @override
  String get idFieldName => 'id';

  @override
  List<String> get fieldsNames => const ['id'];

  @override
  V? getField<V>(String key) => key == 'id' ? id as V? : null;

  @override
  TypeInfo? getFieldType(String key) => key == 'id' ? TypeInfo.tInt : null;

  @override
  void setField<V>(String key, V? value) {}

  @override
  Map<String, dynamic> toJson() => {'id': id};
}

/// The routes of the `APIRoot.call` guard: `plain` and `pending` (a
/// parameter of an entity type that never gets a handler), both with their
/// log off, so that only the sensitive-parameters check differs.
class _BenchModule extends APIModule {
  _BenchModule(APIRoot apiRoot) : super(apiRoot, 'bench');

  @override
  void configure() {
    routes.get(
      'plain',
      (request) => APIResponse.ok('ok'),
      config: const APIRouteConfig(log: false),
    );
    routes.get(
      'pending',
      (request) => APIResponse.ok('ok'),
      parameters: {'item': TypeInfo.fromType(_NeverRegistered)},
      config: const APIRouteConfig(log: false),
    );
  }
}

/// The root of [_BenchModule].
class _BenchRoot extends APIRoot {
  _BenchRoot() : super('hot-path-bench', '1.0');

  @override
  Set<APIModule> loadModules() => {_BenchModule(this)};
}

/// A provider with a [DBSQLMemoryAdapter] and its `known_card` repository
/// (a handler that knows its fields): the fast side of the
/// `isEncryptedField` and `fieldsEncryption` guards. Closed at the test's
/// end.
class _Provider extends EntityRepositoryProvider {
  late final DBSQLMemoryAdapter adapter;

  _Provider() {
    adapter = DBSQLMemoryAdapter(parentRepositoryProvider: this);
    DBSQLEntityRepository<_KnownCard>(
      adapter,
      'known_card',
      GenericEntityHandler<_KnownCard>(
        instantiatorDefault: _KnownCard.new,
        sampleEntity: _KnownCard(),
      ),
    );
    addTearDown(() {
      adapter.close();
      close();
    });
  }
}

/// A provider with a [DBObjectMemoryAdapter] and its `unknown_card`
/// repository, whose handler never knows its fields (an object adapter: a
/// SQL one needs them to generate its table): the slow side of the
/// `fieldsEncryption` guard. Closed at the test's end.
class _ObjectProvider extends EntityRepositoryProvider {
  late final DBEntityRepository<_UnknownCard> repository;

  _ObjectProvider() {
    var adapter = DBObjectMemoryAdapter(parentRepositoryProvider: this);
    repository = DBEntityRepository<_UnknownCard>(
      adapter,
      'unknown_card',
      GenericEntityHandler<_UnknownCard>(
        instantiatorFromMap: (m) => _UnknownCard(id: m['id']),
      ),
    );
    addTearDown(() {
      adapter.close();
      close();
    });
  }
}

void main() {
  test('DBAdapter.isEncryptedField: a miss costs as a hit', () async {
    var p = _Provider();
    await p.adapter.ensureInitialized();

    var ratio = await _ratio(
      'isEncryptedField: no repository / local',
      () => _usPerCallSync(() => p.adapter.isEncryptedField('nowhere', 'x')),
      () => _usPerCallSync(
        () => p.adapter.isEncryptedField('known_card', 'secret'),
      ),
    );
    expect(ratio, lessThan(4));
  });

  test(
    'DBRepositoryAdapter.fieldsEncryption: unknown costs as known',
    () async {
      var p = _Provider();
      await p.adapter.ensureInitialized();
      var known = (p.adapter.getEntityRepository<_KnownCard>(
        type: _KnownCard,
      ) as DBEntityRepository<_KnownCard>).repositoryAdapter;

      var unknown = _ObjectProvider().repository.repositoryAdapter;
      expect(unknown.fieldsEncryption, isNull);
      expect(known.fieldsEncryption, isNotNull);

      var ratio = await _ratio(
        'fieldsEncryption: fields unknown / known',
        () => _usPerCallSync(() => unknown.fieldsEncryption),
        () => _usPerCallSync(() => known.fieldsEncryption),
      );
      expect(ratio, lessThan(5));
    },
  );

  test('APIRoot.call: a pending entity parameter costs nothing', () async {
    var root = _BenchRoot();
    addTearDown(root.close);
    await root.ensureInitialized();

    var originalRequest = Object();
    APIRequest serverRequest(String route) => APIRequest(
      APIRequestMethod.GET,
      '/bench/$route',
      parameters: {'page': '1'},
      requestedUri: Uri.parse('http://localhost/bench/$route?page=1'),
      originalRequest: originalRequest,
    );

    var ratio = await _ratio(
      'APIRoot.call [server request]: pending entity param / none',
      () => _usPerCallAsync(() => root.call(serverRequest('pending'))),
      () => _usPerCallAsync(() => root.call(serverRequest('plain'))),
    );
    expect(ratio, lessThan(1.06));
  });
}
