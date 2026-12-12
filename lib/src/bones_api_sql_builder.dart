import 'package:ascii_art_tree/ascii_art_tree.dart';
import 'package:async_extension/async_extension.dart';
import 'package:collection/collection.dart';
import 'package:graph_explorer/graph_explorer.dart';
import 'package:logging/logging.dart' as logging;
import 'package:reflection_factory/reflection_factory.dart';
import 'package:statistics/statistics.dart';

import 'bones_api_base.dart';
import 'bones_api_condition_sql.dart';
import 'bones_api_entity.dart';
import 'bones_api_entity_annotation.dart';
import 'bones_api_entity_cipher.dart';
import 'bones_api_entity_db.dart';
import 'bones_api_extension.dart';
import 'bones_api_types.dart';
import 'bones_api_utils.dart';

final _log = logging.Logger('SQLBuilder');

/// A column information of a [SQLEntry].
class SQLColumn implements Comparable<SQLColumn> {
  /// The column table.
  final String table;

  /// The column name.
  final String name;

  /// The referenced table if this column is a `FOREIGN KEY`.
  final String? referenceTable;

  /// The referenced table column if this column is a `FOREIGN KEY`.
  final String? referenceColumn;

  SQLColumn(this.table, this.name, {this.referenceTable, this.referenceColumn});

  @override
  int compareTo(SQLColumn other) {
    var cmp = table.compareTo(other.table);
    if (cmp == 0) {
      cmp = name.compareTo(other.name);
    }
    return cmp;
  }
}

/// A generic entry in a [SQLBuilder].
class SQLEntry {
  /// The type of entry.
  final String type;

  /// The SQL.
  final String sql;

  /// The entry comment.
  final String? comment;

  /// The tables of this entry.
  final List<String>? tables;

  /// The referenced tables of this entry.
  final List<String>? referenceTables;

  /// The columns or referenced columns in this entry.
  final List<SQLColumn>? columns;

  SQLEntry(
    this.type,
    this.sql, {
    String? comment,
    List<String>? tables,
    List<String>? referenceTables,
    this.columns,
  }) : comment = comment != null && comment.isNotEmpty ? comment : null,
       tables =
           tables ?? columns?.map((e) => e.table).nonNulls.toSet().toList(),
       referenceTables =
           referenceTables ??
           columns?.map((e) => e.referenceTable).nonNulls.toSet().toList();

  @override
  String toString() => comment == null ? sql : '$sql  -- $comment';
}

/// How a [SQLDialect] writes an `ORDER BY` of a nullable column so that
/// `NULL` is the largest value (see [SQLDialect.orderByFieldSQL]): the
/// engines disagree by default (PostgreSQL: `NULL` largest; MySQL and
/// SQLite: smallest).
enum SQLNullsOrdering {
  /// The engine already orders `NULL` as the largest value (PostgreSQL):
  /// nothing added, so an index can serve the order.
  native,

  /// `NULLS LAST` / `NULLS FIRST` after the direction (SQLite 3.30+).
  nullsKeyword,

  /// `col IS NULL <dir>, col <dir>`: valid on any engine (MySQL has no
  /// `NULLS LAST`). The default.
  isNullExpression,
}

class SQLDialect extends DBDialect {
  /// The type of "quote" to use to reference elements (tables and columns).
  final String elementQuote;

  /// If `true` indicates that this adapter's SQL uses the `OUTPUT` syntax for inserts/deletes.
  final bool acceptsOutputSyntax;

  /// If `true` indicates that this adapter's SQL uses the `RETURNING` syntax for inserts/deletes.
  final bool acceptsReturningSyntax;

  /// If `true` indicates that this adapter's SQL needs a temporary table to return rows for inserts/deletes.
  final bool acceptsTemporaryTableForReturning;

  /// If `true` a `RETURNING` clause can select all the columns of a table
  /// qualified by its alias (`RETURNING "alias".*`).
  ///
  /// SQLite only accepts the unqualified wildcard (`RETURNING *`), rejecting
  /// the qualified form with *"RETURNING may not use TABLE.\* wildcards"*.
  /// Only meaningful when [acceptsReturningSyntax] is `true`.
  final bool returningAcceptsTableWildcard;

  /// If `true` indicates that this adapter's SQL can use the `DEFAULT VALUES` directive for inserts.
  final bool acceptsInsertDefaultValues;

  /// If `true` indicates that this adapter's SQL uses the `IGNORE` syntax for inserts.
  final bool acceptsInsertIgnore;

  /// If `true` indicates that this adapter's SQL uses the `ON CONFLICT` syntax for inserts.
  final bool acceptsInsertOnConflict;

  /// If `true` indicates that the `VARCHAR` can be defined without a maximum size.
  final bool acceptsVarcharWithoutMaximumSize;

  /// If `true`, foreign keys implicitly create an index on the referencing columns.
  final bool foreignKeyCreatesImplicitIndex;

  /// Whether the SQL dialect supports `IF NOT EXISTS` on `CREATE INDEX`.
  final bool createIndexIfNotExists;

  /// Whether a constraint can be added to an existing table
  /// (`ALTER TABLE ... ADD CONSTRAINT`): not in SQLite.
  final bool alterTableAddConstraint;

  /// Whether the SQL dialect supports `IF NOT EXISTS` on
  /// `ALTER TABLE ... ADD COLUMN`: not in SQLite.
  final bool alterTableAddColumnIfNotExists;

  /// Whether an index is dropped by its table (`DROP INDEX name ON table`,
  /// without `IF EXISTS`): MySQL. Otherwise `DROP INDEX IF EXISTS name`.
  final bool dropIndexOnTable;

  /// If `true` this dialect can't parse an `OFFSET` clause that is not preceded
  /// by a `LIMIT` clause (MySQL). See [offsetMaxLimitValue].
  final bool offsetRequiresLimit;

  /// The maximum row count accepted by a `LIMIT` clause of this dialect,
  /// used as the `LIMIT` value when only an `offset` was requested and
  /// [offsetRequiresLimit] is `true`.
  ///
  /// Declared as a [String] and not an [int] because MySQL's documented value
  /// (`18446744073709551615`, 2^64-1) is out of range of a Dart [int].
  final String offsetMaxLimitValue;

  /// The maximum length (in bytes) of an identifier (e.g. an index name):
  /// 63 in PostgreSQL (longer ones are truncated), 64 in MySQL (rejected).
  /// `null`: no limit.
  final int? maxIdentifierLength;

  /// A suffix typing the placeholder of an integer parameter, e.g. `:int8`
  /// in PostgreSQL (`@id:int8`): an untyped parameter takes the column's type
  /// (`integer`), and then a larger value fails ("out of range") instead of
  /// matching nothing. `null`: none.
  final String? intParameterTypeSuffix;

  /// The maximum number of IDs of an ID condition written as parameters
  /// (placeholders), so the statement text is the same for any ID and can be
  /// reused (prepared statements). An `IN` list is padded
  /// (`ConditionSQLEncoder.idsListPaddedLength`), and one padded beyond this
  /// is written as values: a parameter is only faster when its statement is
  /// reused, which a long list's (padded) length seldom is, and the
  /// parameters of a statement are limited (SQLite: 32766; PostgreSQL:
  /// 65535). `0` (MySQL): always written as values, since `mysql1` runs a
  /// statement with parameters as prepare + execute (2 round trips, not
  /// reused) and one without as 1.
  final int maxIDsAsParameters;

  /// How a regular expression condition (`field =~ /.../`) is written. See
  /// [SQLRegExpSyntax].
  final SQLRegExpSyntax regExpSyntax;

  /// If `true`, a subquery of the main table (in a negated condition,
  /// `!(...)`) is wrapped in a derived table: MySQL can't select from the
  /// table being deleted/updated in a subquery (error 1093).
  final bool subqueryAsDerivedTable;

  /// How an `ORDER BY` of a nullable column is written so that `NULL` is
  /// the largest value (last ascending, first descending), the order of
  /// every adapter (see [orderByFieldSQL]). See [SQLNullsOrdering].
  final SQLNullsOrdering nullsOrdering;

  const SQLDialect(
    super.name, {
    this.elementQuote = '',
    this.acceptsOutputSyntax = false,
    this.acceptsReturningSyntax = false,
    this.acceptsTemporaryTableForReturning = false,
    this.returningAcceptsTableWildcard = true,
    this.acceptsInsertDefaultValues = false,
    this.acceptsInsertIgnore = false,
    this.acceptsInsertOnConflict = false,
    this.acceptsVarcharWithoutMaximumSize = false,
    this.foreignKeyCreatesImplicitIndex = true,
    this.createIndexIfNotExists = true,
    this.alterTableAddConstraint = true,
    this.alterTableAddColumnIfNotExists = true,
    this.dropIndexOnTable = false,
    this.offsetRequiresLimit = false,
    this.offsetMaxLimitValue = '18446744073709551615',
    this.maxIdentifierLength,
    this.intParameterTypeSuffix,
    this.maxIDsAsParameters = 512,
    this.regExpSyntax = SQLRegExpSyntax.function,
    this.subqueryAsDerivedTable = false,
    this.nullsOrdering = SQLNullsOrdering.isNullExpression,
  });

  /// A [column] qualified by its [tableAlias], quoted with [elementQuote]:
  /// `"alias"."column"`.
  String qualifiedColumnSQL(String tableAlias, String column) {
    var q = elementQuote;
    return '$q$tableAlias$q.$q$column$q';
  }

  /// Builds the ` ORDER BY <tableAlias>.<column> ASC|DESC` clause
  /// of this dialect.
  String orderBySQL(
    String tableAlias,
    String column, {
    OrderDirection? direction,
  }) {
    var keyword = OrderDirection.resolve(direction).sqlKeyword;
    return ' ORDER BY ${qualifiedColumnSQL(tableAlias, column)} $keyword';
  }

