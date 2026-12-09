import 'dart:math' as math;
import 'dart:typed_data';

import 'package:async_extension/async_extension.dart';
import 'package:collection/collection.dart';
import 'package:logging/logging.dart' as logging;
import 'package:reflection_factory/reflection_factory.dart';
import 'package:statistics/statistics.dart';

import 'bones_api_condition.dart';
import 'bones_api_entity.dart';
import 'bones_api_entity_reference.dart';
import 'bones_api_entity_sql.dart';
import 'bones_api_logging.dart';
import 'bones_api_mixin.dart';
import 'bones_api_utils.dart';

final _logSchemeProvider = logging.Logger('SchemeProvider')
  ..registerAsDbLogger();

/// A field that is a reference to another table field.
class TableFieldReference {
  static final TableFieldReference _dummy = TableFieldReference(
    'dummy',
    'dummy',
    int,
    'dummy',
    'dummy',
    int,
  );

  /// The source table name.
  final String sourceTable;

  /// The source table field name.
  final String sourceField;

  /// The source table field type.
  final Type sourceFieldType;

  /// The target table name.
  final String targetTable;

  /// The target table field name.
  final String targetField;

  /// The target table field type.
  final Type targetFieldType;

  /// The name of the index, if one exists.
  final String? indexName;

  TableFieldReference(
    this.sourceTable,
    this.sourceField,
    this.sourceFieldType,
    this.targetTable,
    this.targetField,
    this.targetFieldType, {
    String? indexName,
  }) : indexName = indexName != null && indexName.isNotEmpty ? indexName : null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TableFieldReference &&
          runtimeType == other.runtimeType &&
          sourceTable == other.sourceTable &&
          sourceField == other.sourceField &&
          targetTable == other.targetTable &&
          targetField == other.targetField;

  @override
  int get hashCode =>
      sourceTable.hashCode ^
      sourceField.hashCode ^
      targetTable.hashCode ^
      targetField.hashCode;

  @override
  String toString() {
    return 'TableFieldReference{'
        '"$sourceTable"."$sourceField"($sourceFieldType) -> "$targetTable"."$targetField"($targetFieldType)'
        '}${indexName != null ? '@$indexName' : ''}';
  }
}

/// A [TableRelationshipReference] that explicitly defines the entity types
/// of its relationship fields.
///
/// - [sourceFieldEntityType] represents the entity type of the [sourceField].
/// - [targetFieldEntityType] represents the entity type of the [targetField].
class TableRelationshipReferenceEntityTyped extends TableRelationshipReference {
  /// The entity type of the [sourceField].
  TypeInfo sourceFieldEntityType;

  /// The entity type of the [targetField].
  TypeInfo targetFieldEntityType;

  TableRelationshipReferenceEntityTyped(
    super.relationshipTable,
    super.sourceTable,
    super.sourceField,
    super.sourceFieldType,
    this.sourceFieldEntityType,
    super.sourceRelationshipField,
    super.targetTable,
    super.targetField,
    super.targetFieldType,
    this.targetFieldEntityType,
    super.targetRelationshipField, {
    super.relationshipField,
    super.sourceRelationshipFieldIndex,
    super.targetRelationshipFieldIndex,
  });

  @override
  String toString() {
    return 'TableRelationshipReferenceEntityTyped[$relationshipTable]{'
        '"$sourceTable"."$sourceField"($sourceFieldType @ $sourceFieldEntityType) -> "$targetTable"."$targetField"($targetFieldType @ $targetFieldEntityType)'
        '}'
        '${sourceRelationshipFieldIndex != null ? '$sourceField@$sourceRelationshipFieldIndex' : ''}'
        '${targetRelationshipFieldIndex != null ? '$targetField@$targetRelationshipFieldIndex' : ''}';
  }
}

/// A relationship table between two tables.
class TableRelationshipReference {
  /// The source table name.
  final String relationshipTable;

  /// The source table field name.
  final String sourceTable;

  /// The source table field name.
  final String sourceField;

  /// The source table field type.
  final Type sourceFieldType;

  /// The source relationship field name, int the [relationshipTable].
  final String sourceRelationshipField;

  /// The target table name.
  final String targetTable;

  /// The target table field name.
  final String targetField;

  /// The target table field type.
  final Type targetFieldType;

  /// The target relationship field name, int the [relationshipTable].
  final String targetRelationshipField;

  /// The virtual/entity relationship field name.
  final String? relationshipField;

  /// The index of the [sourceRelationshipField]
  final String? sourceRelationshipFieldIndex;

  /// The index of the [targetRelationshipField]
  final String? targetRelationshipFieldIndex;

  TableRelationshipReference(
    this.relationshipTable,
    this.sourceTable,
    this.sourceField,
    this.sourceFieldType,
    this.sourceRelationshipField,
    this.targetTable,
    this.targetField,
    this.targetFieldType,
    this.targetRelationshipField, {
    this.relationshipField,
    String? sourceRelationshipFieldIndex,
    String? targetRelationshipFieldIndex,
  }) : sourceRelationshipFieldIndex =
           sourceRelationshipFieldIndex != null &&
               sourceRelationshipFieldIndex.isNotEmpty
           ? sourceRelationshipFieldIndex
           : null,
       targetRelationshipFieldIndex =
           targetRelationshipFieldIndex != null &&
               targetRelationshipFieldIndex.isNotEmpty
           ? targetRelationshipFieldIndex
           : null;

  /// Returns a copy as [TableRelationshipReference],
  /// with entity types [sourceFieldEntityType] and [targetFieldEntityType].
  TableRelationshipReferenceEntityTyped copyWithEntityTypes(
    TypeInfo sourceFieldEntityType,
    TypeInfo targetFieldEntityType,
  ) => TableRelationshipReferenceEntityTyped(
    relationshipTable,
    sourceTable,
    sourceField,
    sourceFieldType,
    sourceFieldEntityType,
    sourceRelationshipField,
    targetTable,
    targetField,
    targetFieldType,
    targetFieldEntityType,
    targetRelationshipField,
    relationshipField: relationshipField,
    sourceRelationshipFieldIndex: sourceRelationshipFieldIndex,
    targetRelationshipFieldIndex: targetRelationshipFieldIndex,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TableRelationshipReference &&
          relationshipTable == other.relationshipTable &&
          sourceTable == other.sourceTable &&
          sourceField == other.sourceField &&
          targetTable == other.targetTable &&
          targetField == other.targetField;

  @override
  int get hashCode =>
      relationshipTable.hashCode ^
      sourceTable.hashCode ^
      sourceField.hashCode ^
      targetTable.hashCode ^
      targetField.hashCode;

  @override
  String toString() {
    return 'TableRelationshipReference[$relationshipTable]{'
        '"$sourceTable"."$sourceField"($sourceFieldType) -> "$targetTable"."$targetField"($targetFieldType)'
        '}'
        '${sourceRelationshipFieldIndex != null ? '$sourceField@$sourceRelationshipFieldIndex' : ''}'
        '${targetRelationshipFieldIndex != null ? '$targetField@$targetRelationshipFieldIndex' : ''}';
  }
}

class _TableRelationshipKey {
  final String? sourceTable;
  final String? sourceField;
  final String? targetTable;

  _TableRelationshipKey(this.sourceTable, this.sourceField, this.targetTable);

  bool get isValid => sourceTable != null || targetTable != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _TableRelationshipKey &&
          sourceTable == other.sourceTable &&
          sourceField == other.sourceField &&
          targetTable == other.targetTable;

  @override
  int get hashCode =>
      sourceTable.hashCode ^ sourceField.hashCode ^ targetTable.hashCode;
}

/// A generic table scheme.
class TableScheme with FieldsFromMap {
  /// The table name
  final String name;

  /// If `true` is a relationship table.
  final bool relationship;

  /// The ID field name.
  final String? idFieldName;

  /// Table fields names.
  final List<String> fieldsNames;

  /// Fields types.
  final Map<String, Type> fieldsTypes;

