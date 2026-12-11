import 'dart:collection';

import 'package:async_extension/async_extension.dart';
import 'package:logging/logging.dart' as logging;
import 'package:map_history/map_history.dart';
import 'package:reflection_factory/reflection_factory.dart';
import 'package:statistics/statistics.dart';

import 'bones_api_condition.dart';
import 'bones_api_entity.dart';
import 'bones_api_entity_db.dart';
import 'bones_api_entity_db_object.dart';
import 'bones_api_extension.dart';
import 'bones_api_logging.dart';
import 'bones_api_types.dart';

final _log = logging.Logger('DBObjectMemoryAdapter')..registerAsDbLogger();

class DBObjectMemoryAdapterContext
    implements Comparable<DBObjectMemoryAdapterContext> {
  final int id;

  final Map<String, int> tablesVersions;

  DBObjectMemoryAdapterContext(this.id, this.tablesVersions);

  /// This context's writes, by table: the [MapHistory] versions they created
  /// and the IDs they changed.
  ///
  /// A canceled transaction reverts only these versions
  /// ([MapHistory.revertVersions]): rolling the tables back to their
  /// versions when it began ([tablesVersions]) would also revert what other
  /// transactions committed meanwhile. Filled by
  /// [DBObjectMemoryAdapter._putTableEntry] and
  /// [DBObjectMemoryAdapter._removeTableEntry]. A context is used by one
  /// transaction only ([DBObjectMemoryAdapter.createConnection]).
  final Map<String, ({Set<int> versions, Set<Object> ids})> _tablesWrites = {};

  bool _closed = false;

  bool get isClosed => _closed;

  void close() {
    _closed = true;
  }

  @override
  int compareTo(DBObjectMemoryAdapterContext other) => id.compareTo(other.id);
}

@Deprecated("Renamed to 'DBObjectMemoryAdapter'")
typedef DBMemoryObjectAdapter = DBObjectMemoryAdapter;