  /// Builds the ` ORDER BY` clause of an `orderBy` select: by [column], then
  /// by [idColumn] (the tiebreaker that keeps pages stable), both in
  /// [direction] (default ascending).
  ///
  /// `NULL` is the largest value of [column] (last ascending, first
  /// descending), written as [nullsOrdering] requires:
  /// - [SQLNullsOrdering.native] (PostgreSQL): `col ASC, id ASC`. Plain, so
  ///   an index on the column (or on a prefix of equality columns plus it)
  ///   can serve the order without a sort.
  /// - [SQLNullsOrdering.nullsKeyword] (SQLite): `col ASC NULLS LAST`.
  /// - [SQLNullsOrdering.isNullExpression] (MySQL, the portable default):
  ///   `col IS NULL ASC, col ASC`.
  String orderByFieldSQL(
    String tableAlias,
    String column,
    String idColumn, {
    OrderDirection? direction,
  }) {
    var dir = OrderDirection.resolve(direction);
    var keyword = dir.sqlKeyword;
    var columnSQL = qualifiedColumnSQL(tableAlias, column);
    var idSQL = qualifiedColumnSQL(tableAlias, idColumn);

    var orderColumnSQL = switch (nullsOrdering) {
      SQLNullsOrdering.native => '$columnSQL $keyword',
      SQLNullsOrdering.nullsKeyword =>
        '$columnSQL $keyword ${dir.isDescending ? 'NULLS FIRST' : 'NULLS LAST'}',
      SQLNullsOrdering.isNullExpression =>
        '$columnSQL IS NULL $keyword, $columnSQL $keyword',
    };

    return ' ORDER BY $orderColumnSQL, $idSQL $keyword';
  }

  /// Builds the ` LIMIT <limit> OFFSET <offset>` clause of this dialect.
  /// Returns an empty `String` when neither [limit] nor [offset] applies.
  ///
  /// Only positive values are emitted (`limit > 0` and `offset > 0`),
  /// preserving the pre-existing `LIMIT` behavior.
  ///
  /// When only an [offset] applies and [offsetRequiresLimit] is `true`, emits
  /// `LIMIT <offsetMaxLimitValue> OFFSET <offset>`, since such a dialect can't
  /// parse a standalone `OFFSET`.
  String limitOffsetSQL({int? limit, int? offset}) {
    var hasLimit = limit != null && limit > 0;
    var hasOffset = offset != null && offset > 0;

    if (!hasOffset) {
      return hasLimit ? ' LIMIT $limit' : '';
    }

    if (hasLimit) {
      return ' LIMIT $limit OFFSET $offset';
    }

    return offsetRequiresLimit
        ? ' LIMIT $offsetMaxLimitValue OFFSET $offset'
        : ' OFFSET $offset';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SQLDialect &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() {
    return 'SQLDialect{'
        'name: $name, '
        'elementQuote: $elementQuote, '
        'acceptsOutputSyntax: $acceptsOutputSyntax, '
        'acceptsReturningSyntax: $acceptsReturningSyntax, '
        'acceptsTemporaryTableForReturning: $acceptsTemporaryTableForReturning, '
        'returningAcceptsTableWildcard: $returningAcceptsTableWildcard, '
        'acceptsInsertDefaultValues: $acceptsInsertDefaultValues, '
        'acceptsInsertIgnore: $acceptsInsertIgnore, '
        'acceptsInsertOnConflict: $acceptsInsertOnConflict, '
        'acceptsVarcharWithoutMaximumSize: $acceptsVarcharWithoutMaximumSize, '
        'foreignKeyCreatesImplicitIndex: $foreignKeyCreatesImplicitIndex, '
        'createIndexIfNotExists: $createIndexIfNotExists, '
        'alterTableAddConstraint: $alterTableAddConstraint, '
        'alterTableAddColumnIfNotExists: $alterTableAddColumnIfNotExists, '
        'dropIndexOnTable: $dropIndexOnTable, '
        'offsetRequiresLimit: $offsetRequiresLimit, '
        'offsetMaxLimitValue: $offsetMaxLimitValue, '
        'maxIdentifierLength: $maxIdentifierLength, '
        'intParameterTypeSuffix: $intParameterTypeSuffix, '
        'maxIDsAsParameters: $maxIDsAsParameters, '
        'regExpSyntax: ${regExpSyntax.name}, '
        'subqueryAsDerivedTable: $subqueryAsDerivedTable'
        '}';
  }
}

/// Base class for SQL builders
abstract class SQLBuilder implements Comparable<SQLBuilder> {
  /// The SQL dialect.
  final SQLDialect dialect;

  /// The quote of the dialect.
  final String q;

  /// - [q]: the elements quote (default: the [dialect]'s
  ///   [SQLDialect.elementQuote], or `"` if it has none).
  SQLBuilder(this.dialect, [String? q]) : q = q ?? _defaultQuote(dialect);

  static String _defaultQuote(SQLDialect dialect) {
    var q = dialect.elementQuote;
    return q.isNotEmpty ? q : '"';
  }

  /// The main table of the SQL.
  String get mainTable;

  /// Returns a list of referenced tables.
  List<String>? get referenceTables;

  /// Returns a number of referenced tables.
  int get referenceTablesLength => referenceTables?.length ?? 0;

  /// Returns a list of dependent tables, usually referenced tables.
  List<String>? get dependentTables;

  /// Some extra SQL related to this `SQL`.
  List<SQLBuilder>? get extraSQLBuilders;

  /// All the `SQL`s of this builder tree node.
  List<SQLBuilder> get allSQLBuilders => <SQLBuilder>[
    this,
    ...?extraSQLBuilders?.expand((e) => e.allSQLBuilders),
  ];

  /// Build the `SQL`.
  String buildSQL({bool multiline = true, bool ifNotExists = true});

  /// Build all the `SQL`s, including the [extraSQLBuilders].
  List<String> buildAllSQLs({bool multiline = true, bool ifNotExists = true}) {
    var allSQLBuilders = this.allSQLBuilders;
    var sqls = allSQLBuilders
        .map((e) => e.buildSQL(multiline: multiline, ifNotExists: ifNotExists))
        .toList();
    return sqls;
  }
}

/// A `CREATE INDEX` SQL builder.
class CreateIndexSQL extends SQLBuilder {
  /// The table name.
  final String table;

  /// The (first) column.
  final String column;

  /// The indexed columns, in order (one for a single-column index).
  final List<String> columns;

  /// The name of the index;
  final String? indexName;

  /// Whether it's a unique index (`CREATE UNIQUE INDEX`).
  final bool unique;

  /// A single-[column] index.
  CreateIndexSQL(
    SQLDialect dialect,
    this.table,
    this.column,
    this.indexName, {
    String? q,
    this.unique = false,
  }) : columns = List<String>.unmodifiable([column]),
       super(dialect, q);

  /// An index over [columns] (in this order), e.g. a composite index
  /// ([EntityIndex]).
  CreateIndexSQL.columns(
    SQLDialect dialect,
    this.table,
    List<String> columns,
    this.indexName, {
    String? q,
    this.unique = false,
  }) : columns = List<String>.unmodifiable(columns),
       column = columns.isNotEmpty
           ? columns.first
           : throw ArgumentError.value(columns, 'columns', 'Empty columns'),
       super(dialect, q);

  /// Whether it's an index over more than one column.
  bool get isComposite => columns.length > 1;

  @override
  String get mainTable => table;

  @override
  String buildSQL({bool multiline = true, bool ifNotExists = true}) {
    final sql = StringBuffer();

    sql.write(unique ? 'CREATE UNIQUE INDEX ' : 'CREATE INDEX ');

    if (ifNotExists && dialect.createIndexIfNotExists) {
      sql.write('IF NOT EXISTS ');
    }

    var columnsSQL = columns.map((c) => '$q$c$q').join(', ');

    sql.write('$q$indexName$q ON $q$table$q ($columnsSQL) ;');

    return sql.toString();
  }

  @override
  int compareTo(SQLBuilder other) {
    if (other is CreateIndexSQL) {
      return 0;
    }
    if (other is CreateTableSQL) {
      if (other.table == table) {
        return 1;
      }

      var ref1 = referenceTablesLength;
      var ref2 = other.referenceTablesLength + other.relationshipsTables.length;

      var cmp = ref1.compareTo(ref2);
      if (cmp != 0) return cmp;

      return table.compareTo(other.table);
    } else {
      var referenceTables = other.referenceTables;
      return referenceTables != null && referenceTables.contains(table)
          ? -1
          : 0;
    }
  }

  @override
  List<SQLBuilder>? get extraSQLBuilders => null;

  @override
  List<String> get referenceTables => <String>[table];

  @override
  List<String> get dependentTables => referenceTables;

  @override
  String toString() => buildSQL(multiline: false, ifNotExists: false);
}

/// A base class for `CREATE` and `ALTER` table SQLs.
abstract class TableSQL extends SQLBuilder {
  /// The table name.
  final String table;

  /// The fields and constraint entries.
  final List<SQLEntry> entries;

  /// The parent table;
  final String? parentTable;

  TableSQL(
    SQLDialect dialect,
    this.table,
    this.entries, {
    String? q,
    this.parentTable,
  }) : super(dialect, q);

  @override
  String get mainTable => table;

  @override
  List<String> get referenceTables;
}

/// A `CREATE TABLE` SQL builder.
class CreateTableSQL extends TableSQL {
  /// The related `CREATE INDEX` SQLs.
  List<CreateIndexSQL>? indexes;

  /// The related `ALTER TABLE` SQLs.
  List<AlterTableSQL>? alterTables;

  /// The related `CREATE TABLE` SQLs for relationships.
  List<CreateTableSQL>? relationships;

  /// The associated [EntityRepository] of this table.
  EntityRepository? entityRepository;

  CreateTableSQL(
    super.dialect,
    super.table,
    super.entries, {
    super.q,
    this.indexes,
    this.alterTables,
    this.relationships,
    super.parentTable,
    this.entityRepository,
  });

  /// A cache of [referenceTables], filled on its first call.
  ///
  /// Why: it's called repeatedly while sorting the tables by their
  /// dependencies, and it's derived from the [entries]. Reset by
  /// [_disposeCache].
  List<String>? _referenceTables;

  @override
  List<String> get referenceTables => _referenceTables ??= <String>{
    ...entries.expand((e) => e.referenceTables ?? <String>[]),
  }.toList();