  /// Table constraints.
  final Set<TableConstraint> constraints;

  /// Fields that are references to another table field.
  final Map<String, TableFieldReference> _fieldsReferencedTables;

  /// Reference tables (many-to-many).
  final Set<TableRelationshipReference> _relationshipTables;

  /// The table's indexes: by index name, its columns (in order); `null` if
  /// unknown (the adapter doesn't provide them).
  final Map<String, List<String>>? indexes;

  /// The names of the unique [indexes] (also the ones of `UNIQUE` and
  /// `PRIMARY KEY` constraints); `null` if unknown.
  final Set<String>? uniqueIndexes;

  /// The table's enum `CHECK` constraints, by constraint name; `null` if
  /// unknown (the adapter doesn't provide them). Unlike [constraints], two
  /// over the same column aren't merged.
  final Map<String, TableEnumConstraint>? checkConstraints;

  /// The name of the index of the primary key (of the [indexes]); `null` if
  /// unknown or none.
  final String? primaryKeyIndex;

  /// How each of the [indexes] indexes its columns, by index name: an
  /// adapter's description (e.g. the method, operator classes, order,
  /// `INCLUDE` columns), only compared for equality. Indexes over the same
  /// columns of different kinds (e.g. a btree and a GIN index) aren't
  /// duplicates. `null` (or an index without one): unknown, a plain index.
  final Map<String, String>? indexesKinds;

  /// The [indexes] over the same columns (in the same order, case
  /// insensitive) and of the same kind ([indexesKinds]): each group's names
  /// sorted, the groups by their first name. `null` if the [indexes] are
  /// unknown.
  List<List<String>>? get duplicatedIndexes {
    var indexes = this.indexes;
    if (indexes == null) return null;

    var byColumns = <String, List<String>>{};
    for (var e in indexes.entries) {
      var columns = e.value.map((c) => c.toLowerCase()).join(',');
      var key = '$columns|${indexesKinds?[e.key] ?? ''}';
      byColumns.putIfAbsent(key, () => <String>[]).add(e.key);
    }

    return byColumns.values
        .where((names) => names.length > 1)
        .map((names) => names..sort())
        .sortedBy((names) => names.first);
  }

  /// The [checkConstraints] over the same column (case insensitive): by
  /// column, the constraints names (sorted). `null` if the
  /// [checkConstraints] are unknown.
  Map<String, List<String>>? get duplicatedCheckConstraints {
    var checkConstraints = this.checkConstraints;
    if (checkConstraints == null) return null;

    var byColumn = <String, List<String>>{};
    for (var e in checkConstraints.entries) {
      var column = e.value.field.toLowerCase();
      byColumn.putIfAbsent(column, () => <String>[]).add(e.key);
    }

    return Map.fromEntries(
      byColumn.entries
          .where((e) => e.value.length > 1)
          .map((e) => MapEntry(e.key, e.value..sort()))
          .sortedBy((e) => e.key),
    );
  }

  /// Whether the table has an index over exactly [columns] (in this order,
  /// any name), a unique one if [unique]. `null` if the [indexes] (or the
  /// [uniqueIndexes]) are unknown.
  bool? hasIndexOn(List<String> columns, {bool unique = false}) {
    var indexes = this.indexes;
    if (indexes == null) return null;

    var uniqueIndexes = this.uniqueIndexes;
    if (unique && uniqueIndexes == null) return null;

    return indexes.entries.any((e) {
      if (unique && !uniqueIndexes!.contains(e.key)) return false;

      var indexColumns = e.value;
      if (indexColumns.length != columns.length) return false;
      for (var i = 0; i < columns.length; ++i) {
        if (indexColumns[i].toLowerCase() != columns[i].toLowerCase()) {
          return false;
        }
      }
      return true;
    });
  }

  late final Map<String, int> _fieldsNamesIndexes;
  late final List<String> _fieldsNamesLC;
  late final List<String> _fieldsNamesSimple;

  final Map<String, List<TableRelationshipReference>>
  _tableRelationshipReference = <String, List<TableRelationshipReference>>{};

  TableScheme(
    this.name, {
    required this.idFieldName,
    required Map<String, Type> fieldsTypes,
    Map<String, TableFieldReference> fieldsReferencedTables =
        const <String, TableFieldReference>{},
    Iterable<TableRelationshipReference>? relationshipTables,
    Iterable<TableConstraint>? constraints,
    this.relationship = false,
    Map<String, List<String>>? indexes,
    Iterable<String>? uniqueIndexes,
    Map<String, TableEnumConstraint>? checkConstraints,
    this.primaryKeyIndex,
    Map<String, String>? indexesKinds,
  }) : checkConstraints = checkConstraints == null
           ? null
           : Map<String, TableEnumConstraint>.unmodifiable(checkConstraints),
       indexesKinds = indexesKinds == null
           ? null
           : Map<String, String>.unmodifiable(indexesKinds),
       indexes = indexes == null
           ? null
           : Map<String, List<String>>.unmodifiable(
               indexes.map((k, v) => MapEntry(k, List<String>.unmodifiable(v))),
             ),
       uniqueIndexes = uniqueIndexes == null
           ? null
           : Set<String>.unmodifiable(uniqueIndexes),
       fieldsNames = List<String>.unmodifiable(fieldsTypes.keys),
       fieldsTypes = Map.unmodifiable(fieldsTypes),
       constraints = ((constraints?.toList() ?? [])..sort()).toSet(),
       _fieldsReferencedTables = Map<String, TableFieldReference>.unmodifiable(
         fieldsReferencedTables,
       ),
       _relationshipTables = Set<TableRelationshipReference>.unmodifiable(
         relationshipTables ?? <TableRelationshipReference>[],
       ) {
    _fieldsNamesIndexes = buildFieldsNamesIndexes(fieldsNames);
    _fieldsNamesLC = buildFieldsNamesLC(fieldsNames);
    _fieldsNamesSimple = buildFieldsNamesSimple(fieldsNames);

    for (var t in _relationshipTables) {
      if (t.sourceTable == name) {
        var l = _tableRelationshipReference.putIfAbsent(
          t.targetTable,
          () => <TableRelationshipReference>[],
        );
        l.add(t);
      }
    }

    _tableRelationshipReference.updateAll(
      (key, value) => UnmodifiableListView<TableRelationshipReference>(value),
    );
  }

  /// Returns [_relationshipTables] length.
  int get relationshipTablesLength => _relationshipTables.length;

  Set<TableRelationshipReference> get relationshipTables =>
      UnmodifiableSetView(_relationshipTables);

  bool get hasTableReferences =>
      fieldsReferencedTablesLength > 0 || tableRelationshipReferenceLength > 0;

  /// Returns [_fieldsReferencedTables] length.
  int get fieldsReferencedTablesLength => _fieldsReferencedTables.length;

  Map<String, TableFieldReference> get fieldsReferencedTables =>
      UnmodifiableMapView<String, TableFieldReference>(_fieldsReferencedTables);

  /// Returns [_tableRelationshipReference] length.
  int get tableRelationshipReferenceLength =>
      _tableRelationshipReference.length;

  /// Returns [_tableRelationshipReference].
  Map<String, List<TableRelationshipReference>>
  get tableRelationshipReference =>
      UnmodifiableMapView<String, List<TableRelationshipReference>>(
        _tableRelationshipReference,
      );

  /// Returns a [Map] with the table fields values populated from the provided [map].
  ///
  /// The field name resolution is case insensitive. See [getFieldValue].
  Map<String, Object?> getFieldsValues(
    Map<String, Object?> map, {
    Iterable<String>? fields,
  }) {
    var fieldsNames = this.fieldsNames;

    if (fields != null) {
      var fieldsSimple = fields.map(fieldToSimpleKey).toList();

      fieldsNames = fieldsNames
          .mapIndexed((i, e) => MapEntry(e, _fieldsNamesSimple[i]))
          .where((e) => fieldsSimple.contains(e.value))
          .map((e) => e.key)
          .toList();
    }

    return getFieldsValuesFromMap(
      fieldsNames,
      map,
      fieldsNamesIndexes: _fieldsNamesIndexes,
      fieldsNamesLC: _fieldsNamesLC,
      fieldsNamesSimple: _fieldsNamesSimple,
      includeAbsentFields: true,
    );
  }

