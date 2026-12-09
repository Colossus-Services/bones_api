import 'dart:convert' show utf8;

import 'package:collection/collection.dart' show ListEquality;
import 'package:meta/meta_meta.dart';
import 'package:statistics/statistics.dart';

import 'bones_api_entity.dart';
import 'bones_api_utils.dart';

abstract class EntityAnnotation {
  const EntityAnnotation();
}

/// An index of an entity's table over one or more [fields] (in this
/// order): a composite index, which [EntityField.indexed] (one field)
/// can't express.
///
/// ```dart
/// @EnableReflection()
/// @EntityIndex(['establishment', 'creationDate'])
/// class OrderClosing extends Entity { ... }
/// ```
///
/// - [fields]: the entity's field names (not the columns' names); a
///   reference field (e.g. `EntityReference<Establishment>`) is its column.
///   Collection (relationship) fields can't be indexed.
/// - [name]: the index name; default: `<table>__<column1>_<column2>__idx`
///   (`__unique` if [unique]; shortened with a hash past the dialect's
///   identifier limit). Index names are unique per schema in PostgreSQL and
///   SQLite (not per table).
/// - [unique]: the fields' values are unique together (a composite unique
///   constraint, which [EntityField.unique] (one field) can't express):
///   ```dart
///   @EntityIndex(['establishment', 'day'], unique: true)
///   class SalesDay extends Entity { ... }
///   ```
///   `CONSTRAINT "sales_day__establishment_day__unique" UNIQUE
///   ("establishment", "day")`.
///
/// Generated with the table (`CREATE INDEX`, or a `UNIQUE` constraint);
/// checked by `checkTables` (an existing table without an index over these
/// columns, in this order, unique if [unique], is reported with the SQL to
/// create it).
@Target({TargetKind.classType})
class EntityIndex extends EntityAnnotation {
  /// The indexed fields, in the index's order.
  final List<String> fields;

  /// The index name (`null`: the default name).
  final String? name;

  /// Whether the [fields]' values are unique together (a `UNIQUE`
  /// constraint). Enforced by the SQL adapters and `DBSQLMemoryAdapter`; not
  /// by the `DBObjectAdapter`s (object storages: see `DBObjectAdapter`).
  final bool unique;

  const EntityIndex(this.fields, {this.name, this.unique = false});

  /// The default index name of [table] over [columns]:
  /// `<table>__<columns>__idx`, or `__unique` if [unique].
  ///
  /// With [maxLength] (bytes, the dialect's identifier limit), a longer name
  /// is shortened (stable): `<prefix>_<hash>__idx` (or `__unique`), the hash
  /// of the full name keeping it unique.
  static String defaultName(
    String table,
    List<String> columns, {
    int? maxLength,
    bool unique = false,
  }) {
    var end = unique ? '__unique' : '__idx';
    var name = '${table}__${columns.join('_')}$end';
    if (maxLength == null || _byteLength(name) <= maxLength) return name;

    var suffix = '_${_hash(name)}$end';
    var prefix = name.substring(0, name.length - end.length);
    var prefixMaxLength = maxLength - suffix.length;

    while (prefix.isNotEmpty && _byteLength(prefix) > prefixMaxLength) {
      prefix = String.fromCharCodes(prefix.runes.toList()..removeLast());
    }

    return '$prefix$suffix';
  }

  /// The index name of [table] over [columns]: [name] or [defaultName].
  ///
  /// Throws an [ArgumentError] if [name] is longer than [maxLength] (bytes):
  /// it would be truncated (PostgreSQL) or rejected (MySQL).
  String indexName(String table, List<String> columns, {int? maxLength}) {
    var name = this.name;
    if (name == null) {
      return defaultName(table, columns, maxLength: maxLength, unique: unique);
    }

    if (maxLength != null && _byteLength(name) > maxLength) {
      throw ArgumentError.value(
        name,
        'name',
        "`EntityIndex` name longer than $maxLength bytes (table `$table`)",
      );
    }

    return name;
  }