  /// A cache of [relationshipsTables], filled on its first call. As
  /// [_referenceTables], derived from the [relationships]. Reset by
  /// [_disposeCache].
  List<String>? _relationshipsTables;

  /// Returns the tables of the [relationships].
  List<String> get relationshipsTables => _relationshipsTables ??= <String>{
    ...?relationships?.expand(
      (e) => e.referenceTables.where((t) => t != table),
    ),
  }.toList();

  /// A cache of [referenceAndRelationshipTables] (the [dependentTables]),
  /// filled on its first call. As [_referenceTables]. Reset by
  /// [_disposeCache].
  List<String>? _referenceAndRelationshipTables;

  /// Returns the tables in [referenceTables] and [relationshipsTables].
  List<String> get referenceAndRelationshipTables =>
      _referenceAndRelationshipTables ??= <String>{
        ...referenceTables,
        ...relationshipsTables,
      }.toList();

  @override
  List<String> get dependentTables => referenceAndRelationshipTables;

  @override
  List<SQLBuilder> get extraSQLBuilders => <SQLBuilder>[
    ...?indexes,
    ...?relationships,
    ...?alterTables,
  ];

  /// Returns the `CONSTRAINT` [entries].
  List<SQLEntry> get constraints =>
      entries.where((e) => e.type == 'CONSTRAINT').toList();

  void _disposeCache() {
    _referenceTables = null;
    _relationshipsTables = null;
    _referenceAndRelationshipTables = null;
  }

  /// Converts the [constraints] to [AlterTableSQL].
  /// This helps to execute the dependente constraints.
  List<AlterTableSQL> constraintsAsAlterTable({
    bool recursive = true,
    bool onlyDependents = true,
  }) {
    var constraints = this.constraints;

    if (onlyDependents) {
      constraints = constraints
          .where((c) => c.referenceTables?.any((t) => t != table) ?? false)
          .toList();
    }

    var alterTablesConstraint = <AlterTableSQL>[];

    for (var c in constraints) {
      var e = SQLEntry(
        'ADD',
        'ADD ${c.sql}',
        comment: c.comment,
        tables: c.tables,
        columns: c.columns,
        referenceTables: c.referenceTables,
      );
      var alterTable = AlterTableSQL(
        dialect,
        table,
        [e],
        q: q,
        parentTable: table,
      );
      alterTablesConstraint.add(alterTable);
    }

    entries.removeAll(constraints);

    _disposeCache();

    var alterTables = this.alterTables ??= <AlterTableSQL>[];
    alterTables.addAll(alterTablesConstraint);

    if (recursive) {
      var extraSQLs = allSQLBuilders.whereType<CreateTableSQL>().where(
        (e) => !identical(e, this),
      );
      for (var e in extraSQLs) {
        e.constraintsAsAlterTable(recursive: false);
      }
    }

    return alterTablesConstraint;
  }

  @override
  String buildSQL({bool multiline = true, bool ifNotExists = true}) {
    var ln = multiline ? '\n' : '';

    final sql = StringBuffer();

    sql.write('CREATE TABLE ');
    if (ifNotExists) {
      sql.write('IF NOT EXISTS ');
    }
    sql.write('$q$table$q ($ln');

    var maxLine =
        entries
            .where((e) => e.type != 'CONSTRAINT')
            .map((e) => e.sql.length)
            .max +
        3;

    var i = 0;
    for (var e in entries) {
      var line = e.sql;
      var comment = e.comment;

      var lineLength = line.length;
      var lastEntry = i == entries.length - 1;

      sql.write(line);
      if (!lastEntry) {
        sql.write(',');
        lineLength++;
      }

      if (multiline && comment != null) {
        var pad = maxLine - lineLength;
        var space = '  '.padRight(pad, ' ');
        sql.write('$space-- $comment');
      }

      if (!lastEntry) {
        sql.write(ln);
      }

      i++;
    }

    sql.write(' $ln) ;');

    return sql.toString();
  }

  @override
  int compareTo(SQLBuilder other) {
    if (other is CreateTableSQL) {
      var ref1 = referenceTablesLength + relationshipsTables.length;
      var ref2 = other.referenceTablesLength + other.relationshipsTables.length;

      var cmp = ref1.compareTo(ref2);
      if (cmp != 0) return cmp;

      return table.compareTo(other.table);
    } else if (other is AlterTableSQL) {
      return -1;
    } else if (other is CreateIndexSQL) {
      var cmp = other.compareTo(this);
      return -cmp;
    } else {
      return 0;
    }
  }

  @override
  String toString() {
    var refs = referenceTables;
    var rels = relationshipsTables;

    var parentStr = parentTable != null ? 'parent: $parentTable' : null;
    var refsStr = refs.isNotEmpty ? 'refs: $refs' : null;
    var relsStr = rels.isNotEmpty ? 'rels: $rels' : null;

    return 'CREATE TABLE $table {${[?parentStr, ?refsStr, ?relsStr].join(', ')}}';
  }
}

/// A `ALTER TABLE` SQL builder.
class AlterTableSQL extends TableSQL {
  List<CreateIndexSQL>? indexes;

  List<AlterTableSQL>? constraints;

  @override
  List<SQLBuilder> get extraSQLBuilders => <SQLBuilder>[
    ...?indexes,
    ...?constraints,
  ];

  AlterTableSQL(
    super.dialect,
    super.table,
    super.entries, {
    super.q,
    this.indexes,
    this.constraints,
    super.parentTable,
  });

  /// A cache of [referenceTables], filled on its first call.
  ///
  /// Why: it's called repeatedly while sorting the tables by their
  /// dependencies, and it's derived from the [entries].
  List<String>? _referenceTables;

  @override
  List<String> get referenceTables => _referenceTables ??= <String>{
    ...entries.expand((e) => e.referenceTables ?? <String>[]).nonNulls,
  }.toList();

  @override
  List<String> get dependentTables => referenceTables;

  @override
  String buildSQL({bool multiline = true, bool ifNotExists = true}) {
    var ln = multiline ? '\n' : '';

    final sql = StringBuffer();

    sql.write('ALTER TABLE ');
    sql.write('$q$table$q $ln');

    var maxLine = entries.map((e) => e.sql.length).max + 3;

    var i = 0;
    for (var e in entries) {
      var line = e.sql;

      if (ifNotExists && dialect.alterTableAddColumnIfNotExists) {
        var lineTrimUC = line.trim().toUpperCase().replaceAll(
          RegExp(r'\s+'),
          ' ',
        );
        if (lineTrimUC.startsWith('ADD COLUMN ') &&
            !lineTrimUC.contains(' IF NOT EXISTS ')) {
          line = line.trim().replaceFirst(
            RegExp(r'^ADD\s+COLUMN\s+', caseSensitive: false),
            'ADD COLUMN IF NOT EXISTS ',
          );
        }
      }

      var comment = e.comment;

      var lineLength = line.length;
      var lastEntry = i == entries.length - 1;

      sql.write(line);
      if (!lastEntry) {
        sql.write(',');
        lineLength++;
      }

      if (multiline && comment != null) {
        var pad = maxLine - lineLength;
        var space = '  '.padRight(pad, ' ');
        sql.write('$space-- $comment');
      }

      if (!lastEntry) {
        sql.write(ln);
      }

      i++;
    }

    sql.write('$ln ;');

    return sql.toString();
  }

  @override
  int compareTo(SQLBuilder other) {
    if (other is CreateTableSQL) {
      return -other.compareTo(this);
    } else if (other is AlterTableSQL) {
      return table.compareTo(other.table);
    } else if (other is CreateIndexSQL) {
      var cmp = other.compareTo(this);
      return -cmp;
    } else {
      return 0;
    }
  }

  @override
  String toString() {
    var refs = referenceTables;

    var parentStr = parentTable != null ? 'parent: $parentTable' : null;
    var refsStr = refs.isNotEmpty ? 'refs: $refs' : null;

    return 'ALTER TABLE $table {${[?parentStr, ?refsStr].join(', ')}}';
  }
}

extension SQLBuilderMapExtension<K> on Map<K, CreateTableSQL> {
  Map<K, CreateTableSQL> bestOrder() {
    var ordered = entries.bestOrder().toMapFromEntries();
    return ordered;
  }

  Map<K, CreateTableSQL> toHierarchicalOrder() {
    var ordered = entries.toHierarchicalOrder().toMapFromEntries();
    return ordered;
  }
}

extension SQLBuilderIterableMapEntryExtension<K>
    on Iterable<MapEntry<K, CreateTableSQL>> {
  List<MapEntry<K, CreateTableSQL>> bestOrder() {
    // Iterated once: see `toHierarchicalOrder`.
    final entries = toList();

    var allSQLs = entries.expand((e) => e.value.allSQLBuilders).toList();
    allSQLs.bestOrder();

    var ordered = entries.sorted((a, b) {
      var i1 = allSQLs.indexOf(a.value);
      var i2 = allSQLs.indexOf(b.value);
      var cmp = i1.compareTo(i2);
      return cmp;
    }).toList();

    return ordered;
  }

  List<MapEntry<K, CreateTableSQL>> toHierarchicalOrder({
    bool verbose = false,
  }) {
    // Iterated once: this may be a lazy `Iterable` that creates the
    // `CreateTableSQL`s on each iteration (as `entityRepositories.map(...)`
    // in `generateEntityRepositoresCreateTableSQLs`). Iterated twice, the
    // ordered `allSQLs` were other instances than the sorted entries': every
    // `indexOf` was `-1`, and the entries kept their input order.
    final entries = toList();

    var allSQLs = entries
        .expand((e) => e.value.allSQLBuilders)
        .toList()
        .toHierarchicalOrder(verbose: verbose);

    var ordered = entries.sorted((a, b) {
      var i1 = allSQLs.indexOf(a.value);
      var i2 = allSQLs.indexOf(b.value);
      var cmp = i1.compareTo(i2);
      return cmp;
    }).toList();

    return ordered;
  }
}

typedef SQLBuilderComparator = int Function(SQLBuilder a, SQLBuilder b);
typedef SQLBuilderSelector = bool Function(SQLBuilder o);

extension SQLBuilderListExtension on List<SQLBuilder> {
  CreateTableSQL? getCreateTable(String table) => whereType<CreateTableSQL>()
      .firstWhereOrNull((sql) => sql.mainTable == table);

