// The directory adapter (`dart:io`): VM only.
@TestOn('vm')
@Tags(['entities'])
library;

import 'dart:io';

import 'package:bones_api/bones_api.dart';
import 'package:bones_api/bones_api_db_directory.dart';
import 'package:test/test.dart';

import 'bones_api_test_entities.dart';

/// A provider with the `store` and `address` repositories on the adapter
/// [adapterFactory] builds: `orderBy` over the stored form of each adapter
/// (SQL values in memory, JSON in the object adapters).
class _AddressProvider extends DBEntityRepositoryProvider<DBAdapter> {
  final DBAdapter Function(EntityRepositoryProvider p) adapterFactory;

  _AddressProvider(this.adapterFactory);

  @override
  Map<String, dynamic> get adapterConfig => {};

  @override
  FutureOr<DBAdapter> buildAdapter() => adapterFactory(this);

  List<EntityRepository<Object>>? _repositories;

  @override
  List<EntityRepository<Object>> buildRepositories(DBAdapter adapter) =>
      _repositories ??= [
        adapter is DBSQLAdapter
            ? DBSQLEntityRepository<Store>(
                adapter,
                'store',
                Store$reflection().entityHandler,
              )
            : DBEntityRepository<Store>(
                adapter,
                'store',
                Store$reflection().entityHandler,
              ),
        adapter is DBSQLAdapter
            ? DBSQLEntityRepository<Address>(
                adapter,
                'address',
                Address$reflection().entityHandler,
              )
            : DBEntityRepository<Address>(
                adapter,
                'address',
                Address$reflection().entityHandler,
              ),
      ];
}

void main() {
  // A `Decimal` field stored as its `String` (SQL value / JSON): ordered by
  // its value (`-2 < 9.5 < 10`), not as text (`"-2" < "10" < "9.5"`).
  var adapters = <String, DBAdapter Function(EntityRepositoryProvider p)>{
    'DBSQLMemoryAdapter': (p) =>
        DBSQLMemoryAdapter(parentRepositoryProvider: p, generateTables: true),
    'DBObjectMemoryAdapter': (p) =>
        DBObjectMemoryAdapter(parentRepositoryProvider: p),
    'DBObjectDirectoryAdapter': (p) {
      var dir = Directory.systemTemp.createTempSync('bones_api_order_by');
      addTearDown(() => dir.deleteSync(recursive: true));
      return DBObjectDirectoryAdapter(dir, parentRepositoryProvider: p);
    },
  };

  for (var e in adapters.entries) {
    test('${e.key}: orderBy a Decimal field (by value)', () async {
      var provider = _AddressProvider(e.value);
      await provider.ensureInitialized();
      addTearDown(provider.close);

      var repo = provider.getEntityRepositoryByType(
        Address,
      ) as DBEntityRepository<Address>;

      await repo.store(Address('NY', 'A', 's', 1, id: 1, latitude: '10'));
      await repo.store(Address('NY', 'B', 's', 2, id: 2, latitude: '9.5'));
      await repo.store(Address('NY', 'C', 's', 3, id: 3, latitude: '-2'));

      List<double> latitudes(Iterable<Address> sel) => [
        for (var a in sel) a.latitude.toDouble(),
      ];

      expect(
        latitudes(await repo.selectAll(orderBy: 'latitude')),
        equals([-2.0, 9.5, 10.0]),
      );
      expect(
        latitudes(
          await repo.selectAll(
            orderBy: 'latitude',
            orderDirection: OrderDirection.descending,
            limit: 2,
          ),
        ),
        equals([10.0, 9.5]),
      );
    });
  }
}
