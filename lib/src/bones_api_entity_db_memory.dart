import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:logging/logging.dart' as logging;
import 'package:map_history/map_history.dart';
import 'package:reflection_factory/reflection_factory.dart';
import 'package:statistics/statistics.dart';

import 'bones_api_condition.dart';
import 'bones_api_condition_encoder.dart';
import 'bones_api_condition_sql.dart';
import 'bones_api_entity.dart';
import 'bones_api_entity_annotation.dart';
import 'bones_api_entity_db_sql.dart';
import 'bones_api_entity_reference.dart';
import 'bones_api_extension.dart';
import 'bones_api_initializable.dart';
import 'bones_api_logging.dart';
import 'bones_api_sql_builder.dart';
import 'bones_api_utils.dart';
import 'bones_api_utils_collections.dart';

final _log = logging.Logger('DBSQLMemoryAdapter')..registerAsDbLogger();

class DBSQLMemoryAdapterContext
    implements Comparable<DBSQLMemoryAdapterContext> {
  final int id;

  final DBSQLMemoryAdapter sqlAdapter;

  final Map<String, int> tablesVersions;
  final Map<String, Map<String, int>> tablesIndexesVersions;

  DBSQLMemoryAdapterContext(this.id, this.sqlAdapter)
    : tablesVersions = sqlAdapter.tablesVersions,
      tablesIndexesVersions = sqlAdapter.tablesIndexesVersions;

  /// This context's writes, by table: the [MapHistory] versions they created
  /// and the IDs they changed.
  ///
  /// A rollback ([DBSQLMemoryAdapter.cancelTransaction]) reverts only these
  /// versions ([MapHistory.revertVersions]). Rolling the tables back to
  /// their versions when this context began ([tablesVersions]) would also
  /// revert what other transactions committed meanwhile, and restoring each
  /// entry's value from before this context wrote it would lose a later
  /// write of another transaction to the same entry. Filled by
  /// [DBSQLMemoryAdapter._putTableEntry] and
  /// [DBSQLMemoryAdapter._removeTableEntry]; cleared when the context is
  /// consolidated, rolled back, or opens a new transaction.
  final Map<String, ({Set<int> versions, Set<Object> ids})> _tablesWrites = {};

  bool _closed = false;

  bool get isClosed => _closed;

  void close() {
    _closed = true;
  }

  @override
  int compareTo(DBSQLMemoryAdapterContext other) => id.compareTo(other.id);
}

@Deprecated("Renamed to 'DBSQLMemoryAdapter'")
typedef DBMemorySQLAdapter = DBSQLMemoryAdapter;