  bool get isValidOrder => invalidSQLsOrder().isEmpty;

  Map<SQLBuilder, List<SQLBuilder>> invalidSQLsOrder() {
    final processed = <SQLBuilder>{};

    final createTables = whereType<CreateTableSQL>().toList(growable: false);

    var invalidSQLs = <SQLBuilder, List<SQLBuilder>>{};

    for (var sql in this) {
      if (processed.add(sql)) {
        var dependentTables = sql.dependentTables;
        var dependentSQLs = dependentTables
            ?.map((t) => createTables.getCreateTable(t))
            .nonNulls
            .toList();

        var unprocessedDependencies = dependentSQLs
            ?.where((s) => !processed.contains(s))
            .toList();

        if (unprocessedDependencies != null &&
            unprocessedDependencies.isNotEmpty) {
          invalidSQLs[sql] = unprocessedDependencies;
        }
      }
    }

    return invalidSQLs;
  }

  bool _headContainsReferenceTable(List<String> refTables, int length) {
    for (var t in refTables) {
      var found = false;

      for (var i = 0; i < length; ++i) {
        var e = this[i];
        if (e is! CreateTableSQL) continue;

        if (e.table == t) {
          found = true;
          break;
        }
      }

      if (!found) return false;
    }

    return true;
  }

  int? _indexOfTable(String table, int offset) {
    var length = this.length;

    for (var i = offset; i < length; ++i) {
      var e = this[i];
      if (e is! CreateTableSQL) continue;

      if (e.table == table) {
        return i;
      }
    }

    return null;
  }

  int? _indexWithAllReferenceTables(List<String> refTables, int offset) {
    var length = this.length;

    var toFind = refTables.toSet();

    for (var i = offset; i < length && toFind.isNotEmpty; ++i) {
      final e = this[i];
      if (e is! CreateTableSQL) continue;

      final table = e.table;

      if (toFind.contains(table)) {
        toFind.remove(table);

        if (toFind.isEmpty) {
          var foundIdx = i;

          for (var j = i + 1; j < length; ++j) {
            var o = this[j];
            if (o is! TableSQL) break;

            if (o.parentTable == table) {
              foundIdx = j;
            } else {
              break;
            }
          }

          return foundIdx;
        }
      }
    }

    return null;
  }

  List<String> _referenceTablesInList(List<String>? refTables) {
    return refTables == null || refTables.isEmpty
        ? <String>[]
        : refTables.where((r) => _indexOfTable(r, 0) != null).toList();
  }

  Map<SQLBuilder, List<String>> _entriesReferences() =>
      map((e) => MapEntry(e, _referenceTablesInList(e.referenceTables)))
          .toMapFromEntries();

  Map<SQLBuilder, List<String>> _entriesRelationships() =>
      whereType<CreateTableSQL>()
          .map(
            (e) => MapEntry(e, _referenceTablesInList(e.relationshipsTables)),
          )
          .toMapFromEntries();

  /// Sorts the SQLs by table name.
  void sortByName() => sort((a, b) {
    var cmp = a.mainTable.compareTo(b.mainTable);
    if (cmp == 0) {
      var create1 = a is CreateTableSQL;
      var create2 = b is CreateTableSQL;

      if (create1 && !create2) {
        return -1;
      } else if (!create1 && create2) {
        return 1;
      } else {
        var sql1 = a.buildSQL();
        var sql2 = b.buildSQL();
        cmp = sql1.compareTo(sql2);
      }
    }
    return cmp;
  });

  /// Sorts the SQLs in the best execution order,
  /// to avoid reference issues.
  void bestOrder() {
    sortByName();

    final entriesReferences = _entriesReferences();
    final entriesRelationships = _entriesRelationships();

    var withParents = whereType<TableSQL>()
        .where((e) => e.parentTable != null)
        .toList();
    removeAll(withParents);

    var withRelationship = whereType<CreateTableSQL>()
        .where((e) => e.relationshipsTables.isNotEmpty)
        .toList();
    removeAll(withRelationship);

    var withReference = where((e) {
      var referenceTables = e.referenceTables;
      return referenceTables != null && referenceTables.isNotEmpty;
    }).toList();
    removeAll(withReference);

    withParents._bestOrderLoop(
      entriesReferences: entriesReferences,
      entriesRelationships: entriesRelationships,
    );

    withReference._bestOrderLoop(
      entriesReferences: entriesReferences,
      entriesRelationships: entriesRelationships,
    );

    withRelationship._bestOrderLoop(
      entriesReferences: entriesReferences,
      entriesRelationships: entriesRelationships,
    );

    _bestOrderLoop();

    refsGetter(SQLBuilder e) => e is CreateTableSQL
        ? e.referenceAndRelationshipTables
        : e.referenceTables ?? [];

    _addByRefPos(withReference, addAtEnd: true);
    _addByRefPos(withRelationship, addAtEnd: true, refsGetter: refsGetter);

    while (withReference.isNotEmpty || withRelationship.isNotEmpty) {
      var addRefs = _addByRefPos(withReference);
      _sortByRefsSimple();

      var addRels = _addByRefPos(withRelationship, refsGetter: refsGetter);

      _sortByRels();
      _sortByRefs();
      _bestOrderLoop();

      if (addRefs == 0 && addRels == 0) {
        if (withReference.isNotEmpty) {
          addAll(withReference);
          withReference.clear();
          _bestOrderLoop();
        } else if (withRelationship.isNotEmpty) {
          addAll(withRelationship);
          withRelationship.clear();
          _bestOrderLoop();
        } else {
          break;
        }
      }
    }

    for (var e in withParents.reversed) {
      var idx = _indexOfTable(e.table, 0) ?? 0;
      insert(idx, e);
    }

    withParents.clear();

    var ok = _bestOrderLoop(
      entriesReferences: entriesReferences,
      entriesRelationships: entriesRelationships,
    );

    if (!ok) {
      _log.info(
        "`SQLBuilder.bestOrder`: sort loop detected: ${map((e) => e.mainTable).toList()}",
      );
    }
  }

  int _addByRefPos(
    List<SQLBuilder> list, {
    List<String> Function(SQLBuilder e)? refsGetter,
    bool addAtEnd = false,
  }) {
    refsGetter ??= (e) => e.referenceTables ?? [];

    var count = 0;

    if (addAtEnd) {
      for (var i = 0; i < list.length; ++i) {
        var e = list[i];
        var refs = refsGetter(e);
        var refsInList = _referenceTablesInList(refs);
        var idx = _indexWithAllReferenceTables(refsInList, 0);

        if (idx != null) {
          add(e);
          list.removeAt(i);
          count++;
        }
      }
    } else {
      for (var i = list.length - 1; i >= 0; --i) {
        var e = list[i];
        var refs = refsGetter(e);
        var refsInList = _referenceTablesInList(refs);
        var idx = _indexWithAllReferenceTables(refsInList, 0);

        if (idx != null) {
          ++idx;
          while (idx! < length && this[idx] is CreateIndexSQL) {
            ++idx;
          }

          insert(idx, e);
          list.removeAt(i);
          count++;
        }
      }
    }

    return count;
  }

  bool _bestOrderLoop({
    Map<SQLBuilder, List<String>>? entriesReferences,
    Map<SQLBuilder, List<String>>? entriesRelationships,
  }) {
    entriesReferences ??= _entriesReferences();
    entriesRelationships ??= _entriesRelationships();

    var moveLoopCount = 0;

    while (moveLoopCount < 10) {
      var moveCount = _bestOrderImpl(entriesReferences, entriesRelationships);
      if (moveCount == 0) {
        return true;
      } else if (moveCount > length) {
        ++moveLoopCount;
      }
    }

    moveLoopCount = 0;

    while (moveLoopCount < 10) {
      var moveCount = _bestOrderImpl(entriesReferences, {});
      if (moveCount == 0) {
        return true;
      } else if (moveCount > length) {
        ++moveLoopCount;
      }
    }

    return false;
  }

  int _bestOrderImpl(
    Map<SQLBuilder, List<String>> entriesReferences,
    Map<SQLBuilder, List<String>> entriesRelationships,
  ) {
    final length = this.length;

    final moveLimit = length * 2;
    var moveCount = 0;

    for (var i = 0; i < length && moveCount <= moveLimit;) {
      var e = this[i];

      var references = entriesReferences[e] ?? [];
      var relationships = entriesRelationships[e] ?? [];

      if (references.isEmpty && relationships.isEmpty) {
        ++i;
        continue;
      }

      if (!_headContainsReferenceTable(references, i) ||
          !_headContainsReferenceTable(relationships, i)) {
        var idx1 = _indexWithAllReferenceTables(references, 0);
        var idx2 = _indexWithAllReferenceTables(relationships, 0);

        var idx = idx1 ?? idx2;

        if (idx != null) {
          if (idx1 != null && idx1 > idx) {
            idx = idx1;
          }

          if (idx2 != null && idx2 > idx) {
            idx = idx2;
          }
        }

        if (idx != null && idx > i) {
          ++idx;
          while (idx! < length && this[idx] is CreateIndexSQL) {
            ++idx;
          }

          insert(idx, e);
          var prev = removeAt(i);
          ++moveCount;

          assert(identical(prev, e));
          continue;
        }
      }

      ++i;
    }

    return moveCount;
  }

  void _sortByRefsSimple() {
    _quickSort((a, b) {
      if (a is TableSQL && b is TableSQL) {
        var ref1 = a.referenceTables.length;
        var ref2 = b.referenceTables.length;

        var rel1 = a is CreateTableSQL ? a.relationshipsTables.length : 0;
        var rel2 = b is CreateTableSQL ? b.relationshipsTables.length : 0;

        var cmp = (ref1 + rel1)
            .clamp(0, 1)
            .compareTo((ref2 + rel2).clamp(0, 1));
        return cmp;
      }
      return a.compareTo(b);
    }, (o) => o is TableSQL);
  }