/// A [DBObjectAdapter] that stores objects in memory.
///
/// Simulates an Object Database adapter. Useful for tests.
///
/// Doesn't enforce unique fields, as the other [DBObjectAdapter]s (see
/// [DBObjectAdapter]: "Unique fields are not enforced").
class DBObjectMemoryAdapter
    extends DBObjectAdapter<DBObjectMemoryAdapterContext> {
  static bool _boot = false;

  static void boot() {
    if (_boot) return;
    _boot = true;

    DBObjectAdapter.boot();

    DBObjectAdapter.registerAdapter(
      ['object.memory', 'obj.memory'],
      DBObjectMemoryAdapter,
      _instantiate,
    );
  }

  static FutureOr<DBObjectMemoryAdapter?> _instantiate(
    Map<String, dynamic> config, {
    int? minConnections,
    int? maxConnections,
    EntityRepositoryProvider? parentRepositoryProvider,
    String? workingPath,
  }) {
    try {
      return DBObjectMemoryAdapter.fromConfig(
        config,
        parentRepositoryProvider: parentRepositoryProvider,
        workingPath: workingPath,
      );
    } catch (e, s) {
      _log.severe("Error instantiating from config", e, s);
      return null;
    }
  }

  DBObjectMemoryAdapter({
    super.generateTables,
    super.populateTables,
    super.populateSource,
    super.populateSourceVariables,
    super.parentRepositoryProvider,
    super.workingPath,
    super.log,
  }) : super(
         'object.memory',
         1,
         3,
         const DBAdapterCapability(
           dialect: DBDialect('object'),
           transactions: true,
           transactionAbort: true,
           constraintSupport: false,
           multiIsolateSupport: false,
           connectivity: DBAdapterCapabilityConnectivity.none,
         ),
       ) {
    boot();

    parentRepositoryProvider?.notifyKnownEntityRepositoryProvider(this);
  }

  static FutureOr<DBObjectMemoryAdapter> fromConfig(
    Map<String, dynamic>? config, {
    EntityRepositoryProvider? parentRepositoryProvider,
    String? workingPath,
  }) {
    boot();

    var populate = config?['populate'];

    var generateTables = false;
    Object? populateTables;
    Object? populateSource;
    Object? populateSourceVariables;

    if (populate is Map) {
      generateTables =
          populate.getAsBool('generateTables', ignoreCase: true) ??
          populate.getAsBool('generate-tables', ignoreCase: true) ??
          populate.getAsBool('generate_tables', ignoreCase: true) ??
          false;

      populateTables = populate['tables'];
      populateSource = populate['source'];
      populateSourceVariables = populate['variables'];
    }

    var adapter = DBObjectMemoryAdapter(
      parentRepositoryProvider: parentRepositoryProvider,
      generateTables: generateTables,
      populateTables: populateTables,
      populateSource: populateSource,
      populateSourceVariables: populateSourceVariables,
      workingPath: workingPath,
    );

    return adapter;
  }

  @override
  bool close() {
    if (!super.close()) return false;

    _tables.clear();
    return true;
  }

  @override
  String getConnectionURL(DBObjectMemoryAdapterContext connection) =>
      'object.memory://${connection.id}';

  int _connectionCount = 0;

  /// The shared [DBObjectAdapter.openTransaction], typed as this adapter's
  /// context: it opens synchronously ([createConnection] is synchronous), as
  /// this adapter's own `openTransaction` was declared before the shared
  /// implementation (a caller may rely on the concrete type).
  @override
  DBObjectMemoryAdapterContext openTransaction(Transaction transaction) =>
      super.openTransaction(transaction) as DBObjectMemoryAdapterContext;

  @override
  DBObjectMemoryAdapterContext createConnection() {
    var id = ++_connectionCount;
    var tablesVersions = this.tablesVersions;

    return DBObjectMemoryAdapterContext(id, tablesVersions);
  }

  @override
  bool closeConnection(DBObjectMemoryAdapterContext connection) {
    try {
      connection.close();
    } catch (_) {}
    return true;
  }

  final Map<String, MapHistory<Object, Map<String, dynamic>>> _tables =
      <String, MapHistory<Object, Map<String, dynamic>>>{};

  Map<String, int> get tablesVersions =>
      _tables.map((key, value) => MapEntry(key, value.version));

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
      return map;
    } else {
      return null;
    }
  }

  bool _tableExists(String table) =>
      _hasTableScheme(table) || getEntityHandler(tableName: table) != null;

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

  bool _hasTableScheme(String table) => tablesSchemes.containsKey(table);

  @override
  logging.Logger get adapterLogger => _log;

  @override
  DBObjectMemoryAdapterException createAdapterException(
    String type,
    String message, {
    Object? parentError,
    StackTrace? parentStackTrace,
    Object? operation,
    Object? previousError,
  }) => DBObjectMemoryAdapterException(
    type,
    message,
    parentError: parentError,
    parentStackTrace: parentStackTrace,
    operation: operation,
    previousError: previousError,
  );

  /// The objects are kept in memory (not encoded as JSON): a bytes field is
  /// stored as it is.
  @override
  bool get encodeBytesAsDataURL => false;

  /// A canceled transaction reverts only its own writes of the tables (see
  /// [_revertContextWrites]).
  @override
  void onTransactionContextCanceled(DBObjectMemoryAdapterContext context) {
    _revertContextWrites(context);
  }

  /// Stores [entry] as [id] of [table] (its [map]), recording the write for
  /// [context] (see [_recordTableWrite]). Every insert and update of a
  /// table entry goes through here: the entries are replaced, never changed
  /// in place, so each write is a [MapHistory] version a cancel can revert.
  void _putTableEntry(
    DBObjectMemoryAdapterContext? context,
    String table,
    Map<Object, Map<String, dynamic>> map,
    Object id,
    Map<String, dynamic> entry,
  ) {
    var versionBefore = _mapVersion(map);
    map[id] = entry;
    _recordTableWrite(context, table, map, id, versionBefore);
  }

  /// Removes [id] from [table] (its [map]), recording the write for
  /// [context] (see [_recordTableWrite]), and returns the removed entry.
  /// Every delete of a table entry goes through here.
  Map<String, dynamic>? _removeTableEntry(
    DBObjectMemoryAdapterContext? context,
    String table,
    Map<Object, Map<String, dynamic>> map,
    Object id,
  ) {
    var versionBefore = _mapVersion(map);
    var removed = map.remove(id);
    _recordTableWrite(context, table, map, id, versionBefore);
    return removed;
  }

  /// The [MapHistory.version] of a table [map] (`null` if not a
  /// [MapHistory]: not a table of [_tables]).
  static int? _mapVersion(Map<Object, Map<String, dynamic>> map) =>
      map is MapHistory<Object, Map<String, dynamic>> ? map.version : null;

  /// Records for [context] ([DBObjectMemoryAdapterContext._tablesWrites])
  /// the versions a write of [id] created in [table]'s [map]: the ones after
  /// [versionBefore]. Used by [_putTableEntry] and [_removeTableEntry].
  ///
  /// None when the version didn't change (a remove of an absent [id]):
  /// reading the current version then would record another write's
  /// version, maybe another transaction's, and a cancel would revert it.
  void _recordTableWrite(
    DBObjectMemoryAdapterContext? context,
    String table,
    Map<Object, Map<String, dynamic>> map,
    Object id,
    int? versionBefore,
  ) {
    if (context == null || versionBefore == null) return;
    var versionAfter = _mapVersion(map)!;
    if (versionAfter == versionBefore) return;

    var writes = context._tablesWrites[table] ??= (
      versions: <int>{},
      ids: <Object>{},
    );
    for (var v = versionBefore + 1; v <= versionAfter; ++v) {
      writes.versions.add(v);
    }
    writes.ids.add(id);
  }

  /// Reverts [context]'s writes ([DBObjectMemoryAdapterContext._tablesWrites])
  /// with [MapHistory.revertVersions]: only its versions, so what other
  /// transactions wrote meanwhile stays, even to the same entries.
  void _revertContextWrites(DBObjectMemoryAdapterContext context) {
    var tablesWrites = context._tablesWrites;
    for (var e in tablesWrites.entries) {
      var writes = e.value;
      _tables[e.key]?.revertVersions(writes.versions, keys: writes.ids);
    }
    tablesWrites.clear();
  }

  /// The closed transactions' contexts waiting for the other open
  /// transactions to close, to consolidate their tables' changes together
  /// (in context order). See [onTransactionContextClosed].
  final ListQueue<DBObjectMemoryAdapterContext> _consolidateContextQueue =
      ListQueue<DBObjectMemoryAdapterContext>();

  /// Consolidates the tables' changes of the closed [context]: only when no
  /// other transaction is open (a consolidation would also make the open
  /// ones' changes permanent); otherwise [context] waits in
  /// [_consolidateContextQueue].
  @override
  void onTransactionContextClosed(
    DBObjectMemoryAdapterContext context, {
    required bool otherTransactionsOpen,
  }) {
    // Committed: its writes are no longer to revert (and a queued context
    // doesn't keep them alive).
    context._tablesWrites.clear();

    if (otherTransactionsOpen) {
      _consolidateContextQueue.add(context);
      return;
    }

    if (_consolidateContextQueue.isEmpty) {
      _consolidateTables(context.tablesVersions);
    } else {
      var list = [..._consolidateContextQueue, context];
      list.sort();

      // Consolidated now: not again with the next one (the queue used to
      // keep growing, every consolidation going over all of them again).
      _consolidateContextQueue.clear();

      for (var c in list) {
        _consolidateTables(c.tablesVersions);
      }
    }
  }

  void _consolidateTables(Map<String, int> tablesVersions) {
    for (var e in tablesVersions.entries) {
      var table = e.key;
      var version = e.value;
      _consolidateTable(table, version);
    }
  }

  void _consolidateTable(String table, int targetVersion) {
    var tableMap = _tables[table];
    tableMap?.consolidate(targetVersion);
  }

  @override
  String toString() {
    var tablesSizes = _tables.map((key, value) => MapEntry(key, value.length));
    var tablesStr = tablesSizes.isNotEmpty ? 'tables: $tablesSizes' : '';
    var closedStr = isClosed ? ', closed' : '';
    return 'DBObjectMemoryAdapter#$instanceID{$tablesStr$closedStr}+$capability';
  }

  @override
  FutureOr<int> doCount(
    TransactionOperation op,
    String entityName,
    String table, {
    EntityMatcher? matcher,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    PreFinishDBOperation<int, int>? preFinish,
  }) {
    return executeOperation(
      op,
      (conn) => _doCountImpl(op, table, matcher, parameters ?? namedParameters),
      preFinish,
    );
  }

  int _doCountImpl(
    TransactionOperation op,
    String table,
    EntityMatcher? matcher,
    Object? parameters,
  ) {
    var map = _getTableMap(table, false);
    if (map == null) return 0;

    if (matcher != null) {
      if (matcher is ConditionID) {
        var id = matcher.resolveIDValue(parameters: parameters);
        return map.containsKey(id) ? 1 : 0;
      }

      throw UnsupportedError("Relationship count not supported for: $matcher");
    }

    return map.length;
  }

  @override
  FutureOr<List<I>> doExistIDs<I extends Object>(
    TransactionOperation op,
    String entityName,
    String table,
    List<I> ids,
  ) {
    return executeOperation<List<I>, List<I>>(
      op,
      (conn) => _doExistIDsImpl(op, table, ids),
      null,
    );
  }

  List<I> _doExistIDsImpl<I extends Object>(
    TransactionOperation op,
    String table,
    List<I> ids,
  ) {
    var map = _getTableMap(table, false);
    if (map == null) return [];

    var oIDs = map.keys.whereIn(ids).whereType<I>().toList();

    return oIDs;
  }

  @override
  FutureOr<R?> doSelectByID<R>(
    TransactionOperation op,
    String entityName,
    String table,
    Object id, {
    PreFinishDBOperation<Map<String, dynamic>?, R?>? preFinish,
  }) => executeOperation<Map<String, dynamic>?, R?>(
    op,
    (conn) => _doSelectByIDImpl<R>(table, id, entityName),
    preFinish,
  );

  FutureOr<Map<String, dynamic>?> _doSelectByIDImpl<R>(
    String table,
    Object id,
    String entityName,
  ) {
    var map = _getTableMap(table, false);
    if (map == null) return null;

    var entry = map[id];

    if (entry == null) {
      return null;
    }

    return entry;
  }

  @override
  FutureOr<List<R>> doSelectByIDs<R>(
    TransactionOperation op,
    String entityName,
    String table,
    List<Object> ids, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    PreFinishDBOperation<List<Map<String, dynamic>>, List<R>>? preFinish,
  }) => executeOperation<List<Map<String, dynamic>>, List<R>>(
    op,
    (conn) => _doSelectByIDsImpl<R>(
      table,
      ids,
      entityName,
      limit: limit,
      offset: offset,
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    ),
    preFinish,
  );

  FutureOr<List<Map<String, dynamic>>> _doSelectByIDsImpl<R>(
    String table,
    List<Object> ids,
    String entityName, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    var map = _getTableMap(table, false);
    if (map == null) return [];

    var entries = ids
        .map((id) {
          var entry = map[id];

          if (entry == null) {
            return null;
          }

          return entry;
        })
        .nonNulls
        .toList();

    return applyTableOrderAndPagination(
      table,
      entries,
      limit: limit,
      offset: offset,
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );
  }

  @override
  FutureOr<List<R>> doSelectAll<R>(
    TransactionOperation op,
    String entityName,
    String table, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, List<R>>? preFinish,
  }) => executeOperation<Iterable<Map<String, dynamic>>, List<R>>(
    op,
    (conn) => _doSelectAllImpl<R>(
      table,
      entityName,
      limit: limit,
      offset: offset,
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    ),
    preFinish,
  );

  FutureOr<List<Map<String, dynamic>>> _doSelectAllImpl<R>(
    String table,
    String entityName, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    var map = _getTableMap(table, false);
    if (map == null) return [];

    return applyTableOrderAndPagination(
      table,
      map.values,
      limit: limit,
      offset: offset,
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );
  }

  @override
  FutureOr<R> doDelete<R>(
    TransactionOperation op,
    String entityName,
    String table,
    EntityMatcher matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    PreFinishDBOperation<Iterable<Map<String, dynamic>>, R>? preFinish,
  }) => executeOperation<Iterable<Map<String, dynamic>>, R>(
    op,
    (conn) => _doDeleteImpl<R>(
      op,
      conn,
      table,
      matcher,
      parameters ?? namedParameters,
    ),
    preFinish,
  );

  FutureOr<Iterable<Map<String, dynamic>>> _doDeleteImpl<R>(
    TransactionOperation op,
    DBObjectMemoryAdapterContext? conn,
    String table,
    EntityMatcher<dynamic> matcher,
    Object? parameters,
  ) {
    var map = _getTableMap(table, false);
    if (map == null) return [];

    if (matcher is ConditionID) {
      var id = matcher.resolveIDValue(parameters: parameters);
      if (id == null) return [];
      var entry = _removeTableEntry(conn, table, map, id);
      return entry != null ? [entry] : [];
    }

    throw UnsupportedError("Relationship delete not supported for: $matcher");
  }

  @override
  FutureOr<dynamic> doInsert<O>(
    TransactionOperation op,
    String entityName,
    String table,
    O o,
    Map<String, dynamic> fields, {
    String? idFieldName,
    PreFinishDBOperation? preFinish,
  }) => executeOperation<dynamic, dynamic>(
    op,
    (conn) => _doInsertImpl<O>(op, conn, table, fields, entityName),
    preFinish,
  );

  Object _doInsertImpl<O>(
    TransactionOperation op,
    DBObjectMemoryAdapterContext? conn,
    String table,
    Map<String, dynamic> fields,
    String entityName,
  ) {
    var map = _getTableMap(table, true)!;

    var entry = normalizeEntityJSON(
      fields,
      entityName: entityName,
      table: table,
    );

    var idField = getTableIDFieldName(table);
    var id = entry[idField];

    _logTransactionOperation('doInsert', op, 'INSERT INTO $table OBJECT `$id`');

    if (id == null) {
      throw StateError("Can't determine object ID to store it: $fields");
    }

    _putTableEntry(conn, table, map, id, entry);

    return id;
  }

  void _logTransactionOperation(
    String method,
    TransactionOperation op,
    Object query,
  ) {
    if (log) {
      _log.info('[transaction:${op.transactionId}] $method> $query');
    }
  }

  @override
  FutureOr<dynamic> doUpdate<O>(
    TransactionOperation op,
    String entityName,
    String table,
    O o,
    Object id,
    Map<String, dynamic> fields, {
    String? idFieldName,
    PreFinishDBOperation? preFinish,
    bool allowAutoInsert = false,
  }) => executeOperation<dynamic, dynamic>(
    op,
    (conn) => _doUpdateImpl(op, conn, table, fields, entityName, id),
    preFinish,
  );

  Object _doUpdateImpl(
    TransactionOperation op,
    DBObjectMemoryAdapterContext? conn,
    String table,
    Map<String, dynamic> fields,
    String entityName,
    Object id,
  ) {
    _logTransactionOperation('doUpdate', op, 'UPDATE INTO $table OBJECT `$id`');

    var map = _getTableMap(table, true)!;

    var changes = normalizeEntityJSON(
      fields,
      entityName: entityName,
      table: table,
    );

    // A partial update (only the changed `fields`): merged into the stored
    // entry (if any: an auto-insert).
    var entry = <String, dynamic>{...?map[id], ...changes};

    var idField = getTableIDFieldName(table);
    entry[idField] = id;

    _putTableEntry(conn, table, map, id, entry);

    return id;
  }
}

@Deprecated("Renamed to 'DBObjectMemoryAdapterException'")
typedef DBMemoryObjectAdapterException = DBObjectMemoryAdapterException;

/// Error thrown by [DBObjectMemoryAdapter] operations.
class DBObjectMemoryAdapterException extends DBObjectAdapterException {
  @override
  String get runtimeTypeNameSafe => 'DBObjectMemoryAdapterException';

  DBObjectMemoryAdapterException(
    super.type,
    super.message, {
    super.parentError,
    super.parentStackTrace,
    super.operation,
    super.previousError,
  });
}