/// A [DBSQLAdapter] that stores tables data in memory.
///
/// Simulates a SQL Database adapter. Useful for tests and development.
class DBSQLMemoryAdapter extends DBSQLAdapter<DBSQLMemoryAdapterContext>
    implements WithRuntimeTypeNameSafe {
  @override
  String get runtimeTypeNameSafe => 'DBSQLMemoryAdapter';

  static bool _boot = false;

  static void boot() {
    if (_boot) return;
    _boot = true;

    DBSQLAdapter.boot();

    DBSQLAdapter.registerAdapter(
      ['sql.memory', 'sql.mem'],
      DBSQLMemoryAdapter,
      _instantiate,
    );
  }

  static FutureOr<DBSQLMemoryAdapter?> _instantiate(
    Map<String, dynamic> config, {
    int? minConnections,
    int? maxConnections,
    EntityRepositoryProvider? parentRepositoryProvider,
    String? workingPath,
  }) {
    try {
      return DBSQLMemoryAdapter.fromConfig(
        config,
        parentRepositoryProvider: parentRepositoryProvider,
        workingPath: workingPath,
      );
    } catch (e, s) {
      _log.severe("Error instantiating from config", e, s);
      return null;
    }
  }

  DBSQLMemoryAdapter({
    super.generateTables,
    super.checkTables,
    super.populateTables,
    super.populateSource,
    super.populateSourceVariables,
    super.parentRepositoryProvider,
    super.workingPath,
    super.logSQL,
  }) : super(
         'sql.memory',
         1,
         3,
         const DBSQLAdapterCapability(
           dialect: SQLDialect(
             'generic',
             acceptsReturningSyntax: true,
             acceptsInsertIgnore: true,
             // The conditions are matched in memory:
             regExpSyntax: SQLRegExpSyntax.dart,
           ),
           transactions: true,
           transactionAbort: true,
           tableSQL: false,
           constraintSupport: false,
           multiIsolateSupport: false,
           connectivity: DBAdapterCapabilityConnectivity.none,
         ),
       ) {
    boot();

    parentRepositoryProvider?.notifyKnownEntityRepositoryProvider(this);
  }

  static FutureOr<DBSQLMemoryAdapter> fromConfig(
    Map<String, dynamic>? config, {
    EntityRepositoryProvider? parentRepositoryProvider,
    String? workingPath,
  }) {
    boot();

    var (generateTables: generateTables, checkTables: checkTables) =
        DBSQLAdapter.parseConfigDBGenerateTablesAndCheckTables(config);

    var populate = config?['populate'];
    Object? populateTables;
    Object? populateSource;
    Object? populateSourceVariables;

    if (populate is Map) {
      populateTables = populate['tables'];
      populateSource = populate['source'];
      populateSourceVariables = populate['variables'];
    }

    var logSql = DBSQLAdapter.parseConfigLogSQL(config) ?? false;

    var adapter = DBSQLMemoryAdapter(
      parentRepositoryProvider: parentRepositoryProvider,
      generateTables: generateTables,
      checkTables: checkTables,
      populateTables: populateTables,
      populateSource: populateSource,
      populateSourceVariables: populateSourceVariables,
      workingPath: workingPath,
      logSQL: logSql,
    );

    return adapter;
  }

  @override
  SQLDialect get dialect => super.dialect as SQLDialect;

  @override
  Object resolveError(
    Object error,
    StackTrace stackTrace,
    Object? operation,
    Object? previousError,
  ) {
    if (error is DBSQLMemoryAdapterException) {
      return error;
    }

    return DBSQLMemoryAdapterException(
      'error',
      '$error',
      parentError: error,
      parentStackTrace: stackTrace,
      previousError: previousError,
      operation: operation,
    );
  }

  @override
  List<Initializable> initializeDependencies() {
    var parentRepositoryProvider = this.parentRepositoryProvider;
    return <Initializable>[?parentRepositoryProvider];
  }

  @override
  bool close() {
    if (!super.close()) return false;

    _tables.clear();
    _onTablesModification();

    return true;
  }

  @override
  String getConnectionURL(DBSQLMemoryAdapterContext connection) =>
      'sql.memory://${connection.id}';

  int _connectionCount = 0;

  @override
  DBSQLMemoryAdapterContext createConnection() {
    var id = ++_connectionCount;
    return DBSQLMemoryAdapterContext(id, this);
  }

  @override
  bool closeConnection(DBSQLMemoryAdapterContext connection) {
    try {
      connection.close();
    } catch (_) {}
    return true;
  }

  @override
  DBSQLMemoryAdapterContext catchFromPool({Duration? timeout}) {
    if (poolSize > 0) {
      // If the pool has elements, it won't return a `Future`:
      // ignore: discarded_futures
      return super.catchFromPool(timeout: timeout) as DBSQLMemoryAdapterContext;
    } else {
      return createConnection();
    }
  }

  final Map<String, MapHistory<Object, Map<String, dynamic>>> _tables =
      <String, MapHistory<Object, Map<String, dynamic>>>{};

  void _onTablesModification() {
    _tablesVersions = null;
    _tablesIndexesVersions = null;
  }

  /// A cache of [tablesVersions], filled on its first call and reset by
  /// [_onTablesModification].
  ///
  /// Why: each new connection ([DBSQLMemoryAdapterContext]) snapshots the
  /// versions (to roll the tables back to them), usually more often than
  /// the tables change: the map isn't rebuilt for each one.
  Map<String, int>? _tablesVersions;

  Map<String, int> get tablesVersions =>
      _tablesVersions ??= UnmodifiableMapView(
        _tables.map((table, map) => MapEntry(table, map.version)),
      );

  final Map<String, int> _tablesIdCount = <String, int>{};

  Map<Object, Map<String, dynamic>>? _getTableMap(
    String table,
    bool autoCreate, {
    bool relationship = false,
  }) {
    var map = _tables[table];
    if (map != null) {
      return map;
    } else if (autoCreate) {
      if (!relationship && !_tableExists(table)) {
        throw StateError("Table doesn't exists: $table");
      }

      _tables[table] = map = MapHistory<Object, Map<String, dynamic>>();
      _onTablesModification();

      return map;
    } else {
      return null;
    }
  }

  bool _tableExists(String table) =>
      _hasTableScheme(table) || getEntityHandler(tableName: table) != null;

  /// Stores [entry] as [id] of [table] (its [map]), recording the write for
  /// [connection] (see [_recordTableWrite]). Every insert and update of a
  /// table entry goes through here: the entries are replaced, never changed
  /// in place (an update stores a copy), so each write is a [MapHistory]
  /// version that a rollback can revert.
  void _putTableEntry(
    DBSQLMemoryAdapterContext? connection,
    String table,
    Map<Object, Map<String, dynamic>> map,
    Object id,
    Map<String, dynamic> entry,
  ) {
    var versionBefore = _mapVersion(map);
    map[id] = entry;
    _recordTableWrite(connection, table, map, id, versionBefore);
  }

  /// Removes [id] from [table] (its [map]), recording the write for
  /// [connection] (see [_recordTableWrite]). Every delete of a table entry
  /// goes through here.
  void _removeTableEntry(
    DBSQLMemoryAdapterContext? connection,
    String table,
    Map<Object, Map<String, dynamic>> map,
    Object id,
  ) {
    var versionBefore = _mapVersion(map);
    map.remove(id);
    _recordTableWrite(connection, table, map, id, versionBefore);
  }

  /// The [MapHistory.version] of a table [map] (`null` if not a
  /// [MapHistory]: not a table of [_tables]).
  static int? _mapVersion(Map<Object, Map<String, dynamic>> map) =>
      map is MapHistory<Object, Map<String, dynamic>> ? map.version : null;

  /// Records for [connection] ([DBSQLMemoryAdapterContext._tablesWrites])
  /// the versions a write of [id] created in [table]'s [map]: the ones after
  /// [versionBefore]. Used by [_putTableEntry] and [_removeTableEntry].
  ///
  /// None when the version didn't change (a remove of an absent [id]):
  /// reading the current version then would record another write's
  /// version, maybe another transaction's, and a rollback would revert it.
  void _recordTableWrite(
    DBSQLMemoryAdapterContext? connection,
    String table,
    Map<Object, Map<String, dynamic>> map,
    Object id,
    int? versionBefore,
  ) {
    if (connection == null || versionBefore == null) return;
    var versionAfter = _mapVersion(map)!;
    if (versionAfter == versionBefore) return;

    var writes = connection._tablesWrites[table] ??= (
      versions: <int>{},
      ids: <Object>{},
    );
    for (var v = versionBefore + 1; v <= versionAfter; ++v) {
      writes.versions.add(v);
    }
    writes.ids.add(id);
  }

  /// Reverts [connection]'s writes ([DBSQLMemoryAdapterContext._tablesWrites])
  /// with [MapHistory.revertVersions]: only its versions, so what other
  /// contexts wrote meanwhile stays, even to the same entries (each entry
  /// gets back its previous value, or a later write not reverted). The
  /// indexes of the reverted tables are rebuilt.
  ///
  /// The next-ID counters are kept, as a database sequence: an ID given to
  /// an aborted insert isn't given again (an entity of that transaction
  /// still holds it: storing it again must not update another row).
  void _revertConnectionWrites(DBSQLMemoryAdapterContext connection) {
    var tablesWrites = connection._tablesWrites;
    if (tablesWrites.isEmpty) return;

    for (var e in tablesWrites.entries) {
      var map = _tables[e.key];
      if (map == null) continue;

      var writes = e.value;
      map.revertVersions(writes.versions, keys: writes.ids);
    }

    // An index entry is a `Set` of IDs changed in place, which a revert can't
    // undo: the indexes of the reverted tables are rebuilt from them.
    for (var table in tablesWrites.keys) {
      _rebuildTableIndexes(table);
    }

    tablesWrites.clear();
    _onTablesModification();
  }

  Map<String, dynamic>? _getByID(String table, Object id) {
    var map = _getTableMap(table, false);
    return map?[id];
  }

  MapEntry<String, MapEntry<Object, MapEntry<String, Object>>>?
  _findAnyReference(String referencedTable, Object? id) {
    if (id == null) return null;

    for (var e in _tables.entries) {
      var table = e.key;
      var ref = _findReferenceInTable(table, referencedTable, id);
      if (ref != null) return MapEntry(table, ref);
    }

    return null;
  }

  MapEntry<Object, MapEntry<String, Object>>? _findReferenceInTable(
    String table,
    String referencedTable,
    Object? id,
  ) {
    if (id == null) return null;

    var tableScheme = getTableScheme(table);
    if (tableScheme == null) {
      throw StateError("Can't find `TableScheme` for table: `$table`");
    }

    var fieldsReferencedTables = tableScheme.fieldsReferencedTables;
    if (fieldsReferencedTables.isEmpty) return null;

    for (var e in fieldsReferencedTables.entries) {
      var ref = e.value;
      if (ref.targetTable == referencedTable) {
        var sourceField = ref.sourceField;

        var tableMap = _getTableMap(ref.sourceTable, false);

        var reference = tableMap?.entries
            .where((e) => e.value[sourceField] == id)
            .firstOrNull;

        if (reference != null) {
          var value = reference.value[sourceField];
          return MapEntry(reference.key, MapEntry(sourceField, value));
        }
      }
    }

    return null;
  }

  @override
  Map<String, dynamic> information({bool extended = false, String? table}) {
    var info = <String, dynamic>{};

    var tables = <String>{};
    if (table != null) {
      tables.add(table);
    }

    if (extended && tables.isEmpty) {
      tables = _tables.keys.toSet();
    }

    if (tables.isNotEmpty) {
      info['tables'] = <String, dynamic>{};
    }

    for (var t in tables) {
      var tableMap = _getTableMap(t, false);

      if (tableMap != null) {
        var tables = info['tables'] as Map;
        tables[t] = {'ids': tableMap.keys.toList()};
      }
    }

    return info;
  }

  @override
  FutureOr<bool> executeTableSQL(String createTableSQL) {
    throw UnsupportedError("Can't execute create table SQL");
  }

  @override
  void checkEntityFields<O>(
    O o,
    String entityName,
    String table, {
    EntityHandler<O>? entityHandler,
  }) {
    Map<Object, Map<String, dynamic>>? map = _getTableMap(table, false);
    if (map == null) return;

    entityHandler ??= getEntityHandler<O>(
      entityName: entityName,
      tableName: table,
    );
    if (entityHandler == null) {
      throw StateError(
        "Can't define `EntityHandler`> entityName: $entityName ; table: $table ; entityType: $O",
      );
    }

    var entityId = getEntityID(
      o!,
      entityHandler: entityHandler,
      entityName: entityName,
      tableName: table,
    );

    var fieldsEntityAnnotations = entityHandler.getAllFieldsEntityAnnotations(
      o,
    );

    // The unique constraints, by their fields: the single-field ones
    // (`@EntityField.unique()`) and the composite ones
    // (`@EntityIndex(unique: true)`), checked the same way.
    var uniquesFields = <List<String>>[
      ...?fieldsEntityAnnotations?.entries
          .where((e) => e.value.hasUnique)
          .map((e) => [e.key]),
      for (var entityIndex in entityHandler.getEntityIndexes())
        if (entityIndex.unique) entityIndex.fields,
    ];
    if (uniquesFields.isEmpty) return;

    // The entity's values in their stored form (normalized as an entry: e.g.
    // an `EntityReference` as its referenced ID, not the reference object),
    // so they are comparable with the stored entries. Normalized once for
    // all the constraints.
    var values = _normalizeEntityJSON(
      {
        for (var f in uniquesFields.expand((fields) => fields))
          f: entityHandler.getField(o, f),
      },
      entityName: entityName,
      table: table,
    );

    for (var fields in uniquesFields) {
      // As the SQL databases: a `null` value never conflicts.
      if (fields.any((f) => values[f] == null)) continue;

      if (_containsEntryWithConflictFieldsValues(
        map,
        entityId,
        fields,
        values,
      )) {
        var single = fields.length == 1;
        throw EntityFieldInvalid(
          'unique',
          single ? values[fields.first] : fields.map((f) => values[f]).toList(),
          fieldName: fields.join(', '),
          fieldsNames: single ? null : fields,
          entityType: entityHandler.type,
          tableName: table,
        );
      }
    }
  }

  /// Whether a stored value [a] and an entity's value [b] are the same, as
  /// stored (e.g. an `enum` by its name).
  ///
  /// The stored forms are compared only when the types differ (an entity's
  /// `Enum` against its stored name): values of the same type are only the
  /// same by `==` (two distinct values of a class without a distinctive
  /// `toString` are not the same).
  static bool _sameValue(Object? a, Object? b) {
    if (a == b) return true;
    if (a == null || b == null) return false;
    if (a.runtimeType == b.runtimeType) return false;
    return _storedForm(a) == _storedForm(b);
  }

  static Object _storedForm(Object v) => switch (v) {
    Enum() => v.name,
    num() || bool() || String() => v,
    _ => v.toString(),
  };

  /// The [field] value of a stored [entry] (by field name, or its column).
  Object? _entryFieldValue(Map<String, dynamic> entry, String field) =>
      entry.containsKey(field)
      ? entry[field]
      : entry[normalizeColumnName(field)];

  /// Whether a stored entry of [map], other than [entityId]'s own, has the
  /// same [values] in all the [fields] (a unique constraint conflict).
  ///
  /// Used by [checkEntityFields] for each unique constraint (single-field or
  /// composite), with the entity's [values] already in their stored form:
  /// each entry's field is read by name or column ([_entryFieldValue]) and
  /// compared with [_sameValue].
  bool _containsEntryWithConflictFieldsValues(
    Map<Object, Map<String, dynamic>> map,
    Object? entityId,
    List<String> fields,
    Map<String, dynamic> values,
  ) => map.entries.any((e) {
    if (entityId != null && entityId == e.key) return false;
    var elem = e.value;
    return fields.every(
      (f) => _sameValue(_entryFieldValue(elem, f), values[f]),
    );
  });

  @override
  FutureOr<int> doCountSQL(
    String entityName,
    String table,
    SQL sql,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection,
  ) {
    var map = _getTableMap(table, false);
    if (map == null) return 0;

    var condition = sql.condition;

    if (condition != null) {
      var sel = _selectEntries(table, sql);
      return sel.length;
    } else {
      return map.length;
    }
  }

  @override
  FutureOr<List<I>> doExistIDsSQL<I extends Object>(
    String entityName,
    String table,
    SQL sql,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection,
  ) {
    var map = _getTableMap(table, false);
    if (map == null) return [];

    var condition = sql.condition;
    if (condition is! ConditionIdIN) {
      return [];
    }

    var ids = condition.idsValues;

    var existIDs = map.keys.whereIn(ids).whereType<I>().toList();

    return existIDs;
  }

  @override
  FutureOr doInsertRelationshipSQL(
    String entityName,
    String table,
    SQL sql,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection,
  ) {
    if (sql.isDummy) return null;

    var entry = _normalizeEntityJSON(
      sql.namedParameters ?? sql.parametersByPlaceholder,
      entityName: entityName,
      table: table,
    );

    var map = _getTableMap(table, true, relationship: true)!;

    var prevID = _findRelationshipEntryID(table, map, entry);
    if (prevID != null) {
      return prevID;
    }

    var id = nextID(table);
    _putTableEntry(connection, table, map, id, entry);

    for (var e in entry.entries) {
      var field = e.key;
      var value = e.value;
      _indexAddEntry(table, id, field, value);
    }

    _onTablesModification();
    return id;
  }

  /// The ID of a relationship row equal to [entry], if there is one.
  ///
  /// Only rows sharing the value of [entry]'s first field can be equal, and
  /// the index of that field lists them: no need to compare every row.
  Object? _findRelationshipEntryID(
    String table,
    Map<Object, Map<String, dynamic>> map,
    Map<String, dynamic> entry,
  ) {
    if (map.isEmpty) return null;

    var first = entry.entries.firstOrNull;
    var firstValue = first?.value;
    var fieldIndex = first != null ? (_tablesIndexes[table]?[first.key]) : null;

    if (firstValue == null || fieldIndex == null) {
      return map.entries
          .firstWhereOrNull((e) => isEqualsDeep(e.value, entry))
          ?.key;
    }

    var ids = fieldIndex[firstValue];
    if (ids == null) return null;

    for (var id in ids) {
      var row = map[id];
      if (row != null && isEqualsDeep(row, entry)) return id;
    }

    return null;
  }

  final _tablesIndexes =
      <String, Map<String, MapHistory<Object, Set<Object>>>>{};

  /// A cache of [tablesIndexesVersions], filled on its first call and reset
  /// by [_onTablesModification]. As [_tablesVersions].
  Map<String, Map<String, int>>? _tablesIndexesVersions;

  Map<String, Map<String, int>> get tablesIndexesVersions =>
      _tablesIndexesVersions ??= UnmodifiableMapView(
        _tablesIndexes.map(
          (table, fieldIndex) => MapEntry(
            table,
            fieldIndex.map((field, index) => MapEntry(field, index.version)),
          ),
        ),
      );

  Map<String, MapHistory<Object, Set<Object>>> _getTableIndexes(String table) {
    var tableIndexes = _tablesIndexes[table] ??=
        <String, MapHistory<Object, Set<Object>>>{};

    return tableIndexes;
  }

  MapHistory<Object, Set<Object>> _getTableFieldIndex(
    String table,
    String field,
  ) {
    var tableIndexes = _getTableIndexes(table);

    var fieldIndex = tableIndexes[field] ??= MapHistory<Object, Set<Object>>();
    return fieldIndex;
  }

  void _indexAddEntry(String table, Object id, String field, Object value) {
    var fieldIndex = _getTableFieldIndex(table, field);

    var idsWithValue = fieldIndex[value] ??= {};
    idsWithValue.add(id);
  }

  bool _indexDeleteEntry(
    String table,
    Object id,
    String field,
    Object value, {
    Map<String, MapHistory<Object, Set<Object>>>? tableIndexes,
  }) {
    tableIndexes ??= _tablesIndexes[table];
    if (tableIndexes == null) return false;

    var fieldIndex = tableIndexes[field];
    if (fieldIndex == null) return false;

    var idsWithValue = fieldIndex[value];
    if (idsWithValue == null) return false;

    var rm = idsWithValue.remove(id);

    if (idsWithValue.isEmpty) {
      fieldIndex.remove(value);
    }

    return rm;
  }

  @override
  FutureOr doInsertSQL(
    String entityName,
    String table,
    SQL sql,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection,
  ) {
    if (sql.isDummy) return null;

    var map = _getTableMap(table, true)!;

    var id = nextID(table);

    var entry = _normalizeEntityJSON(
      sql.parametersByPlaceholder,
      entityName: entityName,
      table: table,
    );

    var tablesScheme = tablesSchemes[table];

    var idField = tablesScheme?.idFieldName ?? 'id';
    entry[idField] = id;

    _putTableEntry(connection, table, map, id, entry);

    _onTablesModification();

    return id;
  }

  Map<String, dynamic> _normalizeEntityJSON(
    Map<String, dynamic> entityJson, {
    String? entityName,
    String? table,
    EntityRepository? entityRepository,
  }) {
    entityRepository ??= getEntityRepository(
      name: entityName,
      tableName: table,
    );

    if (entityRepository == null) {
      throw StateError(
        "Can't determine `EntityRepository` for: entityName=$entityName ; tableName=$table",
      );
    }

    var entityHandler = entityRepository.entityHandler;

    var entityJsonNormalized = entityJson.map((key, value) {
      if (value == null || (value as Object).isPrimitiveValue) {
        return MapEntry(key, value);
      }

      var fieldType = entityHandler.getFieldType(
        null,
        key,
        resolveFiledName: false,
      );

      if (fieldType != null) {
        if (fieldType.isEntityReferenceType && value is EntityReference) {
          if (value.isNull) {
            return MapEntry(key, null);
          }

          var id = value.id;

          if (id != null) {
            return MapEntry(key, id);
          } else if (value.isEntitySet) {
            fieldType = fieldType.arguments0!;
            value = value.entity;
          }
        } else if (fieldType.isEntityReferenceListType &&
            value is EntityReferenceList) {
          if (value.isNull) {
            return MapEntry(key, null);
          }

          var ids = value.ids;

          if (ids != null) {
            return MapEntry(key, ids);
          } else if (value.isEntitiesSet) {
            var entityType = fieldType.arguments0!;
            fieldType = entityType.callCasted(
              <E>() => TypeInfo<List<E>>.fromType(List, [entityType]),
            );
            value = value.entities;
          }
        } else if (fieldType.isListEntity) {
          var listEntityType = fieldType.listEntityType!;

          var fieldListEntityRepository = getEntityRepositoryByTypeInfo(
            listEntityType,
          );

          if (fieldListEntityRepository == null) {
            throw StateError(
              "Can't determine `EntityRepository` for field `$key` List type: fieldType=$fieldType",
            );
          }

          var valIter = value is Iterable ? value : [value];

          value = valIter
              .map(
                (v) => fieldListEntityRepository.isOfEntityType(v)
                    ? fieldListEntityRepository.getEntityID(v)
                    : v,
              )
              .toList();
        } else if (!fieldType.isPrimitiveType &&
            EntityHandler.isValidEntityType(fieldType.type)) {
          var fieldEntityRepository = getEntityRepositoryByTypeInfo(fieldType);
          if (fieldEntityRepository == null) {
            throw StateError(
              "Can't determine `EntityRepository` for field `$key`: fieldType=$fieldType",
            );
          }

          value = fieldEntityRepository.getEntityID(value);
        }
      } else if (value is EntityReference) {
        if (value.isNull) {
          return MapEntry(key, null);
        }

        var id = value.id;

        if (id != null) {
          return MapEntry(key, id);
        } else if (value.isEntitySet) {
          value = value.entityToJson();
        }
      } else if (value is EntityReferenceList) {
        if (value.isNull) {
          return MapEntry(key, null);
        }

        var ids = value.ids;

        if (ids != null) {
          return MapEntry(key, ids);
        } else if (value.isEntitiesSet) {
          value = value.entitiesToJson()!;
        }
      }

      return MapEntry(key, value);
    });

    return entityJsonNormalized;
  }

  @override
  FutureOr doUpdateSQL(
    String entityName,
    String table,
    SQL sql,
    Object id,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection, {
    bool allowAutoInsert = false,
  }) {
    if (sql.isDummy) return id;

    var map = _getTableMap(table, true)!;

    var prevEntry = map[id];

    var entry = _normalizeEntityJSON(
      sql.parametersByPlaceholder,
      entityName: entityName,
      table: table,
    );

    if (prevEntry == null) {
      if (!allowAutoInsert) {
        throw StateError(
          "Can't update not stored entity into table `$table`: $entry",
        );
      }

      var tablesScheme = tablesSchemes[table];
      var idField = tablesScheme?.idFieldName ?? 'id';

      entry[idField] ??= id;

      _putTableEntry(connection, table, map, id, entry);

      _disposeNextIDCounter(table);
    } else {
      var updated = deepCopyMap(prevEntry)!;
      updated.addAll(entry);

      _putTableEntry(connection, table, map, id, updated);
    }

    _onTablesModification();

    return id;
  }

  Object nextID(String table) {
    return _tablesIdCount.update(
      table,
      (n) => n + 1,
      ifAbsent: () => _getTableHighestID(table) + 1,
    );
  }

  void _disposeNextIDCounter(String table) => _tablesIdCount.remove(table);

  int _getTableHighestID(String table) {
    var map = _getTableMap(table, false);
    if (map == null || map.isEmpty) return 0;

    var tablesScheme = tablesSchemes[table];
    var idField = tablesScheme?.idFieldName ?? 'id';

    var maxId = map.values.map((e) => parseInt(e[idField], 0)!).max;
    return maxId;
  }

  @override
  FutureOr<Iterable<Map<String, dynamic>>> doSelectSQL(
    String entityName,
    String table,
    SQL sql,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection,
  ) {
    if (sql.isDummy) return <Map<String, dynamic>>[];

    var sel = _selectEntries(table, sql);
    sel = _filterReturnColumns(sql, sel);

    return sel;
  }

  /// The entry of [map] that [sql]'s condition selects by ID, if its
  /// condition is a [ConditionID] and the ID is a key of [map].
  MapEntry<Object, Map<String, dynamic>>? _entryByConditionID(
    Map<Object, Map<String, dynamic>> map,
    SQL sql,
  ) {
    var condition = sql.condition;
    if (condition is! ConditionID) return null;

    var parametersByPlaceholder = sql.parametersByPlaceholder;

    var id = condition.resolveIDValue(
      parameters:
          sql.namedParameters ??
          (parametersByPlaceholder.isNotEmpty
              ? parametersByPlaceholder
              : sql.positionalParameters),
    );
    if (id == null) return null;

    var entry = map[id];
    return entry != null ? MapEntry(id, entry) : null;
  }

  /// The entries of a relationship table that a `field == value` or
  /// `field IN (values)` [condition] selects, through the index of `field`
  /// (each relationship table is indexed by each of its fields).
  ///
  /// With [narrowAND], a [GroupConditionAND] is narrowed by its first
  /// `field == value`: the caller must still match the whole condition.
  ///
  /// Returns `null` to scan the table instead, when the index can't answer
  /// exactly as the scan would: e.g. a value of another type than the indexed
  /// ones (a `String` '7' against an `int` 7) matches nothing in the index but
  /// may match in the scan.
  List<MapEntry<Object, Map<String, dynamic>>>? _relationshipEntriesByIndex(
    String table,
    Map<Object, Map<String, dynamic>> map,
    Condition? condition, {
    bool narrowAND = false,
  }) {
    if (narrowAND && condition is GroupConditionAND) {
      condition = condition.conditions.firstOrNull;
    }

    List<Object?> values;
    if (condition is KeyConditionEQ) {
      values = [condition.value];
    } else if (condition is KeyConditionIN) {
      values = condition.value;
    } else {
      return null;
    }

    var keys = (condition as KeyCondition).keys;
    if (keys.length != 1) return null;

    var key = keys.first;
    if (key is! ConditionKeyField) return null;

    var fieldIndex = _tablesIndexes[table]?[key.name];
    if (fieldIndex == null) return map.isEmpty ? [] : null;

    var entries = <MapEntry<Object, Map<String, dynamic>>>[];

    // A repeated value (`IN (1, 1)`) must not repeat its rows, as a scan
    // returns each row once:
    for (var value in values.toSet()) {
      if (value == null || value is ConditionParameter) return null;

      var ids = fieldIndex[value];
      if (ids == null) {
        // No row with `value`, if `value` is of the indexed type:
        var indexedValue = fieldIndex.keys.firstOrNull;
        if (indexedValue == null ||
            indexedValue.runtimeType != value.runtimeType) {
          return null;
        }
        continue;
      }

      for (var id in ids) {
        var entry = map[id];
        if (entry == null) return null;
        entries.add(MapEntry(id, entry));
      }
    }

    return entries;
  }

  List<Map<String, dynamic>> _selectEntries(String table, SQL sql) {
    var map = _getTableMap(table, false);

    if (map == null) {
      return <Map<String, dynamic>>[];
    }

    var tableScheme = getTableScheme(table, relationship: sql.relationship);

    var entityHandler = getEntityHandler(tableName: table);

    final condition = sql.condition;

    Iterable<Map<String, dynamic>>? itr;

    // The table is a `Map` keyed by ID, so a select by ID does not need to
    // scan it. Without this, every `selectByID` was O(rows): measured 7.8us
    // at 10 rows and 25.3us at 400.
    //
    // A miss falls through to the scan below, so a `ConditionID` whose value
    // does not match a key exactly (a `String` '7' against an `int` 7, say)
    // still resolves exactly as before — only slower, as it always was.
    var byID = _entryByConditionID(map, sql);
    if (byID != null) {
      itr = [byID.value];
    }

    // A relationship table is indexed by each of its fields, and its selects
    // are `field == id` / `field IN (ids)`: e.g. the roles of a user.
    if (itr == null && sql.relationship != null) {
      itr = _relationshipEntriesByIndex(
        table,
        map,
        condition,
      )?.map((e) => e.value);
    }

    if (itr != null) {
      // Resolved by ID or by an index.
    } else if (condition == null) {
      itr = map.values;
    } else {
      // The table's scheme to resolve each row's references with before
      // matching it (`null`: matched as stored): not needed without
      // references, nor by an ID condition (the row's own ID).
      var resolveReferencesScheme =
          _hasNoReferences(tableScheme) || condition.isIDCondition
          ? null
          : tableScheme;

      // A select prefers the SQL's `namedParameters` (a delete only uses the
      // `parametersByPlaceholder`: see `doDeleteSQL`).
      var namedParameters = sql.namedParameters ?? sql.parametersByPlaceholder;

      itr = map.values.where((obj) {
        if (resolveReferencesScheme != null) {
          obj = _resolveEntityMap(obj, entityHandler, resolveReferencesScheme);
        }

        return condition.matchesEntityMap(
          obj,
          positionalParameters: sql.positionalParameters,
          namedParameters: namedParameters,
          entityHandler: entityHandler,
        );
      });
    }

    // The `ORDER BY` must be applied before the `OFFSET`/`LIMIT`,
    // which is what makes an offset-based pagination stable. An `orderBy`
    // select orders by its column, then by ID. The rows hold SQL values (a
    // `Decimal` as its `String`): parsed back by the column's type
    // (`toOrderFieldValue`) and compared as the SQL engines do
    // (`compareFieldValues`).
    var orderByColumn = sql.orderByColumn;
    var orderByType = orderByColumn == null
        ? null
        : tableScheme?.fieldsTypes[orderByColumn];
    var sel = applySelectOrderAndPagination(
      itr,
      (e) => e[tableScheme?.idFieldName ?? 'id'],
      limit: sql.limit,
      offset: sql.offset,
      orderByID: sql.orderByID,
      orderDirection: sql.orderDirection,
      orderByGetter: orderByColumn == null
          ? null
          : (Map<String, dynamic> e) =>
                toOrderFieldValue(e[orderByColumn], orderByType),
    ).toList();

    return sel;
  }

  List<Map<String, dynamic>> _filterReturnColumns(
    SQL sql,
    List<Map<String, dynamic>> sel,
  ) {
    var returnColumns = sql.returnColumns;

    if (returnColumns != null && returnColumns.isNotEmpty) {
      return sel.map((e) {
        return Map<String, dynamic>.fromEntries(
          e.entries.where((e) => returnColumns.contains(e.key)),
        );
      }).toList();
    }

    var returnColumnsAliases = sql.returnColumnsAliases;

    if (returnColumnsAliases != null && returnColumnsAliases.isNotEmpty) {
      return sel.map((e) {
        return Map<String, dynamic>.fromEntries(
          e.entries
              .where((e) => returnColumnsAliases.containsKey(e.key))
              .map((e) => MapEntry(returnColumnsAliases[e.key]!, e.value)),
        );
      }).toList();
    }

    var selIsolated = sel.map((e) => deepCopyMap(e)!).toList();
    return selIsolated;
  }

  @override
  FutureOr<Iterable<Map<String, dynamic>>> doDeleteSQL(
    String entityName,
    String table,
    SQL sql,
    Transaction transaction,
    DBSQLMemoryAdapterContext connection,
  ) {
    if (sql.isDummy) return <Map<String, dynamic>>[];

    var map = _getTableMap(table, false);
    if (map == null) {
      return <Map<String, dynamic>>[];
    }

    var tableScheme = getTableScheme(table, relationship: sql.relationship);

    var entityHandler = getEntityHandler(tableName: table);

    // As a select: also a to-many relationship (a table without to-one
    // references) needs its references resolved to be matched.
    final noReferences = _hasNoReferences(tableScheme);

    // A delete by ID needs neither a scan nor resolving every row (below):
    // only the deleted row. A miss falls back to the scan, as in a select.
    var byID = _entryByConditionID(map, sql);
    if (byID != null) {
      var entries = [
        noReferences
            ? byID
            : MapEntry(
                byID.key,
                _resolveEntityMap(byID.value, entityHandler, tableScheme!),
              ),
      ];

      return _deleteMatchedEntries(table, entries, map, sql, connection);
    }

    // A relationship delete (e.g. the roles a user no longer has) only needs
    // the rows of its `field == id`; the whole condition is still matched.
    Iterable<MapEntry<Object, Map<String, dynamic>>> candidates = map.entries;
    if (sql.relationship != null) {
      var byIndex = _relationshipEntriesByIndex(
        table,
        map,
        sql.condition,
        narrowAND: true,
      );
      if (byIndex != null) candidates = byIndex;
    }

    // Unlike a select (`sql.namedParameters ?? sql.parametersByPlaceholder`,
    // see `_selectEntries`), a delete matches with the
    // `parametersByPlaceholder` only (the condition's values as encoded for
    // its SQL). The difference predates this code and its reason isn't
    // recorded; it's kept, not unified, because unifying could change which
    // entries a delete matches when the caller's named parameters differ
    // from the encoded ones (a behavior change, out of a refactor's scope).
    if (noReferences) {
      var entries = candidates.where((e) {
        return sql.condition!.matchesEntityMap(
          e.value,
          positionalParameters: sql.positionalParameters,
          namedParameters: sql.parametersByPlaceholder,
          entityHandler: entityHandler,
        );
      }).toList();

      return _deleteMatchedEntries(table, entries, map, sql, connection);
    }

    var entries = candidates
        .map((e) {
          var obj = _resolveEntityMap(e.value, entityHandler, tableScheme!);

          var match = sql.condition!.matchesEntityMap(
            obj,
            positionalParameters: sql.positionalParameters,
            namedParameters: sql.parametersByPlaceholder,
            entityHandler: entityHandler,
          );

          return match ? MapEntry(e.key, obj) : null;
        })
        .nonNulls
        .toList(growable: false);

    return _deleteMatchedEntries(table, entries, map, sql, connection);
  }

  /// If [tableScheme] has no references (to-one fields referencing other
  /// tables, or relationship tables), or is unknown: its rows are matched as
  /// stored, without resolving their references ([_resolveEntityMap]). Used
  /// by [_selectEntries] and [doDeleteSQL].
  static bool _hasNoReferences(TableScheme? tableScheme) =>
      tableScheme == null ||
      (tableScheme.fieldsReferencedTablesLength == 0 &&
          tableScheme.tableRelationshipReferenceLength == 0);

  /// Deletes the matched [entries] of [table] (its [tableMap]), after
  /// checking that no other table references them (see
  /// [_checkNotReferencedEntities]). Returns the deleted rows. Used by the
  /// branches of [doDeleteSQL].
  List<Map<String, dynamic>> _deleteMatchedEntries(
    String table,
    List<MapEntry<Object, Map<String, dynamic>>> entries,
    Map<Object, Map<String, dynamic>> tableMap,
    SQL sql,
    DBSQLMemoryAdapterContext connection,
  ) {
    _checkNotReferencedEntities(entries, table, sql);
    return _removeEntries(table, entries, tableMap, connection);
  }

  void _checkNotReferencedEntities(
    List<MapEntry<Object, Map<String, dynamic>>> entries,
    String table,
    SQL sql,
  ) {
    for (var e in entries) {
      var id = e.key;

      var ref = _findAnyReference(table, id);
      if (ref != null) {
        var refTable = ref.key;
        var refId = ref.value.key;
        var refFieldName = ref.value.value.key;
        var refFieldValue = ref.value.value.value;
        throw DBSQLMemoryAdapterException(
          "delete.constraint",
          "Can't delete $table(#$id). Referenced by: $refTable.#$refId.$refFieldName => #$refFieldValue",
          operation: sql,
        );
      }
    }
  }

  List<Map<String, dynamic>> _removeEntries(
    String table,
    List<MapEntry<Object, Map<String, dynamic>>> entries,
    Map<Object, Map<String, dynamic>> tableMap,
    DBSQLMemoryAdapterContext? connection,
  ) {
    if (entries.isEmpty) return <Map<String, dynamic>>[];

    var del = entries.map((e) => e.value).toList();

    for (var e in entries) {
      _removeTableEntry(connection, table, tableMap, e.key);
    }

    var tableIndexes = _tablesIndexes[table];

    if (tableIndexes != null) {
      for (var e in entries) {
        var id = e.key;
        var values = e.value;

        for (var e2 in values.entries) {
          var field = e2.key;
          var fieldValue = e2.value;

          _indexDeleteEntry(table, id, field, fieldValue);
        }
      }
    }

    _onTablesModification();

    return del;
  }

  Map<String, dynamic> _resolveEntityMap(
    Map<String, dynamic> obj,
    EntityHandler<dynamic>? entityHandler,
    TableScheme tableScheme,
  ) {
    var obj2 = HashMap.fromEntries(
      obj.entries.map((e) {
        var key = e.key;
        var value = e.value;
        var refField = tableScheme.getFieldReferencedTable(key);
        if (refField != null) {
          value = _resolveEntityFieldReferencedTable(obj, key, refField);
        }
        return MapEntry(key, value);
      }),
    );

    var relationshipsTables = tableScheme.tableRelationshipReference.values
        .expand((e) => e)
        .where((e) => e.sourceTable == tableScheme.name)
        .toList();

    if (relationshipsTables.isNotEmpty) {
      if (entityHandler == null) {
        throw StateError(
          "Can't resolve relationship fields without an `EntityHandler` for `${tableScheme.name}`",
        );
      }

      var fieldId = entityHandler.idFieldName();
      var id = obj2[fieldId];

      var fieldsListEntity = entityHandler
          .fieldsWithTypeListEntityOrReference();

      for (var e in fieldsListEntity.entries) {
        var fieldKey = e.key;
        var fieldType = e.value.arguments0!;

        var targetObjs = _resolveEntityFieldRelationshipTable(
          tableScheme,
          relationshipsTables,
          id,
          fieldType,
          fieldKey,
        );
        if (targetObjs != null) {
          obj2[fieldKey] = targetObjs;
        }
      }
    }

    return obj2;
  }

  Object? _resolveEntityFieldReferencedTable(
    Map<String, dynamic> obj,
    String key,
    TableFieldReference refField,
  ) {
    var id = obj[key];
    if (id == null) return null;

    var fieldObj = _getByID(refField.targetTable, id);

    // Not in this adapter (e.g. an entity stored by another adapter, as a
    // `Photo` in an object storage), or a missing row: keep the ID, as a SQL
    // column does. Replacing it with `null` lost the reference: `photo ==
    // null` matched it, and `photo =~ [id]` didn't.
    if (fieldObj == null) return id;

    var tableScheme2 = getTableScheme(refField.targetTable);

    if (tableScheme2 != null && tableScheme2.hasTableReferences) {
      var entityHandler2 = getEntityHandler(tableName: tableScheme2.name);
      fieldObj = _resolveEntityMap(fieldObj, entityHandler2, tableScheme2);
    }

    return fieldObj;
  }

  List? _resolveEntityFieldRelationshipTable(
    TableScheme tableScheme,
    List<TableRelationshipReference> relationshipsTables,
    Object id,
    TypeInfo fieldType,
    String fieldKey,
  ) {
    var sourceTable = tableScheme.name;
    var targetTable = getTableForType(fieldType);

    if (targetTable == null) {
      return null;
    } else if (targetTable is Future) {
      throw StateError(
        "Async response not supported when calling `getTableForType`",
      );
    }

    //print('!!! ** _resolveEntityFieldRelationshipTable> $sourceTable -> $targetTable');

    var relationshipTable = tableScheme.getTableRelationshipReference(
      sourceTable: sourceTable,
      sourceField: fieldKey,
      targetTable: targetTable,
    );

    if (relationshipTable == null) {
      throw StateError(
        "Can't find relationship table for `$sourceTable`.`$fieldKey` -> `$targetTable`. Relationships tables: ${relationshipsTables.map((e) => e.relationshipTable).toList()}",
      );
    }

    final relTable = relationshipTable.relationshipTable;

    var relMap = _getTableMap(relTable, false, relationship: true);
    if (relMap == null) {
      return null;
    }

    final sourceRelationshipField = relationshipTable.sourceRelationshipField;
    final targetRelationshipField = relationshipTable.targetRelationshipField;

    var sourceFieldIndex = _getTableFieldIndex(
      relTable,
      sourceRelationshipField,
    );

    var relWithID = sourceFieldIndex[id];
    if (relWithID == null) {
      return [];
    }

    var targetIds = relWithID
        .map((relId) => relMap[relId]?[targetRelationshipField])
        .nonNulls
        .toList();

    if (targetIds.isEmpty) {
      return [];
    }

    var targetObjs = targetIds
        .map((tId) => _getByID(targetTable, tId) ?? tId)
        .toList();

    var tableScheme2 = getTableScheme(targetTable);

    if (tableScheme2 != null && tableScheme2.hasTableReferences) {
      var entityHandler2 = getEntityHandler(tableName: tableScheme2.name);

      targetObjs = targetObjs
          .map((e) {
            return e is! Map<String, Object?>
                ? null
                : _resolveEntityMap(e, entityHandler2, tableScheme2);
          })
          .nonNulls
          .toList();
    }

    return targetObjs;
  }

  final Map<String, TableScheme> tablesSchemes = <String, TableScheme>{};

  void addTableSchemes(Iterable<TableScheme> tablesSchemes) {
    for (var s in tablesSchemes) {
      this.tablesSchemes[s.name] = s;
    }
  }

  bool _hasTableScheme(String table) => tablesSchemes.containsKey(table);

  @override
  TableScheme? getTableScheme(
    String table, {
    TableRelationshipReference? relationship,
    Object? contextID,
  }) {
    // ignore: discarded_futures
    var ret = super.getTableScheme(table, relationship: relationship);

    if (ret is Future) {
      throw StateError("Expected sync return from `super.getTableScheme`");
    }

    return ret;
  }

  @override
  TableScheme? getTableSchemeImpl(
    String table,
    TableRelationshipReference? relationship, {
    Object? contextID,
  }) {
    //_log.info('getTableSchemeImpl> $table ; relationship: $relationship');

    var tableScheme = tablesSchemes[table];
    if (tableScheme != null) return tableScheme;

    var entityHandler = getEntityHandler(tableName: table);
    if (entityHandler == null) {
      if (relationship != null) {
        var sourceId =
            '${relationship.sourceTable}_${relationship.sourceField}';
        var targetId =
            '${relationship.targetTable}_${relationship.targetField}';

        tableScheme = TableScheme(
          table,
          relationship: true,
          idFieldName: sourceId,
          fieldsTypes: {
            sourceId: relationship.sourceFieldType,
            targetId: relationship.targetFieldType,
          },
        );

        _log.info('relationship> $tableScheme');

        return tableScheme;
      }

      throw StateError(
        "Can't resolve `TableScheme` for table `$table`. No `EntityHandler` found for table `$table`!",
      );
    }

    var idFieldName = entityHandler.idFieldName();

    var entityFieldsTypes = entityHandler.fieldsTypes();

    var fieldsTypes = entityFieldsTypes.map(
      (key, value) => MapEntry(key, value.type),
    );

    var fieldsReferencedTables = _findFieldsReferencedTables(
      table,
      entityHandler: entityHandler,
      entityFieldsTypes: entityFieldsTypes,
    );

    var relationshipTables = _findRelationshipTables(table);

    fieldsTypes.removeWhere(
      (key, value) => relationshipTables.any((r) => r.relationshipField == key),
    );

    tableScheme = TableScheme(
      table,
      relationship: relationship != null,
      idFieldName: idFieldName,
      fieldsTypes: fieldsTypes,
      fieldsReferencedTables: fieldsReferencedTables,
      relationshipTables: relationshipTables,
    );

    _log.info('$tableScheme');

    return tableScheme;
  }

  Map<String, TableFieldReference> _findFieldsReferencedTables(
    String table, {
    Type? entityType,
    EntityHandler<dynamic>? entityHandler,
    Map<String, TypeInfo>? entityFieldsTypes,
    bool onlyCollectionReferences = false,
  }) {
    entityHandler ??= getEntityHandler(
      tableName: table,
      entityType: entityType,
    );

    entityFieldsTypes ??= entityHandler!.fieldsTypes();

    var relationshipFields = Map<String, TypeInfo>.fromEntries(
      entityFieldsTypes.entries.where((e) {
        var fieldType = e.value;
        var isCollection =
            fieldType.isCollection || fieldType.isEntityReferenceListType;
        if (isCollection != onlyCollectionReferences) return false;

        var entityType = _resolveEntityType(fieldType);
        if (entityType == null || entityType.isBasicType) return false;

        var typeEntityHandler = entityHandler!.getEntityHandler(
          type: entityType.type,
        );
        return typeEntityHandler != null;
      }),
    );

    var fieldsReferencedTables = relationshipFields.map((field, fieldType) {
      var targetEntityType = _resolveEntityType(fieldType)!;
      var targetEntityHandler = getEntityHandler(
        entityType: targetEntityType.type,
      );

      String? targetName;
      String? targetIdField;
      Type? targetIdType;
      if (targetEntityHandler != null) {
        targetName = getEntityRepositoryByType(targetEntityHandler.type)?.name;
        targetIdField = targetEntityHandler.idFieldName();
        targetIdType = targetEntityHandler
            .getFieldType(null, targetIdField, resolveFiledName: false)
            ?.type;
      }

      targetName ??= targetEntityType.type.toString().toLowerCase();
      targetIdField ??= 'id';
      targetIdType ??= int;

      var tableRef = TableFieldReference(
        table,
        field,
        targetIdType,
        targetName,
        targetIdField,
        targetIdType,
      );
      return MapEntry(field, tableRef);
    });
    return fieldsReferencedTables;
  }

  TypeInfo? _resolveEntityType(TypeInfo fieldType) {
    if (fieldType.isPrimitiveType) {
      return null;
    }

    var entityType =
        fieldType.isListEntityOrReference || fieldType.isEntityReferenceType
        ? fieldType.arguments0
        : fieldType;

    if (entityType == null ||
        !EntityHandler.isValidEntityType(entityType.type)) {
      return null;
    }

    return entityType;
  }

  Map<EntityRepository<Object>, Map<String, TableFieldReference>>
  _allTablesReferences() {
    var allRepositories = this.allRepositories();

    var entries = allRepositories.values
        .map((r) {
          var referencedTables = _findFieldsReferencedTables(
            r.name,
            entityType: r.type,
            entityHandler: r.entityHandler,
            onlyCollectionReferences: true,
          );
          return MapEntry(r, referencedTables);
        })
        .where((e) => e.value.isNotEmpty);

    var allTablesReferences = Map.fromEntries(entries);
    return allTablesReferences;
  }

  List<TableRelationshipReference> _findRelationshipTables(String table) {
    var allTablesReferences = _allTablesReferences();

    for (var refs in allTablesReferences.values) {
      refs.removeWhere((field, refTable) => refTable.sourceTable != table);
    }

    allTablesReferences.removeWhere((repo, refs) => refs.isEmpty);

    var relationships = allTablesReferences.entries.expand((e) {
      var repo = e.key;
      var refs = e.value;

      return refs.values.map((ref) {
        var sourceTable = ref.sourceTable;
        var sourceField = ref.sourceField;

        var targetTable = ref.targetTable;
        var targetField = ref.targetField;

        var sourceEntityHandler = repo.entityHandler;
        var sourceFieldId = sourceEntityHandler.idFieldName();
        var sourceFieldIdType =
            sourceEntityHandler
                .getFieldType(null, sourceFieldId, resolveFiledName: false)
                ?.type ??
            int;

        var relTable = SQLGenerator.relationshipTableName(
          sourceTable,
          sourceField,
        );
        var relSourceField = '${sourceTable}__$sourceFieldId';
        var relTargetField = '${targetTable}__$targetField';

        return TableRelationshipReference(
          relTable,
          sourceTable,
          sourceFieldId,
          sourceFieldIdType,
          relSourceField,
          targetTable,
          ref.targetField,
          ref.targetFieldType,
          relTargetField,
          relationshipField: sourceField,
        );
      });
    }).toList();

    return relationships;
  }

  @override
  FutureOr<Map<String, Type>?> getTableFieldsTypesImpl(String table) {
    return tablesSchemes[table]?.fieldsTypes;
  }

  @override
  FutureOr<bool> isConnectionValid(connection, {bool checkUsage = true}) =>
      true;

  final Map<DBSQLMemoryAdapterContext, DateTime> _openTransactionsContexts =
      <DBSQLMemoryAdapterContext, DateTime>{};

  @override
  DBSQLMemoryAdapterContext openTransaction(Transaction transaction) {
    var conn = catchFromPool();
    // A pooled context may carry a previous use's writes: this transaction's
    // rollback reverts only its own.
    conn._tablesWrites.clear();

    _openTransactionsContexts[conn] = DateTime.now();

    transaction.transactionFuture
    // ignore: discarded_futures
    .then(
      // ignore: discarded_futures
      (res) => resolveTransactionResult(res, transaction, conn),
      onError: (e, s) {
        cancelTransaction(transaction, conn, e, s);
        throw e;
      },
    );

    return conn;
  }

  @override
  FutureOr<dynamic> resolveTransactionResult(
    result,
    Transaction transaction,
    DBSQLMemoryAdapterContext? connection,
  ) {
    // `super.resolveTransactionResult` is `async` (always a `Future`): the
    // check is on the `result` itself. An aborted transaction is cancelled
    // by `super` (rolled back, and its context disposed): it's not also
    // consolidated, nor its context disposed again. A committed one is
    // consolidated synchronously, as soon as its `transactionFuture`
    // completes.
    if (connection != null && result is! TransactionAbortedError) {
      _consolidateTransactionContext(connection);
      // Not back into the pool: a context's [tablesVersions] are from when
      // it was created, and a reused one would consolidate its next
      // transaction's tables to those (older) versions, keeping more history.
      // ignore: discarded_futures
      disposePoolElement(connection);
    }

    return super.resolveTransactionResult(result, transaction, connection);
  }

  @override
  bool get cancelTransactionResultWithError => true;

  @override
  bool get throwTransactionResultWithError => false;

  @override
  bool cancelTransaction(
    Transaction transaction,
    DBSQLMemoryAdapterContext? connection,
    Object? error,
    StackTrace? stackTrace,
  ) {
    if (connection == null) return true;
    _openTransactionsContexts.remove(connection);

    // Only this transaction's writes are reverted: rolling the tables back to
    // their versions when it began would also revert the transactions that
    // committed meanwhile (concurrent ones).
    _revertConnectionWrites(connection);

    // ignore: discarded_futures
    disposePoolElement(connection);
    return true;
  }

  @override
  bool get callCloseTransactionRequired => true;

  /// Nothing here: the closer runs before the commit is final (it can still
  /// fail, e.g. an operation added late), and the transaction is then
  /// canceled. So it's consolidated only once committed, by
  /// [resolveTransactionResult]: consolidating here, its writes would no
  /// longer be reverted by that cancel ([cancelTransaction]).
  @override
  FutureOr<void> closeTransaction(
    Transaction transaction,
    DBSQLMemoryAdapterContext? connection,
  ) {}

  final ListQueue<DBSQLMemoryAdapterContext> _consolidateContextQueue =
      ListQueue<DBSQLMemoryAdapterContext>();

  bool? _consolidateTransactionContext(DBSQLMemoryAdapterContext context) {
    var open = _openTransactionsContexts.remove(context);
    if (open == null) return null;

    // Committed: its writes are no longer to revert.
    context._tablesWrites.clear();

    if (_openTransactionsContexts.isNotEmpty) {
      _consolidateContextQueue.add(context);
      return false;
    }

    if (_consolidateContextQueue.isEmpty) {
      _consolidateTables(context.tablesVersions, context.tablesIndexesVersions);
    } else {
      var list = [..._consolidateContextQueue, context];
      list.sort();

      // Consolidated now: not again with the next one (the queue used to
      // keep growing, every consolidation going over all of them again).
      _consolidateContextQueue.clear();

      for (var c in list) {
        _consolidateTables(c.tablesVersions, c.tablesIndexesVersions);
      }
    }

    return true;
  }

  void _consolidateTables(
    Map<String, int> tablesVersions,
    Map<String, Map<String, int>> tablesIndexesVersions,
  ) {
    for (var e in tablesVersions.entries) {
      var table = e.key;
      var version = e.value;
      _consolidateTable(table, version);
    }

    for (var e in tablesIndexesVersions.entries) {
      var table = e.key;
      var indexesVersions = e.value;
      _consolidateTableIndexes(table, indexesVersions);
    }
  }

  void _consolidateTable(String table, int targetVersion) {
    var tableMap = _tables[table];
    tableMap?.consolidate(targetVersion);

    _onTablesModification();
  }

  void _consolidateTableIndexes(
    String table,
    Map<String, int> indexesTargetVersion,
  ) {
    var tableIndexes = _tablesIndexes[table];

    for (var e in indexesTargetVersion.entries) {
      var field = e.key;
      var targetVersion = e.value;
      var index = tableIndexes?[field];
      index?.consolidate(targetVersion);
    }

    _onTablesModification();
  }

  void _rebuildTableIndexes(String table) {
    var tableIndexes = _tablesIndexes[table];
    if (tableIndexes == null || tableIndexes.isEmpty) return;

    for (var fieldIndex in tableIndexes.values) {
      fieldIndex.clear();
    }

    var tableMap = _tables[table];
    if (tableMap != null) {
      for (var e in tableMap.entries) {
        var id = e.key;
        for (var f in e.value.entries) {
          var value = f.value;
          if (value != null) {
            _indexAddEntry(table, id, f.key, value);
          }
        }
      }
    }

    _onTablesModification();
  }

  @override
  String toString() {
    var tablesSizes = _tables.map((key, value) => MapEntry(key, value.length));
    var tablesStr = tablesSizes.isNotEmpty ? ', tables: $tablesSizes' : '';
    var closedStr = isClosed ? ', closed' : '';
    return 'DBSQLMemoryAdapter#$instanceID{id: $instanceID$tablesStr$closedStr}';
  }
}

@Deprecated("Renamed to 'DBSQLMemoryAdapterException'")
typedef DBMemorySQLAdapterException = DBSQLMemoryAdapterException;

/// Error thrown by [DBSQLMemoryAdapter] operations.
class DBSQLMemoryAdapterException extends DBSQLAdapterException {
  @override
  String get runtimeTypeNameSafe => 'DBSQLMemoryAdapterException';

  DBSQLMemoryAdapterException(
    super.type,
    super.message, {
    super.parentError,
    super.parentStackTrace,
    super.operation,
    super.previousError,
  });
}