  void _sortByRels() {
    _quickSort((a, b) {
      if (a is TableSQL && b is TableSQL) {
        var rel1 = a is CreateTableSQL ? a.relationshipsTables.length : 0;
        var rel2 = b is CreateTableSQL ? b.relationshipsTables.length : 0;

        var cmp = rel1.clamp(0, 1).compareTo(rel2.clamp(0, 1));
        return cmp;
      }
      return a.compareTo(b);
    }, (o) => o is TableSQL);
  }

  void _sortByRefs() {
    _quickSort((a, b) {
      if (a is TableSQL && b is TableSQL) {
        var ref1 = a.referenceTables.length;
        var ref2 = b.referenceTables.length;

        var rel1 = a is CreateTableSQL ? a.relationshipsTables.length : 0;
        var rel2 = b is CreateTableSQL ? b.relationshipsTables.length : 0;

        if (ref1 == 0 && rel1 == 0) {
          return ref2 == 0 && rel2 == 0 ? 0 : -1;
        } else if (ref2 == 0 && rel2 == 0) {
          return ref1 == 0 && rel1 == 0 ? 0 : 1;
        }

        if (ref1 > 0 && rel1 > 0) {
          return ref2 > 0 && rel2 > 0 ? 0 : 1;
        } else if (ref2 > 0 && rel2 > 0) {
          return ref1 > 0 && rel1 > 0 ? 0 : 1;
        }

        return 0;
      }
      return a.compareTo(b);
    }, (o) => o is TableSQL);
  }

  void _quickSort(
    SQLBuilderComparator compare,
    SQLBuilderSelector pivotSelector,
  ) => _quickSortPart(compare, pivotSelector, 0, length - 1);

  void _quickSortPart(
    SQLBuilderComparator compare,
    SQLBuilderSelector pivotSelector,
    int lo,
    int hi,
  ) {
    if (hi <= lo) {
      return;
    }

    int j = _quickSortPartition(compare, pivotSelector, lo, hi);
    _quickSortPart(compare, pivotSelector, lo, j - 1);
    _quickSortPart(compare, pivotSelector, j + 1, hi);
  }

  int _quickSortPartition(
    SQLBuilderComparator compare,
    SQLBuilderSelector pivotSelector,
    int lo,
    int hi,
  ) {
    var i = lo;
    var j = hi + 1;
    var p = _quickSortSelectPivot(pivotSelector, lo, hi);
    var pivot = this[p];

    while (true) {
      while (_less(compare, this[++i], pivot)) {
        if (i == hi) {
          break;
        }
      }

      while (_less(compare, pivot, this[--j])) {
        if (j == lo) {
          break;
        }
      }

      if (i >= j) {
        break;
      }

      _swap(i, j);
    }

    if (_less(compare, this[j], pivot)) {
      _swap(p, j);
    }

    return j;
  }

  int _quickSortSelectPivot(SQLBuilderSelector pivotSelector, int lo, int hi) {
    for (var i = lo; i <= hi; ++i) {
      var o = this[i];
      if (pivotSelector(o)) {
        return i;
      }
    }
    return lo;
  }

  static bool _less(SQLBuilderComparator compare, SQLBuilder a, SQLBuilder b) =>
      compare(a, b) < 0;

  void _swap(int i, int j) {
    var tmp = this[i];
    this[i] = this[j];
    this[j] = tmp;
  }

  /// Converts this [SQLBuilder] list to a [Graph].
  Graph<SQLBuilder> toGraph() {
    final graph = Graph<SQLBuilder>();

    var sqlsByMainTable = groupBy(this, (sql) => sql.mainTable);

    SQLBuilder? getCreateTable(String table) =>
        sqlsByMainTable[table]?.whereType<CreateTableSQL>().firstOrNull;

    List<SQLBuilder> getCreateTables(List<String>? tables) =>
        tables?.map(getCreateTable).nonNulls.toList() ?? [];

    graph.populate(
      this,
      inputsProvider: (step, sql) => getCreateTables(sql.dependentTables),
      outputsProvider: (step, sql) => [
        ...?sql.extraSQLBuilders,
        //if (sql is CreateTableSQL) ...getCreateTables(sql.relationshipsTables)
      ],
    );

    return graph;
  }