  final Map<_TableRelationshipKey, TableRelationshipReference?>
  _tableRelationshipReferenceResolved =
      <_TableRelationshipKey, TableRelationshipReference?>{};

  /// Returns the [TableRelationshipReference] with the [targetTable].
  TableRelationshipReference? getTableRelationshipReference({
    String? sourceTable,
    String? sourceField,
    String? targetTable,
  }) {
    var key = _TableRelationshipKey(sourceTable, sourceField, targetTable);
    if (!key.isValid) {
      throw ArgumentError(
        "Parameter `sourceTable` or `targetTable` should be provided.",
      );
    }

    return _tableRelationshipReferenceResolved.putIfAbsent(
      key,
      () => _getTableRelationshipReferenceImpl(
        sourceTable,
        sourceField,
        targetTable,
      ),
    );
  }

  TableRelationshipReference? _getTableRelationshipReferenceImpl(
    String? sourceTable,
    String? sourceField,
    String? targetTable,
  ) {
    var byTarget = _tableRelationshipReference[targetTable];

    var rel = _resolveTableRelationshipReference(
      byTarget,
      sourceTable,
      sourceField,
      targetTable,
    );
    if (rel != null) return rel;

    var bySource = _tableRelationshipReference[sourceTable];

    rel = _resolveTableRelationshipReference(
      bySource,
      sourceTable,
      sourceField,
      targetTable,
    );
    if (rel != null) return rel;

    return null;
  }

  TableRelationshipReference? _resolveTableRelationshipReference(
    List<TableRelationshipReference>? l,
    String? sourceTable,
    String? sourceField,
    String? targetTable,
  ) {
    if (l == null || l.isEmpty) return null;
    if (l.isEmpty) return null;
    if (l.length == 1) return l.first;

    var rels = l;

    if (sourceTable != null) {
      rels = l.where((rel) => rel.sourceTable == sourceTable).toList();
      if (rels.length == 1) return rels.first;

      if (rels.isEmpty) {
        var sourceTableSimple = StringUtils.toLowerCaseSimpleCached(
          sourceTable,
        );

        rels = l
            .where(
              (rel) =>
                  StringUtils.toLowerCaseSimpleCached(rel.sourceTable) ==
                  sourceTableSimple,
            )
            .toList();

        if (rels.length == 1) return rels.first;
      }
    }

    // Expects to have the field in the relationship table name:
    if (sourceField != null) {
      var sourceFieldSimpleUnderscored =
          StringUtils.toLowerCaseSimpleUnderscored(sourceField);

      var rels1 = rels
          .where(
            (rel) =>
                StringUtils.toLowerCaseSimpleUnderscored(rel.relationshipTable)
                    .contains(sourceFieldSimpleUnderscored),
          )
          .toList();

      if (rels1.length == 1) return rels1.first;

      var sourceFieldSimple = StringUtils.toLowerCaseSimpleUnderscored(
        sourceField,
      );

      if (rels1.isEmpty) {
        rels1 = rels
            .where(
              (rel) =>
                  StringUtils.toLowerCaseSimpleCached(rel.relationshipTable)
                      .contains(sourceFieldSimple),
            )
            .toList();
      }

      var relsNames = StringUtils.trimEqualitiesMap(
        rels1.map((e) => e.relationshipTable).toList(),
        delimiter: '_',
        normalizer: (s) => StringUtils.toLowerCaseSimpleUnderscored(s),
        validator: (s) =>
            !StringUtils.toLowerCaseSimpleCached(s).contains(sourceFieldSimple),
      );

      var relsNamesSimple = relsNames.map(
        (key, value) =>
            MapEntry(key, StringUtils.toLowerCaseSimpleCached(value)),
      );

      var rels2 = rels1.where((rel) {
        var f = relsNamesSimple[rel.relationshipTable]!;
        return f.contains(sourceFieldSimple);
      }).toList();

      if (rels2.length == 1) return rels2.first;

      var rels3 = rels1.where((rel) {
        var f = relsNamesSimple[rel.relationshipTable]!;
        return f == sourceFieldSimple;
      }).toList();

      if (rels3.length == 1) return rels3.first;

      if (rels1.length > 1) {
        rels1.sort(
          (a, b) =>
              a.relationshipTable.length.compareTo(b.relationshipTable.length),
        );
        var short = rels.first;
        return short;
      }
    }

    if (rels.isEmpty) {
      rels = l;
    }

    throw StateError(
      "Ambiguous relationship tables for ${sourceTable ?? '?'}.${sourceField ?? '?'} -> ${targetTable ?? '?'}:\n"
      "${rels.map((r) => ' -- $r\n').join('\n')}\n",
    );
  }

  static final TableFieldReference _tableFieldReferenceDummy =
      TableFieldReference._dummy;

  final Map<String, TableFieldReference> _fieldsReferencedTablesResolved =
      <String, TableFieldReference>{};

  /// Returns a [TableFieldReference] from [_fieldsReferencedTables] with a resolved [fieldKey].
  /// See [resolveTableFieldName].
  TableFieldReference? getFieldReferencedTable(String fieldKey) {
    var resolvedRef = _fieldsReferencedTablesResolved[fieldKey];
    if (resolvedRef != null) {
      return identical(resolvedRef, _tableFieldReferenceDummy)
          ? null
          : resolvedRef;
    }

    var ref = _getFieldReferencedTableImpl(fieldKey);

    _fieldsReferencedTablesResolved[fieldKey] =
        ref ?? _tableFieldReferenceDummy;

    return ref;
  }

  TableFieldReference? _getFieldReferencedTableImpl(String fieldKey) {
    var ref = _fieldsReferencedTables[fieldKey];
    if (ref != null) return ref;

    var resolvedName = resolveTableFieldName(fieldKey);
    if (resolvedName == null || fieldKey == resolvedName) return null;

    ref = _fieldsReferencedTables[resolvedName];
    return ref;
  }

  /// Resolves [key] to a matching field in [fieldsNames].
  String? resolveTableFieldName(String key) {
    if (fieldsNames.contains(key)) {
      return key;
    }

    var keyLC = fieldToLCKey(key);
    var keySimple = fieldToSimpleKey(key);

    for (var name in fieldsNames) {
      var nameLC = fieldToLCKey(name);
      if (nameLC == keyLC) {
        return name;
      }

      var nameSimple = fieldToSimpleKey(name);
      if (nameSimple == keySimple) {
        return name;
      }
    }

    return null;
  }

  @override
  String toString() {
    var constraintNotPrimary = constraints
        .where((e) => e is! TablePrimaryKeyConstraint)
        .toList();

    return 'TableScheme{name: $name, '
        'idFieldName: $idFieldName, '
        'fieldsTypes: $fieldsTypes, '
        'fieldsReferencedTables: $_fieldsReferencedTables, '
        'relationshipTables: $_relationshipTables}${constraintNotPrimary.isNotEmpty ? '\n-- ${constraintNotPrimary.join('\n-- ')}' : ''}';
  }
}

/// Base class for table constraints.
abstract class TableConstraint implements Comparable<TableConstraint> {
  /// The constraint filed/column name.
  final String field;

  TableConstraint(this.field);

  /// The constraint priority to use in sorting.
  int get priority;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TableConstraint &&
          runtimeType == other.runtimeType &&
          field == other.field;

  @override
  int get hashCode => field.hashCode;