  static int _byteLength(String s) => utf8.encode(s).length;

  /// A 32 bits hash of [s], in hex: stable (unlike [String.hashCode]) and
  /// exact on every platform (no product above 2^53).
  static String _hash(String s) {
    var h = 0;
    for (var b in utf8.encode(s)) {
      h = (h * 31 + b) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static const _fieldsEquality = ListEquality<String>();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EntityIndex &&
          name == other.name &&
          unique == other.unique &&
          _fieldsEquality.equals(fields, other.fields);

  @override
  int get hashCode => Object.hash(name, unique, _fieldsEquality.hash(fields));

  @override
  String toString() =>
      'EntityIndex(${fields.join(', ')}${unique ? ' ; unique' : ''}'
      '${name != null ? ' ; name: $name' : ''})';
}

/// Configuration of a entity field.
/// - `hidden`: this field won't be stored if is hidden.
/// - `unique`: this filed should be unique in the repository/table.
///   Enforced by the SQL adapters (a `UNIQUE` constraint), `DBSQLMemoryAdapter`
///   and `SetEntityRepository`; not by the `DBObjectAdapter`s (object
///   storages: see `DBObjectAdapter`).
/// - `minimum`: defines the minimum value or minimum size of the field.
/// - `maximum`: defines the maximum value or maximum size of the field.
/// - `regexp`: defines the [RegExp] pattern of the field.
/// - `validator`: defines a validation [Function] for the field.
/// - `encrypted`: the field is stored encrypted: a `String` field, encrypted
///   by the registered `EntityFieldCipher` when stored, and decrypted when
///   loaded (the entity always holds the plain value). It can't be `unique`,
///   `indexed` or queried: each encryption gives a different value (random
///   nonce). See `EntityFieldCipher`.
@Target({TargetKind.field, TargetKind.getter})
class EntityField extends EntityAnnotation {
  final bool _hidden;
  final bool _unique;
  final bool _indexed;
  final bool _encrypted;
  final num? minimum;
  final num? maximum;
  final String? regexp;
  final bool Function(Object? value)? validator;

  const EntityField({
    this._hidden = false,
    this._unique = false,
    this._indexed = false,
    this._encrypted = false,
    this.minimum,
    this.maximum,
    this.validator,
    this.regexp,
  }) : assert(
         !_encrypted || (!_unique && !_indexed),
         "An `encrypted` field can't be `unique` or `indexed`",
       );

  const EntityField.visible() : this(hidden: false);

  const EntityField.hidden() : this(hidden: true);

  const EntityField.unique() : this(unique: true);

  const EntityField.indexed() : this(indexed: true);

  /// A field stored encrypted (see [isEncrypted]).
  const EntityField.encrypted() : this(encrypted: true);

  const EntityField.minimum(int minimum) : this(minimum: minimum);

  const EntityField.maximum(int maximum) : this(maximum: maximum);

  const EntityField.limits(int minimum, int maximum)
    : this(minimum: minimum, maximum: maximum);

  const EntityField.regexp(String regexp) : this(regexp: regexp);

  const EntityField.validator(bool Function(Object? value) validator)
    : this(validator: validator);

  /// Returns `true` if the annotated field should be hidden from storage.
  bool get isHidden => _hidden;

  /// Returns `true` if the annotated field should be visible to storage.
  bool get isVisible => !_hidden;

  /// Returns `true` if the annotated field should be unique.
  bool get isUnique => _unique;

  /// Returns `true` if the annotated field should be indexed.
  bool get isIndexed => _indexed;

  /// Returns `true` if the annotated field is stored encrypted: by the
  /// registered `EntityFieldCipher` (`EntityFieldCipher.global`), when the
  /// entity is stored by a `DBEntityRepository`, and decrypted when loaded.
  bool get isEncrypted => _encrypted;

  /// Returns `true` if [value] is valid for this [EntityField] configuration.
  bool isValidValue(Object? value, {String? fieldName}) =>
      validateValue(value, fieldName: fieldName) == null;

  /// The [EntityFieldInvalid.value] of an invalid [isEncrypted] field: its
  /// value is a secret, and the error's message is logged.
  static const String encryptedValueMask = '<encrypted>';

  /// Returns a [EntityFieldInvalid] if [value] is invalid for this [EntityField] configuration.
  /// - An [isEncrypted] field's value is masked ([encryptedValueMask]).
  EntityFieldInvalid? validateValue(
    Object? value, {
    String? fieldName,
    Type? entityType,
  }) {
    var invalid = _validateValueImpl(
      value,
      fieldName: fieldName,
      entityType: entityType,
    );

    if (invalid != null && _encrypted) {
      return EntityFieldInvalid(
        invalid.reason,
        encryptedValueMask,
        fieldName: invalid.fieldName,
        entityType: invalid.entityType,
      );
    }

    return invalid;
  }

  /// The validation of [validateValue] (its value not masked).
  EntityFieldInvalid? _validateValueImpl(
    Object? value, {
    String? fieldName,
    Type? entityType,
  }) {
    var validator = this.validator;
    if (validator != null) {
      if (!validator(value)) {
        return EntityFieldInvalid(
          'validator',
          value,
          fieldName: fieldName,
          entityType: entityType,
        );
      }
    }

    var regexp = this.regexp;
    if (regexp != null) {
      var s = value == null ? '' : value.toString();

      var re = RegExp(regexp, dotAll: true);
      var valid = re.hasMatch(s);

      if (!valid) {
        return EntityFieldInvalid(
          'regexp(${re.pattern})',
          value,
          entityType: entityType,
          fieldName: fieldName,
        );
      }
    }

    if (value != null) {
      var maximum = this.maximum;

      if (maximum != null) {
        var invalid = false;
        String? valueStr;

        if (value is num) {
          if (value > maximum) invalid = true;
        } else if (value is BigInt) {
          if (value > maximum.toBigInt()) invalid = true;
        } else if (value is DynamicNumber) {
          if (value > maximum.toDynamicNumber()) invalid = true;
        } else if (value is String) {
          if (value.length > maximum) invalid = true;
        } else if (value is Iterable) {
          if (value.length > maximum) {
            invalid = true;
            valueStr = '${value.runtimeTypeNameUnsafe}{length: ${value.length}';
          }
        }

        if (invalid) {
          valueStr ??= '$value';
          return EntityFieldInvalid(
            'maximum($maximum)',
            value,
            entityType: entityType,
            fieldName: fieldName,
          );
        }
      }

      var minimum = this.minimum;
      if (minimum != null) {
        var invalid = false;
        String? valueStr;

        if (value is num) {
          if (value < minimum) invalid = true;
        } else if (value is BigInt) {
          if (value < minimum.toBigInt()) invalid = true;
        } else if (value is DynamicNumber) {
          if (value < minimum.toDynamicNumber()) invalid = true;
        } else if (value is String) {
          if (value.length < minimum) invalid = true;
        } else if (value is Iterable) {
          if (value.length < minimum) {
            invalid = true;
            valueStr = '${value.runtimeTypeNameUnsafe}{length: ${value.length}';
          }
        }

        if (invalid) {
          valueStr ??= '$value';
          return EntityFieldInvalid(
            'minimum($minimum)',
            value,
            entityType: entityType,
            fieldName: fieldName,
          );
        }
      }
    }

    return null;
  }
}

extension IterableEntityAnnotationExtension on Iterable<EntityAnnotation> {
  Iterable<EntityField> get entityFieldsIterable => whereType<EntityField>();

  List<EntityField> get entityFields => entityFieldsIterable.toList();

  List<num> get maximum => entityFieldsIterable.maximum;

  List<num> get minimum => entityFieldsIterable.minimum;

  List<String> get regexp => entityFieldsIterable.regexp;

  List<EntityField> get unique => entityFieldsIterable.unique;

  List<EntityField> get hidden => entityFieldsIterable.hidden;

  List<EntityField> get visible => entityFieldsIterable.visible;

  bool get hasUnique => entityFieldsIterable.hasUnique;

  bool get hasHidden => entityFieldsIterable.hasHidden;

  bool get hasVisible => entityFieldsIterable.hasVisible;

  List<EntityField> get encrypted => entityFieldsIterable.encrypted;

  bool get hasEncrypted => entityFieldsIterable.hasEncrypted;
}

extension IterableEntityFieldExtension on Iterable<EntityField> {
  List<num> get maximum => map((e) => e.maximum).nonNulls.toList();

  List<num> get minimum => map((e) => e.minimum).nonNulls.toList();

  List<String> get regexp => map((e) => e.regexp).nonNulls.toList();

  List<EntityField> get unique => where((e) => e.isUnique).toList();

  List<EntityField> get hidden => where((e) => e.isHidden).toList();

  List<EntityField> get visible => where((e) => e.isVisible).toList();

  bool get hasUnique => any((e) => e.isUnique);

  bool get hasIndexed => any((e) => e.isIndexed);

  bool get hasHidden => any((e) => e.isHidden);

  bool get hasVisible => any((e) => e.isVisible);

  List<EntityField> get encrypted => where((e) => e.isEncrypted).toList();

  bool get hasEncrypted => any((e) => e.isEncrypted);
}

/// An entity field validation error.
class EntityFieldInvalid extends Error implements RecursiveToString {
  /// The reason of the invalid error.
  final String reason;

  /// The invalid value.
  final Object? value;

  /// The entity [Type].
  final Type? entityType;

  /// The table of the [entityType].
  final String? tableName;

  /// The field name of the [value]. For a violation of a composite constraint
  /// (e.g. `@EntityIndex(unique: true)`): its [fieldsNames] joined by `, `.
  final String? fieldName;

  /// The fields of a violated composite constraint (e.g.
  /// `@EntityIndex(unique: true)`), in order, when known; [value] is then
  /// their values (in order, when known). `null` for a single field.
  final List<String>? fieldsNames;

  /// The errors of the sub-entity ([value]) in the [fieldName].
  final Map<String, EntityFieldInvalid>? subEntityErrors;

  /// The parent/original error.
  final Object? parentError;

  /// The [parentError] [StackTrace].
  final StackTrace? parentStackTrace;

  /// The previous error in the same [Transaction].
  /// - Note: Not always detected or supported.
  final Object? previousError;

  /// The operation that caused the [Exception].
  final Object? operation;

  EntityFieldInvalid(
    this.reason,
    this.value, {
    this.entityType,
    this.tableName,
    this.fieldName,
    this.fieldsNames,
    this.subEntityErrors,
    this.parentError,
    this.parentStackTrace,
    this.previousError,
    this.operation,
  });

  EntityFieldInvalid copyWith({
    String? reason,
    Object? value,
    Type? entityType,
    String? tableName,
    String? fieldName,
    List<String>? fieldsNames,
    Map<String, EntityFieldInvalid>? subEntityErrors,
    Object? parentError,
    StackTrace? parentStackTrace,
  }) => EntityFieldInvalid(
    reason ?? this.reason,
    value ?? this.value,
    entityType: entityType ?? this.entityType,
    tableName: tableName ?? this.tableName,
    fieldName: fieldName ?? this.fieldName,
    fieldsNames: fieldsNames ?? this.fieldsNames,
    subEntityErrors: subEntityErrors ?? this.subEntityErrors,
    parentError: parentError ?? this.parentError,
    parentStackTrace: parentStackTrace ?? this.parentStackTrace,
  );

  String get message {
    // A sub-entity value (`subEntityErrors`) is described masked if it has
    // (or references) encrypted fields (`EntityHandler.describeEntity`): its
    // `toString` may show their plain values.
    var valueStr = value is String || value is num || value is bool
        ? '$value'
        : EntityHandler.describeEntityOf(value);
    var msg = 'reason: $reason ; value: <${valueStr.truncate(100)}>';

    var subEntityErrors = this.subEntityErrors;
    if (subEntityErrors != null && subEntityErrors.isNotEmpty) {
      for (var e in subEntityErrors.values) {
        msg += '\n- $e';
      }
    }

    return msg;
  }

  String? resolveToString(
    Object? o, {
    String indent = '-- ',
    Set<Object>? processedObjects,
  }) {
    if (o == null) {
      return null;
    }

    if (o is Iterable) {
      var l = RecursiveToString.recursiveIterableToString(
        processedObjects,
        o,
        (objs, e) => resolveToString(e, processedObjects: objs),
      );

      var s = l.join('\n$indent');
      return '$indent$s';
    } else if (o is RecursiveToString) {
      return o.toString(processedObjects: processedObjects);
    } else if (o is Function()) {
      return RecursiveToString.recursiveToString(
        processedObjects,
        o,
        () => resolveToString(o(), processedObjects: processedObjects),
      );
    } else {
      return o.toString();
    }
  }

  @override
  String toStringSimple() {
    var entityStr = entityType != null ? '$entityType' : '';

    var tableName = this.tableName;
    if (tableName != null && tableName.isNotEmpty) {
      entityStr += '@table:$tableName';
    }

    if (entityStr.isNotEmpty) {
      entityStr = '($entityStr)';
    }

    var fieldStr = fieldName != null && fieldName!.isNotEmpty
        ? '($fieldName)'
        : '';

    var msg = 'reason: $reason';

    return 'Invalid entity$entityStr field$fieldStr> $msg';
  }

  @override
  String toString({Set<Object>? processedObjects}) {
    var entityStr = entityType != null ? '$entityType' : '';

    var tableName = this.tableName;
    if (tableName != null && tableName.isNotEmpty) {
      entityStr += '@table:$tableName';
    }

    if (entityStr.isNotEmpty) {
      entityStr = '($entityStr)';
    }

    var fieldStr = fieldName != null && fieldName!.isNotEmpty
        ? '($fieldName)'
        : '';

    var operationStr = '';
    if (operation != null) {
      var s = resolveToString(
        operation,
        indent: '    -- ',
        processedObjects: processedObjects,
      );

      operationStr = '\n  -- Operation>>\n$s';
    }

    var parentStr = parentError != null
        ? '\n  -- Parent ERROR>> [${parentError.runtimeTypeNameUnsafe}] $parentError'
        : '';

    return 'Invalid entity$entityStr field$fieldStr> $message$operationStr$parentStr';
  }
}

/// Error thrown when a store of an entity with a recursive relationship loop
/// is detected.
///
/// Example:
/// - `A -> B -> C -> A`
class RecursiveRelationshipLoopError extends Error
    implements WithRuntimeTypeNameSafe {
  @override
  String get runtimeTypeNameSafe => 'RecursiveRelationshipLoopError';

  final String message;

  final Transaction? transaction;
  final TransactionOperation? storeOp;
  final TransactionOperation? parentOp;
  final Object? entity;

  RecursiveRelationshipLoopError(
    this.message, {
    this.transaction,
    this.storeOp,
    this.parentOp,
    this.entity,
  });

  factory RecursiveRelationshipLoopError.fromTransaction(
    Transaction transaction,
    TransactionOperation storeOp,
    TransactionOperation? parentOp,
    Object entity,
  ) {
    return RecursiveRelationshipLoopError(
      "Can't store `Transaction#${transaction.id}` with recursive relationship loop:\n"
      "-- Parent operation: $parentOp\n"
      "-- Store operation: $storeOp\n"
      "-- Entity: $entity\n"
      "-- Transaction:\n${transaction.toString()}",
      transaction: transaction,
      storeOp: storeOp,
      parentOp: parentOp,
      entity: entity,
    );
  }

  @override
  String toString() {
    return 'RecursiveRelationshipLoopError: $message';
  }
}