  /// Returns the SQLs in hierarchical order, respecting the
  /// dependencies of each [SQLBuilder]. See [toGraph].
  List<SQLBuilder> toHierarchicalOrder({bool verbose = false}) {
    sortByName();

    var graph = toGraph();

    var sqlBuildOrder = graph
        .walkOutputsOrderFrom(
          graph.rootValues,
          sortByInputDependency: true,
          expandSideRoots: true,
          maxExpansion: 1,
        )
        .toListOfValues();

    var invalidSQLsOrders = sqlBuildOrder.invalidSQLsOrder();

    // Order fallback:
    if (invalidSQLsOrders.isNotEmpty) {
      sqlBuildOrder.bestOrder();

      invalidSQLsOrders = sqlBuildOrder.invalidSQLsOrder();
    }

    if (verbose) {
      var msg = StringBuffer();

      msg.write("`SQLBuilder` execution order:\n\n");

      for (var i = 0; i < sqlBuildOrder.length; ++i) {
        var sql = sqlBuildOrder[i];
        msg.write('  $i> $sql\n');
      }

      _log.info(msg);

      var asciiArtTree = graph.toASCIIArtTree(sortByInputDependency: true);

      var treeText = asciiArtTree.generate(
        expandGraphs: false,
        hideReferences: true,
        expandSideBranches: true,
      );

      _log.info("`SQLBuilder` graph:\n\n$treeText");

      if (invalidSQLsOrders.isNotEmpty) {
        var msg = StringBuffer();

        msg.write("The `SQLBuilder` instances are not in a valid order!\n\n");
        msg.write("** Listing `SQLBuilder` instances with an invalid order:\n");

        for (var e in invalidSQLsOrders.entries) {
          var sql = e.key;
          var deps = e.value.map((e) => e.mainTable).toList();
          msg.write("  -- $sql > dependencies: $deps\n");
        }

        _log.warning(msg);
      }
    } else if (invalidSQLsOrders.isNotEmpty) {
      _log.warning(
        "The `SQLBuilder` instances (${invalidSQLsOrders.length}) are not in a valid order!",
      );
    }

    return sqlBuildOrder;
  }
}

/// Base class for a `SQL` generator.
abstract mixin class SQLGenerator {
  /// The name of the `UNIQUE` constraint (or unique index, where a
  /// constraint can't be added) of [column] of [table]:
  /// `<table>__<column>__unique`. Without a [column], of the whole [table]
  /// (a relationship table's `UNIQUE (source, target)`):
  /// `<table>__unique`.
  ///
  /// The single source of these names: the `CREATE TABLE`, the `ALTER TABLE`
  /// that adds a missing one, and the scheme check that looks for it must
  /// agree on it.
  static String uniqueConstraintName(String table, [String? column]) =>
      column == null ? '${table}__unique' : '${table}__${column}__unique';

  /// The name of the (non-unique) index of [column] of [table]:
  /// `<table>__<column>__idx`.
  static String indexName(String table, String column) =>
      '${table}__${column}__idx';

  /// The name of the `FOREIGN KEY` constraint of [column] of [table]:
  /// `<table>__<column>__fkey`.
  static String foreignKeyName(String table, String column) =>
      '${table}__${column}__fkey';

  /// The name of the relationship table of the to-many field [column] of
  /// [table]: `<table>__<column>__rel`.
  ///
  /// Also used to find it in the in-memory adapter, which must match the
  /// name of the SQL adapters' tables.
  static String relationshipTableName(String table, String column) =>
      '${table}__${column}__rel';

  /// The generated SQL dialect.
  SQLDialect get dialect;

  /// The generated SQL dialect name.
  String get dialectName;

  /// - [traversed]: internal, see
  ///   [EntityRepositoryProvider.lookupEntityRepository].
  EntityRepository<O>? getEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
    String? tableName,
    Set<EntityRepositoryProvider>? traversed,
  });

  /// - [traversed]: internal, see
  ///   [EntityRepositoryProvider.lookupEntityRepository].
  EntityRepository<O>? getEntityRepositoryByType<O extends Object>(
    Type type, {
    Set<EntityRepositoryProvider>? traversed,
  });

  EntityRepository<O>? getEntityRepositoryByTypeInfo<O extends Object>(
    TypeInfo typeInfo,
  );

  String getTableForEntityRepository(EntityRepository entityRepository);

  String? typeToSQLType(
    TypeInfo type,
    String column, {
    List<EntityField>? entityFieldAnnotations,
    bool isID = false,
  }) {
    if (type.isString) {
      var maximum = entityFieldAnnotations?.maximum.firstOrNull;
      if (maximum == null || maximum <= 0) return 'VARCHAR';

      // An encrypted field's `maximum` is of its plain value: its column
      // holds the (longer) encrypted value.
      if (entityFieldAnnotations?.hasEncrypted ?? false) {
        maximum = EntityFieldCipherAESGCM.encryptedLength(maximum.toInt());
      }

      return 'VARCHAR($maximum)';
    } else if (type.isBool) {
      return 'BOOLEAN';
    } else if (type.isDateTime) {
      return 'TIMESTAMP';
    } else if (type.type == Time) {
      return 'TIME';
    } else if (type.isDouble || type.type == Decimal) {
      return 'DECIMAL';
    } else if (type.isInt) {
      return 'INT';
    } else if (type.isBigInt || type.type == DynamicInt) {
      return 'BIGINT';
    } else if (type.isUInt8List) {
      return 'BLOB';
    }

    return null;
  }

  /// Returns the preferred `VARCHAR` size for a [column] name.
  int getVarcharPreferredSize(String? column) {
    if (column == null) return 1024;

    column = column.trim();
    if (column.isEmpty) return 1024;

    column = normalizeColumnName(column);
    if (column.isEmpty) return 1024;

    switch (column) {
      case 'tel':
      case 'cel':
      case 'cell':
      case 'phone':
      case 'celphone':
      case 'cellphone':
      case 'zip':
      case 'zipcode':
      case 'postalcode':
        return 32;

      case 'name':
      case 'firstname':
      case 'middlename':
      case 'lastname':
      case 'city':
        return 128;

      case 'address':
      case 'email':
        return 254;

      case 'hash':
      case 'pass':
      case 'passhash':
      case 'password':
      case 'passwordhash':
      case 'passphrase':
      case 'passphrasehash':
        return 512;

      case 'title':
      case 'description':
        return 1024;

      case 'http':
      case 'https':
      case 'url':
        return 2048;

      case 'text':
      case 'html':
      case 'xml':
      case 'json':
      case 'yaml':
      case 'yml':
      case 'data':
      case 'content':
      case 'base64':
        return 65535;

      default:
        return 1024;
    }
  }

  String? primaryKeyTypeToSQLType(
    Type type, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    if (type.isNumericOrDynamicNumberType) {
      return 'SERIAL PRIMARY KEY';
    } else if (type == String) {
      if (dialect.acceptsVarcharWithoutMaximumSize) {
        return 'VARCHAR PRIMARY KEY';
      } else {
        var maximum = entityFieldAnnotations?.maximum.firstOrNull ?? 254;
        return 'VARCHAR($maximum) PRIMARY KEY';
      }
    } else {
      return 'PRIMARY KEY';
    }
  }

  /// Returns `true` if [columnType] is a sibling of the [tableRepository].
  bool isSiblingEntityType(
    EntityRepository tableRepository,
    Type columnType, {
    EntityRepository? columnRepository,
  }) {
    columnRepository ??= getEntityRepositoryByType(columnType);
    if (columnRepository == null) return false;

    if (tableRepository is DBEntityRepository) {
      var tableAdapter = tableRepository.repositoryAdapter.databaseAdapter;

      if (columnRepository is DBEntityRepository) {
        var columnAdapter = columnRepository.repositoryAdapter.databaseAdapter;
        if (columnAdapter != tableAdapter) {
          return false;
        }
      }
    } else if (tableRepository.provider != columnRepository.provider) {
      return false;
    }

    return true;
  }

  /// Returns info for the column: table -> idName: sqlType
  MapEntry<String, MapEntry<String, String>>? entityTypeToSQLType(
    TypeInfo type,
    String? column, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    var typeEntityRepository = getEntityRepositoryByTypeInfo(type);
    if (typeEntityRepository == null) return null;

    var entityHandler = typeEntityRepository.entityHandler;

    var idName = entityHandler.idFieldName();
    var idType = entityHandler.idType();
    var idEntityAnnotations = entityHandler
        .getFieldEntityAnnotations(null, idName)
        ?.whereType<EntityField>()
        .toList();

    var sqlType = foreignKeyTypeToSQLType(
      TypeInfo.fromType(idType),
      idName,
      entityFieldAnnotations: idEntityAnnotations,
    );

    if (sqlType == null) return null;

    var table = getTableForEntityRepository(typeEntityRepository);

    return MapEntry(table, MapEntry(idName, sqlType));
  }

  String? foreignKeyTypeToSQLType(
    TypeInfo idType,
    String idName, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    if (idType.isInt) {
      idType = TypeInfo.tBigInt;
    }

    var sqlType = typeToSQLType(
      idType,
      idName,
      entityFieldAnnotations: entityFieldAnnotations,
      isID: true,
    );
    return sqlType;
  }

  /// Returns: ENUM: valuesNames
  MapEntry<String, List<String>>? enumTypeToSQLType(
    Type type,
    String column, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    var reflectionFactory = ReflectionFactory();
    var enumReflection = reflectionFactory.getRegisterEnumReflection(type);

    if (enumReflection != null) {
      var valuesNames = enumReflection.valuesByName.keys.toList()..sort();
      return MapEntry('ENUM', valuesNames);
    }

    return null;
  }

  AlterTableSQL generateAddColumnAlterTableSQL(
    String table,
    String fieldName,
    TypeInfo fieldType, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    var q = dialect.elementQuote;
    var columnName = normalizeColumnName(fieldName);
    var fieldSQLType = typeToSQLType(
      fieldType,
      columnName,
      entityFieldAnnotations: entityFieldAnnotations,
    );

    var comment = '${fieldType.toString(withT: false)} $fieldName';

    MapEntry<String, MapEntry<String, String>>? entityType;
    String? refTable;
    String? refColumn;

    if (fieldSQLType == null) {
      entityType = entityTypeToSQLType(
        fieldType,
        columnName,
        entityFieldAnnotations: entityFieldAnnotations,
      );
      if (entityType != null) {
        fieldSQLType = entityType.value.value;

        refTable = entityType.key;
        refColumn = entityType.value.key;

        comment += ' @ $refTable.$refColumn';
      }
    }

    if (fieldSQLType == null) {
      var enumType = enumTypeToSQLType(
        fieldType.type,
        columnName,
        entityFieldAnnotations: entityFieldAnnotations,
      );
      if (enumType != null) {
        var type = enumType.key;
        var values = enumType.value;

        fieldSQLType = _buildEnumSQLType(
          type,
          fieldSQLType,
          values,
          q,
          columnName,
        );

        comment += ' enum(${values.join(', ')})';
      }
    }

    // Without `ALTER TABLE ... ADD CONSTRAINT` (SQLite): the foreign key in
    // the column (`REFERENCES`), and a unique index for `UNIQUE`.
    var alterTableAddConstraint = dialect.alterTableAddConstraint;

    var columnSQL = ' ADD COLUMN $q$columnName$q $fieldSQLType';
    List<SQLColumn>? columnReferences;

    if (entityType != null && !alterTableAddConstraint) {
      var refTableName = entityType.key;
      var refField = entityType.value.key.toLowerCase();
      columnSQL += ' REFERENCES $q$refTableName$q($q$refField$q)';
      columnReferences = [
        SQLColumn(
          table,
          columnName,
          referenceTable: refTableName,
          referenceColumn: refField,
        ),
      ];
    }

    var columnEntry = SQLEntry(
      'ADD',
      columnSQL,
      comment: comment,
      columns: columnReferences,
    );

    List<CreateIndexSQL>? indexes;
    List<AlterTableSQL>? constraints;

    if (entityFieldAnnotations != null && entityFieldAnnotations.isNotEmpty) {
      if (entityFieldAnnotations.hasUnique && !alterTableAddConstraint) {
        var uniqueIndexName = SQLGenerator.uniqueConstraintName(
          table,
          columnName,
        );
        indexes = [
          CreateIndexSQL.columns(
            dialect,
            table,
            [columnName],
            uniqueIndexName,
            q: q,
            unique: true,
          ),
        ];
      } else if (entityFieldAnnotations.hasUnique) {
        var constraintUniqueName = SQLGenerator.uniqueConstraintName(
          table,
          columnName,
        );

        var uniqueEntry = SQLEntry(
          'CONSTRAINT',
          ' ADD CONSTRAINT $q$constraintUniqueName$q UNIQUE ($q$columnName$q)',
          columns: [
            SQLColumn(
              table,
              columnName,
              referenceTable: refTable,
              referenceColumn: refColumn,
            ),
          ],
        );

        constraints = [
          AlterTableSQL(dialect, table, [uniqueEntry]),
        ];
      } else if (entityFieldAnnotations.hasIndexed) {
        var indexName = SQLGenerator.indexName(table, columnName);
        indexes = [CreateIndexSQL(dialect, table, columnName, indexName)];
      }
    }

    if (entityType != null) {
      var fieldName = columnName;
      var ref = entityType;

      var refTableName = ref.key;
      var refField = ref.value.key.toLowerCase();

      // (Without `ADD CONSTRAINT`: in the column, above.)
      if (alterTableAddConstraint) {
        var constraintName = SQLGenerator.foreignKeyName(table, columnName);

        constraints ??= [];

        var constraintEntry = SQLEntry(
          'CONSTRAINT',
          ' ADD CONSTRAINT $q$constraintName$q FOREIGN KEY ($q$columnName$q) REFERENCES $q$refTableName$q($q$refField$q)',
          comment: '$fieldName @ $refTableName.$refField',
          columns: [
            SQLColumn(
              table,
              columnName,
              referenceTable: refTableName,
              referenceColumn: refField,
            ),
          ],
        );

        constraints.add(AlterTableSQL(dialect, table, [constraintEntry]));
      }

      if (!dialect.foreignKeyCreatesImplicitIndex) {
        var indexName = SQLGenerator.indexName(table, columnName);

        indexes ??= [];
        indexes.add(
          CreateIndexSQL(dialect, table, columnName, indexName, q: q),
        );
      }
    }

    var alterTableSQL = AlterTableSQL(
      dialect,
      table,
      [columnEntry],
      indexes: indexes,
      constraints: constraints,
    );

    return alterTableSQL;
  }

  AlterTableSQL generateAddUniqueConstraintAlterTableSQL(
    String table,
    String fieldName,
    TypeInfo fieldType, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    var q = dialect.elementQuote;
    var columnName = normalizeColumnName(fieldName);

    // The same name as in the `CREATE TABLE`:
    var constraintName = SQLGenerator.uniqueConstraintName(table, columnName);

    var comment = '${fieldType.toString(withT: false)} $fieldName UNIQUE';

    var columnEntry = SQLEntry(
      'ADD',
      ' ADD CONSTRAINT $q$constraintName$q UNIQUE ($q$columnName$q)',
      comment: comment,
    );

    var alterTableSQL = AlterTableSQL(dialect, table, [columnEntry], q: q);

    return alterTableSQL;
  }

  /// Adds the unique constraint [name] over [columns] to the existing
  /// [table]: `ALTER TABLE ... ADD CONSTRAINT ... UNIQUE (...)` (as in the
  /// `CREATE TABLE`), or, if the dialect can't add a constraint to a table
  /// ([SQLDialect.alterTableAddConstraint]: SQLite), a `CREATE UNIQUE INDEX`
  /// (the same uniqueness).
  SQLBuilder generateAddUniqueConstraintSQL(
    String table,
    String name,
    List<String> columns, {
    String? comment,
  }) {
    var q = dialect.elementQuote;

    if (!dialect.alterTableAddConstraint) {
      return CreateIndexSQL.columns(
        dialect,
        table,
        columns,
        name,
        q: q,
        unique: true,
      );
    }

    var columnsSQL = columns.map((c) => '$q$c$q').join(', ');

    return AlterTableSQL(dialect, table, [
      SQLEntry(
        'ADD',
        ' ADD CONSTRAINT $q$name$q UNIQUE ($columnsSQL)',
        comment: comment,
      ),
    ], q: q);
  }

  /// Drops the index [name] of [table]: `DROP INDEX IF EXISTS name`, or
  /// `DROP INDEX name ON table` ([SQLDialect.dropIndexOnTable]: MySQL).
  String generateDropIndexSQL(String table, String name) {
    var q = dialect.elementQuote;
    return dialect.dropIndexOnTable
        ? 'DROP INDEX $q$name$q ON $q$table$q ;'
        : 'DROP INDEX IF EXISTS $q$name$q ;';
  }

  /// Drops the constraint [name] of [table]:
  /// `ALTER TABLE table DROP CONSTRAINT IF EXISTS name`.
  String generateDropConstraintSQL(String table, String name) {
    var q = dialect.elementQuote;
    return 'ALTER TABLE $q$table$q DROP CONSTRAINT IF EXISTS $q$name$q ;';
  }

  AlterTableSQL generateAddEnumConstraintAlterTableSQL(
    String table,
    String fieldName,
    TypeInfo fieldType, {
    List<EntityField>? entityFieldAnnotations,
  }) {
    var q = dialect.elementQuote;
    var columnName = normalizeColumnName(fieldName);

    var constraintName = '${table}_${columnName}__check';

    var fieldSQLType = typeToSQLType(
      fieldType,
      columnName,
      entityFieldAnnotations: entityFieldAnnotations,
    );

    var enumType = enumTypeToSQLType(
      fieldType.type,
      columnName,
      entityFieldAnnotations: entityFieldAnnotations,
    );

    if (enumType == null) {
      throw StateError(
        "Can't find column `$table`.`$columnName` `EnumReflection` for type: $fieldType",
      );
    }

    var type = enumType.key;
    var values = enumType.value;

    fieldSQLType = _buildEnumSQLType(
      type,
      fieldSQLType,
      values,
      q,
      columnName,
      withSqlType: false,
    );

    var comment =
        '${fieldType.toString(withT: false)} $fieldName enum(${values.join(', ')})';

    var columnEntry = SQLEntry(
      'ADD',
      ' ADD CONSTRAINT $q$constraintName$q $fieldSQLType',
      comment: comment,
    );

    var alterTableSQL = AlterTableSQL(dialect, table, [columnEntry]);

    return alterTableSQL;
  }

  FutureOr<List<SQLBuilder>> generateCreateTableSQLs({
    bool ifNotExists = true,
    bool sortColumns = true,
  });

  CreateTableSQL generateCreateTableSQL({
    EntityRepository? entityRepository,
    Object? obj,
    Type? type,
    String? name,
    String? tableName,
    bool ifNotExists = true,
    bool sortColumns = true,
  }) {
    entityRepository ??= getEntityRepository(
      type: type,
      obj: obj,
      name: name,
      tableName: name,
    );
    if (entityRepository == null) {
      throw ArgumentError(
        "Can't resolve `EntityRepository`> obj: $obj ; type: $type ; name: $name ; tableName: $tableName",
      );
    }

    var q = dialect.elementQuote;

    var entityType = entityRepository.type;
    var entityHandler = entityRepository.entityHandler;

    var table = getTableForEntityRepository(entityRepository);

    var idFieldName = entityHandler.idFieldName();
    var idType = entityHandler.idType();

    var idColumnName = normalizeColumnName(idFieldName);
    var idAnnotations = entityHandler
        .getFieldEntityAnnotations(null, idFieldName)
        ?.whereType<EntityField>()
        .toList();

    var idTypeSQL = primaryKeyTypeToSQLType(
      idType,
      entityFieldAnnotations: idAnnotations,
    );

    var sqlEntries = <SQLEntry>[
      SQLEntry(
        'COLUMN',
        ' $q$idColumnName$q $idTypeSQL',
        comment: '$idType $idFieldName',
        columns: [SQLColumn(table, idColumnName)],
      ),
    ];

    var indexSQLs = <CreateIndexSQL>[];

    // The `UNIQUE` constraints in `sqlEntries` (name and columns): to not
    // repeat them with an `@EntityIndex`.
    var uniqueConstraints = <({String name, List<String> columns})>[];

    var fieldsEntries = entityHandler
        .fieldsTypes()
        .entries
        .where((e) => !e.value.isListEntityOrReference)
        .toList();

    if (sortColumns) {
      fieldsEntries.sort((a, b) => a.key.compareTo(b.key));
    }

    var referenceFields =
        <String, MapEntry<String, MapEntry<String, String>>>{};

    for (var e in fieldsEntries) {
      var fieldName = e.key;
      var fieldType = e.value;
      if (fieldName == idFieldName) continue;

      var entityFieldAnnotations = entityHandler
          .getFieldEntityAnnotations(null, fieldName)
          ?.whereType<EntityField>()
          .toList();

      if (entityFieldAnnotations != null && entityFieldAnnotations.hasHidden) {
        continue;
      }

      var columnName = normalizeColumnName(fieldName);
      var comment = '${fieldType.toString(withT: false)} $fieldName';

      String? refTable;
      String? refColumn;

      var fieldSQLType = typeToSQLType(
        fieldType,
        columnName,
        entityFieldAnnotations: entityFieldAnnotations,
      );

      if (fieldSQLType == null) {
        var entityType = entityTypeToSQLType(
          fieldType,
          columnName,
          entityFieldAnnotations: entityFieldAnnotations,
        );
        if (entityType != null) {
          var fieldEntityType = fieldType.entityType;
          if (fieldEntityType != null &&
              isSiblingEntityType(entityRepository, fieldEntityType)) {
            referenceFields[columnName] = entityType;
          }

          fieldSQLType = entityType.value.value;

          refTable = entityType.key;
          refColumn = entityType.value.key;

          comment += ' @ $refTable.$refColumn';
        }
      }

      if (fieldSQLType == null) {
        var enumType = enumTypeToSQLType(
          fieldType.type,
          columnName,
          entityFieldAnnotations: entityFieldAnnotations,
        );
        if (enumType != null) {
          var type = enumType.key;
          var values = enumType.value;

          fieldSQLType = _buildEnumSQLType(
            type,
            fieldSQLType,
            values,
            q,
            columnName,
          );

          comment += ' enum(${values.join(', ')})';
        }
      }

      if (fieldSQLType == null) {
        _log.warning("Can't define field SQL type: `$table`.`$fieldName`");
        continue;
      }

      sqlEntries.add(
        SQLEntry(
          'COLUMN',
          ' $q$columnName$q $fieldSQLType',
          comment: comment,
          columns: [
            SQLColumn(
              table,
              columnName,
              referenceTable: refTable,
              referenceColumn: refColumn,
            ),
          ],
        ),
      );

      if (entityFieldAnnotations != null) {
        if (entityFieldAnnotations.hasUnique) {
          var constraintUniqueName = SQLGenerator.uniqueConstraintName(
            table,
            columnName,
          );

          sqlEntries.add(
            SQLEntry(
              'CONSTRAINT',
              ' CONSTRAINT $q$constraintUniqueName$q UNIQUE ($q$columnName$q)',
              columns: [
                SQLColumn(
                  table,
                  columnName,
                  referenceTable: refTable,
                  referenceColumn: refColumn,
                ),
              ],
            ),
          );

          uniqueConstraints.add((
            name: constraintUniqueName,
            columns: [columnName],
          ));
        } else if (entityFieldAnnotations.hasIndexed) {
          var indexName = SQLGenerator.indexName(table, columnName);
          indexSQLs.add(
            CreateIndexSQL(dialect, table, columnName, indexName, q: q),
          );
        }
      }
    }

    for (var e in referenceFields.entries) {
      var fieldName = e.key;
      var ref = e.value;

      var columnName = normalizeColumnName(fieldName);

      var refTableName = ref.key;
      var refField = ref.value.key.toLowerCase();

      var constraintName = SQLGenerator.foreignKeyName(table, columnName);

      sqlEntries.add(
        SQLEntry(
          'CONSTRAINT',
          ' CONSTRAINT $q$constraintName$q FOREIGN KEY ($q$columnName$q) REFERENCES $q$refTableName$q($q$refField$q)',
          comment: '$fieldName @ $refTableName.$refField',
          columns: [
            SQLColumn(
              table,
              columnName,
              referenceTable: refTableName,
              referenceColumn: refField,
            ),
          ],
        ),
      );

      if (!dialect.foreignKeyCreatesImplicitIndex) {
        var indexName = SQLGenerator.indexName(table, columnName);
        indexSQLs.add(
          CreateIndexSQL(dialect, table, columnName, indexName, q: q),
        );
      }
    }

    sqlEntries.sort((a, b) {
      var c1 = a.type == 'CONSTRAINT';
      var c2 = b.type == 'CONSTRAINT';

      if (c1) {
        return c2 ? 0 : 1;
      } else {
        return c2 ? -1 : 0;
      }
    });

    // The entity's indexes (`@EntityIndex`), not repeating an index or
    // unique constraint over the same columns (e.g. a field also `indexed`,
    // `unique` or a reference). A unique one is a `UNIQUE` constraint, whose
    // index also serves as the non-unique one over its columns (the unique
    // ones first; a non-unique index over its columns is dropped).
    var entityIndexes = generateEntityIndexesSQLs(entityHandler, table);
    for (var sql in [
      ...entityIndexes.where((e) => e.unique),
      ...entityIndexes.where((e) => !e.unique),
    ]) {
      var name = sql.indexName;
      var columns = sql.columns;

      if (uniqueConstraints.any((e) => e.columns.equals(columns))) continue;
      if (!sql.unique && indexSQLs.any((e) => e.columns.equals(columns))) {
        continue;
      }

      if (sql.unique) {
        indexSQLs.removeWhere((e) => !e.unique && e.columns.equals(columns));
      }

      var sameName = [
        ...uniqueConstraints,
        for (var e in indexSQLs) (name: e.indexName, columns: e.columns),
      ].firstWhereOrNull((e) => e.name == name);
      if (sameName != null) {
        throw ArgumentError(
          "`EntityIndex` name `$name` (${columns.join(', ')}) "
          "already in use by another index of table `$table` "
          "(${sameName.columns.join(', ')}): `${entityHandler.type}`",
        );
      }

      if (sql.unique) {
        var columnsSQL = columns.map((c) => '$q$c$q').join(', ');
        sqlEntries.add(
          SQLEntry(
            'CONSTRAINT',
            ' CONSTRAINT $q$name$q UNIQUE ($columnsSQL)',
            columns: [for (var c in columns) SQLColumn(table, c)],
          ),
        );
        uniqueConstraints.add((name: name!, columns: columns));
      } else {
        indexSQLs.add(sql);
      }
    }

    var createSQL = CreateTableSQL(
      dialect,
      table,
      sqlEntries,
      q: q,
      entityRepository: entityRepository,
      indexes: indexSQLs,
    );

    var relationshipSQLs = <CreateTableSQL>[];

    var relationshipEntries = entityHandler
        .fieldsTypes()
        .entries
        .where((e) => e.value.isListEntityOrReference)
        .toList();

    for (var e in relationshipEntries) {
      var fieldName = e.key;
      var fieldType = e.value.arguments0!;

      var entityFieldAnnotations = entityHandler
          .getFieldEntityAnnotations(null, fieldName)
          ?.whereType<EntityField>()
          .toList();

      var columnName = normalizeColumnName(fieldName);

      var srcFieldName = normalizeColumnName(table);
      var relSrcType = foreignKeyTypeToSQLType(
        TypeInfo.fromType(idType),
        srcFieldName,
        entityFieldAnnotations: entityFieldAnnotations,
      );

      var relDstType = entityTypeToSQLType(fieldType, null);
      if (relDstType == null) continue;

      var relDstTable = relDstType.key;
      var relDstTableId = relDstType.value.key;
      var relDstTypeSQL = relDstType.value.value;

      var dstFieldName = normalizeColumnName(relDstTable);

      var relName = SQLGenerator.relationshipTableName(table, columnName);

      var constraintUniqueName = SQLGenerator.uniqueConstraintName(relName);
      var constraintSrcName = SQLGenerator.foreignKeyName(
        relName,
        srcFieldName,
      );
      var constraintDstName = SQLGenerator.foreignKeyName(
        relName,
        dstFieldName,
      );

      var sqlRelEntries = <SQLEntry>[
        SQLEntry(
          'COLUMN',
          ' $q$srcFieldName$q $relSrcType NOT NULL',
          comment: '$entityType.${e.key}',
          columns: [
            SQLColumn(
              relName,
              srcFieldName,
              referenceTable: table,
              referenceColumn: idColumnName,
            ),
          ],
        ),
        SQLEntry(
          'COLUMN',
          ' $q$dstFieldName$q $relDstTypeSQL NOT NULL',
          comment:
              '${e.value.toString(withT: false)} @ $relDstTable.$relDstTableId',
          columns: [
            SQLColumn(
              relName,
              dstFieldName,
              referenceTable: relDstTable,
              referenceColumn: relDstTableId,
            ),
          ],
        ),
        SQLEntry(
          'CONSTRAINT',
          ' CONSTRAINT $q$constraintUniqueName$q UNIQUE ($q$srcFieldName$q, $q$dstFieldName$q)',
          columns: [
            SQLColumn(relName, srcFieldName),
            SQLColumn(relName, dstFieldName),
          ],
        ),
        SQLEntry(
          'CONSTRAINT',
          ' CONSTRAINT $q$constraintSrcName$q FOREIGN KEY ($q$srcFieldName$q) REFERENCES $q$table$q($q$idColumnName$q) ON DELETE CASCADE',
          comment: ' $srcFieldName @ $table.$idColumnName',
          columns: [
            SQLColumn(
              relName,
              srcFieldName,
              referenceTable: table,
              referenceColumn: idColumnName,
            ),
          ],
        ),
        SQLEntry(
          'CONSTRAINT',
          ' CONSTRAINT $q$constraintDstName$q FOREIGN KEY ($q$dstFieldName$q) REFERENCES $q$relDstTable$q($q$relDstTableId$q) ON DELETE CASCADE',
          comment: ' $dstFieldName @ $relDstTable.$relDstTableId',
          columns: [
            SQLColumn(
              relName,
              dstFieldName,
              referenceTable: relDstTable,
              referenceColumn: relDstTableId,
            ),
          ],
        ),
      ];

      var relIndexes = <CreateIndexSQL>[];

      // The source column is the first column of the `UNIQUE (source,
      // target)` constraint's index, which already serves lookups by it: only
      // the target column needs its own index (another one on the source
      // would just be updated on every write).
      if (!dialect.foreignKeyCreatesImplicitIndex) {
        var indexName2 = SQLGenerator.indexName(relName, dstFieldName);

        relIndexes.add(
          CreateIndexSQL(dialect, relName, dstFieldName, indexName2, q: q),
        );
      }

      var relSQL = CreateTableSQL(
        dialect,
        relName,
        sqlRelEntries,
        q: q,
        parentTable: table,
        indexes: relIndexes,
      );
      relationshipSQLs.add(relSQL);
    }

    createSQL.relationships = relationshipSQLs;

    return createSQL;
  }

  String? _buildEnumSQLType(
    String type,
    String? fieldSQLType,
    List<String> values,
    String q,
    String columnName, {
    bool withSqlType = true,
  }) {
    if (type == 'ENUM') {
      fieldSQLType = withSqlType ? type : 'ENUM';
      fieldSQLType += '(${values.map((e) => "'$e'").join(',')})';
    } else if (type.endsWith(' CHECK')) {
      fieldSQLType = withSqlType ? type : 'CHECK';
      fieldSQLType +=
          '( $q$columnName$q IN (${values.map((e) => "'$e'").join(',')}) )';
    } else {
      fieldSQLType = withSqlType ? type : '';
    }
    return fieldSQLType;
  }

  String normalizeColumnName(String fieldName) =>
      StringUtils.toLowerCaseUnderscore(fieldName, simple: true);

  /// The columns of the [entityIndex] fields of the [entityHandler]'s
  /// entity (in the index's order).
  ///
  /// Throws an [ArgumentError] for an unknown, hidden or collection
  /// (relationship) field, or an empty index.
  List<String> resolveEntityIndexColumns(
    EntityHandler entityHandler,
    EntityIndex entityIndex,
  ) {
    var fields = entityIndex.fields;
    if (fields.isEmpty) {
      throw ArgumentError(
        "Empty `EntityIndex` fields: `${entityHandler.type}`",
      );
    }

    var fieldsTypes = entityHandler.fieldsTypes();

    return fields.map((fieldName) {
      var fieldType = fieldsTypes[fieldName];
      if (fieldType == null) {
        throw ArgumentError(
          "Unknown `EntityIndex` field `$fieldName` in `${entityHandler.type}`: "
          "$entityIndex",
        );
      }

      if (fieldType.isListEntityOrReference) {
        throw ArgumentError(
          "Can't index a collection (relationship) field: "
          "`${entityHandler.type}.$fieldName` ($entityIndex)",
        );
      }

      var annotations = entityHandler
          .getFieldEntityAnnotations(null, fieldName)
          ?.whereType<EntityField>()
          .toList();
      if (annotations != null && annotations.hasHidden) {
        throw ArgumentError(
          "Can't index a hidden field: `${entityHandler.type}.$fieldName` "
          "($entityIndex)",
        );
      }

      return normalizeColumnName(fieldName);
    }).toList();
  }

  /// The `CREATE INDEX` SQLs of the [EntityIndex]es of the [entityHandler]'s
  /// entity, in [table].
  ///
  /// - [fieldColumn]: a field's actual column in an existing table (e.g. a
  ///   legacy `creationDate` column), `null` for the generated one
  ///   ([normalizeColumnName]). The index name is always from the generated
  ///   columns (the same as in `CREATE TABLE`).
  List<CreateIndexSQL> generateEntityIndexesSQLs(
    EntityHandler entityHandler,
    String table, {
    String? Function(String fieldName)? fieldColumn,
  }) {
    var q = dialect.elementQuote;

    return entityHandler.getEntityIndexes().map((entityIndex) {
      var columns = resolveEntityIndexColumns(entityHandler, entityIndex);
      var indexName = entityIndex.indexName(
        table,
        columns,
        maxLength: dialect.maxIdentifierLength,
      );

      if (fieldColumn != null) {
        columns = entityIndex.fields
            .mapIndexed((i, f) => fieldColumn(f) ?? columns[i])
            .toList();
      }

      return CreateIndexSQL.columns(
        dialect,
        table,
        columns,
        indexName,
        q: q,
        unique: entityIndex.unique,
      );
    }).toList();
  }

  /// Generate a full text with all the SQLs to create the tables.
  Future<String> generateFullCreateTableSQLs({
    String? title,
    bool withDate = true,
    bool ifNotExists = true,
    bool sortColumns = true,
  }) async {
    return generateCreateTableSQLs(
      ifNotExists: ifNotExists,
      sortColumns: sortColumns,
    ).resolveMapped((allSQLs) {
      if (allSQLs.isEmpty) return '';

      var dialect = allSQLs.first.dialect;

      var fullSQL = StringBuffer();

      if (title != null && title.isNotEmpty) {
        var parts = title.split(RegExp(r'\r?\n'));
        for (var l in parts) {
          fullSQL.write('-- $l\n');
        }
      }

      fullSQL.write('-- SQLAdapter: $runtimeType\n');
      fullSQL.write('-- Dialect: ${dialect.name}\n');
      fullSQL.write('-- Generator: BonesAPI/${BonesAPI.VERSION}\n');
      if (withDate) fullSQL.write('-- Date: ${DateTime.now()}\n');
      fullSQL.write('\n');

      for (var s in allSQLs) {
        if (s is CreateTableSQL && s.entityRepository != null) {
          var sqlEntityRepository = s.entityRepository!;
          fullSQL.write(
            '-- Entity: ${sqlEntityRepository.type} @ ${sqlEntityRepository.name}\n\n',
          );
        }

        var sql = s.buildSQL(multiline: s is! AlterTableSQL);
        fullSQL.write('$sql\n\n');
      }

      return fullSQL.toString();
    });
  }
}