  @override
  int compareTo(TableConstraint other) {
    var cmp = priority.compareTo(other.priority);
    if (cmp == 0) {
      cmp = field.compareTo(other.field);
    }
    return cmp;
  }
}

extension IterableTableConstraintExtension on Iterable<TableConstraint> {
  List<String> toFields({Map<String, String?>? fieldMap}) {
    var fields = map((e) => e.field);
    if (fieldMap != null) {
      fields = fields.map((f) => fieldMap[f] ?? f);
    }
    return fields.toList();
  }
}

/// Table primary key field constraint.
class TablePrimaryKeyConstraint extends TableConstraint {
  TablePrimaryKeyConstraint(super.field);

  @override
  int get priority => 0;

  @override
  String toString() => 'TablePrimaryKeyConstraint($field)';
}

/// Unique field constraint.
class TableUniqueConstraint extends TableConstraint {
  TableUniqueConstraint(super.field);

  @override
  int get priority => 1;

  @override
  String toString() => 'TableUniqueConstraint($field)';
}

/// Table enum field constraint.
class TableEnumConstraint extends TableConstraint {
  /// The possible values of the enum.
  final Set<String> values;

  TableEnumConstraint(super.field, Iterable<String> values)
    : values = values.toSet();

  @override
  int get priority => 2;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      super == other &&
          other is TableEnumConstraint &&
          runtimeType == other.runtimeType &&
          SetEquality<String>().equals(values, other.values);

  @override
  int get hashCode => super.hashCode ^ SetEquality<String>().hash(values);

  @override
  String toString() => 'TableEnumConstraint($field)$values';
}

/// Base class for [TableScheme] providers.
abstract class SchemeProvider {
  final Map<String, TableScheme> _tablesSchemes = <String, TableScheme>{};

  final Map<String, Completer<TableScheme?>> _tablesSchemesResolving =
      <String, Completer<TableScheme?>>{};

  TableScheme? getTableSchemeIfLoaded(String table) {
    return _tablesSchemes[table];
  }

  /// Returns a [TableScheme] for [table].
  /// Calls [getTableSchemeImpl] handling asynchronous calls.
  /// - [contextID] should be [Expando] compatible. It informs that other
  ///   calls to [getTableScheme] are in the same context and could have
  ///   shared internal caches for the same [contextID] instance.
  FutureOr<TableScheme?> getTableScheme(
    String table, {
    TableRelationshipReference? relationship,
    Object? contextID,
  }) {
    var tablesScheme = _tablesSchemes[table];
    if (tablesScheme != null) return tablesScheme;

    var resolving = _tablesSchemesResolving[table];
    if (resolving != null) {
      return resolving.future;
    }

    var completer = Completer<TableScheme?>();
    _tablesSchemesResolving[table] = completer;

    var ret = getTableSchemeImpl(table, relationship, contextID: contextID);

    return ret.resolveMapped((tablesScheme) {
      if (tablesScheme != null) {
        _tablesSchemes[table] = tablesScheme;
      }

      completer.complete(tablesScheme);
      _tablesSchemesResolving.remove(table);

      return tablesScheme;
    });
  }

  /// Implementation that returns a [TableScheme] for [table].
  /// - [contextID] should be [Expando] compatible. It informs that other
  ///   calls to [getTableSchemeImpl] are in the same context and could have
  ///   shared internal caches for the same [contextID] instance.
  FutureOr<TableScheme?> getTableSchemeImpl(
    String table,
    TableRelationshipReference? relationship, {
    Object? contextID,
  });

  /// Selects the `ID` field name from [primaryKeyCandidates] candidates:
  String selectIDFieldName(String table, List<String> primaryKeyCandidates) {
    if (primaryKeyCandidates.isEmpty) {
      return 'id';
    }

    if (primaryKeyCandidates.length == 1) {
      return primaryKeyCandidates.first;
    }

    var idField = _selectIDFieldNameFromMultiple(table, primaryKeyCandidates);

    _logSchemeProvider.info(
      "Multiple PRIMARY KEY candidates for ID field at table `$table`> picked `$idField` from $primaryKeyCandidates",
    );

    return idField;
  }

  String _selectIDFieldNameFromMultiple(
    String table,
    List<String> primaryFieldsCandidates,
  ) {
    for (var pk in primaryFieldsCandidates) {
      if (equalsIgnoreAsciiCase(pk, 'id')) {
        return pk;
      }
    }

    var pk = primaryFieldsCandidates.firstWhereOrNull(
      (k) => k.toLowerCase().endsWith('_id'),
    );
    if (pk != null) return pk;

    var possibleIDFields = ['code', 'serial'];

    for (var k in possibleIDFields) {
      for (var pk in primaryFieldsCandidates) {
        if (equalsIgnoreAsciiCase(pk, k)) {
          return pk;
        }
      }
    }

    return primaryFieldsCandidates.first;
  }

  final Map<String, Map<String, Type>> _tablesFieldsTypes =
      <String, Map<String, Type>>{};

  /// Returns a [TableScheme.fieldsTypes] for [table].
  FutureOr<Map<String, Type>?> getTableFieldsTypes(String table) {
    var prev = _tablesFieldsTypes[table];
    if (prev != null) return prev;

    var tableSchemeLoaded = getTableSchemeIfLoaded(table);
    if (tableSchemeLoaded != null) {
      var fieldsTypes = tableSchemeLoaded.fieldsTypes;
      return notifyTableFieldTypes(table, fieldsTypes);
    }

    return getTableFieldsTypesImpl(table).resolveMapped((fieldsTypes) {
      if (fieldsTypes != null) {
        return notifyTableFieldTypes(table, fieldsTypes);
      } else {
        return null;
      }
    });
  }

  FutureOr<Map<String, Type>?> getTableFieldsTypesImpl(String table);

  Map<String, Type> notifyTableFieldTypes(
    String table,
    Map<String, Type> fieldsTypes,
  ) {
    return _tablesFieldsTypes.putIfAbsent(
      table,
      () => Map<String, Type>.unmodifiable(fieldsTypes),
    );
  }

  /// Disposes a [TableScheme] for [table]. Forces refresh of previous scheme.
  /// With [fieldsTypes], also its fields types ([getTableFieldsTypes]), e.g.
  /// after a migration changed its columns.
  TableScheme? disposeTableSchemeCache(
    String table, {
    bool fieldsTypes = false,
  }) {
    if (fieldsTypes) _tablesFieldsTypes.remove(table);
    return _tablesSchemes.remove(table);
  }

  /// Disposes all the loaded [TableScheme]s (see [disposeTableSchemeCache]),
  /// e.g. the referenced and relationship tables too, after a migration.
  void disposeTablesSchemesCaches({bool fieldsTypes = false}) {
    var tables = {
      ..._tablesSchemes.keys,
      if (fieldsTypes) ..._tablesFieldsTypes.keys,
    };
    for (var table in tables) {
      disposeTableSchemeCache(table, fieldsTypes: fieldsTypes);
    }
  }

  /// Returns the table name for [entityRepository].
  String getTableForEntityRepository(EntityRepository entityRepository) {
    if (entityRepository is DBSQLEntityRepository) {
      return entityRepository.tableName;
    } else {
      return entityRepository.name;
    }
  }

  /// Returns a [TableScheme] for [entityRepository].
  FutureOr<TableScheme?> getTableSchemeForEntityRepository(
    EntityRepository entityRepository, {
    Object? contextID,
  }) {
    var table = getTableForEntityRepository(entityRepository);
    return getTableScheme(table, contextID: contextID);
  }

  /// Returns the table name for [type].
  FutureOr<String?> getTableForType(TypeInfo type);

  /// Returns a [TableScheme] for [type].
  FutureOr<TableScheme?> getTableSchemeForType(TypeInfo type) {
    return getTableForType(type).resolveMapped((table) {
      if (table == null) return null;
      return getTableScheme(table);
    });
  }

  /// Returns `true` if [field] of the entity or table [entityOrTableName] is
  /// stored encrypted (`EntityField.encrypted()`): a query condition on it can
  /// only test `null` or `''` (each encryption of a value is different). Used
  /// by `ConditionSQLEncoder.keyFieldToSQL` and `keyFieldReferenceToSQL`.
  /// Default: `false` (overridden by `DBAdapter`).
  bool isEncryptedField(String entityOrTableName, String field) => false;

  /// Returns the [type] for the [field] at [tableName] or by [entityName].
  FutureOr<TypeInfo?> getFieldType(
    String field, {
    String? entityName,
    String? tableName,
  });

  /// Returns the [entity] ID for [entityName], [tableName] or [entityType].
  Object? getEntityID(
    Object entity, {
    String? entityName,
    String? tableName,
    Type? entityType,
    EntityHandler? entityHandler,
  });
}

/// An encoding context for [ConditionEncoder].
class EncodingContext {
  /// The main entity for [ConditionEncoder].
  String entityName;

  Object? parameters;

  List? positionalParameters;

  Map<String, Object?>? namedParameters;

  Map<String, Object?>? encodingParameters;

  Transaction? transaction;

  String? tableName;

  String? tableFieldID;

  /// The context of this sub-context, if any (see [EncodingContext.sub]).
  final EncodingContext? parent;

  EncodingContext(
    this.entityName, {
    this.parameters,
    this.positionalParameters,
    this.namedParameters,
    this.transaction,
    this.tableName,
    this.tableFieldID,
  }) : parent = null,
       parametersPlaceholders = <String, dynamic>{};

  /// A sub-context of [parent], to encode a part of its condition apart (e.g.
  /// in a subquery): its own output, tables aliases (starting with the
  /// [parent]'s) and referenced tables, but the same parameters and
  /// placeholders (and encoding parameters) as the [parent].
  EncodingContext.sub(EncodingContext this.parent)
    : entityName = parent.entityName,
      parameters = parent.parameters,
      positionalParameters = parent.positionalParameters,
      namedParameters = parent.namedParameters,
      encodingParameters = (parent.encodingParameters ??= <String, Object?>{}),
      transaction = parent.transaction,
      tableName = parent.tableName,
      tableFieldID = parent.tableFieldID,
      parametersPlaceholders = parent.parametersPlaceholders {
    tableAliases.addAll(parent!.tableAliases);
  }

  /// The root context (without a [parent]).
  EncodingContext get root => parent?.root ?? this;

  /// The encoded parameters placeholders and values (shared with a [parent]).
  final Map<String, dynamic> parametersPlaceholders;

  /// The placeholders whose comparison was written as `IS NULL`/`IS NOT NULL`
  /// instead of as the placeholder itself. Only these can end up resolved but
  /// unreferenced, so only these are worth looking for in the output.
  ///
  /// Left null while empty: the common encoding compares nothing against null,
  /// and allocating a `Set` per encoded condition is not free.
  Set<String>? _nullInlinedPlaceholders;

  /// Marks [parameterKey] as having been written as SQL `NULL` inline (in the
  /// [root] context).
  void markPlaceholderInlinedAsNull(String parameterKey) =>
      (root._nullInlinedPlaceholders ??= <String>{}).add(parameterKey);

  /// The keys marked by [markPlaceholderInlinedAsNull] (in the [root]
  /// context).
  Iterable<String> get nullInlinedPlaceholders =>
      root._nullInlinedPlaceholders ?? const <String>{};

  /// The table aliases used in the encoded output.
  final Map<String, String> tableAliases = <String, String>{};

  final StringBuffer output = StringBuffer();

  /// The referenced tables fields in the encoded [Condition].
  final Set<TableFieldReference> _fieldsReferencedTables =
      <TableFieldReference>{};

  Set<TableFieldReference> get fieldsReferencedTables =>
      UnmodifiableSetView(_fieldsReferencedTables);

  /// The [Condition]s of each used [TableFieldReference].
  final Map<TableFieldReference, List<Condition>> _fieldReferencesConditions =
      {};

  void addFieldReference(TableFieldReference ref, Condition? c) {
    _fieldsReferencedTables.add(ref);

    if (c != null) {
      var l = _fieldReferencesConditions[ref] ??= [];
      l.add(c);
    }
  }

  /// The [Condition]s that need an outer join although [Condition.isInner]
  /// (known only once encoded, with the parameters' values: a comparison
  /// with `null`, which also matches a missing related entity).
  final Set<Condition> _outerConditions = Set<Condition>.identity();

  /// Marks [c] as needing an outer join (see [isInnerFieldReference]).
  void markOuterCondition(Condition c) => _outerConditions.add(c);

  bool _isInnerCondition(Condition c) =>
      c.isInner && !_outerConditions.contains(c);

  bool isInnerFieldReference(TableFieldReference ref) {
    var l = _fieldReferencesConditions[ref];
    return l?.every(_isInnerCondition) ?? true;
  }

  /// The relationship tables fields in the encoded [Condition].
  final Map<String, TableRelationshipReference> _relationshipTables =
      <String, TableRelationshipReference>{};

  Map<String, TableRelationshipReference> get relationshipTables =>
      UnmodifiableMapView(_relationshipTables);

  /// The [Condition]s of each used [TableRelationshipReference].
  final Map<TableRelationshipReference, List<Condition>>
  _relationshipsConditions = {};

  void addRelationshipTable(
    String tableName,
    TableRelationshipReference relationship,
    Condition? c,
  ) {
    _relationshipTables[tableName] ??= relationship;

    if (c != null) {
      var l = _relationshipsConditions[relationship] ??= [];
      l.add(c);
    }
  }

  bool isInnerRelationshipTable(TableRelationshipReference relationship) {
    var l = _relationshipsConditions[relationship];
    return l?.every(_isInnerCondition) ?? true;
  }

  String get tableNameOrEntityName => tableName ?? entityName;

  String get outputString => output.toString();

  Map<String, List<TableFieldReference>> get referencedTablesFields =>
      _fieldsReferencedTables.groupListsBy((e) => e.targetTable);

  void write(Object o) => output.write(o);

  static final RegExp _regExpTableNameDelimiter = RegExp(r'_+');

  String resolveEntityAlias(String entityName) {
    var alias = tableAliases[entityName];
    if (alias != null) {
      return alias;
    }

    var allAliases = tableAliases.values.toSet();

    if (entityName.isEmpty) {
      return _resolveEntityAliasDefault(entityName, allAliases);
    }

    var entityNameLC = entityName.toLowerCase().trim();

    var length = entityNameLC.length;

    List<String>? entityNameParts;

    for (var sz = 2; sz <= length; ++sz) {
      alias = entityNameLC.substring(0, sz);
      if (!allAliases.contains(alias) && isValidAlias(alias)) {
        tableAliases[entityName] = alias;
        return alias;
      }

      if (sz == 2) {
        entityNameParts ??= entityNameLC.split(_regExpTableNameDelimiter);

        if (entityNameParts.length > 1) {
          for (var partSz = 1; partSz < 3; ++partSz) {
            var aliasFromParts = entityNameParts
                .map((w) => w.substring(0, math.min(partSz, w.length)))
                .join('_');

            if (!allAliases.contains(aliasFromParts) &&
                isValidAlias(aliasFromParts)) {
              alias = aliasFromParts;
              tableAliases[entityName] = alias;
              return alias;
            }
          }
        }
      }
    }

    var c0 = entityName.substring(0, 1);

    alias = _resolveEntityAliasByPrefix(entityName, allAliases, c0, 9);
    if (alias != null) return alias;

    alias = _resolveEntityAliasByPrefix(entityName, allAliases, 't', 9);
    if (alias != null) return alias;

    return _resolveEntityAliasDefault(entityName, allAliases);
  }

  String _resolveEntityAliasDefault(String entityName, Set<String> allAliases) {
    var alias = _resolveEntityAliasByPrefix(
      entityName,
      allAliases,
      'alias',
      1000,
    );
    if (alias == null) {
      throw StateError("Can't resolve entity alias: $entityName");
    }
    return alias;
  }

  String? _resolveEntityAliasByPrefix(
    String entityName,
    Set<String> allAliases,
    String prefix,
    int limit,
  ) {
    if (prefix.isEmpty) return null;

    for (var i = 1; i <= limit; ++i) {
      var alias = '$prefix$i';
      if (!allAliases.contains(alias)) {
        tableAliases[entityName] = alias;
        return alias;
      }
    }

    return null;
  }

  bool isValidAlias(String alias) => !isReservedWord(alias);

  /// The words that can't be a generated table alias (see [isReservedWord]):
  /// SQL keywords and function names an alias could collide with.
  static const Set<String> _reservedAliases = {
    'as',
    'eq',
    'by',
    'null',
    'not',
    'def',
    'sum',
    'add',
    'from',
    'default',
    'alias',
    'equals',
    'count',
    'order',
    'table',
    'column',
    'select',
    'alter',
    'drop',
    'delete',
    'sql',
    'empty',
  };

  bool isReservedWord(String alias) => _reservedAliases.contains(alias);

  String addEncodingParameter(
    String suggestedKey,
    Object? value, {
    String parameterPrefix = 'param_',
  }) {
    var encodingParameters = (this.encodingParameters ??= <String, Object?>{});

    var namedParameters = this.namedParameters;
    if (namedParameters == null || !namedParameters.containsKey(suggestedKey)) {
      encodingParameters[suggestedKey] = value;
      return suggestedKey;
    }

    for (var i = 0; i < 1000; ++i) {
      var k = i == 0
          ? '$parameterPrefix$suggestedKey'
          : '$parameterPrefix$suggestedKey$i';

      if (!namedParameters.containsKey(k)) {
        encodingParameters[k] = value;
        return k;
      }
    }

    throw StateError("Can't create encoding parameter: $suggestedKey = $value");
  }

  /// The value of [parameter], resolved with all the parameters of this
  /// context ([parameters], [positionalParameters], [namedParameters] and
  /// [encodingParameters]).
  Object? parameterValue(ConditionParameter parameter) => parameter.getValue(
    parameters: parameters,
    positionalParameters: positionalParameters,
    namedParameters: namedParameters,
    encodingParameters: encodingParameters,
  );
}

/// Base class to encode [Condition].
abstract class ConditionEncoder {
  final SchemeProvider? schemeProvider;

  ConditionEncoder([this.schemeProvider]);

  FutureOr<EncodingContext> encode(
    Condition condition,
    String entityName, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    String? tableName,
    String? tableFieldID,
  }) {
    var context = EncodingContext(
      entityName,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      tableName: tableName,
      tableFieldID: tableFieldID,
    );

    if (condition is ConditionANY) {
      return context;
    }

    bool rootIsGroup;

    if (condition is GroupCondition) {
      rootIsGroup = true;

      if (condition.conditions.isEmpty) {
        return context;
      } else if (condition.conditions.length == 1 &&
          condition.conditions.first is ConditionANY) {
        return context;
      }
    } else {
      rootIsGroup = false;
      context.write(groupOpener);
    }

    var ret = encodeCondition(condition, context);

    return ret.resolveMapped((s) {
      if (!rootIsGroup) {
        s.write(groupCloser);
      }

      pruneUnusedParametersPlaceholders(context);

      return context;
    });
  }

  /// Drops the placeholders that the encoded output never references.
  ///
  /// A null compared with `==`/`!=` is written as `IS NULL`/`IS NOT NULL`
  /// rather than as the placeholder, which leaves its parameter resolved but
  /// unmentioned by the statement. PostgreSQL rejects a statement carrying
  /// variables it does not use, so the entry has to go.
  ///
  /// Only a placeholder rewritten that way can become unreferenced, so a
  /// condition that compares nothing against null returns here immediately —
  /// without materializing the output or scanning it.
  void pruneUnusedParametersPlaceholders(EncodingContext context) {
    var nullInlined = context.nullInlinedPlaceholders;
    if (nullInlined.isEmpty) return;

    var parametersPlaceholders = context.parametersPlaceholders;
    if (parametersPlaceholders.isEmpty) return;

    // Resolved lazily: a marked key may still be referenced by another
    // operator, and then there is nothing to scan for.
    String? output;

    for (var key in nullInlined) {
      if (!parametersPlaceholders.containsKey(key)) continue;

      output ??= context.outputString;

      if (!_isPlaceholderInOutput(output, parameterPlaceholder(key))) {
        parametersPlaceholders.remove(key);
      }
    }
  }

  static bool _isPlaceholderInOutput(String output, String placeholder) {
    for (var i = output.indexOf(placeholder); i >= 0;) {
      var end = i + placeholder.length;

      // A longer placeholder that merely starts with this one is a different
      // parameter: `@level` vs. `@level_0`, the indexed form used for lists.
      if (end >= output.length || !_isPlaceholderChar(output.codeUnitAt(end))) {
        return true;
      }

      i = output.indexOf(placeholder, i + 1);
    }

    return false;
  }

  static bool _isPlaceholderChar(int c) =>
      (c >= 0x30 && c <= 0x39) || // 0-9
      (c >= 0x41 && c <= 0x5a) || // A-Z
      (c >= 0x61 && c <= 0x7a) || // a-z
      c == 0x5f; // _

  FutureOr<EncodingContext> encodeCondition(
    Condition c,
    EncodingContext context,
  ) {
    if (c is KeyCondition) {
      return encodeKeyCondition(c, context);
    } else if (c is GroupCondition) {
      return encodeGroupCondition(c, context);
    } else if (c is ConditionID) {
      return encodeIDCondition(c, context);
    } else if (c is ConditionIdIN) {
      return encodeIDConditionIN(c, context);
    } else if (c is ConditionANY) {
      return context;
    } else if (c is ConditionNOT) {
      return encodeConditionNOT(c, context);
    } else {
      throw ConditionEncodingError("$c");
    }
  }

  /// Encodes a [ConditionNOT]. Not abstract, for the existing subclasses:
  /// throws a [ConditionEncodingError] if not overridden.
  FutureOr<EncodingContext> encodeConditionNOT(
    ConditionNOT c,
    EncodingContext context,
  ) => throw ConditionEncodingError(
    'Negated conditions not supported by $runtimeType: $c',
  );

  FutureOr<EncodingContext> encodeIDCondition(
    ConditionID c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeIDConditionIN(
    ConditionIdIN c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeGroupCondition(
    GroupCondition c,
    EncodingContext context,
  ) {
    if (c is GroupConditionAND) {
      return encodeGroupConditionAND(c, context);
    } else if (c is GroupConditionOR) {
      return encodeGroupConditionOR(c, context);
    } else {
      throw ConditionEncodingError("$c");
    }
  }

  String get groupOpener;

  String get groupCloser;

  String get groupOperatorAND;

  String get groupOperatorOR;

  FutureOr<EncodingContext> encodeGroupConditionAND(
    GroupConditionAND c,
    EncodingContext context,
  ) => encodeGroupConditionOperator(c, context, groupOperatorAND);

  FutureOr<EncodingContext> encodeGroupConditionOR(
    GroupConditionOR c,
    EncodingContext context,
  ) => encodeGroupConditionOperator(c, context, groupOperatorOR);

  FutureOr<EncodingContext> encodeGroupConditionOperator(
    GroupCondition c,
    EncodingContext context,
    String operator,
  ) {
    var conditions = c.conditions;
    var length = conditions.length;

    if (length == 0) {
      return context;
    }

    if (length == 1) {
      var c1 = conditions.first;
      return encodeCondition(c1, context);
    }

    context.write(groupOpener);

    // One after another: a condition writes to the shared output when it's
    // resolved (possibly asynchronously, e.g. a `TableScheme` not cached yet),
    // so the next one (and its operator) can only start after it.
    var ret = encodeCondition(conditions.first, context);

    for (var c2 in conditions.skip(1)) {
      ret = ret.resolveMapped((s) {
        s.write(operator);
        return encodeCondition(c2, context);
      });
    }

    return ret.resolveMapped((s) {
      s.write(groupCloser);
      return s;
    });
  }

  FutureOr<EncodingContext> encodeKeyCondition(
    KeyCondition c,
    EncodingContext context,
  ) {
    if (c is KeyConditionEQ) {
      return encodeKeyConditionEQ(c, context);
    } else if (c is KeyConditionNotEQ) {
      return encodeKeyConditionNotEQ(c, context);
    } else if (c is KeyConditionIN) {
      return encodeKeyConditionIN(c, context);
    } else if (c is KeyConditionNotIN) {
      return encodeKeyConditionNotIN(c, context);
    } else if (c is KeyConditionGreaterThan) {
      return encodeKeyConditionGreaterThan(c, context);
    } else if (c is KeyConditionGreaterThanOrEqual) {
      return encodeKeyConditionGreaterThanOrEqual(c, context);
    } else if (c is KeyConditionLessThan) {
      return encodeKeyConditionLessThan(c, context);
    } else if (c is KeyConditionLessThanOrEqual) {
      return encodeKeyConditionLessThanOrEqual(c, context);
    } else if (c is KeyConditionRegExp) {
      return encodeKeyConditionRegExp(c, context);
    } else {
      throw ConditionEncodingError("$c");
    }
  }

  FutureOr<EncodingContext> encodeKeyConditionEQ(
    KeyConditionEQ c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionNotEQ(
    KeyConditionNotEQ c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionIN(
    KeyConditionIN c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionNotIN(
    KeyConditionNotIN c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionGreaterThan(
    KeyConditionGreaterThan c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionGreaterThanOrEqual(
    KeyConditionGreaterThanOrEqual c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionLessThan(
    KeyConditionLessThan c,
    EncodingContext context,
  );

  FutureOr<EncodingContext> encodeKeyConditionLessThanOrEqual(
    KeyConditionLessThanOrEqual c,
    EncodingContext context,
  );

  /// Encodes a [KeyConditionRegExp]. Not abstract, for the existing
  /// subclasses: throws a [ConditionEncodingError] if not overridden.
  FutureOr<EncodingContext> encodeKeyConditionRegExp(
    KeyConditionRegExp c,
    EncodingContext context,
  ) => throw ConditionEncodingError(
    'Regexp conditions not supported by $runtimeType: $c',
  );

  FutureOr<EncodingValue<String, Object?>> resolveParameterValue(
    String valueKey,
    ConditionParameter value,
    EncodingContext context,
    Type? valueType, {
    bool valueAsList = false,
  }) {
    var placeholders = context.parametersPlaceholders;

    if (valueAsList) {
      return _resolveParameterValueImpl(
        value,
        context,
        valueType,
        true,
      ).resolveMapped((values) {
        var list = values is List
            ? values
            : (values is Iterable ? values.toList(growable: false) : [values]);

        // A key already holding other values (e.g. `id =~ ? && id !~ ?`,
        // both keyed by the field `id`) can't be reused:
        bool sameValues(String k) => list.indexed.every((e) {
          var ki = parameterPlaceholderIndexKey(k, e.$1);
          return !placeholders.containsKey(ki) || placeholders[ki] == e.$2;
        });

        var listKey = sameValues(valueKey)
            ? valueKey
            : newParameterKey(context, valueKey, accept: sameValues);

        var placeHolders = list.mapIndexed((i, v) {
          var k = parameterPlaceholderIndexKey(listKey, i);
          placeholders[k] ??= v;
          var placeholder = parameterPlaceholder(k);
          return EncodingPlaceholderIndex(
            listKey,
            valueType,
            placeholder,
            i,
            encodeEncodingPlaceholderIndex,
          );
        }).toList();

        return EncodingValueList(
          listKey,
          valueType,
          placeHolders,
          encodeEncodingValueList,
        );
      });
    } else {
      return _resolveParameterValueImpl(
        value,
        context,
        valueType,
        false,
      ).resolveMapped((val) {
        // A key already holding another value (e.g. `id > ? && id < ?`, both
        // keyed by the field `id`) can't be reused:
        var key =
            !placeholders.containsKey(valueKey) || placeholders[valueKey] == val
            ? valueKey
            : newParameterKey(context, valueKey);

        placeholders[key] ??= val;

        return EncodingPlaceholder(
          key,
          valueType,
          parameterPlaceholder(key),
          encodeEncodingPlaceholder,
        );
      });
    }
  }

  /// A parameter key, from [prefix], not used by the [context]'s
  /// placeholders (nor as an `IN` list key) nor named parameters:
  /// `prefix`, `prefix_1`, `prefix_2`... Or, the first one that [accept]s.
  String newParameterKey(
    EncodingContext context,
    String prefix, {
    bool Function(String key)? accept,
  }) {
    var placeholders = context.parametersPlaceholders;
    var namedParameters = context.namedParameters;

    for (var i = 0; ; ++i) {
      var k = i == 0 ? prefix : '${prefix}_$i';

      if (i > 0 && accept != null && accept(k)) return k;

      if (!placeholders.containsKey(k) &&
          !placeholders.containsKey(parameterPlaceholderIndexKey(k, 0)) &&
          (namedParameters == null || !namedParameters.containsKey(k))) {
        return k;
      }
    }
  }

  FutureOr<Object?> _resolveParameterValueImpl(
    ConditionParameter value,
    EncodingContext context,
    Type? valueType,
    bool valueAsList,
  ) {
    var paramValue = context.parameterValue(value);

    // Not a regexp pattern parameter (`/?/`), which `encodeKeyConditionRegExp`
    // resolves: a `RegExp` here would be compared as its text.
    ConditionParameter.checkNotRegExpValue(paramValue, deep: true);

    if (valueType != null) {
      return resolveValueToType(
        paramValue,
        valueType,
        valueAsList: valueAsList,
      );
    } else {
      return paramValue;
    }
  }

  FutureOr<Object?> resolveValueToType(
    Object? value,
    Type valueType, {
    bool valueAsList = false,
  }) {
    // A reference (as a parameter) is compared by its ID(s):
    if (value is EntityReference) {
      value = value.id;
    } else if (value is EntityReferenceList) {
      value = value.ids ?? const [];
    }

    if (valueAsList) {
      if (value == null) {
        // A `null` element of a list is `[null]` (`x =~ [null]` is `IS NULL`).
        // `x =~ null` and a single `null` parameter don't get here: they're
        // an empty set (see `ConditionSQLEncoder._isNullParameterSet` and
        // `KeyConditionINBase.valuesAsList`).
        return [null];
      } else if (value is Iterable) {
        var list = value
            .map((v) => _resolveValueToTypeCompatibleImpl(v, valueType))
            .toList(growable: false)
            .resolveAll();
        return list;
      } else {
        var list = _resolveValueToTypeCompatibleImpl(
          value,
          valueType,
        ).resolveMapped((val) => [val]);
        return list;
      }
    } else {
      return _resolveValueToTypeCompatibleImpl(value, valueType);
    }
  }

  FutureOr<Object?> _resolveValueToTypeCompatibleImpl(
    Object? value,
    Type valueType,
  ) {
    value = _resolveValueToTypeImpl(value, valueType);
    value = resolveValueToCompatibleType(value);
    return value;
  }

  FutureOr<Object?> resolveValueToCompatibleType(Object? value) {
    return value;
  }

  FutureOr<Object?> _resolveValueToTypeImpl(Object? value, Type valueType) {
    // `late`: computed once, and only if needed (the early returns below
    // don't need it).
    late final valueTypeInfo = TypeInfo.from(valueType);

    // A list as a single value (`== [x]` is `== x`), unless the field is a
    // list itself (a `List<String>`, a `Uint8List`: compared as a whole):
    // first, so its element is resolved as a value (an enum by its name, an
    // entity by its ID), not the list as text.
    if (value is Iterable && value is! TypedData && !valueTypeInfo.isIterable) {
      var list = value.toList();
      if (list.isEmpty) return null;
      if (list.length == 1) value = list.first;
    }

    // A reference (an element of a parameter's list) is its ID:
    if (value is EntityReference) value = value.id;

    if (value == null) {
      return null;
    }

    if (value.runtimeType == valueType) {
      return value;
    }

    if (value is Enum) {
      if (valueType == String) {
        return value.name;
      } else if (valueType == int || valueType == num) {
        return value.index;
      } else if (valueType == double) {
        return value.index.toDouble();
      } else if (valueType == BigInt) {
        return value.index.toBigInt();
      }
    }

    // A `DECIMAL` column (a `Decimal` field) has no `TypeParser`: a number or
    // a decimal `String` (`roles.value == "1.5"`) would be resolved as an
    // entity ID below (`null`, so `IS NULL`).
    if (valueType == Decimal || valueType == DynamicNumber) {
      if (value is DynamicNumber) return value;
      if (value is num) return Decimal.fromNum(value);
      if (value is String) {
        var d = Decimal.from(value.trim());
        if (d != null) return d;
      }
    }

    var schemeProvider = this.schemeProvider;

    // An entity compared with an ID column (a `String`/`int` relationship
    // column, e.g. a to-one without a foreign key): its ID, not the
    // entity's text (parsed below as a `String`).
    if (schemeProvider != null &&
        TypeParser.isPrimitiveType(valueType) &&
        !TypeParser.isPrimitiveValue(value) &&
        value is! Iterable &&
        value is! Map &&
        value is! Enum &&
        value is! DateTime &&
        value is! DynamicNumber) {
      var entityID = schemeProvider.getEntityID(
        value,
        entityType: value.runtimeType,
      );
      if (entityID != null) value = entityID;
    }

    var valueParser = TypeParser.parserForTypeInfo(valueTypeInfo);
    if (valueParser != null) {
      if (value is Iterable && valueTypeInfo.isPrimitiveType) {
        var list = value.asList;
        var listLength = list.length;

        if (listLength == 0) {
          return null;
        } else if (listLength == 1) {
          value = list.first;
        } else {
          throw ArgumentError(
            "Can't resolve a `List` with mutiple values to a primitive type: $valueTypeInfo >> $value",
          );
        }
      }

      if (value == null) return null;

      var parsedValue = valueParser(value);
      if (parsedValue != null) {
        return parsedValue;
      }
    }

    if (schemeProvider != null) {
      if (!TypeParser.isPrimitiveType(valueType)) {
        // (A list as a single entity, `[]` or `[x]`, was unwrapped at the
        // top.)

        // An ID (a primitive value, e.g. a `String` ID) for an entity type:
        // already the entity's ID.
        if (TypeParser.isPrimitiveValue(value)) return value;

        var entityID = schemeProvider.getEntityID(value, entityType: valueType);
        return entityID;
      } else {
        var entityID = schemeProvider.getEntityID(
          value,
          entityType: value.runtimeType,
        );
        return entityID;
      }
    } else {
      return value;
    }
  }

  String encodeEncodingValueNull(EncodingValueNull<String> p) => 'null';

  String encodeEncodingValuePrimitive(
    EncodingValuePrimitive<String, Object?> p,
  ) => p.resolvedValue.toString();

  String encodeEncodingValueText(EncodingValueText<String> p) {
    var valueStr = p.resolvedValue.toString();
    valueStr = escapeStringQuotes(valueStr, "'");
    return "'$valueStr'";
  }

  String encodeEncodingValueList(EncodingValueList p) {
    if (p.list.isEmpty) {
      return '( null )';
    }
    return '( ${p.list.map((e) => e.encode).join(' , ')} )';
  }

  String encodeEncodingPlaceholder(EncodingPlaceholder p) => p.placeholder;

  String encodeEncodingPlaceholderIndex(EncodingPlaceholderIndex p) =>
      p.placeholder;

  String escapeStringQuotes(String valueStr, String quote) =>
      valueStr.replaceAll(quote, "\\$quote");

  FutureOr<String> resolveFieldName(String tableName, String fieldName) =>
      fieldName;

  String resolveEntityAlias(EncodingContext context, String entityName) =>
      context.resolveEntityAlias(entityName);

  String parameterPlaceholder(String parameterKey);

  String parameterPlaceholderIndexKey(String parameterKey, int index) =>
      '${parameterKey}__$index';
}

typedef ValueEncoder<E, P extends EncodingValue<E, P>> = E Function(
  P parameterValue,
);

abstract class EncodingValue<E, T extends EncodingValue<E, T>> {
  final String key;
  final Type? type;

  EncodingValue(this.key, this.type);

  E get encode;

  List<EncodingValue<E, Object?>> get asList => <EncodingValue<E, Object?>>[
    this,
  ];

  @override
  String toString() => encode.toString();
}

abstract class EncodingValueResolved<E, T extends EncodingValueResolved<E, T>>
    extends EncodingValue<E, T> {
  EncodingValueResolved(super.key, super.type);

  Object? get resolvedValue;
}

class EncodingValueNull<E>
    extends EncodingValueResolved<E, EncodingValueNull<E>> {
  final ValueEncoder<E, EncodingValueNull<E>> valueEncoder;

  EncodingValueNull(super.key, super.type, this.valueEncoder);

  @override
  Object? get resolvedValue => null;

  @override
  E get encode => valueEncoder(this);
}

class EncodingValuePrimitive<E, T>
    extends EncodingValueResolved<E, EncodingValuePrimitive<E, T>> {
  final ValueEncoder<E, EncodingValuePrimitive<E, T>> valueEncoder;

  @override
  final T resolvedValue;

  EncodingValuePrimitive(
    super.key,
    super.type,
    this.resolvedValue,
    this.valueEncoder,
  );

  @override
  E get encode => valueEncoder(this);
}

class EncodingValueText<E>
    extends EncodingValueResolved<E, EncodingValueText<E>> {
  final ValueEncoder<E, EncodingValueText<E>> valueEncoder;

  @override
  final String resolvedValue;

  EncodingValueText(
    super.key,
    super.type,
    this.resolvedValue,
    this.valueEncoder,
  );

  @override
  E get encode => valueEncoder(this);
}

class EncodingPlaceholder<E> extends EncodingValue<E, EncodingPlaceholder<E>> {
  final ValueEncoder<E, EncodingPlaceholder<E>> valueEncoder;

  final String placeholder;

  EncodingPlaceholder(
    super.key,
    super.type,
    this.placeholder,
    this.valueEncoder,
  );

  @override
  E get encode => valueEncoder(this);
}

class EncodingPlaceholderIndex<E>
    extends EncodingValue<E, EncodingPlaceholderIndex<E>> {
  final ValueEncoder<E, EncodingPlaceholderIndex<E>> valueEncoder;

  final String placeholder;
  final int index;

  EncodingPlaceholderIndex(
    super.key,
    super.type,
    this.placeholder,
    this.index,
    this.valueEncoder,
  );

  @override
  E get encode => valueEncoder(this);
}

class EncodingValueList<E> extends EncodingValue<E, EncodingValueList<E>> {
  final ValueEncoder<E, EncodingValueList<E>> valueEncoder;

  final List<EncodingValue<E, Object?>> list;

  EncodingValueList(super.key, super.type, this.list, this.valueEncoder);

  @override
  List<EncodingValue<E, Object?>> get asList =>
      list.expand((v) => v.asList).toList();

  @override
  E get encode => valueEncoder(this);
}

class ConditionEncodingError extends Error {
  final String message;

  ConditionEncodingError(this.message);

  @override
  String toString() => "Encoding error: $message";
}

/// A [ConditionEncodingError] of a condition on an encrypted field
/// (`EntityField.encrypted()`) that isn't allowed (only by `null` or `''`).
///
/// Its message never has the condition (it may have a secret value), and
/// the repositories don't log the condition or its parameters for it.
class EncryptedFieldConditionError extends ConditionEncodingError {
  EncryptedFieldConditionError(super.message);
}
