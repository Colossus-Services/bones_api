import 'dart:convert' as dart_convert;
import 'dart:typed_data';

import 'package:async_extension/async_extension.dart';
import 'package:collection/collection.dart';
import 'package:data_serializer/data_serializer.dart' show hex;
import 'package:logging/logging.dart' as logging;
import 'package:meta/meta.dart' show internal;
import 'package:reflection_factory/reflection_factory.dart';
import 'package:statistics/statistics.dart'
    show
        Decimal,
        DynamicInt,
        DynamicNumber,
        IterableMapEntryExtension,
        NumericTypeExtension;
import 'package:swiss_knife/swiss_knife.dart' show EventStream, DataURLBase64;

import 'bones_api_base.dart';
import 'bones_api_condition.dart';
import 'bones_api_entity_annotation.dart';
import 'bones_api_entity_pagination.dart';
import 'bones_api_entity_reference.dart';
import 'bones_api_entity_rules.dart';
import 'bones_api_error_zone.dart';
import 'bones_api_extension.dart';
import 'bones_api_initializable.dart';
import 'bones_api_logging.dart';
import 'bones_api_mixin.dart';
import 'bones_api_platform.dart';
import 'bones_api_types.dart';
import 'bones_api_utils.dart';
import 'bones_api_utils_call.dart';
import 'bones_api_utils_collections.dart';
import 'bones_api_utils_instance_tracker.dart';
import 'bones_api_utils_json.dart';
import 'bones_api_utils_weaklist.dart';

final _log = logging.Logger('Entity');

final _logTransaction = logging.Logger('Transaction')..registerAsDbLogger();

typedef JsonToEncodable = Object? Function(dynamic object);

typedef JsonReviver = Object? Function(Object? key, Object? value);

abstract class Entity {
  V? getID<V>() => getField('id');

  void setID<V>(V id) => setField('id', id);

  String get idFieldName;

  List<String> get fieldsNames;

  V? getField<V>(String key);

  TypeInfo? getFieldType(String key);

  List<EntityAnnotation>? getFieldEntityAnnotations(String key) => null;

  void setField<V>(String key, V? value);

  Map<String, dynamic> toJson();

  String toJsonEncoded() => dart_convert.json.encode(toJson());
}

class EntityHandlerProvider {
  static final EntityHandlerProvider _globalProvider = EntityHandlerProvider();

  static EntityHandlerProvider get globalProvider => _globalProvider;

  final Map<Type, EntityHandler> _entityHandlers = <Type, EntityHandler>{};

  /// See [registryGeneration].
  static int _registryGeneration = 0;

  /// A counter of the changes to what the [EntityHandler]s know, in any
  /// [EntityHandlerProvider] (of this `Isolate`): a handler registered, or a
  /// `GenericEntityHandler` that learned its entity's fields. A cache of what
  /// isn't known yet (e.g. `APIRouteHandler.sensitiveParameters`' pending
  /// entity types, `EntityHandler.hasEncryptedFieldsDeepIfKnown` of an
  /// unknown referenced entity) is checked again only when it changed, not
  /// at each use.
  @internal
  static int get registryGeneration => _registryGeneration;

  void _register<O>(EntityHandler<O> entityHandler) {
    _entityHandlers[entityHandler.type] = entityHandler;
    _notifyRegistryChanged();
  }

  /// Increments [registryGeneration]: called when a handler is registered,
  /// and when a `GenericEntityHandler` learns its entity's fields (its
  /// first entity inspected).
  static void _notifyRegistryChanged() => ++_registryGeneration;

  EntityHandler<O>? getEntityHandler<O>({
    O? obj,
    Type? type,
    String? typeName,
  }) =>
      _getEntityHandlerImpl<O>(obj: obj, type: type) ??
      _globalProvider._getEntityHandlerImpl<O>(obj: obj, type: type);

  EntityHandler<O>? _getEntityHandlerImpl<O>({O? obj, Type? type}) {
    EntityHandler<O>? entityHandler;

    if (type != null) {
      entityHandler =
          _getEntityHandlerCached<O>(type) ?? _getEntityHandlerCached<O>(O);
    } else {
      entityHandler = _getEntityHandlerCached<O>(O);
    }

    if (entityHandler == null && obj != null) {
      entityHandler = _getEntityHandlerCached<O>(obj.runtimeType);
    }

    return entityHandler;
  }

  (Type, EntityHandler)? _lastEntityHandler1;
  (Type, EntityHandler)? _lastEntityHandler2;
  (Type, EntityHandler)? _lastEntityHandler3;

  EntityHandler<O>? _getEntityHandlerCached<O>(Type type) {
    if (_lastEntityHandler1?.$1 == type) {
      return _lastEntityHandler1?.$2 as EntityHandler<O>;
    } else if (_lastEntityHandler2?.$1 == type) {
      return _lastEntityHandler2?.$2 as EntityHandler<O>;
    } else if (_lastEntityHandler3?.$1 == type) {
      return _lastEntityHandler3?.$2 as EntityHandler<O>;
    }

    var entityHandler = _entityHandlers[type];

    if (entityHandler != null) {
      _lastEntityHandler3 = _lastEntityHandler2;
      _lastEntityHandler2 = _lastEntityHandler1;
      _lastEntityHandler1 = (type, entityHandler);
      return entityHandler as EntityHandler<O>;
    }

    return null;
  }

  EntityHandler<O>? getEntityHandlerByType<O>(Type type) =>
      _getEntityHandlerByTypeImpl<O>(type) ??
      _globalProvider._getEntityHandlerByTypeImpl<O>(type);

  EntityHandler<O>? _getEntityHandlerByTypeImpl<O>(Type type) {
    var entityHandler = _entityHandlers[type];
    return entityHandler as EntityHandler<O>?;
  }

  EntityRepository<O>? getEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
    EntityRepositoryProvider? entityRepositoryProvider,
  }) {
    var entityHandler = getEntityHandler<O>(obj: obj, type: type);

    if (entityHandler != null) {
      var entityRepository = entityHandler.getEntityRepository<O>(
        obj: obj,
        type: type,
        name: name,
        entityRepositoryProvider: entityRepositoryProvider,
        entityHandlerProvider: this,
      );
      if (entityRepository != null) {
        return entityRepository;
      }
    }

    for (var entityHandler in _entityHandlers.values) {
      var entityRepository = entityHandler.getEntityRepository<O>(
        obj: obj,
        type: type,
        name: name,
        entityRepositoryProvider: entityRepositoryProvider,
        entityHandlerProvider: this,
      );
      if (entityRepository != null) {
        return entityRepository;
      }
    }

    return null;
  }
}

/// Entity provider interface.
abstract class EntityProvider {
  FutureOr<O?> getEntityByID<O>(
    dynamic id, {
    Type? type,
    bool sync = false,
    EntityResolutionRules? resolutionRules,
  });
}

typedef EntityCache = JsonEntityCache;

/// Base class to implement entities handlers.
abstract class EntityHandler<O> with FieldsFromMap, EntityRulesResolver {
  /// The provider of [EntityHandler] instances for different [Type]s.
  final EntityHandlerProvider provider;

  /// The entity [Type] handled by this instance.
  final Type type;

  /// The entity [Type] name handled by this instance.
  final String typeName;

  EntityHandler(EntityHandlerProvider? provider, {Type? type, String? typeName})
    : provider = provider ?? EntityHandlerProvider.globalProvider,
      type = type ?? O,
      typeName = typeName ?? (type ?? O).toString() {
    if (!isValidEntityType(this.type)) {
      throw StateError('Invalid EntityHandler type: $type (O: $O)');
    }

    if (O != type) {
      throw StateError(
        'EntityHandler generic type `O` should be the same of parameter `type`: O:$O != type:$type',
      );
    }

    Json.boot();

    _jsonReviver = _defaultJsonReviver;

    ensureRegistered();
  }

  void ensureRegistered() => provider._register(this);

  static Type? resolveEntityType<O>({O? obj, Type? type}) {
    if (type != null && isValidEntityType(type)) return type;

    if (obj != null) {
      type = obj.runtimeType;
      if (isValidEntityType(type)) return type;
    }

    type = O;
    if (isValidEntityType(type)) return type;

    return null;
  }

  static final Map<Type, bool> _isValidEntityType = {};

  static bool isValidEntityType<T>([Type? type]) {
    type ??= T;

    var valid = _isValidEntityType[type];
    if (valid == null) {
      _isValidEntityType[type] = valid = _isValidEntityTypeImpl(type);
    }

    return valid;
  }

  static bool _isValidEntityTypeImpl(Type type) {
    return type != Object &&
        type != dynamic &&
        !isBasicType(type) &&
        !_isReflectedEnumTypeImpl(type);
  }

  static bool isBasicType<T>([Type? type]) {
    type ??= T;

    if (isPrimitiveType<T>(type) || TypeParser.isCollectionType<T>(type)) {
      return true;
    }

    if (type == DateTime ||
        type == Time ||
        type == BigInt ||
        type == Decimal ||
        type == DynamicInt ||
        type == DynamicNumber ||
        type == Uint8List) {
      return true;
    }

    return false;
  }

  static bool isReflectedEnumType<T>([Type? type]) {
    type ??= T;

    if (isBasicType<T>(type)) return false;

    return _isReflectedEnumTypeImpl(type);
  }

  static final Map<Type, bool> _reflectedEnumTypes = <Type, bool>{};

  static bool _isReflectedEnumTypeImpl(Type type) {
    var val = _reflectedEnumTypes[type];

    if (val == null) {
      var reflectionFactory = ReflectionFactory();

      var enumReflection = reflectionFactory.getRegisterEnumReflection(type);
      if (enumReflection != null) {
        _reflectedEnumTypes[type] = true;
        return true;
      }

      var classReflection = reflectionFactory.getRegisterClassReflection(type);
      if (classReflection != null) {
        _reflectedEnumTypes[type] = false;
      }

      return false;
    } else {
      return val;
    }
  }

  static bool isPrimitiveType<T>([Type? type]) =>
      TypeParser.isPrimitiveType<T>(type);

  TypeInfo? _typeInfo;

  /// Returns [type] as a [TypeInfo].
  TypeInfo get typeInfo => _typeInfo ??= TypeInfo<O>.fromType(type);

  /// Returns `true` if [o] is an entity instance [O].
  bool isEntityInstance(Object? o) {
    if (o == null) return false;
    return o is O;
  }

  EntityHandler<T>? getEntityHandler<T>({
    T? obj,
    Type? type,
    String? typeName,
    EntityHandler? knownEntityHandler,
  }) {
    if (T == O && isValidEntityType<T>()) {
      return this as EntityHandler<T>;
    }

    if (obj != null) {
      if (obj is EntityReference) {
        if (obj.type == O && isValidEntityType<O>()) {
          return this as EntityHandler<T>;
        } else {
          var entityHandler = obj.entityHandler;
          if (entityHandler is EntityHandler<T>) {
            return entityHandler;
          }
        }
      } else if (obj.runtimeType == O && isValidEntityType<O>()) {
        return this as EntityHandler<T>;
      }
    }

    if (type != null && type == O && isValidEntityType<O>()) {
      return this as EntityHandler<T>;
    }

    if (typeName != null && this.typeName == typeName) {
      return this as EntityHandler<T>;
    }

    return knownEntityHandler?.getEntityHandler<T>(
          obj: obj,
          type: type,
          typeName: typeName,
        ) ??
        provider.getEntityHandler<T>(obj: obj, type: type);
  }

  EntityHandler<T>? getEntityHandlerByType<T>(
    Type type, {
    EntityHandler? knownEntityHandler,
  }) {
    if (type == O && isValidEntityType<O>()) {
      return this as EntityHandler<T>;
    } else {
      return knownEntityHandler?.getEntityHandlerByType<T>(type) ??
          provider.getEntityHandlerByType<T>(type);
    }
  }

  Object? normalizeID(Object? id, {O? obj}) {
    if (id == null) return null;

    var idType = this.idType(obj);

    if (idType == int) {
      return TypeParser.parseInt(id);
    } else if (idType == String) {
      return TypeParser.parseString(id);
    } else {
      return TypeParser.parseValueForType(idType, id);
    }
  }

  List? normalizeIDs(Iterable? ids, {O? obj}) {
    if (ids == null) return null;

    var idType = this.idType(obj);

    if (idType == int) {
      if (ids is List<int?>) {
        return ids;
      } else if (ids is Iterable<int?>) {
        return ids.toList();
      }

      return ids.map(TypeParser.parseInt).toList();
    } else if (idType == String) {
      if (ids is List<String?>) {
        return ids;
      } else if (ids is Iterable<String?>) {
        return ids.toList();
      }

      return ids.map(TypeParser.parseString).toList();
    } else {
      var idParser = TypeParser.parserFor(type: idType);
      return idParser == null ? ids.toList() : ids.map(idParser).toList();
    }
  }

  V? resolveID<V>(Object? value) {
    if (value == null) return null;

    if (value is O) {
      return getID(value as O);
    } else if (value is Map) {
      return resolveIDFromMap(value);
    } else if (value is EntityReference) {
      var id = value.id;
      return id as V?;
    } else if (value is EntityReferenceList) {
      var ids = value.idsNotNull;
      var idsLng = ids.length;
      if (idsLng == 0) {
        return null;
      } else if (idsLng == 1) {
        var id = ids.first;
        return id as V?;
      } else {
        return null;
      }
    } else {
      var idType = this.idType();

      if (value.runtimeType == idType) {
        return value as V;
      }

      var idTypeInfo = TypeInfo.fromType(idType);
      return idTypeInfo.parse(value) as V?;
    }
  }

  List<V> resolveIDs<V>(Object? value) {
    if (value == null) return <V>[];

    if (value is O) {
      var id = getID(value as O);
      return id != null ? <V>[id] : [];
    } else if (value is Map) {
      var id = resolveIDFromMap(value);
      return id != null ? <V>[id] : [];
    } else if (value is Iterable) {
      var ids = value
          .map((e) => resolveID<V>(e))
          .whereNotNullResolved()
          .toList();
      return ids;
    } else if (value is EntityReference) {
      var id = value.id;
      var ids = id != null ? <V>[id as V] : <V>[];
      return ids;
    } else if (value is EntityReferenceList) {
      var ids = value.idsNotNull.cast<V>().toList();
      return ids;
    }

    var idType = TypeInfo.fromType(this.idType());

    if (idType.isInt) {
      var ids =
          TypeParser.parseList<int>(
            value,
            elementParser: TypeParser.parseInt,
          ) ??
          <int>[];
      return ids as List<V>;
    } else if (idType.isBigInt) {
      var ids =
          TypeParser.parseList<BigInt>(
            value,
            elementParser: TypeParser.parseBigInt,
          ) ??
          <BigInt>[];
      return ids as List<V>;
    } else if (idType.isDouble) {
      var ids =
          TypeParser.parseList<double>(
            value,
            elementParser: TypeParser.parseDouble,
          ) ??
          <double>[];
      return ids as List<V>;
    } else if (idType.isString) {
      var ids = value
          .toString()
          .trim()
          .split(RegExp(r'\s+'))
          .map((s) => s.trim())
          .map(
            (s) =>
                (s.startsWith('"') && s.endsWith('"')) ||
                    (s.startsWith("'") && s.endsWith("'"))
                ? s.substring(1, s.length - 1)
                : s,
          )
          .where((s) => s.isNotEmpty)
          .toList();
      return ids as List<V>;
    }

    return <V>[value as V];
  }

  V? resolveIDFromMap<V>(Map map) {
    var idField = idFieldName();

    var id = map[idField];
    if (id != null) return id;

    var idFieldSimple = StringUtils.toLowerCaseSimpleCached(idField);

    for (var k in map.keys) {
      if (k == idFieldSimple) {
        return map[k];
      }

      var kSimple = StringUtils.toLowerCaseSimple(k);

      if (kSimple == idFieldSimple) {
        return map[k];
      }
    }

    return null;
  }

  List<V?> getIDs<V>(List<O> os) {
    if (os.isEmpty) return [];

    var o = os.first;
    var fieldID = idFieldName(o);

    return os.map((o) => getField<V?>(o, fieldID)).toList();
  }

  V? getID<V>(O o) => getField<V?>(o, idFieldName(o));

  void setID<V>(O o, V id) => setField<V>(o, idFieldName(o), id);

  V? getIDFromMap<V>(Map<String, dynamic>? o) => o?[idFieldName()] as V?;

  Map<dynamic, O> toEntitiesByIdMap(Iterable<O> entities) =>
      Map<dynamic, O>.fromEntries(entities.map((o) => MapEntry(getID(o), o)));

  Map<dynamic, Map<String, dynamic>> toEntitiesMapByIdMap(
    Iterable<Map<String, dynamic>> entities,
  ) => Map<dynamic, Map<String, dynamic>>.fromEntries(
    entities.map((o) => MapEntry(getIDFromMap(o), o)),
  );

  /// Cache of [idType]: the [Type] of the ID field, fixed per entity type
  /// and looked up on every ID parse/compare.
  Type? _idType;

  Type idType([O? o]) => _idType ??= getFieldType(
    o,
    idFieldName(o),
    resolveFiledName: false,
  )!.type;

  String idFieldName([O? o]);

  List<String> fieldsNames([O? o]);

  Map<String, TypeInfo> fieldsTypes([O? o]);

  // The `fieldsWith*` caches below hold filtered views of [fieldsTypes].
  // The fields of an entity type are fixed, so each filter runs once.

  /// Cache of [fieldsWithTypeList]: the fields of a `List` type.
  Map<String, TypeInfo>? _fieldsWithTypeList;

  Map<String, TypeInfo> fieldsWithTypeList([O? o]) => _fieldsWithTypeList ??=
      fieldsWithType((_, fieldType) => fieldType.isList, o);

  /// Cache of [fieldsWithTypeEntity]: the fields holding an entity
  /// (not an [EntityReference]).
  Map<String, TypeInfo>? _fieldsWithTypeEntity;

  Map<String, TypeInfo> fieldsWithTypeEntity([O? o]) =>
      _fieldsWithTypeEntity ??= fieldsWithType(
        (_, fieldType) =>
            !fieldType.isBasicType &&
            !fieldType.isEntityReferenceListType &&
            !fieldType.isEntityReferenceType &&
            isValidEntityType(fieldType.type),
        o,
      );

  /// Cache of [fieldsWithTypeEntityOrReference]: the fields holding an
  /// entity or an [EntityReference].
  Map<String, TypeInfo>? _fieldsWithTypeEntityOrReference;

  Map<String, TypeInfo> fieldsWithTypeEntityOrReference([O? o]) =>
      _fieldsWithTypeEntityOrReference ??= fieldsWithType(
        (_, fieldType) =>
            (!fieldType.isBasicType &&
                !fieldType.isEntityReferenceListType &&
                isValidEntityType(fieldType.type)) ||
            (fieldType.isEntityReferenceType &&
                isValidEntityType(fieldType.arguments0!.type)),
        o,
      );

  /// Cache of [fieldsWithEntityReference]: the fields of an
  /// [EntityReference] type.
  Map<String, TypeInfo>? _fieldsWithEntityReference;

  Map<String, TypeInfo> fieldsWithEntityReference([O? o]) =>
      _fieldsWithEntityReference ??= Map<String, TypeInfo>.unmodifiable(
        fieldsWithTypeEntityOrReference(o).entries
            .where((e) => e.value.isEntityReferenceType)
            .toMapFromEntries(),
      );

  /// Cache of [fieldsWithTypeListEntity]: the fields of a list of entities.
  Map<String, TypeInfo>? _fieldsWithTypeListEntity;

  Map<String, TypeInfo> fieldsWithTypeListEntity([O? o]) =>
      _fieldsWithTypeListEntity ??= fieldsWithType(
        (_, fieldType) => fieldType.isValidListEntityType,
        o,
      );

  /// Cache of [fieldsWithTypeListEntityOrReference]: the (non-hidden) fields
  /// of a list of entities or an [EntityReferenceList].
  Map<String, TypeInfo>? _fieldsWithTypeListEntityOrReferenceCache;

  Map<String, TypeInfo> fieldsWithTypeListEntityOrReference([O? o]) =>
      _fieldsWithTypeListEntityOrReferenceCache ??=
          fieldsWithTypeAndAnnotations((
            fieldName,
            fieldType,
            fieldAnnotations,
          ) {
            if (!fieldType.isValidListEntityOrReferenceType) {
              return false;
            }

            if (fieldAnnotations != null && fieldAnnotations.isNotEmpty) {
              var hidden = fieldAnnotations.hasHidden;
              return !hidden;
            }

            return true;
          }, o);

  /// Cache of [fieldsWithEntityReferenceList]: the (non-hidden) fields of an
  /// [EntityReferenceList] type.
  Map<String, TypeInfo>? _fieldsWithEntityReferenceList;

  Map<String, TypeInfo> fieldsWithEntityReferenceList([O? o]) =>
      _fieldsWithEntityReferenceList ??= Map<String, TypeInfo>.unmodifiable(
        fieldsWithTypeListEntityOrReference(o).entries
            .where((e) => e.value.isEntityReferenceListType)
            .toMapFromEntries(),
      );

  /// Cache of [fieldsEntityAnnotations] (also filled by subclasses):
  /// field name -> its unmodifiable [EntityAnnotation]s. Built once (fixed
  /// fields; a reflection lookup per field).
  Map<String, List<EntityAnnotation>>? _fieldsEntityAnnotations;

  Map<String, List<EntityAnnotation>> fieldsEntityAnnotations() =>
      _fieldsEntityAnnotations ??=
          Map<String, List<EntityAnnotation>>.unmodifiable(
            (getAllFieldsEntityAnnotations() ?? {})
                .map<String, List<EntityAnnotation>>(
                  (k, v) => MapEntry(k, List<EntityAnnotation>.unmodifiable(v)),
                ),
          );

  /// If this handler knows its entity's fields ([fieldsNames],
  /// [fieldsTypes], [fieldsEntityAnnotations]) without throwing. Always
  /// `true`, except for a `GenericEntityHandler` that has seen no entity yet
  /// (see its override).
  ///
  /// Checked by the `*IfKnown` methods ([encryptedFieldsIfKnown],
  /// [hasEncryptedFieldsDeepIfKnown]) before reading the fields, so that the
  /// paths that run on every query, store and log line (e.g.
  /// `DBRepositoryAdapter.fieldsEncryption`, [describeEntity]) never throw
  /// and catch a [StateError] at each call while the fields are unknown.
  bool get knowsFields => true;

  /// Cache of [encryptedFields]: built once from [fieldsEntityAnnotations].
  Set<String>? _encryptedFields;

  /// The names of the fields annotated with `EntityField.encrypted()`
  /// (stored encrypted by a `DBEntityRepository`: see `EntityFieldCipher`).
  ///
  /// Throws a [StateError] if this entity's fields are not known yet (see
  /// [encryptedFieldsIfKnown]).
  Set<String> encryptedFields() => _encryptedFields ??= Set.unmodifiable(
    fieldsEntityAnnotations().entries
        .where((e) => e.value.hasEncrypted)
        .map((e) => e.key),
  );

  /// [encryptedFields], or `null` if this entity's fields are not known yet
  /// ([knowsFields]): never throws.
  Set<String>? encryptedFieldsIfKnown() {
    var encryptedFields = _encryptedFields;
    if (encryptedFields != null) return encryptedFields;
    return knowsFields ? this.encryptedFields() : null;
  }

  /// Cache of [hasEncryptedFieldsDeepIfKnown] (and [hasEncryptedFieldsDeep]):
  /// resolved once (fixed fields and types), only when known: not while this
  /// entity's fields, or a referenced entity's, are unknown.
  bool? _hasEncryptedFieldsDeepResolved;

  /// If this entity, or an entity it references (a field of an entity type,
  /// a `List` of one or an `EntityReference`, transitively), has
  /// [encryptedFields]: its `toString` (often its JSON, with the referenced
  /// entities) may show their plain values. See [describeEntity].
  ///
  /// - Throws a [StateError] if this entity's fields are not known yet (a
  ///   `GenericEntityHandler` with no entity seen).
  /// - `true` (not cached) if a referenced entity's fields are not known yet:
  ///   it may have them.
  ///
  /// See [hasEncryptedFieldsDeepIfKnown], which never throws.
  bool hasEncryptedFieldsDeep() {
    var hasEncryptedFields = hasEncryptedFieldsDeepIfKnown();
    if (hasEncryptedFields != null) return hasEncryptedFields;

    if (!knowsFields) {
      throw StateError(
        "The fields of `$type` are not known yet: no entity instance "
        "presented to its `EntityHandler` yet",
      );
    }

    // A referenced entity's fields are not known yet: it may have them.
    return true;
  }

  /// [hasEncryptedFieldsDeep], or `null` if it can't be known yet: this
  /// entity's fields, or a referenced entity's (without an encrypted field
  /// found), are not known yet ([knowsFields]). Never throws.
  bool? hasEncryptedFieldsDeepIfKnown() {
    var resolved = _hasEncryptedFieldsDeepResolved;
    if (resolved != null) return resolved;

    // Still unknown, and no handler registered nor fields learned since the
    // last check: unknown, without traversing the references again.
    var generation = EntityHandlerProvider.registryGeneration;
    if (generation == _hasEncryptedFieldsDeepUnknownCacheGeneration) {
      return null;
    }

    bool? hasEncryptedFields;
    try {
      hasEncryptedFields = _hasEncryptedFieldsDeepImpl({});
    } on StateError {
      // A handler that knows only part of its fields (an entity's inspection
      // that failed partway): unknown. (Never throws: see `knowsFields`.)
      hasEncryptedFields = null;
    }

    if (hasEncryptedFields == null) {
      // The generation after the check: it may itself make a handler learn
      // its fields (`knowsFields`), already reflected in this result.
      _hasEncryptedFieldsDeepUnknownCacheGeneration =
          EntityHandlerProvider.registryGeneration;
    } else {
      _hasEncryptedFieldsDeepResolved = hasEncryptedFields;
    }

    return hasEncryptedFields;
  }

  /// The [EntityHandlerProvider.registryGeneration] at which
  /// [hasEncryptedFieldsDeepIfKnown] was last unknown (`null`): it can only
  /// become known once a handler is registered or learns its fields (a new
  /// generation), so until then it isn't computed again. Without it, an
  /// entity referencing one whose fields stay unknown would traverse its
  /// references at each call (e.g. each log line, [describeEntity]).
  int _hasEncryptedFieldsDeepUnknownCacheGeneration = -1;

  /// [hasEncryptedFieldsDeepIfKnown] of this entity, skipping the
  /// [traversed] types (a cycle of references): only the top call caches its
  /// result.
  /// - `true` as soon as an encrypted field is found (also when another
  ///   referenced entity's fields are unknown).
  /// - `null` if no encrypted field is found and some fields are unknown.
  bool? _hasEncryptedFieldsDeepImpl(Set<Type> traversed) {
    if (!traversed.add(type)) return false;

    var encryptedFields = encryptedFieldsIfKnown();
    if (encryptedFields == null) return null;
    if (encryptedFields.isNotEmpty) return true;

    var someUnknown = false;

    for (var fieldType in fieldsTypes().values) {
      var entityType = fieldType.entityType;
      if (entityType == null) continue;

      var handler = getEntityHandler(type: entityType);
      if (handler == null) continue;

      var referencedHasEncryptedFields = handler._hasEncryptedFieldsDeepImpl(
        traversed,
      );
      if (referencedHasEncryptedFields == true) return true;
      if (referencedHasEncryptedFields == null) someUnknown = true;
    }

    return someUnknown ? null : false;
  }

  /// A description of [o] safe for logs and errors: its `toString`, unless
  /// it has (or references) encrypted fields ([hasEncryptedFieldsDeep]), or
  /// they can't be known yet: then only its type and ID (`Type#id`), since an
  /// entity's `toString` (often its JSON) may show their plain values. Used
  /// by the transactions' and repositories' logs, the operations' and
  /// `EntityFieldInvalid`'s `toString` (see [describeEntityOf]).
  ///
  /// A handler that doesn't know its entity's fields yet ([knowsFields]: a
  /// `GenericEntityHandler` with no entity seen) learns them from [o], as
  /// when encoding it to JSON ([inspectObject]): otherwise every entity it
  /// handles would be masked, and the fields looked for again, at each call
  /// (e.g. each commit log).
  ///
  /// Never throws: used by error handlers (e.g. a failed store's log), where
  /// a throw would hide the error being logged.
  String describeEntity(O o) {
    if (!knowsFields) {
      try {
        inspectObject(o);
      } catch (_) {
        // An entity that can't be inspected: its fields stay unknown (masked).
      }
    }

    // Still unknown (e.g. a referenced entity's fields): masked.
    var hasEncryptedFields = hasEncryptedFieldsDeepIfKnown() ?? true;
    if (!hasEncryptedFields) return '$o';

    Object? id;
    try {
      id = getID(o);
    } catch (_) {
      // No ID resolvable: only the type.
    }
    return '${o.runtimeTypeNameUnsafe}#${id ?? '?'}';
  }

  /// [describeEntity] of [o] (an entity, or an `Iterable` of them) by its
  /// [entityHandler] (or, if `null`, the one of [o]'s type in the
  /// [EntityHandlerProvider.globalProvider]). Without a handler (not an
  /// entity), its `toString`.
  static String describeEntityOf(Object? o, {EntityHandler? entityHandler}) {
    if (o == null) return 'null';
    if (o is Iterable) {
      return '[${o.map((e) => describeEntityOf(e, entityHandler: entityHandler)).join(', ')}]';
    }
    if (o is String || o is num || o is bool) return '$o';

    // The given handler only for its own type (e.g. not for the values of a
    // relationship of another type):
    // (Never throws: used by `toString`s and error logs.)
    try {
      var handler = entityHandler != null && entityHandler.type == o.runtimeType
          ? entityHandler
          : EntityHandlerProvider.globalProvider.getEntityHandler(obj: o);
      if (handler != null) return handler.describeEntity(o);

      // An `Entity` with no handler registered (e.g. in another provider):
      // masked if its own fields' annotations have an encrypted field.
      if (o is Entity) {
        var encrypted = o.fieldsNames.any(
          (f) => o.getFieldEntityAnnotations(f)?.hasEncrypted ?? false,
        );
        if (encrypted) {
          return '${o.runtimeTypeNameUnsafe}#${o.getID() ?? '?'}';
        }
      }

      return '$o';
    } catch (_) {
      return o.runtimeTypeNameUnsafe;
    }
  }

  Map<String, TypeInfo> fieldsWithType(
    bool Function(String fieldName, TypeInfo fieldType) typeFilter, [
    O? o,
  ]) => Map<String, TypeInfo>.unmodifiable(
    fieldsTypes(o).entries
        .where((e) => typeFilter(e.key, e.value))
        .toMapFromEntries(),
  );

  Map<String, TypeInfo> fieldsWithTypeAndAnnotations(
    bool Function(
      String fieldName,
      TypeInfo fieldType,
      List<EntityAnnotation>? fieldAnnotations,
    )
    typeFilter, [
    O? o,
  ]) {
    final fieldsAnnotations = fieldsEntityAnnotations();

    return Map.unmodifiable(
      fieldsTypes(o).entries
          .where((e) => typeFilter(e.key, e.value, fieldsAnnotations[e.key]))
          .toMapFromEntries(),
    );
  }

  void inspectObject(O? o);

  FutureOr<Map<String, Object?>> resolveFieldsValues(
    Map<String, Object?> fields, {
    O? o,
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityResolutionRules? resolutionRules,
  }) {
    entityCache ??= JsonEntityCacheSimple();

    final resolutionRulesResolved = resolveEntityResolutionRules(
      resolutionRules,
    );

    var fieldsTypes = this.fieldsTypes(o);

    // The values are resolved in the fields order, written straight into the
    // result (no intermediate entries or maps): a value that resolves
    // asynchronously is kept as a `Future` and awaited with the others at
    // the end (all of them started first, as before). Without one, the
    // result is returned synchronously.
    final resolved = <String, Object?>{};
    List<String>? futureKeys;
    List<Future<Object?>>? futures;

    for (var e in fields.entries) {
      var f = e.key;
      var v = e.value;
      var t = fieldsTypes[f];
      var v2 = resolveFieldValue(
        f,
        t,
        v,
        entityProvider: entityProvider,
        entityCache: entityCache,
        entityHandlerProvider: entityHandlerProvider,
        entityRepositoryProvider: entityRepositoryProvider,
        resolutionRules: resolutionRulesResolved,
      );

      if (t != null) {
        if (t.isEntityReferenceType) {
          var entityType = t.arguments0 ?? TypeInfo.tObject;

          v2 = v2.resolveMapped(
            (val) => entityType.toEntityReference(
              val,
              // If the value can't be resolved, at least set the ID of the `EntityReference`:
              id: val == null && v.isEntityIDType ? v : null,
              type: entityType.type,
              entityProvider: entityProvider,
              entityHandlerProvider: entityHandlerProvider,
              entityCache: entityCache,
            ),
          );
        } else if (t.isEntityReferenceListType) {
          var entityType = t.arguments0 ?? TypeInfo.tObject;

          v2 = v2.resolveMapped(
            (val) => entityType.toEntityReferenceList(
              val,
              type: entityType.type,
              entityProvider: entityProvider,
              entityHandlerProvider: entityHandlerProvider,
              entityCache: entityCache,
            ),
          );
        } else if (t.isListEntity) {
          var entityType = t.arguments0 ?? TypeInfo.tObject;
          v2 = v2.resolveMapped((val) => entityType.toCastedList(val));
        }
      }

      if (v2 is Future) {
        (futureKeys ??= <String>[]).add(f);
        (futures ??= <Future<Object?>>[]).add(v2);
        resolved[f] = null; // Keeps the key in the fields order.
      } else {
        resolved[f] = v2;
      }
    }

    if (futures == null) return resolved;

    final keys = futureKeys!;
    return Future.wait<Object?>(futures).then((values) {
      for (var i = 0; i < keys.length; ++i) {
        resolved[keys[i]] = values[i];
      }
      return resolved;
    });
  }

  FutureOr<Object?> resolveFieldValue(
    String fieldName,
    TypeInfo? fieldType,
    Object? value, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityResolutionRules? resolutionRules,
  }) => resolveValueByType(
    fieldType,
    value,
    entityProvider: entityProvider,
    entityCache: entityCache,
    entityHandlerProvider: entityHandlerProvider,
    entityRepositoryProvider: entityRepositoryProvider,
    resolutionRules: resolutionRules,
  );

  _FieldsMapLayout? _fieldsMapLayout;

  /// The same as [getFieldsValuesFromMap] (the values of [fieldsNames] in
  /// [map], by a case insensitive key match), but the key of each field is
  /// resolved once per layout of [map] (its keys, in order) and reused while
  /// the maps have the same keys: e.g. the rows of a select.
  Map<String, Object?> _getFieldsValuesFromMapByLayout(
    List<String> fieldsNames,
    Map<String, Object?> map,
    List<String>? returnMapUsedKeys,
  ) {
    var layout = _fieldsMapLayout;
    if (layout == null || !layout.matches(fieldsNames, map)) {
      var mapLC = <String, String>{};
      var mapSimple = <String, String>{};
      var fieldsNamesIndexes = this.fieldsNamesIndexes();
      var fieldsNamesLC = this.fieldsNamesLC();
      var fieldsNamesSimple = this.fieldsNamesSimple();

      var keys = List<String?>.generate(fieldsNames.length, (i) {
        var f = fieldsNames[i];
        var idx = fieldsNamesIndexes[f]!;
        return getFieldKeyInMap(
          f,
          map,
          fieldLC: fieldsNamesLC[idx],
          fieldSimple: fieldsNamesSimple[idx],
          mapLC: mapLC,
          mapSimple: mapSimple,
        );
      }, growable: false);

      layout = _fieldsMapLayout = _FieldsMapLayout(
        fieldsNames,
        map.keys.toList(growable: false),
        keys,
      );
    }

    var values = <String, Object?>{};
    var keys = layout.keysByField;

    for (var i = 0; i < keys.length; ++i) {
      var key = keys[i];
      if (key == null) continue;
      returnMapUsedKeys?.add(key);
      values[fieldsNames[i]] = map[key];
    }

    return values;
  }

  FutureOr<Map<String, Object?>> resolveFieldsNamesAndValues(
    Map<String, dynamic> fields, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    List<String>? returnFieldsUsedKeys,
    EntityResolutionRules? resolutionRules,
  }) {
    var fieldsNames = this.fieldsNames();

    var fieldsValues = _getFieldsValuesFromMapByLayout(
      fieldsNames,
      fields,
      returnFieldsUsedKeys,
    );

    return resolveFieldsValues(
      fieldsValues,
      entityProvider: entityProvider,
      entityCache: entityCache,
      entityHandlerProvider: entityHandlerProvider,
      entityRepositoryProvider: entityRepositoryProvider,
      resolutionRules: resolutionRules,
    );
  }

  FutureOr<dynamic> resolveEntityFieldValue(
    O o,
    String key,
    dynamic value, {
    bool resolveFiledName = false,
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) {
    entityCache ??= JsonEntityCacheSimple();
    var fieldType = getFieldType(o, key, resolveFiledName: resolveFiledName);
    return resolveValueByType(
      fieldType,
      value,
      entityProvider: entityProvider,
      entityCache: entityCache,
      resolutionRules: resolutionRules,
    );
  }

  static final TypeInfo _typeInfoTime = TypeInfo(Time);
  static final TypeInfo _typeInfoDateTime = TypeInfo(DateTime);
  static final TypeInfo _typeInfoDecimal = TypeInfo(Decimal);
  static final TypeInfo _typeInfoDynamicInt = TypeInfo(DynamicInt);
  static final TypeInfo _typeInfoUint8List = TypeInfo(Uint8List);

  static final RegExp _regExpStringList = RegExp(
    r'^\s*(?:\d+|[^\s,;]+)(?:\s*[,;]\s*(?:\d+|[^\s,;]+))*\s*(?:[,;]\s*)?$',
  );

  FutureOr<T?> resolveValueByType<T>(
    TypeInfo? type,
    Object? value, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityResolutionRules? resolutionRules,
  }) {
    if (type == null) {
      return value as T?;
    }

    if (value == null) {
      if (type.isEntityReferenceBaseType) {
        return type.parseEntity<T>(value);
      }

      return null;
    }

    if (type.isPrimitiveType) {
      return type.parse(value) as T?;
    } else if (type.equalsType(_typeInfoTime)) {
      return Time.from(value) as T?;
    } else if (type.equalsType(_typeInfoDateTime)) {
      if (value is String) {
        var dateTime = parseDateTimeISOUTCFast(value);
        if (dateTime != null) return dateTime as T?;
      }
      return TypeParser.parseDateTime(value) as T?;
    } else if (type.equalsType(_typeInfoDecimal)) {
      return Decimal.from(value) as T?;
    } else if (type.equalsType(_typeInfoDynamicInt)) {
      return DynamicInt.from(value) as T?;
    }

    {
      // A [value] already of the requested type [T] (a specific one, equal
      // to [type]) is returned as is. The conditions that don't depend on
      // [value] are checked first: they're usually false (e.g. a field
      // resolved as `Object?`), and `TypeInfo.from(value)` is not cheap.
      var tType = TypeInfo.fromType(T);
      if (!tType.isAnyType && !type.hasArguments && type.equalsType(tType)) {
        var valueType = TypeInfo.from(value);
        if (type.equalsTypeOrEntityType(valueType) && value is T) {
          return value as T;
        }
      }
    }

    final resolutionRulesResolved = resolveEntityResolutionRules(
      resolutionRules,
    );

    if (type.equalsType(_typeInfoUint8List)) {
      return _resolveValueAsUInt8List(value, resolutionRulesResolved) as T?;
    }

    entityCache ??= JsonEntityCacheSimple();

    if (value is String &&
        (type.isListEntity || type.isEntityReferenceListType) &&
        _regExpStringList.hasMatch(value)) {
      var list = TypeParser.parseList(value);
      if (list != null) {
        value = list;
      }
    }

    if (value is List<Object?>) {
      return _resolveListByType<T>(
        type,
        value,
        entityProvider,
        entityHandlerProvider,
        entityRepositoryProvider,
        entityCache,
        resolutionRulesResolved,
      );
    } else if (value is Map<String, Object?>) {
      return _resolveMapByType<T>(
        type,
        value,
        entityProvider,
        entityHandlerProvider,
        entityRepositoryProvider,
        entityCache,
        resolutionRulesResolved,
      );
    } else {
      return _resolveEntityByType<T>(
        type,
        value,
        entityProvider,
        entityHandlerProvider,
        entityRepositoryProvider,
        entityCache,
        resolutionRulesResolved,
      );
    }
  }

  FutureOr<T?> _resolveListByType<T>(
    TypeInfo type,
    List<Object?> value,
    EntityProvider? entityProvider,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    JsonEntityCache entityCache,
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    final isTypedList = type.isList && type.hasArguments;

    if (!isTypedList && !type.isEntityReferenceListType) {
      return type.parseEntity<T>(value);
    }

    // A typed `List<E>` or an `EntityReferenceList<E>`: resolve the elements
    // through `E`'s handler.
    var elementType = type.arguments.first;

    var valEntityHandler = _resolveEntityHandler(
      elementType,
      entityProvider,
      entityHandlerProvider,
      entityRepositoryProvider,
    );

    if (!isTypedList) {
      // An `EntityReferenceList` of a lazy (not eager) type keeps the
      // references, without loading the entities:
      var eagerEntityType = resolutionRulesResolved.isEagerEntityType(
        elementType.type,
      );
      if (!eagerEntityType) {
        return elementType.toEntityReferenceList(
          value,
          entityProvider: entityProvider,
          entityHandler: valEntityHandler,
          entityCache: entityCache,
        ) as T;
      }
    }

    return _resolveListValueByType<T>(
      valEntityHandler,
      value,
      elementType,
      entityProvider,
      entityCache,
      resolutionRulesResolved,
    );
  }

  FutureOr<T?> _resolveMapByType<T>(
    TypeInfo type,
    Map<String, Object?> value,
    EntityProvider? entityProvider,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    JsonEntityCache entityCache,
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    if (type.isMap) {
      return type.parse<T>(value);
    } else {
      var valEntityHandler = _resolveEntityHandler(
        type,
        entityProvider,
        entityHandlerProvider,
        entityRepositoryProvider,
      );

      Object? resolved;

      if (type.isEntityReferenceType) {
        resolved = type.arguments0!.toEntityReference(
          value,
          entityHandler: valEntityHandler,
          entityHandlerProvider: entityHandlerProvider,
          entityCache: entityCache,
        );
      } else if (type.isEntityReferenceListType) {
        resolved = type.arguments0!.toEntityReferenceList(
          value,
          entityHandler: valEntityHandler,
          entityHandlerProvider: entityHandlerProvider,
          entityCache: entityCache,
        );
      } else {
        resolved = valEntityHandler != null
            ? valEntityHandler.createFromMap(
                value,
                entityProvider: entityProvider,
                entityCache: entityCache,
                resolutionRules: resolutionRulesResolved,
              )
            : value;
      }

      return resolved as FutureOr<T?>;
    }
  }

  FutureOr<T?> _resolveEntityByType<T>(
    TypeInfo type,
    Object? value,
    EntityProvider? entityProvider,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    JsonEntityCache entityCache,
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    if (value == null || type.isBasicType) {
      return type.parseEntity<T>(value);
    }

    var entityType = type.entityType;

    if (entityType == null) {
      var parsed = type.parseEntity<T>(value);
      if (parsed != null) return parsed;

      return _resolveValueByEntityHandler<T>(
        value,
        type,
        entityProvider,
        entityCache,
        entityHandlerProvider,
        entityRepositoryProvider,
        resolutionRulesResolved,
      );
    }

    var valEntityHandler = _resolveEntityHandler(
      type,
      entityProvider,
      entityHandlerProvider,
      entityRepositoryProvider,
    );

    Object id = valEntityHandler?.resolveID(value) ?? value;

    if (id.isEntityIDType) {
      var entity = entityCache.getCachedEntityByID(id, type: entityType);
      if (entity != null) return entity as T;
    }

    var parsed = type.parseEntity<T>(value);
    if (parsed != null) return parsed;

    var eagerEntityType =
        entityProvider != null &&
        resolutionRulesResolved.isEagerEntityType(entityType);

    if (eagerEntityType) {
      var entityAsync = entityProvider.getEntityByID(
        id,
        type: entityType,
        resolutionRules: resolutionRulesResolved,
      );

      if (entityAsync != null) {
        return entityAsync.resolveMapped<T?>((entity) {
          if (entity != null) {
            entityCache.cacheEntity(entity);
            return entity as T?;
          }
          return _resolveValueByEntityHandler<T>(
            value,
            type,
            entityProvider,
            entityCache,
            entityHandlerProvider,
            entityRepositoryProvider,
            resolutionRulesResolved,
            valEntityHandler,
          );
        });
      }
    }

    return _resolveValueByEntityHandler<T>(
      value,
      type,
      entityProvider,
      entityCache,
      entityHandlerProvider,
      entityRepositoryProvider,
      resolutionRulesResolved,
      valEntityHandler,
    );
  }

  FutureOr<T?> _resolveListValueByType<T>(
    EntityHandler? valEntityHandler,
    List<Object?> value,
    TypeInfo elementType,
    EntityProvider? entityProvider,
    EntityCache entityCache,
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    if (!elementType.isBasicType) {
      var totalEntitiesToResolve = 0;
      var totalResolvedEntities = 0;

      value = value.map((e) {
        if (e.isEntityIDType) {
          totalEntitiesToResolve++;

          var id = valEntityHandler?.resolveID(e) ?? e;

          var entity = entityCache.getCachedEntityByID(
            id,
            type: elementType.type,
          );

          if (entity != null) {
            totalResolvedEntities++;
            return entity;
          } else {
            return e;
          }
        } else {
          return e;
        }
      }).toList();

      if (totalResolvedEntities == totalEntitiesToResolve &&
          value.length == totalResolvedEntities) {
        if (valEntityHandler != null) {
          return valEntityHandler.castList(value, elementType.type)! as T;
        } else {
          return value as T;
        }
      }
    }

    // Without the element type's handler, this handler resolves the
    // elements (and the list isn't cast to the element type):
    final EntityHandler resolver = valEntityHandler ?? this;

    var listFutures = TypeParser.parseList(
      value,
      elementParser: (e) => resolver.resolveValueByType(
        elementType,
        e,
        entityProvider: entityProvider,
        entityCache: entityCache,
        resolutionRules: resolutionRulesResolved,
      ),
    );

    if (listFutures == null) return null;

    if (valEntityHandler != null) {
      return listFutures.resolveAll().resolveMapped((l) {
        return valEntityHandler.castList(l, elementType.type)! as T;
      });
    } else {
      return listFutures.resolveAll().resolveMapped((l) => l as T);
    }
  }

  FutureOr<Uint8List?> _resolveValueAsUInt8List(
    Object? value,
    EntityResolutionRulesResolved resolutionRulesResolved,
  ) {
    if (value == null) return null;
    var bytes = TypeParser.parseUInt8List(value);
    if (bytes != null) return bytes;

    if (value is String) {
      value = value.trim();

      if (value.isEmpty) {
        return null;
      } else if (value.startsWith("data:")) {
        var dataURL = DataURLBase64.parse(value);
        return dataURL?.payloadArrayBuffer;
      } else if (value.startsWith("hex:")) {
        var hexData = value.substring(4);
        try {
          var data = hex.decode(hexData);
          return data;
        } catch (_) {
          // Not a HEX data:
        }
      } else if (value.startsWith("base64:")) {
        var base64Data = value.substring(7);
        try {
          var data = dart_convert.base64.decode(base64Data);
          return data;
        } catch (_) {
          // Not a Base64 data:
        }
      } else if (value.startsWith("url(") && value.endsWith(")")) {
        var allowReadFile = resolutionRulesResolved.allowReadFile;
        if (!allowReadFile) return null;

        var path = value.substring(4, value.length - 1);
        if ((path.startsWith('"') && path.endsWith('"')) ||
            (path.startsWith("'") && path.endsWith("'"))) {
          path = path.substring(1, path.length - 1);
        }

        var apiPlatform = APIPlatform.get();
        var filePath = apiPlatform.resolveFilePath(path);

        if (filePath != null) {
          var bytes = apiPlatform.readFileAsBytes(filePath);
          return bytes;
        }
      }

      try {
        var data = dart_convert.base64.decode(value);
        return data;
      } catch (_) {
        // not a Base64 data:

        try {
          var data = hex.decode(value);
          return data;
        } catch (_) {
          // not a HEX data:
          return null;
        }
      }
    }

    return null;
  }

  FutureOr<T?> _resolveValueByEntityHandler<T>(
    Object value,
    TypeInfo type,
    EntityProvider? entityProvider,
    EntityCache entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityResolutionRulesResolved resolutionRulesResolved, [
    EntityHandler? valEntityHandler,
  ]) {
    valEntityHandler ??= _resolveEntityHandler(
      type,
      entityProvider,
      entityHandlerProvider,
      entityRepositoryProvider,
    );

    var allowEntityFetch =
        resolutionRulesResolved.allowEntityFetch ||
        entityCache.allowEntityFetch;

    if (allowEntityFetch && type.isEntityReferenceBaseType) {
      var entityType = type.entityType;
      var eager =
          entityType != null &&
          resolutionRulesResolved.isEagerEntityType(entityType);
      allowEntityFetch = eager;
    }

    if (allowEntityFetch) {
      var entityRepository = valEntityHandler?.getEntityRepositoryByTypeInfo(
        type,
        entityRepositoryProvider: entityRepositoryProvider,
        entityHandlerProvider: entityHandlerProvider ?? provider,
      );

      if (entityRepository != null) {
        var id = valEntityHandler?.resolveID(value) ?? value;
        var transaction = _resolveTransaction(entityProvider, entityCache);

        var retEntity = entityRepository.selectByID(
          id,
          transaction: transaction,
          resolutionRules: resolutionRulesResolved,
        );
        return retEntity.resolveMapped((val) {
          return val as T?;
        });
      }
    }

    try {
      Type jsonType;
      if (type.isEntityReferenceType) {
        var entityType = type.arguments0 ?? TypeInfo.tObject;

        var entityReference = entityType.toEntityReference(
          value,
          entityHandler: valEntityHandler,
          entityHandlerProvider: entityHandlerProvider ?? provider,
          entityCache: entityCache,
        );

        return entityReference as T;
      } else if (type.isEntityReferenceListType) {
        var entityType = type.arguments0 ?? TypeInfo.tObject;

        var entityReferenceList = entityType.toEntityReferenceList(
          value,
          entityHandler: valEntityHandler,
          entityHandlerProvider: entityHandlerProvider ?? provider,
          entityCache: entityCache,
        );

        return entityReferenceList as T;
      } else {
        jsonType = type.type;
      }

      var value2 = Json.fromJson(
        value,
        type: jsonType,
        entityHandlerProvider: entityHandlerProvider ?? provider,
        entityCache: entityCache,
        autoResetEntityCache: false,
      );

      if (value2 != null) {
        return value2 as T?;
      } else {
        return value as T?;
      }
    } catch (e) {
      return value as T?;
    }
  }

  Transaction? _resolveTransaction(
    EntityProvider? entityProvider,
    EntityCache entityCache,
  ) {
    if (entityProvider is Transaction) {
      return entityProvider;
    } else if (entityCache is Transaction) {
      return entityCache;
    }

    return null;
  }

  List? castList(List list, Type type) {
    if (type == this.type) {
      if (list.any((e) => e == null)) {
        throw ArgumentError(
          "Can't cast to List<$type> due to null elements in it.",
        );
      }
      return List<O>.from(list);
    }
    return null;
  }

  List? castListNullable(List list, Type type) {
    if (type == this.type) {
      return List<O?>.from(list);
    }
    return null;
  }

  Iterable? castIterable(Iterable itr, Type type) {
    if (type == this.type) {
      return itr.cast<O>();
    }
    return null;
  }

  Iterable? castIterableNullable(Iterable itr, Type type) {
    if (type == this.type) {
      return itr.cast<O?>();
    }
    return null;
  }

  bool canCastIterable(Iterable itr, Type type) {
    if (type == this.type) {
      return itr.every((e) => e is O);
    }
    return false;
  }

  bool canCastIterableNullable(Iterable itr, Type type) {
    if (type == this.type) {
      return itr.every((e) => e is O?);
    }
    return false;
  }

  IterableClassification classifyIterableElements(Iterable<Object?> itr) {
    var hasNull = false;
    var hasObj = false;
    var hasMap = false;
    var hasId = false;
    var hasOther = false;

    for (var e in itr) {
      if (e == null) {
        hasNull = true;
      } else if (e is O) {
        hasObj = true;
      } else if (e is Map) {
        hasMap = true;
      } else if (e.isEntityIDPrimitiveType) {
        hasId = true;
      } else {
        hasOther = true;
      }
    }

    return IterableClassification(
      hasNull: hasNull,
      hasObj: hasObj,
      hasMap: hasMap,
      hasId: hasId,
      hasOther: hasOther,
    );
  }

  EntityHandler? _resolveEntityHandler(
    TypeInfo fieldType,
    EntityProvider? entityProvider,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
  ) {
    var entityType = fieldType.entityType;
    if (entityType == null) return null;

    if (entityRepositoryProvider == null) {
      if (this is EntityRepositoryProvider) {
        entityRepositoryProvider = this as EntityRepositoryProvider;
      } else if (entityProvider is EntityRepositoryProvider) {
        entityRepositoryProvider = entityProvider;
      }
    }

    if (type == entityType) return this;

    // Each step below returns as soon as it resolves a handler, so the next
    // step is reached only while the handler is still unresolved.
    EntityHandler? valEntityHandler;

    if (entityRepositoryProvider != null) {
      var entityRepository = entityRepositoryProvider.getEntityRepositoryByType(
        entityType,
      );
      valEntityHandler = entityRepository?.entityHandler;
      if (valEntityHandler != null) return valEntityHandler;
    }

    if (entityHandlerProvider != null) {
      valEntityHandler = entityHandlerProvider.getEntityHandler(
        type: entityType,
      );
    }

    valEntityHandler ??=
        getEntityHandler(type: entityType) ??
        getEntityRepositoryByType(
          entityType,
          entityHandlerProvider: provider,
        )?.entityHandler;

    return valEntityHandler;
  }

  /// Cache of [fieldsNamesIndexes]: field name -> index in [fieldsNames].
  /// The fields of an entity type are fixed, so it's built once.
  Map<String, int>? _fieldsNamesIndexes;

  Map<String, int> fieldsNamesIndexes([O? o]) =>
      _fieldsNamesIndexes ??= buildFieldsNamesIndexes(fieldsNames(o));

  /// Cache of [fieldsNamesLC]: the [fieldsNames] in lower case, used for
  /// case-insensitive field lookups. Built once (fixed fields).
  List<String>? _fieldsNamesLC;

  List<String> fieldsNamesLC([O? o]) =>
      _fieldsNamesLC ??= buildFieldsNamesLC(fieldsNames(o));

  /// Cache of [fieldsNamesSimple]: the [fieldsNames] as simple keys
  /// (`fieldToSimpleKey`), used for lenient field lookups. Built once (fixed
  /// fields).
  List<String>? _fieldsNamesSimple;

  List<String> fieldsNamesSimple([O? o]) =>
      _fieldsNamesSimple ??= buildFieldsNamesSimple(fieldsNames(o));

  TypeInfo? getFieldType(O? o, String key, {bool resolveFiledName = false});

  /// Resolves the `orderBy` parameter of a `select*` ([orderBy]: a field
  /// name, in any spelling [resolveFiledName] accepts, such as the
  /// `snake_case` of its column) to the name of the entity field it orders
  /// by. Shared by every repository and adapter, so they all accept and
  /// refuse the same fields.
  ///
  /// Throws an [ArgumentError] when [orderBy] isn't a field of [type], or is
  /// one that has no order of its own: a reference to another entity
  /// ([EntityReference], an entity), or a collection (a to-many
  /// relationship, a [List], a [Map]). Order by such a field's own column
  /// (e.g. its ID) through the referenced entity's repository instead.
  String resolveOrderByField(String orderBy) {
    var fieldsNames = this.fieldsNames();
    var fieldName = resolveFiledName(fieldsNames, orderBy);
    if (fieldName == null) {
      throw ArgumentError.value(
        orderBy,
        'orderBy',
        "Not a field of `$type`: $fieldsNames",
      );
    }

    var typeInfo = getFieldType(null, fieldName);
    if (typeInfo != null) {
      var fieldType = typeInfo.type;
      // An entity field is one whose type has an `EntityHandler` or a
      // repository: `isValidEntityType` alone can't tell, since an enum not
      // registered as a reflected enum also passes it.
      var isEntityField =
          isValidEntityType(fieldType) &&
          (getEntityHandler(type: fieldType) != null ||
              getEntityRepositoryByType(fieldType) != null);

      if (typeInfo.isEntityReferenceBaseType ||
          typeInfo.isListEntityOrReference ||
          TypeParser.isCollectionType(fieldType) ||
          isEntityField) {
        throw ArgumentError.value(
          orderBy,
          'orderBy',
          "Field `$fieldName` of `$type` can't be ordered by "
              "(${typeInfo.toString(withT: false)}): "
              "only a scalar field (number, string, date, enum, bool) can",
        );
      }
    }

    return fieldName;
  }

  /// Returns the [TypeInfo] of field [key] from [_fieldsTypesCache] (`null`
  /// if not cached yet or not found). With [resolveFiledName], a [key] not
  /// found as is gets resolved against [fieldsNames] (case/format lenient).
  ///
  /// The first lookup step of [getFieldType] in [GenericEntityHandler] and
  /// [ClassReflectionEntityHandler]; each one then falls back to its own
  /// source (the entity instance, or the reflection).
  TypeInfo? _getCachedFieldType(String key, bool resolveFiledName) {
    final fieldsTypes = _fieldsTypesCache;
    if (fieldsTypes == null) return null;

    var fieldType = fieldsTypes[key];

    if (fieldType == null && resolveFiledName) {
      var resolvedFieldName = this.resolveFiledName(fieldsNames(), key);
      if (resolvedFieldName != null) {
        fieldType = fieldsTypes[resolvedFieldName];
      }
    }

    return fieldType;
  }

  /// Cache of [getFieldsTypes] (also filled by subclasses' [fieldsTypes]):
  /// field name -> [TypeInfo]. Resolving each field type can be expensive
  /// (reflection), and the fields of an entity type are fixed.
  Map<String, TypeInfo>? _fieldsTypesCache;

  Map<String, TypeInfo> getFieldsTypes([O? o]) {
    return _fieldsTypesCache ??= Map<String, TypeInfo>.unmodifiable(
      Map<String, TypeInfo>.fromEntries(
        fieldsNames(o).map(
          (key) => MapEntry<String, TypeInfo>(
            key,
            getFieldType(o, key, resolveFiledName: false)!,
          ),
        ),
      ),
    );
  }

  /// Cache of [getFieldsEnumTypes]: the fields whose type is a registered
  /// enum. Built once (fixed fields; a reflection lookup per field).
  Map<String, TypeInfo>? _fieldsEnumTypesCache;

  Map<String, TypeInfo> getFieldsEnumTypes([O? o]) {
    var enumFields = _fieldsEnumTypesCache;
    if (enumFields != null) return enumFields;

    final reflectionFactory = ReflectionFactory();

    var mapEnumFields = getFieldsTypes(o).entries
        .where(
          (e) =>
              reflectionFactory.getRegisterEnumReflection(e.value.type) != null,
        )
        .toMapFromEntries();

    return _fieldsEnumTypesCache = Map<String, TypeInfo>.unmodifiable(
      mapEnumFields,
    );
  }

  /// Cache of [getFieldsEntityTypes]: the (non-enum) fields that hold a
  /// single entity (or reference). Built once (fixed fields).
  Map<String, TypeInfo>? _fieldsEntityTypesCache;

  Map<String, TypeInfo> getFieldsEntityTypes([O? o]) {
    var entityFields = _fieldsEntityTypesCache;
    if (entityFields != null) return entityFields;

    var enumFields = getFieldsEnumTypes(o);

    var mapEntityFields = getFieldsTypes().entries
        .map((e) {
          var field = e.key;
          var typeInfo = e.value;

          if (enumFields.containsKey(field)) return null;

          if (typeInfo.isListEntityOrReference) return null;

          var entityType = typeInfo.entityType;
          if (entityType == null) return null;

          return MapEntry(field, typeInfo);
        })
        .nonNulls
        .toMapFromEntries();

    return _fieldsEntityTypesCache = Map<String, TypeInfo>.unmodifiable(
      mapEntityFields,
    );
  }

  /// Cache of [getFieldsListEntityTypes]: the (non-enum) fields that hold a
  /// list of entities (or references). Built once (fixed fields).
  Map<String, TypeInfo>? _fieldsListEntityTypesCache;

  Map<String, TypeInfo> getFieldsListEntityTypes([O? o]) {
    var listEntityFields = _fieldsListEntityTypesCache;
    if (listEntityFields != null) return listEntityFields;

    var enumFields = getFieldsEnumTypes(o);

    var mapListEntityFields = getFieldsTypes().entries
        .map((e) {
          var field = e.key;
          var typeInfo = e.value;

          if (enumFields.containsKey(field)) return null;

          if (!typeInfo.isListEntityOrReference) return null;

          var entityType = typeInfo.entityType;
          if (entityType == null) return null;

          return MapEntry(field, typeInfo);
        })
        .nonNulls
        .toMapFromEntries();

    return _fieldsListEntityTypesCache = Map<String, TypeInfo>.unmodifiable(
      mapListEntityFields,
    );
  }

  List<EntityAnnotation>? getFieldEntityAnnotations(O? o, String key);

  /// The entity's indexes ([EntityIndex], e.g. composite indexes): none by
  /// default.
  List<EntityIndex> getEntityIndexes() => const <EntityIndex>[];

  Map<String, List<EntityAnnotation>>? getAllFieldsEntityAnnotations([O? o]) {
    var fieldsNames = this.fieldsNames(o);

    var entries = fieldsNames.map((f) {
      var annotations = getFieldEntityAnnotations(o, f);
      return annotations == null ? null : MapEntry(f, annotations);
    }).nonNulls;

    var map = Map<String, List<EntityAnnotation>>.fromEntries(entries);

    return map.isEmpty ? null : map;
  }

  Map<String, List<T>> getAllFieldsWithEntityAnnotation<
    T extends EntityAnnotation
  >([O? o, bool Function(T e)? filter]) {
    var annotations = getAllFieldsEntityAnnotations(o);
    if (annotations == null) return {};

    var entries = annotations.entries;

    Iterable<MapEntry<String, List<T>>> entriesTyped;

    if (filter != null) {
      entriesTyped = entries.map(
        (e) => MapEntry(e.key, e.value.whereType<T>().where(filter).toList()),
      );
    } else {
      entriesTyped = entries.map(
        (e) => MapEntry(e.key, e.value.whereType<T>().toList()),
      );
    }

    entriesTyped = entriesTyped.where((e) => e.value.isNotEmpty);

    return entriesTyped.toMapFromEntries();
  }

  EntityFieldInvalid? validateFieldValue<V>(
    O o,
    String key, {
    V? value,
    bool nullValue = false,
  }) => _validateFieldValueImpl<V>(o, key, value, nullValue, IdenticalSet());

  EntityFieldInvalid? _validateFieldValueImpl<V>(
    O o,
    String key,
    V? value,
    bool nullValue,
    IdenticalSet<Object> validatedEntities,
  ) {
    if (value == null) {
      if (nullValue) {
        value = null;
      } else {
        value = getField<V>(o, key);
      }
    }

    Object? resolvedValue = value;

    if (value is EntityReference) {
      if (value.isNull) {
        resolvedValue = null;
      } else {
        resolvedValue = value.entity;
      }
    } else if (value is EntityReferenceList) {
      if (value.isNull) {
        resolvedValue = null;
      } else {
        resolvedValue = value.entities;
      }
    }

    var annotations = getFieldEntityAnnotations(o, key);
    if (annotations != null && annotations.isNotEmpty) {
      for (var a in annotations) {
        if (a is EntityField) {
          var invalid = a.validateValue(
            resolvedValue,
            entityType: type,
            fieldName: key,
          );
          if (invalid != null) return invalid;
        }
      }
    }

    if (resolvedValue != null) {
      var fieldType = getFieldType(o, key, resolveFiledName: true);

      if (fieldType != null) {
        EntityHandler<Object>? fieldEntityHandler;

        if (fieldType.isListEntityOrReference) {
          fieldEntityHandler = getEntityHandler(
            obj: resolvedValue,
            type: fieldType.arguments0!.type,
          );
        } else if (!fieldType.isBasicType) {
          fieldEntityHandler = getEntityHandler(
            obj: resolvedValue,
            type: fieldType.entityType,
          );
        }

        if (fieldEntityHandler != null) {
          var values = resolvedValue is List ? resolvedValue : [resolvedValue];

          for (var i = 0; i < values.length; ++i) {
            var v = values[i];
            if (!fieldEntityHandler.isEntityInstance(v)) continue;

            var invalids = fieldEntityHandler._validateAllFieldsImpl(
              v as dynamic,
              validatedEntities,
            );

            if (invalids != null && invalids.isNotEmpty) {
              return EntityFieldInvalid(
                'entity($fieldType) field${invalids.length > 1 ? 's' : ''}(${invalids.keys.join(',')})',
                resolvedValue,
                entityType: type,
                fieldName: key,
                subEntityErrors: invalids,
              );
            }
          }
        }
      }
    }

    return null;
  }

  bool isValidFieldValue<V>(
    O o,
    String key, {
    V? value,
    bool nullValue = false,
  }) => _isValidFieldValueImpl<V>(o, key, value, nullValue, IdenticalSet());

  bool _isValidFieldValueImpl<V>(
    O o,
    String key,
    V? value,
    bool nullValue,
    IdenticalSet<Object> validatedEntities,
  ) =>
      _validateFieldValueImpl<V>(o, key, value, nullValue, validatedEntities) ==
      null;

  void checkFieldValue<V>(
    O o,
    String key, {
    V? value,
    bool nullValue = false,
  }) => _checkFieldValueImpl<V>(o, key, value, nullValue, IdenticalSet());

  void _checkFieldValueImpl<V>(
    O o,
    String key,
    V? value,
    bool nullValue,
    IdenticalSet<Object> validatedEntities,
  ) {
    var invalid = _validateFieldValueImpl<V>(
      o,
      key,
      value,
      nullValue,
      validatedEntities,
    );
    if (invalid == null) return;

    throw invalid;
  }

  bool allFieldsValids(O o) => _allFieldsValidsImpl(o, IdenticalSet());

  bool _allFieldsValidsImpl(O o, IdenticalSet<Object> validatedEntities) {
    var fieldsNames = this.fieldsNames(o);
    for (var f in fieldsNames) {
      if (!_isValidFieldValueImpl<dynamic>(
        o,
        f,
        null,
        false,
        validatedEntities,
      )) {
        return false;
      }
    }
    return true;
  }

  Map<String, EntityFieldInvalid>? validateAllFields(O o) =>
      _validateAllFieldsImpl(o, IdenticalSet());

  Map<String, EntityFieldInvalid>? _validateAllFieldsImpl(
    O o,
    IdenticalSet<Object> validatedEntities,
  ) {
    if (o == null || !validatedEntities.add(o)) {
      return null;
    }

    var fieldsNames = this.fieldsNames(o);

    Map<String, EntityFieldInvalid>? errors;

    for (var f in fieldsNames) {
      var invalid = _validateFieldValueImpl<dynamic>(
        o,
        f,
        null,
        false,
        validatedEntities,
      );
      if (invalid != null) {
        errors ??= <String, EntityFieldInvalid>{};
        errors[f] = invalid;
      }
    }

    return errors;
  }

  void checkAllFieldsValues(O o) =>
      _checkAllFieldsValuesImpl(o, IdenticalSet());

  void _checkAllFieldsValuesImpl(O o, IdenticalSet<Object> validatedEntities) {
    if (o == null || !validatedEntities.add(o)) {
      return;
    }

    var fieldsNames = this.fieldsNames(o);

    for (var f in fieldsNames) {
      _checkFieldValueImpl<dynamic>(o, f, null, false, validatedEntities);
    }
  }

  V? getField<V>(O o, String key);

  Map<String, dynamic> getFields(O o) {
    return Map<String, dynamic>.fromEntries(
      fieldsNames(o)
          .map((key) => MapEntry<String, dynamic>(key, getField(o, key))),
    );
  }

  void setField<V>(
    O o,
    String key,
    V? value, {
    bool log = true,
    EntityCache? entityCache,
  });

  bool trySetField<V>(O o, String key, V? value, {EntityCache? entityCache}) {
    try {
      setField<V>(o, key, value, log: false, entityCache: entityCache);
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Creates a copy of [obj].
  ///
  /// - The default implementation uses JSON to copy the internal data.
  FutureOr<O?> copy(O obj) {
    var json = toJson(obj);

    if (json is Map<String, dynamic>) {
      return createFromMap(json);
    }

    return null;
  }

  late JsonReviver _jsonReviver;

  JsonReviver get jsonReviver => _jsonReviver;

  set jsonReviver(JsonReviver? value) {
    _jsonReviver = value ?? _defaultJsonReviver;
  }

  Object? _defaultJsonReviver(Object? key, Object? value) {
    if (key != null) {
      return value;
    }

    if (value is Map<String, dynamic>) {
      return createFromMapSync(
        value,
        entityProvider: EntityRepositoryProvider.globalProvider,
      );
    }

    return value;
  }

  O decodeObjectJson(String json) => decodeJson<O>(json)!;

  List<O> decodeObjectListJson(String json) {
    // The `jsonReviver` resolves only the top-level object (`key == null`):
    // each element of the list is resolved as one.
    var itr = decodeJson<Iterable>(json)!;
    if (itr is List<O>) return itr;
    return itr.map((e) => e is O ? e : jsonReviver(null, e) as O).toList();
  }

  T? decodeJson<T>(String json) {
    return dart_convert.json.decode(json, reviver: jsonReviver) as T?;
  }

  JsonToEncodable? jsonToEncodable;

  String encodeObjectJson(O o) =>
      Json.encode(o, toEncodable: jsonToEncodable, removeNullFields: true);

  String encodeObjectListJson(Iterable<O> list) => Json.encode(
    list.toList(),
    toEncodable: jsonToEncodable,
    removeNullFields: true,
  );

  String encodeJson(dynamic o) =>
      Json.encode(o, toEncodable: jsonToEncodable, removeNullFields: true);

  dynamic toJson(dynamic o) =>
      Json.toJson(o, toEncodable: jsonToEncodable, removeNullFields: true);

  bool equalsFieldValues(String field, Object? value1, Object? value2, [O? o]) {
    if (field == idFieldName(o)) {
      return isEqualsDeep(value1, value2);
    }

    return equalsValues(value1, value2);
  }

  bool equalsValues(Object? value1, Object? value2) {
    if (value1 == null) return value2 == null;
    if (value2 == null) return false;
    if (identical(value1, value2)) return true;

    var equals = equalsEntityReferenceBase(value1, value2);
    if (equals != null) return equals;

    if (value1 == value2) return true;

    equals = _equalsValuesScalar(value1, value2);
    if (equals != null) return equals;

    var collection1 = _isCollectionLike(value1);
    var collection2 = _isCollectionLike(value2);

    if (collection1 && collection2) {
      return isEqualsDeep(value1, value2, valueEquality: equalsValues);
    }

    value1 = value1.resolveEntityInstance ?? value1;
    value2 = value2.resolveEntityInstance ?? value2;

    var maybeEntity1 = !collection1 && !TypeParser.isPrimitiveValue(value1);
    var maybeEntity2 = !collection2 && !TypeParser.isPrimitiveValue(value2);

    var entityHandler1 = maybeEntity1 ? getEntityHandler(obj: value1) : null;
    var entityHandler2 = maybeEntity2 ? getEntityHandler(obj: value2) : null;

    if (entityHandler1 != null || entityHandler2 != null) {
      Object? id1;
      Object? id2;
      if (entityHandler1 == entityHandler2) {
        id1 = entityHandler1!.getID(value1);
        id2 = entityHandler1.getID(value2);
      } else if (entityHandler1 == null) {
        id1 = value1;
        id2 = entityHandler2!.getID(value2);
      } else if (entityHandler2 == null) {
        id1 = entityHandler1.getID(value1);
        id2 = value2;
      }

      if (id1 == null && id2 == null) {
        return isEqualsDeep(value1, value2);
      } else {
        return isEqualsDeep(id1, id2);
      }
    }

    return false;
  }

  /// Compares [value1] and [value2] as scalar values, trying in order:
  /// [DateTime], [Time], [DynamicNumber], primitive and [Enum] equality.
  /// Returns the first decided result, or `null` if none applies.
  ///
  /// The shared chain of [equalsValues] and [equalsValuesBasic] (which run
  /// their own checks before and after it).
  static bool? _equalsValuesScalar(Object value1, Object value2) =>
      equalsValuesDateTime(value1, value2) ??
      equalsValuesTime(value1, value2) ??
      equalsValuesDynamicNumber(value1, value2) ??
      equalsValuesPrimitive(value1, value2) ??
      equalsValuesEnum(value1, value2);

  /// Returns `true` if [value] is compared element-wise by [equalsValues]:
  /// a collection, an [EntityReferenceList] or a byte list.
  static bool _isCollectionLike(Object value) =>
      TypeParser.isCollectionValue(value) ||
      value.isEntityReferenceList ||
      value is Uint8List ||
      value is Int8List;

  static DynamicNumber valueToDynamicNumber(
    Object? value, {
    DynamicNumber? def,
  }) {
    if (value is DynamicNumber) {
      return value;
    } else if (value is double) {
      return Decimal.fromDouble(value);
    } else if (value is int) {
      return DynamicInt.fromInt(value);
    } else if (value is DateTime) {
      return DynamicInt.fromInt(value.millisecondsSinceEpoch);
    }

    DynamicNumber? n = value == null
        ? def
        : (Decimal.from(value.toString().trim()) ?? def);

    if (n == null) {
      throw ArgumentError(
        "Can't convert `${value.runtimeTypeNameUnsafe}` to `DynamicNumber`: $value",
      );
    }

    return n;
  }

  // A `null` in a comparison (`>`, `>=`, `<`, `<=`) doesn't match (as SQL's
  // unknown, `NULL`): not an error.

  static bool greaterThanValue(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) => _compareAsNumbers(value1, value2, (n1, n2) => n1 > n2);

  static bool greaterThanOrEqualValue(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) => _compareAsNumbers(value1, value2, (n1, n2) => n1 >= n2);

  static bool lessThanValue(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) => _compareAsNumbers(value1, value2, (n1, n2) => n1 < n2);

  static bool lessThanOrEqualValue(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) => _compareAsNumbers(value1, value2, (n1, n2) => n1 <= n2);

  /// Deprecated misspelling of [greaterThanValue].
  @Deprecated('Use `greaterThanValue`')
  static bool graterThanValue(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) => greaterThanValue(value1, value2, entityHandler: entityHandler);

  /// Deprecated misspelling of [greaterThanOrEqualValue].
  @Deprecated('Use `greaterThanOrEqualValue`')
  static bool graterThanOrEqualValue(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) => greaterThanOrEqualValue(value1, value2, entityHandler: entityHandler);

  /// Applies the comparison [op] to [value1] and [value2] converted to
  /// [DynamicNumber] (see [valueToDynamicNumber]). A `null` side is `false`
  /// (see above). Shared by [greaterThanValue], [greaterThanOrEqualValue],
  /// [lessThanValue] and [lessThanOrEqualValue].
  static bool _compareAsNumbers(
    Object? value1,
    Object? value2,
    bool Function(DynamicNumber n1, DynamicNumber n2) op,
  ) {
    if (value1 == null || value2 == null) return false;
    var n1 = valueToDynamicNumber(value1);
    var n2 = valueToDynamicNumber(value2);
    return op(n1, n2);
  }

  static bool equalsValuesBasic(
    Object? value1,
    Object? value2, {
    EntityHandler? entityHandler,
  }) {
    if (value1 == null) return value2 == null;
    if (value2 == null) return false;
    if (identical(value1, value2) || value1 == value2) return true;

    var equals = _equalsValuesScalar(value1, value2);
    if (equals != null) return equals;

    equals = equalsValuesCollection(
      value1,
      value2,
      entityHandler: entityHandler,
    );
    if (equals != null) return equals;

    equals = equalsValuesEntity(value1, value2, entityHandler: entityHandler);
    if (equals != null) return equals;

    return false;
  }

  static bool? equalsValuesEntity(
    Object value1,
    Object value2, {
    EntityHandler? entityHandler,
  }) {
    if (value1 is EntityReference) {
      return value1.equalsEntityID(value2);
    } else if (value2 is EntityReference) {
      return value2.equalsEntityID(value1);
    }

    var entityHandler1 = _entityHandlerForValue(value1);
    var entityHandler2 = _entityHandlerForValue(value2);

    if (entityHandler1 != null) {
      var id1 = entityHandler1.getID(value1);

      if (entityHandler2 != null) {
        if (entityHandler1 != entityHandler2) return false;
        var id2 = entityHandler2.getID(value2);
        return _equalsIDs(id1, id2);
      } else {
        var id2 = entityHandler1.resolveID(value2);
        return _equalsIDs(id1, id2);
      }
    } else if (entityHandler2 != null) {
      var id1 = entityHandler2.resolveID(value1);
      var id2 = entityHandler2.getID(value2);
      return _equalsIDs(id1, id2);
    } else if (entityHandler != null) {
      var id1 = entityHandler.resolveID(value1);
      var id2 = entityHandler.resolveID(value2);
      return _equalsIDs(id1, id2);
    }

    return equalsValuesEntityMap(value1, value2, entityHandler: entityHandler);
  }

  /// The [EntityHandler] of [value]'s type (its registered reflection's
  /// handler, or the global provider's one), or `null` for a primitive value
  /// (never an entity). Used by [equalsValuesEntity] for each side.
  static EntityHandler? _entityHandlerForValue(Object value) {
    if (value.isPrimitiveValue) return null;

    return ReflectionFactory()
            .getRegisterClassReflection(value.runtimeType)
            ?.entityHandler ??
        EntityHandlerProvider.globalProvider.getEntityHandler(obj: value);
  }

  /// Equals by ID: a `null` ID (no ID, or not resolved) is never equal (the
  /// values were not `==` already). See [equalsValuesEntity].
  static bool _equalsIDs(Object? id1, Object? id2) => id1 != null && id1 == id2;

  static bool equalsValuesEntityMap(
    Object value1,
    Object value2, {
    EntityHandler? entityHandler,
  }) {
    if (value1 is Map && value2 is Map) {
      return isEqualsDeep(value1, value2);
    }

    var id1 = getEntityIDFrom(value1, entityHandler: entityHandler);
    var id2 = getEntityIDFrom(value2, entityHandler: entityHandler);

    return _equalsIDs(id1, id2);
  }

  static Object? getEntityIDFrom(Object o, {EntityHandler? entityHandler}) {
    if (o is num || o is String) {
      return o;
    } else if (o is Map) {
      return o.getIgnoreCase('id');
    } else if (entityHandler != null && isValidEntityType(o.runtimeType)) {
      var objEntityHandler = entityHandler.getEntityHandler(obj: o);
      return objEntityHandler?.getID(o);
    }

    return null;
  }

  static bool? equalsEntityReferenceBase(Object value1, Object value2) {
    if (value1 is EntityReference && value2 is EntityReference) {
      return value1 == value2;
    }

    if (value1 is EntityReferenceList && value2 is EntityReferenceList) {
      return value1 == value2;
    }

    return null;
  }

  static bool? equalsValuesDateTime(Object value1, Object value2) {
    if (value1 is DateTime || value2 is DateTime) {
      var t1 = TypeParser.parseInt(value1);
      var t2 = TypeParser.parseInt(value2);
      return t1 == t2;
    }

    return null;
  }

  static bool? equalsValuesTime(Object value1, Object value2) {
    if (value1 is Time || value2 is Time) {
      var t1 = value1 is Time
          ? value1.totalMilliseconds
          : TypeParser.parseInt(value1);
      var t2 = value2 is Time
          ? value2.totalMilliseconds
          : TypeParser.parseInt(value2);
      return t1 == t2;
    }

    return null;
  }

  static final RegExp _regExpDecimalString = RegExp(
    r'^\s*[-+]?(?:\d+(?:\.\d*)?|\.\d+)\s*$',
  );

  /// A [DynamicNumber] (a [Decimal] field) compared with a number, another
  /// [DynamicNumber] or a numeric [String]: by value (as SQL compares a
  /// `DECIMAL` column), `Decimal('1.5') == 1.5`.
  static bool? equalsValuesDynamicNumber(Object value1, Object value2) {
    if (value1 is! DynamicNumber && value2 is! DynamicNumber) return null;

    // Only a plain decimal `String` (not `0x10`, `.` or `1e3`):
    bool isNumeric(Object v) =>
        v is DynamicNumber ||
        v is num ||
        (v is String && _regExpDecimalString.hasMatch(v));

    if (!isNumeric(value1) || !isNumeric(value2)) return null;

    return valueToDynamicNumber(value1)
            .compareTo(valueToDynamicNumber(value2)) ==
        0;
  }

  static bool? equalsValuesPrimitive(Object value1, Object value2) {
    var primitive1 = TypeParser.isPrimitiveValue(value1);
    var primitive2 = TypeParser.isPrimitiveValue(value2);

    if (primitive1 && primitive2) {
      return value1 == value2;
    }

    return null;
  }

  static bool? equalsValuesEnum(Object value1, Object value2) {
    var enum1 = value1 is Enum;
    var enum2 = value2 is Enum;

    if (enum1 && enum2) {
      return value1 == value2;
    } else if (enum1 || enum2) {
      var enumName1 = value1 is Enum ? enumToName(value1) : value1.toString();
      var enumName2 = value2 is Enum ? enumToName(value2) : value2.toString();

      return equalsIgnoreAsciiCase(enumName1, enumName2);
    }

    return null;
  }

  static bool? equalsValuesCollection(
    Object value1,
    Object value2, {
    EntityHandler? entityHandler,
  }) {
    var collection1 = TypeParser.isCollectionValue(value1);
    var collection2 = TypeParser.isCollectionValue(value2);

    if (collection1 && collection2) {
      return isEqualsDeep(
        value1,
        value2,
        valueEquality: (a, b) =>
            equalsValuesBasic(a, b, entityHandler: entityHandler),
      );
    }

    return null;
  }

  /// The constructors of the Entity. If not implemented returns `null`.
  Map<String, Map<String, TypeInfo>>? constructors([O? o]) => null;

  FutureOr<O?> createDefault();

  /// Synchronous version of [createFromMap].
  O createFromMapSync(
    Map<String, dynamic> fields, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityResolutionRules? resolutionRules,
    JsonDecoder? jsonDecoder,
  }) {
    // ignore: discarded_futures
    var o = createFromMap(
      fields,
      entityProvider: entityProvider,
      entityCache: entityCache,
      entityHandlerProvider: entityHandlerProvider,
      entityRepositoryProvider: entityRepositoryProvider,
      resolutionRules: resolutionRules,
      jsonDecoder: jsonDecoder,
    );
    if (o is Future) {
      throw StateError(
        "createFromMapSync> sub-call to `createFromMap` returned a `Future` for: $fields",
      );
    }
    return o;
  }

  /// Creates an entity [O] with [fields].
  FutureOr<O> createFromMap(
    Map<String, dynamic> fields, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityResolutionRules? resolutionRules,
    JsonDecoder? jsonDecoder,
  }) {
    final entityCacheResolved = entityCache ?? JsonEntityCacheSimple();
    final jsonDecoderResolved = jsonDecoder ?? Json.defaultDecoder;

    var returnFieldsUsedKeys = <String>[];

    var resolvedFields = resolveFieldsNamesAndValues(
      fields,
      entityProvider: entityProvider,
      entityCache: entityCacheResolved,
      entityHandlerProvider: entityHandlerProvider,
      entityRepositoryProvider: entityRepositoryProvider,
      returnFieldsUsedKeys: returnFieldsUsedKeys,
      resolutionRules: resolutionRules,
    );

    // The steps below are called directly when the values are resolved
    // synchronously (the usual case), as `resolveMapped` would call them,
    // without allocating a closure per entity:
    if (resolvedFields is Future<Map<String, Object?>>) {
      return resolvedFields.then(
        (resolvedFields) => _createFromResolvedFields(
          fields,
          resolvedFields,
          returnFieldsUsedKeys,
          jsonDecoderResolved,
          entityProvider,
          entityCacheResolved,
          resolutionRules,
        ),
      );
    }

    return _createFromResolvedFields(
      fields,
      resolvedFields,
      returnFieldsUsedKeys,
      jsonDecoderResolved,
      entityProvider,
      entityCacheResolved,
      resolutionRules,
    );
  }

  /// [createFromMap] after its fields values are resolved ([resolvedFields]).
  FutureOr<O> _createFromResolvedFields(
    Map<String, dynamic> fields,
    Map<String, Object?> resolvedFields,
    List<String> returnFieldsUsedKeys,
    JsonDecoder jsonDecoder,
    EntityProvider? entityProvider,
    EntityCache entityCache,
    EntityResolutionRules? resolutionRules,
  ) {
    try {
      // Add unresolved fields, to allow non field parameters,
      // constructors with parameters different from class field name.
      for (var f in fields.keys) {
        if (!returnFieldsUsedKeys.contains(f)) {
          resolvedFields[f] = fields[f];
        }
      }

      var o = instantiateFromMapImpl(resolvedFields, jsonDecoder: jsonDecoder);

      if (o is Future<O?>) {
        return o.then(
          (o) => _createdFromMap(
            o,
            resolvedFields,
            entityProvider,
            entityCache,
            resolutionRules,
          ),
        );
      }

      return _createdFromMap(
        o,
        resolvedFields,
        entityProvider,
        entityCache,
        resolutionRules,
      );
    } catch (e, s) {
      if (e is! UnresolvedParameterError) {
        _log.warning(
          "Error creating `$type` from `Map` using `instantiatorFromMap`. Trying instantiation with default constructor...",
          e,
          s,
        );
      }

      return _createFromMapDefaultImpl(
        fields,
        entityProvider,
        entityCache,
        resolutionRules,
      );
    }
  }

  /// [createFromMap] with the instance [o] created from [resolvedFields]:
  /// caches it, or creates it with the default constructor when `null`.
  FutureOr<O> _createdFromMap(
    O? o,
    Map<String, Object?> resolvedFields,
    EntityProvider? entityProvider,
    EntityCache entityCache,
    EntityResolutionRules? resolutionRules,
  ) {
    if (o != null) {
      entityCache.cacheEntity(o, _getIDFunction);
      return o;
    } else {
      return _createFromMapDefaultImpl(
        resolvedFields,
        entityProvider,
        entityCache,
        resolutionRules,
      );
    }
  }

  /// [getID] torn off once (an `idGetter` for [EntityCache.cacheEntity]).
  late final Object? Function(O o) _getIDFunction = getID;

  FutureOr<O> _createFromMapDefaultImpl(
    Map<String, dynamic> fields,
    EntityProvider? entityProvider,
    EntityCache entityCache,
    EntityResolutionRules? resolutionRules,
  ) {
    return createDefault().resolveMapped((o) {
      if (o == null) {
        var parameters = fields.keys.toList();

        var msgParameters = '\n  Parameters: $parameters';

        var constructors = this.constructors();

        var msgConstructors = '';
        if (constructors != null && constructors.isNotEmpty) {
          var allParameters = constructors.entries
              .expand((c) => c.value.keys)
              .toSet();

          var missingParameters = allParameters
              .where((p) => !parameters.contains(p))
              .toList();

          var list = constructors.entries.map((e) {
            var name = e.key;
            var args = e.value.entries
                .map((e) {
                  var argName = e.key;
                  var argType = e.value.toString(withT: false);
                  return '$argType $argName';
                })
                .join(', ');

            return '$type${name.isNotEmpty ? '.$name' : ''}($args)';
          }).toList();

          msgConstructors =
              '\n  Missing parameters: $missingParameters'
              '\n  Constructors:\n    -- ${list.join('\n    -- ')}';
        }

        throw UnsupportedError(
          "Can't instantiate entity `$type` by default constructor!$msgParameters$msgConstructors",
        );
      }

      return setFieldsFromMap(
        o,
        fields,
        entityProvider: entityProvider,
        entityCache: entityCache,
        resolutionRules: resolutionRules,
      ).resolveMapped((o) {
        entityCache.cacheEntity(o, _getIDFunction);
        return o;
      });
    });
  }

  FutureOr<O?> instantiateFromMapImpl(
    Map<String, dynamic> fields, {
    JsonDecoder? jsonDecoder,
  });

  FutureOr<O> setFieldsFromMap(
    O o,
    Map<String, dynamic> fields, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) {
    entityCache ??= JsonEntityCacheSimple();

    var fieldsNames = this.fieldsNames(o);

    var fieldsValues = getFieldsValuesFromMap(
      fieldsNames,
      fields,
      fieldsNamesIndexes: fieldsNamesIndexes(o),
      fieldsNamesLC: fieldsNamesLC(o),
      fieldsNamesSimple: fieldsNamesSimple(o),
    );

    var setFutures = fieldsValues.entries.map((e) {
      return setFieldValueDynamic(
        o,
        e.key,
        e.value,
        resolveFiledName: false,
        entityProvider: entityProvider,
        entityCache: entityCache,
        resolutionRules: resolutionRules,
      ).resolveWithValue(true);
    });

    return setFutures.resolveAllWithValue(o);
  }

  FutureOr<dynamic> setFieldValueDynamic(
    O o,
    String key,
    dynamic value, {
    bool resolveFiledName = false,
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) {
    var retValue2 = resolveEntityFieldValue(
      o,
      key,
      value,
      resolveFiledName: resolveFiledName,
      entityProvider: entityProvider,
      entityCache: entityCache,
      resolutionRules: resolutionRules,
    );
    return retValue2.resolveMapped((value2) {
      setField<dynamic>(o, key, value2, entityCache: entityCache);
      return value2;
    });
  }

  final Set<EntityRepositoryProvider> _knownEntityRepositoryProviders =
      <EntityRepositoryProvider>{};

  void notifyKnownEntityRepositoryProvider(EntityRepositoryProvider provider) {
    if (!identical(provider, EntityHandlerProvider.globalProvider)) {
      _knownEntityRepositoryProviders.add(provider);
    }
  }

  EntityRepository<T>? getEntityRepository<T extends Object>({
    T? obj,
    Type? type,
    String? name,
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
  }) => _knownEntityRepositoryProviders.getEntityRepository<T>(
    obj: obj,
    type: type,
    name: name,
    entityHandlerProvider: entityHandlerProvider ?? provider,
    entityRepositoryProvider: entityRepositoryProvider,
    removeClosedProviders: true,
  );

  EntityRepository<T>? getEntityRepositoryByType<T extends Object>(
    Type type, {
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
  }) => _knownEntityRepositoryProviders.getEntityRepositoryByType<T>(
    type,
    entityHandlerProvider: entityHandlerProvider ?? provider,
    entityRepositoryProvider: entityRepositoryProvider,
    removeClosedProviders: true,
  );

  EntityRepository<T>? getEntityRepositoryByTypeInfo<T extends Object>(
    TypeInfo typeInfo, {
    EntityHandlerProvider? entityHandlerProvider,
    EntityRepositoryProvider? entityRepositoryProvider,
  }) {
    var entityType = typeInfo.entityType;
    if (entityType == null) return null;

    return getEntityRepositoryByType<T>(
      entityType,
      entityHandlerProvider: entityHandlerProvider,
      entityRepositoryProvider: entityRepositoryProvider,
    );
  }
}

/// Iterable elements classification.
/// See [EntityHandler.classifyIterableElements]
class IterableClassification {
  final bool hasNull;
  final bool hasObj;
  final bool hasMap;
  final bool hasId;
  final bool hasOther;

  const IterableClassification({
    this.hasNull = false,
    this.hasObj = false,
    this.hasMap = false,
    this.hasId = false,
    this.hasOther = false,
  });

  bool get isEmpty => !hasNull && !hasObj && !hasMap && !hasId && !hasOther;

  bool get isAllNull => hasNull && !hasObj && !hasMap && !hasId && !hasOther;

  bool get isAllNullOrEmpty => !hasObj && !hasMap && !hasId && !hasOther;

  bool get isAllObj => hasObj && !hasMap && !hasId && !hasOther;

  bool get isAllID => hasId && !hasObj && !hasMap && !hasOther;

  bool get isAllMap => hasMap && !hasObj && !hasId && !hasOther;

  @override
  String toString() {
    return 'CollectionClassification{hasNull: $hasNull, hasObj: $hasObj, hasMap: $hasMap, hasId: $hasId, hasOther: $hasOther}';
  }
}

typedef InstantiatorDefault<O> = FutureOr<O> Function();

typedef InstantiatorFromMap<O> = FutureOr<O> Function(Map<String, dynamic>);

class GenericEntityHandler<O extends Entity> extends EntityHandler<O> {
  final InstantiatorDefault<O>? instantiatorDefault;

  final InstantiatorFromMap<O>? instantiatorFromMap;

  /// The entity's indexes (see [getEntityIndexes]).
  final List<EntityIndex> entityIndexes;

  GenericEntityHandler({
    this.instantiatorDefault,
    this.instantiatorFromMap,
    Type? type,
    String? typeName,
    O? sampleEntity,
    EntityHandlerProvider? provider,
    List<EntityIndex>? entityIndexes,
  }) : entityIndexes = List<EntityIndex>.unmodifiable(entityIndexes ?? []),
       super(provider, type: type ?? O, typeName: typeName) {
    if (instantiatorDefault == null && instantiatorFromMap == null) {
      throw ArgumentError(
        "Null instantiators: `instantiatorDefault`, `instantiatorFromMap`",
      );
    }

    if (sampleEntity != null) {
      inspectObject(sampleEntity);
    }
  }

  // A [GenericEntityHandler] can't reflect on [O]: the caches below are
  // filled by [inspectObject] from the first entity instance seen (or one
  // created by [createDefault]).

  /// Cache of [idFieldName] (the ID field's name), filled by
  /// [inspectObject].
  String? _idFieldNameCache;

  /// Cache of [fieldsNames], filled by [inspectObject].
  List<String>? _fieldsNames;

  /// If [knowsFields] already tried to learn the fields from a
  /// [createDefault] instance ([inspectObject] of `null`): tried only once,
  /// as it creates nothing on a later call either (no `instantiatorDefault`,
  /// or one that is asynchronous or doesn't return an [O]), and every entity
  /// seen later is inspected anyway (stored, encoded or described). Without
  /// it, each check while the fields are unknown would call [createDefault]
  /// again.
  bool _defaultInstanceInspectionTried = false;

  /// `false` while this handler has seen no entity (no `sampleEntity`, and
  /// no [createDefault] instance): its fields are only known from an
  /// instance ([inspectObject]).
  @override
  bool get knowsFields {
    if (_isInspected) return true;

    if (!_defaultInstanceInspectionTried) {
      _defaultInstanceInspectionTried = true;
      try {
        inspectObject(null);
      } catch (_) {
        // An `instantiatorDefault` that fails: no instance to learn from
        // (this getter never throws: see `EntityHandler.knowsFields`).
      }
    }

    return _isInspected;
  }

  @override
  String idFieldName([O? o]) => _inspectedOrThrow(
    o,
    () => _idFieldNameCache,
    () =>
        "`idFieldsName` Not populated yet for type `$type`! "
        "No Entity instance presented to this EntityHandler yet.",
  );

  @override
  List<String> fieldsNames([O? o]) => _inspectedOrThrow(
    o,
    () => _fieldsNames,
    () =>
        "`fieldsNames` Not populated yet! No Entity instance presented to this EntityHandler yet. Type: $type",
  );

  @override
  Map<String, TypeInfo> fieldsTypes([O? o]) => _inspectedOrThrow(
    o,
    () => _fieldsTypesCache,
    () =>
        "`fieldsTypes` Not populated yet! No Entity instance presented to this EntityHandler yet. Type: $type",
  );

  /// Returns the cached value read by [readCache], calling [inspectObject]
  /// with [o] first when it's not cached yet. Throws a [StateError] with
  /// [errorMessage] if it's still not available (no entity instance seen).
  ///
  /// Used by [idFieldName], [fieldsNames] and [fieldsTypes], whose values
  /// only exist after an entity was inspected (see [inspectObject]).
  T _inspectedOrThrow<T extends Object>(
    O? o,
    T? Function() readCache,
    String Function() errorMessage,
  ) {
    var value = readCache();
    if (value != null) return value;

    inspectObject(o);

    value = readCache();
    if (value == null) {
      throw StateError(errorMessage());
    }

    return value;
  }

  @override
  void inspectObject(O? o) {
    if (o == null) {
      // ignore: discarded_futures
      var obj = createDefault();
      if (obj is O) {
        o = obj;
      }
    }

    // Inspected once, from the first entity seen. One that fails to be
    // inspected (e.g. a field with no type: `getFieldType` returning `null`)
    // leaves only the ID field and the names cached, as always (its other
    // accessors keep working): [knowsFields] stays `false`, as its types and
    // annotations aren't known (see [_isInspected]).
    if (o != null && _idFieldNameCache == null) {
      _idFieldNameCache = o.idFieldName;

      final fieldsNames = _fieldsNames ??= List<String>.unmodifiable(
        o.fieldsNames,
      );

      _fieldsTypesCache ??= Map<String, TypeInfo>.unmodifiable(
        Map<String, TypeInfo>.fromEntries(
          fieldsNames.map((f) => MapEntry(f, o!.getFieldType(f)!)),
        ),
      );

      _fieldsEntityAnnotations ??=
          Map<String, List<EntityAnnotation>>.unmodifiable(
            Map<String, List<EntityAnnotation>>.fromEntries(
              fieldsNames.map((f) {
                var list = o!.getFieldEntityAnnotations(f);
                return list == null
                    ? null
                    : MapEntry(f, List<EntityAnnotation>.unmodifiable(list));
              }).nonNulls,
            ),
          );

      // Its fields are now known: what was unknown about them (e.g. an
      // entity referencing this one: `hasEncryptedFieldsDeepIfKnown`) is
      // checked again.
      EntityHandlerProvider._notifyRegistryChanged();
    }
  }

  /// If [inspectObject] cached all of this handler's fields' information:
  /// the names, types and annotations. Not after an inspection that failed
  /// partway (only the names cached): see [inspectObject].
  bool get _isInspected =>
      _fieldsNames != null &&
      _fieldsTypesCache != null &&
      _fieldsEntityAnnotations != null;

  @override
  String encodeObjectJson(O o) {
    inspectObject(o);
    return super.encodeObjectJson(o);
  }

  @override
  String encodeJson(o) {
    inspectObject(o);
    return super.encodeJson(o);
  }

  @override
  String encodeObjectListJson(Iterable<O> list) {
    if (list.isNotEmpty) {
      inspectObject(list.first);
    }
    return super.encodeObjectListJson(list);
  }

  @override
  List<V?> getIDs<V>(List<O> os) {
    if (os.isEmpty) return [];

    var o = os.first;
    inspectObject(o);

    return os.map((o) => o.getID<V>()).toList();
  }

  @override
  V? getID<V>(O o) {
    inspectObject(o);
    return o.getID();
  }

  @override
  void setID<V>(O o, V id) {
    inspectObject(o);
    o.setID(id);
  }

  @override
  V? getField<V>(O o, String key) {
    inspectObject(o);
    return o.getField<V>(key);
  }

  @override
  TypeInfo? getFieldType(O? o, String key, {bool resolveFiledName = false}) {
    inspectObject(o);

    var fieldType = _getCachedFieldType(key, resolveFiledName);

    if (fieldType == null && o != null) {
      fieldType = o.getFieldType(key);

      if (fieldType == null && resolveFiledName) {
        var resolvedFieldName = this.resolveFiledName(fieldsNames(), key);
        if (resolvedFieldName != null) {
          fieldType = o.getFieldType(resolvedFieldName);
        }
      }
    }

    return fieldType;
  }

  @override
  void setField<V>(
    O o,
    String key,
    V? value, {
    bool log = true,
    EntityCache? entityCache,
  }) {
    inspectObject(o);
    try {
      return o.setField<V>(key, value);
    } catch (e, s) {
      var message = "Error setting `$type` field: $key = $value";
      if (log) {
        _log.severe(message, e, s);
      }
      throw StateError(message);
    }
  }

  @override
  List<EntityAnnotation>? getFieldEntityAnnotations(O? o, String key) {
    inspectObject(o);
    if (o != null) {
      return o.getFieldEntityAnnotations(key);
    } else {
      return _fieldsEntityAnnotations?[key];
    }
  }

  @override
  List<EntityIndex> getEntityIndexes() => entityIndexes;

  @override
  FutureOr<O?> createDefault() {
    var instantiatorDefault = this.instantiatorDefault;
    if (instantiatorDefault == null) return null;
    return instantiatorDefault();
  }

  @override
  FutureOr<O?> instantiateFromMapImpl(
    Map<String, dynamic> fields, {
    JsonDecoder? jsonDecoder,
  }) {
    var instantiatorFromMap = this.instantiatorFromMap;
    if (instantiatorFromMap == null) return null;
    return instantiatorFromMap(fields);
  }

  @override
  String toString() {
    return 'GenericEntityHandler{$type}';
  }
}

class ClassReflectionEntityHandler<O> extends EntityHandler<O> {
  Type classType;

  ClassReflection<O>? _reflection;

  ClassReflectionEntityHandler(
    this.classType, {
    EntityHandlerProvider? provider,
    this._reflection,
  }) : super(provider, type: classType);

  @override
  String get typeName => reflection.className;

  ClassReflection<O> get reflection => _reflection ??= ReflectionFactory()
      .getRegisterClassReflection<O>(classType)!;

  ClassReflection<O> reflectionWithObject([O? o]) =>
      o == null ? reflection : reflection.withObject(o);

  /// Cache of [siblingsEntityHandlers]: the handlers of the sibling classes
  /// (same reflection bundle), fixed after the reflection is registered.
  List<ClassReflectionEntityHandler>? _siblingsEntityHandlers;

  List<ClassReflectionEntityHandler> siblingsEntityHandlers() =>
      _siblingsEntityHandlers ??=
          List<ClassReflectionEntityHandler>.unmodifiable(
            reflection.siblingsClassReflection().map((c) => c.entityHandler),
          );

  @override
  EntityHandler<T>? getEntityHandler<T>({
    T? obj,
    Type? type,
    String? typeName,
    EntityHandler? knownEntityHandler,
  }) {
    var entityHandler = super.getEntityHandler<T>(
      obj: obj,
      type: type,
      typeName: typeName,
      knownEntityHandler: knownEntityHandler,
    );
    if (entityHandler != null) {
      return entityHandler;
    }

    var objType = obj?.runtimeType;

    if (obj is EntityReference) {
      objType = obj.type;
      obj = obj.entity;
    }

    var classReflectionForType = reflection.siblingClassReflectionFor<T>(
      obj: obj,
      type: type,
    );

    if (classReflectionForType != null) {
      return classReflectionForType.entityHandler;
    }

    entityHandler = ReflectionFactory().getRegisterEntityHandler<T>(
      type ?? objType,
    );
    return entityHandler;
  }

  @override
  void inspectObject(O? o) {}

  @override
  V? getField<V>(O o, String key) => reflection.getField<V?>(key, o);

  /// Cache of the ID field reflection (see [idFieldName]), without an
  /// object: avoids a field lookup by name on every [getID].
  FieldReflection<O, dynamic>? _idFieldCache;

  /// The same value as `getField(o, idFieldName(o))`, read through the ID
  /// field kept in [_idFieldCache]: an entity is cached by its ID each time
  /// one is decoded or loaded.
  @override
  V? getID<V>(O o) {
    var idField = _idFieldCache ??= reflection.getStaticInstance().field(
      idFieldName(o),
    );
    if (idField == null) return super.getID<V>(o);
    return idField.getFor(o) as V?;
  }

  @override
  Map<String, dynamic> getFields(O o) =>
      reflection.getJsonFieldsVisibleValues(o);

  @override
  TypeInfo? getFieldType(O? o, String key, {bool resolveFiledName = false}) {
    var fieldType = _getCachedFieldType(key, resolveFiledName);

    if (fieldType == null) {
      var field = reflection.field(key, o);

      if (field == null && resolveFiledName) {
        var resolvedFieldName = this.resolveFiledName(fieldsNames(), key);
        if (resolvedFieldName != null) {
          field = reflection.field(resolvedFieldName, o);
        }
      }

      if (field != null) {
        fieldType = TypeInfo.from(field);
      }
    }

    return fieldType;
  }

  List<Object>? getFieldAnnotations(O? o, String key) {
    var field = reflection.field(key, o);
    if (field == null) return null;

    return field.annotations;
  }

  @override
  List<EntityAnnotation>? getFieldEntityAnnotations(O? o, String key) =>
      getFieldAnnotations(o, key)?.whereType<EntityAnnotation>().toList();

  /// Cache of [getEntityIndexes]: the class annotations are fixed.
  List<EntityIndex>? _entityIndexesCache;

  /// The [EntityIndex] annotations of the entity's class.
  @override
  List<EntityIndex> getEntityIndexes() =>
      _entityIndexesCache ??= List<EntityIndex>.unmodifiable(
        reflection.classAnnotations.whereType<EntityIndex>(),
      );

  @override
  void setField<V>(
    O o,
    String key,
    V? value, {
    bool log = true,
    EntityCache? entityCache,
  }) {
    try {
      var field = reflection.field<V>(key, o);
      if (field == null) return;

      var fieldType = field.type;

      var resolvedValue = fieldType.typeInfo.resolveValue<V>(
        value,
        entityHandler: this,
        entityCache: entityCache,
      );

      field.setNullable(resolvedValue);
    } catch (e, s) {
      var message =
          "Error setting `$type` field using reflection[$reflection]: $key = $value";
      if (log) {
        _log.severe(message, e, s);
      }
      throw StateError(message);
    }
  }

  @override
  bool trySetField<V>(O o, String key, V? value, {EntityCache? entityCache}) {
    var field = reflection.field<V>(key, o);
    if (field == null) return false;

    var fieldType = field.type;

    var resolvedValue = fieldType.typeInfo.resolveValue<V>(
      value,
      entityHandler: this,
      entityCache: entityCache,
    );

    if (resolvedValue == null) {
      if (field.nullable) {
        field.setNullable(null);
        return true;
      } else {
        return false;
      }
    }

    if (fieldType.type == resolvedValue.runtimeType) {
      field.set(resolvedValue);
      return true;
    } else {
      return false;
    }
  }

  @override
  FutureOr<O?> copy(O obj) {
    final reflection = this.reflection;

    final noReferenceField = fieldsWithTypeEntityOrReference(obj).isEmpty;
    if (noReferenceField) {
      var fields = reflection.getJsonFieldsVisibleValues(obj);
      var copy = reflection.createFromMapSync(fields);
      return copy;
    }

    var json = reflection.toJson(obj);
    return reflection.fromJson(json);
  }

  /// Cache of [idFieldName]: found once by [findIdFieldName] (a scan of the
  /// class fields), defaulting to `id`.
  String? _idFieldNameCache;

  @override
  String idFieldName([O? o]) {
    var idFieldName = _idFieldNameCache;
    if (idFieldName != null) return idFieldName;

    // Just to populate:
    if (_fieldsNames == null) {
      fieldsNames(o);
    }

    return _idFieldNameCache = findIdFieldName(o) ?? 'id';
  }

  String? findIdFieldName([O? o]) {
    var reflection = reflectionWithObject(o);

    var possibleFields = reflection
        .fieldsWhere((f) {
          return f.type.isPrimitiveType;
        })
        .toList(growable: false);

    if (possibleFields.isEmpty) {
      throw StateError(
        "Class without candidate for ID field: ${fieldsNames()}",
      );
    }

    if (possibleFields.length == 1) {
      return possibleFields.first.name;
    }

    possibleFields.sort((a, b) {
      var n1 = a.nullable;
      var n2 = b.nullable;
      return n1 == n2 ? 0 : (n1 ? -1 : 1);
    });

    var idField = possibleFields.firstWhereOrNull((f) {
      var name = f.name.toLowerCase();
      return name == 'id' || name == 'key' || name == 'primary';
    });

    if (idField != null) {
      return idField.name;
    }

    idField = possibleFields.firstWhereOrNull((f) => f.type.isNumericType);
    idField ??= possibleFields.firstWhereOrNull(
      (f) => f.type.type.isDynamicNumberType,
    );

    if (idField != null) {
      return idField.name;
    }

    idField = possibleFields.firstWhereOrNull((f) => f.nullable);

    if (idField != null) {
      return idField.name;
    }

    return null;
  }

  /// Cache of [fieldsNames]: the keys of [fieldsTypes] (fixed per class).
  List<String>? _fieldsNames;

  @override
  List<String> fieldsNames([O? o]) =>
      _fieldsNames ??= List.unmodifiable(fieldsTypes(o).keys);

  @override
  Map<String, TypeInfo> fieldsTypes([O? o]) {
    // Shares the base `_fieldsTypesCache` (also used by `getFieldsTypes`).
    return _fieldsTypesCache ??= Map<String, TypeInfo>.unmodifiable(
      Map<String, TypeInfo>.fromEntries(
        reflectionWithObject(o).fieldsNames.map((f) {
          var field = reflection.field(f, o);
          if (field == null || !field.hasSetter) return null;
          var type = TypeInfo.from(field);
          return MapEntry(f, type);
        }).nonNulls,
      ),
    );
  }

  /// Cache of [constructors]: constructor name -> its parameters' types.
  /// Fixed per class, and a full reflection scan to build.
  Map<String, Map<String, TypeInfo>>? _constructors;

  @override
  Map<String, Map<String, TypeInfo>>? constructors([O? o]) {
    return _constructors ??= Map<String, Map<String, TypeInfo>>.unmodifiable(
      reflectionWithObject(o).allConstructors().map((c) {
        var name = c.name;
        var args = c.allParameters
            .map((p) => MapEntry<String, TypeInfo>(p.jsonName, p.type.typeInfo))
            .toMapFromEntries();
        return MapEntry(name, Map<String, TypeInfo>.unmodifiable(args));
      }).toMapFromEntries(),
    );
  }

  @override
  FutureOr<O?> createDefault() => reflection.createInstance();

  @override
  FutureOr<O?> instantiateFromMapImpl(
    Map<String, dynamic> fields, {
    JsonDecoder? jsonDecoder,
  }) {
    jsonDecoder ??= Json.defaultDecoder;

    var resolvedFields = _resolveFieldsValuesForInstantiation(
      fields,
      jsonDecoder,
    );

    if (resolvedFields != null) {
      // The values are resolved here, as the `fieldValueResolver` below
      // would resolve them, so the constructors are called directly
      // (`reflection_factory` 2.12.0+).
      return reflection.createInstanceFromMap(
        resolvedFields,
        fieldNameResolver: Json.defaultFieldNameResolver,
        valuesResolved: true,
      );
    }

    return reflection.createInstanceFromMap(
      fields,
      fieldNameResolver: Json.defaultFieldNameResolver,
      fieldValueResolver: (f, v, t) =>
          Json.defaultFieldValueResolver(f, v, t, jsonDecoder!, provider),
    );
  }

  /// The [TypeReflection] of each field, when [_resolveFieldsValuesForInstantiation]
  /// can resolve the values of this entity's fields up front; otherwise `null`.
  late final Map<String, TypeReflection>? _fieldsTypesForInstantiation =
      _computeFieldsTypesForInstantiation();

  Map<String, TypeReflection>? _computeFieldsTypesForInstantiation() {
    final reflection = this.reflection;

    final fieldsTypes = <String, TypeReflection>{
      for (var f in reflection.fieldsNames) f: reflection.field(f)!.type,
    };

    // A `fieldValueResolver` resolves a constructor parameter by its own
    // type. Resolving a value by its field type up front is the same only
    // if every parameter named as a field has the field's type:
    for (var c in reflection.allConstructors()) {
      for (var p in c.allParameters) {
        var fieldType = fieldsTypes[p.name];
        if (fieldType != null && p.type.typeInfo != fieldType.typeInfo) {
          return null;
        }
      }
    }

    return Map<String, TypeReflection>.unmodifiable(fieldsTypes);
  }

  /// Returns [fields] with each value resolved by
  /// [Json.defaultFieldValueResolver] for its field type, as
  /// `createInstanceFromMap` resolves it with that `fieldValueResolver`.
  ///
  /// Returns `null` (resolved by `createInstanceFromMap`) when that can't be
  /// done up front:
  /// - A constructor parameter named as a field has another type.
  /// - A key isn't a field (e.g. a constructor parameter with another name).
  /// - A value isn't resolved synchronously, or resolves to `null` or to a
  ///   list of entities with `null`s (unresolved, which
  ///   `createInstanceFromMap` handles).
  Map<String, dynamic>? _resolveFieldsValuesForInstantiation(
    Map<String, dynamic> fields,
    JsonDecoder jsonDecoder,
  ) {
    final fieldsTypes = _fieldsTypesForInstantiation;
    if (fieldsTypes == null) return null;

    for (var k in fields.keys) {
      if (!fieldsTypes.containsKey(k)) return null;
    }

    Map<String, dynamic>? resolved;

    for (var e in fields.entries) {
      var value = e.value;
      if (value == null) continue;

      var key = e.key;
      var type = fieldsTypes[key]!;

      var value2 = Json.defaultFieldValueResolver(
        key,
        value,
        type,
        jsonDecoder,
        provider,
      );

      if (value2 == null || value2 is Future) return null;
      if (value2 is List && type.isListEntity && value2.contains(null)) {
        return null;
      }

      if (!identical(value2, value)) {
        (resolved ??= Map<String, dynamic>.of(fields))[key] = value2;
      }
    }

    return resolved ?? fields;
  }

  @override
  T? decodeJson<T>(String json) {
    try {
      return Json.decode<T>(json, type: type);
    } catch (_) {
      return dart_convert.json.decode(json, reviver: jsonReviver) as T?;
    }
  }

  @override
  String toString() {
    return 'ClassReflectionEntityHandler{$classType}';
  }
}

mixin EntityFieldAccessor<O> {
  dynamic getID(O o, {EntityHandler<O>? entityHandler}) {
    if (o is Entity) {
      return o.getID();
    } else if (entityHandler != null) {
      return entityHandler.getID(o);
    } else if (o is Map) {
      return o['id'];
    } else {
      throw StateError('getID: No EntityHandler provided for: $o');
    }
  }

  void setID(O o, Object id, {EntityHandler<O>? entityHandler}) {
    if (o is Entity) {
      return o.setID(id);
    } else if (entityHandler != null) {
      return entityHandler.setID(o, id);
    } else if (o is Map) {
      o['id'] = id;
    } else {
      throw StateError('setID: No EntityHandler provided for: $o');
    }
  }

  dynamic getField(O o, String key, {EntityHandler<O>? entityHandler}) {
    if (o is Entity) {
      return o.getField(key);
    } else if (entityHandler != null) {
      return entityHandler.getField(o, key);
    } else if (o is Map) {
      return o[key];
    } else {
      throw StateError('getField($key): No EntityHandler provided for: $o');
    }
  }

  void setField(
    O o,
    String key,
    Object? value, {
    EntityHandler<O>? entityHandler,
    EntityCache? entityCache,
  }) {
    if (o is Entity) {
      o.setField(key, value);
    } else if (entityHandler != null) {
      entityHandler.setField(o, key, value, entityCache: entityCache);
    } else if (o is Map) {
      o[key] = value;
    } else {
      throw StateError('setField($key): No EntityHandler provided for: $o');
    }
  }
}

class EntityFieldAccessorGeneric<O> with EntityFieldAccessor<O> {}

/// Compares 2 entity IDs, implementing the `orderByID` ordering of the
/// `select*` methods.
///
/// - `null` IDs are ordered last (in [OrderDirection.ascending] order).
/// - [num]s are compared numerically and [String]s lexicographically.
/// - Any other pair of [Comparable]s of the same type is compared
///   with [Comparable.compareTo]; otherwise returns `0` (undefined order).
int compareEntityIDs(Object? id1, Object? id2) {
  if (identical(id1, id2)) return 0;

  if (id1 == null) return id2 == null ? 0 : 1;
  if (id2 == null) return -1;

  if (id1 is num && id2 is num) return id1.compareTo(id2);
  if (id1 is String && id2 is String) return id1.compareTo(id2);

  if (id1 is Comparable && id2 is Comparable) {
    if (id1.runtimeType == id2.runtimeType) {
      return id1.compareTo(id2);
    }
  }

  return 0;
}

/// Compares 2 entity field values, implementing the `orderBy` ordering of
/// the `select*` methods in the adapters that order in Dart (the in-memory
/// and object adapters, [IterableEntityRepository]).
///
/// Matches how the SQL engines order a column:
/// - `null` is the largest value (last in [OrderDirection.ascending] order,
///   as PostgreSQL does natively, and as the generated SQL of the other
///   dialects is written to do, see [SQLDialect.orderBySQL]).
/// - An [Enum] by its [Enum.name] (stored as a `VARCHAR`).
/// - A [bool]: `false` before `true`.
/// - Numbers of different types ([int], [double], [DynamicNumber]) by value.
/// - Otherwise as [compareEntityIDs] ([num], [String], or [Comparable]s of
///   the same type, such as [DateTime]; `0` for anything else).
int compareFieldValues(Object? v1, Object? v2) {
  if (identical(v1, v2)) return 0;

  if (v1 == null) return v2 == null ? 0 : 1;
  if (v2 == null) return -1;

  if (v1 is Enum && v2 is Enum) return v1.name.compareTo(v2.name);
  if (v1 is bool && v2 is bool) return v1 == v2 ? 0 : (v1 ? 1 : -1);

  if ((v1 is num || v1 is DynamicNumber) &&
      (v2 is num || v2 is DynamicNumber) &&
      v1.runtimeType != v2.runtimeType) {
    return EntityHandler.valueToDynamicNumber(v1)
        .compareTo(EntityHandler.valueToDynamicNumber(v2));
  }

  return compareEntityIDs(v1, v2);
}

/// The value [compareFieldValues] orders by for a stored [value] of a field
/// of [fieldType], for the adapters that order rows in Dart from their
/// stored form (`DBSQLMemoryAdapter`'s SQL values, the `DBObjectAdapter`s'
/// JSON): a [DateTime] or a number type ([Decimal], [DynamicNumber],
/// [DynamicInt], [double], [num], [BigInt]) may be stored as a [String] that
/// doesn't sort as its value (`"10"` < `"9.5"`, a time zone offset), so it's
/// parsed back. An enum's stored name is already the SQL order. Anything
/// else (or an unknown [fieldType]) is compared as stored.
Object? toOrderFieldValue(Object? value, Type? fieldType) {
  if (value == null || fieldType == null) return value;

  if (fieldType == DateTime) {
    return value is DateTime ? value : TypeParser.parseDateTime(value) ?? value;
  }

  if (value is String &&
      (fieldType == Decimal ||
          fieldType == DynamicNumber ||
          fieldType == DynamicInt ||
          fieldType == double ||
          fieldType == num ||
          fieldType == BigInt)) {
    return Decimal.from(value) ?? value;
  }

  return value;
}

/// Parses the ISO-8601 UTC format of `DateTime.toUtc().toIso8601String()`
/// (how `DBSQLiteAdapter` stores a `DateTime`), without a regular
/// expression: `YYYY-MM-DD(T| )HH:MM:SS[.f]Z`, with 1 to 6 fraction digits.
///
/// Returns the same as `DateTime.parse` (a UTC `DateTime`) for that format,
/// or `null` for anything else (to be parsed the usual way).
DateTime? parseDateTimeISOUTCFast(String s) {
  final n = s.length;
  // `YYYY-MM-DDTHH:MM:SSZ` (20) to `YYYY-MM-DDTHH:MM:SS.ffffffZ` (27):
  if (n < 20 || n > 27 || s.codeUnitAt(n - 1) != 0x5A /* Z */ ) return null;

  if (s.codeUnitAt(4) != 0x2D /* - */ || s.codeUnitAt(7) != 0x2D) return null;
  final sep = s.codeUnitAt(10);
  if (sep != 0x54 /* T */ && sep != 0x20 /* space */ ) return null;
  if (s.codeUnitAt(13) != 0x3A /* : */ || s.codeUnitAt(16) != 0x3A) {
    return null;
  }

  final year = _parseDigits(s, 0, 4);
  final month = _parseDigits(s, 5, 2);
  final day = _parseDigits(s, 8, 2);
  final hour = _parseDigits(s, 11, 2);
  final minute = _parseDigits(s, 14, 2);
  final second = _parseDigits(s, 17, 2);
  if (year < 0 || month < 0 || day < 0 || hour < 0 || minute < 0) return null;
  if (second < 0) return null;

  var microsecond = 0;
  if (n > 20) {
    // `.` and 1 to 6 digits before the `Z`:
    if (s.codeUnitAt(19) != 0x2E /* . */ || n < 22) return null;
    final count = n - 21;
    var fraction = _parseDigits(s, 20, count);
    if (fraction < 0) return null;
    for (var i = count; i < 6; ++i) {
      fraction *= 10;
    }
    microsecond = fraction;
  }

  return DateTime.utc(year, month, day, hour, minute, second, 0, microsecond);
}

/// The decimal value of the [length] digits of [s] at [start], or `-1` if
/// one of them isn't a digit.
@pragma('vm:prefer-inline')
int _parseDigits(String s, int start, int length) {
  var v = 0;
  for (var i = start; i < start + length; ++i) {
    var d = s.codeUnitAt(i) - 0x30;
    if (d < 0 || d > 9) return -1;
    v = v * 10 + d;
  }
  return v;
}

/// The key of each field of [fieldsNames] in the maps with [mapKeys] (in
/// that order): see `EntityHandler._getFieldsValuesFromMapByLayout`.
class _FieldsMapLayout {
  final List<String> fieldsNames;
  final List<String> mapKeys;

  /// The map key of each field (aligned with [fieldsNames]), or `null`.
  final List<String?> keysByField;

  _FieldsMapLayout(this.fieldsNames, this.mapKeys, this.keysByField);

  /// Whether [map] has the same keys, in the same order (the key matching
  /// depends on the order when two keys match a field the same way).
  @pragma('vm:prefer-inline')
  bool matches(List<String> fieldsNames, Map<String, Object?> map) {
    if (!identical(this.fieldsNames, fieldsNames)) return false;

    var mapKeys = this.mapKeys;
    if (map.length != mapKeys.length) return false;

    var i = 0;
    for (var k in map.keys) {
      if (k != mapKeys[i++]) return false;
    }
    return true;
  }
}

/// Resolves the effective `offset` of a `select*` operation from a 1-based
/// [page], where [limit] is the page size.
///
/// Returns [offset] unchanged when [page] is `null`, otherwise
/// `(page - 1) * limit`. A [page] of `1` resolves to an `offset` of `0`, which
/// still activates the ordering (see [OrderDirection.resolveOrderByID]), so a
/// paginated select is stable by default.
///
/// Throws an [ArgumentError] when:
/// - [page] and [offset] are both defined: they are two spellings of the same
///   thing, so passing both is a bug rather than a precedence question;
/// - [page] is defined without a positive [limit]: a page has no meaning
///   without a page size, and a `limit` of `0` means "no limit";
/// - [page] is `< 1`: pages are numbered from `1`.
int? resolveSelectOffset({int? page, int? offset, int? limit}) {
  if (page == null) return offset;

  if (offset != null) {
    throw ArgumentError.value(
      page,
      'page',
      "`page` and `offset` are mutually exclusive (offset: $offset)",
    );
  }

  if (limit == null || limit <= 0) {
    throw ArgumentError.value(
      page,
      'page',
      '`page` requires a positive `limit` (the page size), got: $limit',
    );
  }

  if (page < 1) {
    throw ArgumentError.value(page, 'page', '`page` is 1-based, must be >= 1');
  }

  return (page - 1) * limit;
}

/// Applies the ordering and the pagination of a `select*` operation to [itr].
///
/// Orders the elements by ID (resolved through [idGetter]) when
/// [OrderDirection.resolveOrderByID] resolves to `true`, then skips [offset]
/// elements and takes [limit] of them — in that order, matching SQL semantics
/// (`ORDER BY` → `OFFSET` → `LIMIT`).
///
/// Used by the [DBAdapter]s that can't delegate the ordering and the
/// pagination to a DB engine, and by [IterableEntityRepository].
///
/// Unlike the generated SQL, a [limit] alone doesn't activate the ordering:
/// the elements are already in a stable (insertion) order, and sorting them
/// all for a `selectFirst` (`limit: 1`) would cost `O(n log n)`.
///
/// [zeroLimitIsUnlimited] selects how a `limit` of `0` is interpreted, since
/// the pre-existing call sites disagree: the generated SQL treats it as "no
/// `LIMIT` clause" (`true`), while the in-memory selects treat it as an empty
/// result (`false`, the default). Only relevant for a [limit] of exactly `0`.
///
/// With [orderByGetter] (the `orderBy` field of a select, resolved by the
/// caller to a getter of its value) the elements are always ordered: by
/// that value ([compareFieldValues]), then by ID (the tiebreaker that keeps
/// the pages stable), both in [orderDirection].
Iterable<T> applySelectOrderAndPagination<T>(
  Iterable<T> itr,
  Object? Function(T o) idGetter, {
  int? limit,
  int? offset,
  bool? orderByID,
  OrderDirection? orderDirection,
  Object? Function(T o)? orderByGetter,
  bool zeroLimitIsUnlimited = false,
}) {
  if (orderByGetter != null) {
    var descending = OrderDirection.resolve(orderDirection).isDescending;

    int compare(T a, T b) {
      var c = compareFieldValues(orderByGetter(a), orderByGetter(b));
      return c != 0 ? c : compareEntityIDs(idGetter(a), idGetter(b));
    }

    var sorted = itr.toList();
    sorted.sort(descending ? (a, b) => compare(b, a) : compare);
    itr = sorted;
  } else if (OrderDirection.resolveOrderByID(orderByID, offset)) {
    var descending = OrderDirection.resolve(orderDirection).isDescending;

    var sorted = itr.toList();
    sorted.sort(
      descending
          ? (a, b) => compareEntityIDs(idGetter(b), idGetter(a))
          : (a, b) => compareEntityIDs(idGetter(a), idGetter(b)),
    );
    itr = sorted;
  }

  if (offset != null && offset > 0) {
    itr = itr.skip(offset);
  }

  if (limit != null && (zeroLimitIsUnlimited ? limit > 0 : limit >= 0)) {
    itr = itr.take(limit);
  }

  return itr;
}

abstract class EntityAccessor<O extends Object> {
  static String simplifiedName(String name) {
    name = name.trim().toLowerCase().replaceAll(RegExp(r'[\W_]+'), '').trim();
    return name;
  }

  final String name;

  EntityAccessor(this.name);

  String? _nameSimplified;

  String get nameSimplified => _nameSimplified ??= simplifiedName(name);

  Object? getEntityID(O o);
}

abstract class EntitySource<O extends Object> extends EntityAccessor<O> {
  EntitySource(super.name);

  bool hasReferencedEntities();

  FutureOr<bool> existsID(dynamic id, {Transaction? transaction});

  FutureOr<Iterable<I>> existIDs<I extends Object>(
    List<I?> ids, {
    Transaction? transaction,
  });

  FutureOr<O?> selectByID(dynamic id, {Transaction? transaction}) {
    return select(ConditionID(id)).resolveMapped((sel) {
      return sel.isNotEmpty ? sel.first : null;
    });
  }

  FutureOr<List<O?>> selectByIDs(
    List<dynamic> ids, {
    Transaction? transaction,
  }) {
    var ret = ids.map((id) => selectByID(id, transaction: transaction));
    return ret.resolveAll();
  }

  FutureOr<int> length({Transaction? transaction}) =>
      count(transaction: transaction);

  FutureOr<int> countByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    var condition = _parseCache.parseQuery(query);

    return count(
      matcher: condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
    );
  }

  FutureOr<int> count({
    EntityMatcher<O>? matcher,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  });

  final ConditionParseCache<O> _parseCache = ConditionParseCache.get<O>();

  /// {@template bones_api.select_pagination}
  /// Ordering and pagination:
  /// - [limit]: the maximum number of returned entities. Also the page size
  ///   of [page].
  /// - [offset]: the return offset, for pagination.
  /// - [page]: the 1-based page to return, an ergonomic alternative to
  ///   [offset]: it resolves to `(page - 1) * limit`. Requires a positive
  ///   [limit], and can't be combined with [offset].
  ///   See [resolveSelectOffset].
  /// - [orderByID]: if `true` the result is ordered by the table ID column,
  ///   automatically resolved from the table scheme
  ///   ([TableScheme.idFieldName]) or from [EntityHandler.idFieldName].
  ///   Defaults to `true` when [offset] is defined, since a paginated select
  ///   needs a stable order to be correct, and, with a SQL database, also
  ///   when [limit] is defined (which rows an unordered `LIMIT` returns is
  ///   undefined). Pass `false` to opt out.
  /// - [orderDirection]: the [OrderDirection] of the ordering,
  ///   [OrderDirection.ascending] by default.
  ///   **Ignored while the ordering is not active** (see [orderByID]).
  /// - [orderBy]: a field to order by instead of the ID (its name, or its
  ///   column's name). The ID is added as a tiebreaker, in the same
  ///   [orderDirection], and `null` is the largest value. Always orders,
  ///   whatever [orderByID] says. Only a scalar field: see
  ///   [EntityHandler.resolveOrderByField] (an `ArgumentError` otherwise).
  ///
  /// A query over a to-many relationship returns (and counts, and paginates)
  /// each entity once: with a SQL database, its `JOIN`s are in a subquery of
  /// the matching IDs. Note that 2 conditions over the same to-many
  /// relationship (`roles.type == "a" && roles.type == "b"`) are, on SQL,
  /// over the same joined row, and in memory each over any related entity.
  /// {@endtemplate}
  FutureOr<O?> selectFirstByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) => selectByQuery(
    query,
    parameters: parameters,
    positionalParameters: positionalParameters,
    namedParameters: namedParameters,
    transaction: transaction,
    limit: 1,
    // The page size of a "first" select is 1, so `page: n` is the Nth entity:
    offset: resolveSelectOffset(page: page, offset: offset, limit: 1),
    orderByID: orderByID,
    orderDirection: orderDirection,
    orderBy: orderBy,
  ).resolveMapped((result) => result.firstOrNull);

  /// {@macro bones_api.select_pagination}
  FutureOr<Iterable<O>> selectByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    var condition = _parseCache.parseQuery(query);

    return select(
      condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );
  }

  /// {@macro bones_api.select_pagination}
  FutureOr<Iterable<O>> select(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  });

  /// {@macro bones_api.select_pagination}
  FutureOr<Iterable<I>> selectIDsByQuery<I extends Object>(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    var condition = _parseCache.parseQuery(query);

    return selectIDsBy(
      condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );
  }

  /// {@macro bones_api.select_pagination}
  FutureOr<Iterable<I>> selectIDsBy<I extends Object>(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  });

  /// {@macro bones_api.select_pagination}
  FutureOr<Iterable<O>> selectAll({
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  });

  /// {@template bones_api.paginate}
  /// Returns an [EntityPagination] over this select, loading nothing yet:
  /// pages are fetched only when asked for. See [EntityPagination].
  ///
  /// - [limit]: the page size. Required, and must be `> 0`.
  /// - [orderByID]: defaults to `true`. A paginated read is only meaningful
  ///   over a stable order, so unlike the `select*` methods this is on by
  ///   default instead of being implied by an offset.
  /// - [orderDirection]: the [OrderDirection] of the ordering.
  /// - [onEvent]: an optional hook notified of what is being fetched.
  ///   See [EntityPaginationEvent].
  /// {@endtemplate}
  EntityPagination<O> paginateByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    required int limit,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    Transaction? transaction,
    EntityPaginationListener<O>? onEvent,
  }) => EntityPagination<O>(
    limit: limit,
    query: query,
    onEvent: onEvent,
    pageLoader: (page, limit) => selectByQuery(
      query,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      page: page,
      orderByID: orderByID ?? true,
      orderDirection: orderDirection,
      orderBy: orderBy,
    ).resolveMapped((os) => os.toList()),
  );

  /// {@macro bones_api.paginate}
  EntityPagination<O> paginate(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    required int limit,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    Transaction? transaction,
    EntityPaginationListener<O>? onEvent,
  }) => EntityPagination<O>(
    limit: limit,
    query: '$matcher',
    onEvent: onEvent,
    pageLoader: (page, limit) => select(
      matcher,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      page: page,
      orderByID: orderByID ?? true,
      orderDirection: orderDirection,
      orderBy: orderBy,
    ).resolveMapped((os) => os.toList()),
  );

  /// {@macro bones_api.paginate}
  EntityPagination<O> paginateAll({
    required int limit,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    Transaction? transaction,
    EntityPaginationListener<O>? onEvent,
  }) => EntityPagination<O>(
    limit: limit,
    query: 'ALL',
    onEvent: onEvent,
    pageLoader: (page, limit) => selectAll(
      transaction: transaction,
      limit: limit,
      page: page,
      orderByID: orderByID ?? true,
      orderDirection: orderDirection,
      orderBy: orderBy,
    ).resolveMapped((os) => os.toList()),
  );

  FutureOr<Iterable<dynamic>> selectRelationship<E>(
    O? o,
    String field, {
    Object? oId,
    TypeInfo? fieldType,
    Transaction? transaction,
  });

  FutureOr<Map<dynamic, Iterable<dynamic>>> selectRelationships<E>(
    List<O>? os,
    String field, {
    List<dynamic>? oIds,
    TypeInfo? fieldType,
    Transaction? transaction,
  });
}

abstract class EntityStorage<O extends Object> extends EntityAccessor<O> {
  EntityStorage(super.name);

  bool isStored(O o, {Transaction? transaction});

  void checkEntityFields(O o);

  FutureOr<dynamic> store(O o, {Transaction? transaction});

  FutureOr<List> storeAll(Iterable<O> o, {Transaction? transaction});

  FutureOr<bool> setRelationship<E extends Object>(
    O o,
    String field,
    List<E> values, {
    TypeInfo? fieldType,
    Transaction? transaction,
  });

  final ConditionParseCache<O> _parseCache = ConditionParseCache.get<O>();

  FutureOr<Iterable<O>> deleteByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    var condition = _parseCache.parseQuery(query);

    return delete(
      condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
    );
  }

  FutureOr<O?> deleteEntity(O o, {Transaction? transaction}) =>
      deleteByID(getEntityID(o), transaction: transaction);

  FutureOr<O?> tryDeleteEntity(O o, {Transaction? transaction}) =>
      tryCall<O>(() => deleteEntity(o, transaction: transaction));

  FutureOr<O?> deleteByID(dynamic id, {Transaction? transaction}) {
    if (id == null) return null;
    return delete(
      ConditionID(id),
      transaction: transaction,
    ).resolveMapped((del) => del.firstOrNull);
  }

  FutureOr<O?> tryDeleteByID(dynamic id, {Transaction? transaction}) =>
      tryCall<O>(() => deleteByID(id, transaction: transaction));

  FutureOr<Iterable<O>> delete(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  });

  FutureOr<Iterable> deleteEntityCascade(O o, {Transaction? transaction}) =>
      deleteCascadeGeneric(
        o,
        transaction: transaction,
        entityHandler: EntityHandlerProvider.globalProvider.getEntityHandler(
          obj: o,
          type: O,
        ),
        entityRepository: EntityRepositoryProvider.globalProvider
            .getEntityRepository(obj: o, type: O),
        repositoryProvider: EntityRepositoryProvider.globalProvider,
      );

  /// Resolves the [EntityRepository] of [O] (or [obj]/[type]) asking, in
  /// order: [entityRepository]'s provider, [repositoryProvider] and
  /// [entityHandler]. Used by the cascade delete.
  static EntityRepository<O>? _resolveEntityRepository<O extends Object>(
    EntityHandler? entityHandler,
    EntityRepository<O>? entityRepository,
    EntityRepositoryProvider? repositoryProvider, {
    O? obj,
    Type? type,
  }) =>
      entityRepository?.provider.getEntityRepository<O>(obj: obj, type: type) ??
      repositoryProvider?.getEntityRepository<O>(obj: obj, type: type) ??
      entityHandler?.getEntityRepository<O>(obj: obj, type: type);

  static Future<Iterable> deleteCascadeGeneric<O extends Object>(
    O o, {
    Transaction? transaction,
    EntityHandler<O>? entityHandler,
    EntityRepository<O>? entityRepository,
    EntityRepositoryProvider? repositoryProvider,
  }) async {
    entityRepository ??= _resolveEntityRepository<O>(
      entityHandler,
      entityRepository,
      repositoryProvider,
      obj: o,
    );
    entityHandler ??= _resolveEntityHandler<O>(
      entityHandler,
      entityRepository,
      repositoryProvider,
      obj: o,
    );

    if (entityHandler == null) {
      throw ArgumentError(
        "EntityHandler not provided for type: ${o.runtimeTypeNameUnsafe}",
      );
    }

    var deleted = <Object>[];

    return Transaction.executeBlock(
      (transaction) => _deleteCascadeGenericImpl(
        o,
        transaction,
        entityHandler,
        entityRepository,
        repositoryProvider,
        deleted,
      ).resolveWithValue(deleted),
      transaction: transaction,
    );
  }

  static EntityHandler<O>? _resolveEntityHandler<O extends Object>(
    EntityHandler? entityHandler,
    EntityRepository<O>? entityRepository,
    EntityRepositoryProvider? repositoryProvider, {
    O? obj,
    Type? type,
  }) {
    var t = EntityHandler.resolveEntityType<O>(obj: obj, type: type);

    var eh =
        (t != null && entityRepository?.entityHandler.type == t
            ? entityRepository?.entityHandler
            : null) ??
        entityHandler?.getEntityHandler<O>(obj: obj, type: type);
    if (eh != null && eh.type == obj.genericType) return eh;

    var er = _resolveEntityRepository<O>(
      entityHandler,
      entityRepository,
      repositoryProvider,
      obj: obj,
      type: type,
    );
    return er?.entityHandler;
  }

  static Future<bool> _deleteCascadeGenericImpl<O extends Object>(
    O o,
    Transaction transaction,
    EntityHandler<O>? entityHandler,
    EntityRepository<O>? entityRepository,
    EntityRepositoryProvider? repositoryProvider,
    List<Object> deleted,
  ) async {
    if (entityHandler == null) {
      throw ArgumentError(
        "EntityHandler not provided for type: ${o.runtimeTypeNameUnsafe}",
      );
    }

    if (entityRepository == null) {
      throw ArgumentError(
        "EntityRepository not provided for type: ${o.runtimeTypeNameUnsafe}",
      );
    }

    var id = entityRepository.getEntityID(o);
    if (id == null) return false;

    var fieldsTypes = entityHandler
        .getFieldsTypes(o)
        .entries
        .where((e) => !e.value.isPrimitiveOrDynamicOrObjectType);

    var preDeleteCalls = <Future<bool> Function()>[];
    var posDeleteCalls = <Future<bool> Function()>[];
    var changed = false;

    for (var e in fieldsTypes) {
      var t = e.value;

      if (t.isEntityReferenceType) {
        var fieldValue = entityHandler.getField(o, e.key);
        if (fieldValue == null) continue;

        if (fieldValue is EntityReference) {
          if (fieldValue.isNull) continue;

          if (fieldValue.hasEntity) {
            var fieldType = fieldValue.type;
            var fieldEntity = fieldValue.entity;

            var del = _deleteSubEntityImpl(
              entityHandler,
              entityRepository,
              repositoryProvider,
              o,
              e.key,
              fieldType,
              fieldEntity,
              transaction,
              deleted,
              preDeleteCalls,
              posDeleteCalls,
            );

            changed |= del;
            continue;
          }
        }
      } else if (t.isEntityReferenceListType) {
        var fieldValue = entityHandler.getField(o, e.key);
        if (fieldValue == null) continue;

        if (fieldValue is EntityReferenceList) {
          if (fieldValue.isNull) continue;

          if (fieldValue.isEntitiesSet) {
            var fieldType = fieldValue.type;
            var entities = fieldValue.entities?.nonNulls.toList();

            if (entities == null || entities.isEmpty) continue;

            _addSubEntitiesDeleteCalls(
              entities,
              fieldType,
              entityHandler,
              entityRepository,
              repositoryProvider,
              transaction,
              deleted,
              preDeleteCalls,
            );

            fieldValue.set(null);

            changed = true;
          }
        }
      } else if (t.isIterable) {
        var tTypeInfo = t.arguments.firstOrNull;
        if (tTypeInfo == null || tTypeInfo.isPrimitiveType) continue;

        var tType = tTypeInfo.type;
        if (!EntityHandler.isValidEntityType(tType)) continue;

        var fieldValues = entityHandler.getField(o, e.key);
        if (fieldValues == null ||
            fieldValues is! Iterable ||
            fieldValues.nonNulls.isEmpty) {
          continue;
        }

        _addSubEntitiesDeleteCalls(
          // `whereType<Object>()`: the non-null values, typed.
          fieldValues.whereType<Object>(),
          tType,
          entityHandler,
          entityRepository,
          repositoryProvider,
          transaction,
          deleted,
          preDeleteCalls,
        );

        var fieldValuesEmpty = fieldValues.toList()..clear();
        entityHandler.setField<dynamic>(
          o,
          e.key,
          fieldValuesEmpty,
          entityCache: transaction,
        );

        changed = true;
      } else if (t.isCollection || EntityHandler.isReflectedEnumType(t.type)) {
        continue;
      } else {
        var tType = t.type;
        if (!EntityHandler.isValidEntityType(tType)) continue;

        var fieldValue = entityHandler.getField(o, e.key);
        if (fieldValue == null) continue;

        var del = _deleteSubEntityImpl(
          entityHandler,
          entityRepository,
          repositoryProvider,
          o,
          e.key,
          tType,
          fieldValue,
          transaction,
          deleted,
          preDeleteCalls,
          posDeleteCalls,
        );

        changed |= del;
      }
    }

    if (changed) {
      await entityRepository.store(o, transaction: transaction);
    }

    for (var d in preDeleteCalls) {
      await d();
    }

    var del = await entityRepository.deleteByID(id, transaction: transaction);

    for (var d in posDeleteCalls) {
      await d();
    }

    var delOk = del != null;

    if (delOk) {
      deleted.add(o);
    }

    return delOk;
  }

  /// Adds to [preDeleteCalls] a cascade delete of each one of [entities]
  /// (the elements of a list field of [entityType]), used by
  /// [_deleteCascadeGenericImpl] for an [EntityReferenceList] field and for
  /// a `List` of entities field.
  ///
  /// The sub-entities' repository and handler are resolved once (with the
  /// first entity) and shared by all the calls: the locals below are
  /// captured by the closures, in one scope.
  static void _addSubEntitiesDeleteCalls(
    Iterable<Object> entities,
    Type entityType,
    EntityHandler entityHandler,
    EntityRepository<Object> entityRepository,
    EntityRepositoryProvider? repositoryProvider,
    Transaction transaction,
    List<Object> deleted,
    List<Future<bool> Function()> preDeleteCalls,
  ) {
    EntityRepository<Object>? tEntityRepository;
    EntityHandler<Object>? tEntityHandler;

    for (var e in entities) {
      tEntityRepository ??= _resolveEntityRepository(
        entityHandler,
        entityRepository,
        repositoryProvider,
        obj: e,
        type: entityType,
      );

      tEntityHandler ??= _resolveEntityHandler(
        entityHandler,
        tEntityRepository,
        repositoryProvider,
        obj: e,
        type: entityType,
      );

      preDeleteCalls.add(
        () => _deleteCascadeGenericImpl<Object>(
          e,
          transaction,
          tEntityHandler,
          tEntityRepository,
          repositoryProvider,
          deleted,
        ),
      );
    }
  }

  static bool _deleteSubEntityImpl<O extends Object>(
    EntityHandler<O> entityHandler,
    EntityRepository<O> entityRepository,
    EntityRepositoryProvider? repositoryProvider,
    O parentEntity,
    String parentEntityFieldName,
    Type entityType,
    Object entity,
    Transaction transaction,
    List<Object> deleted,
    List<Future<bool> Function()> preDeleteCalls,
    List<Future<bool> Function()> posDeleteCalls,
  ) {
    var tEntityRepository = _resolveEntityRepository(
      entityHandler,
      entityRepository,
      repositoryProvider,
      obj: entity,
      type: entityType,
    );

    if (tEntityRepository == null) {
      throw StateError(
        "Can't resolve `EntityRepository` for type `$entityType`.",
      );
    }

    var tEntityHandler = _resolveEntityHandler(
      entityHandler,
      tEntityRepository,
      repositoryProvider,
      obj: entity,
      type: entityType,
    );

    if (tEntityHandler == null) {
      throw StateError("Can't resolve `EntityHandler` for type `$entityType`.");
    }

    // ignore: discarded_futures
    call() => _deleteCascadeGenericImpl<Object>(
      entity,
      transaction,
      tEntityHandler,
      tEntityRepository,
      repositoryProvider,
      deleted,
    );

    var changed = false;

    if (entityHandler.trySetField<dynamic>(
      parentEntity,
      parentEntityFieldName,
      null,
      entityCache: transaction,
    )) {
      preDeleteCalls.add(call);
      changed = true;
    } else {
      posDeleteCalls.add(call);
    }

    return changed;
  }
}

class EntityRepositoryProvider
    with Closable, Initializable
    implements EntityProvider {
  static final EntityRepositoryProvider _globalProvider =
      EntityRepositoryProvider._global()..doInitialization();

  static EntityRepositoryProvider get globalProvider => _globalProvider;

  final Map<Type, EntityRepository> _entityRepositories =
      <Type, EntityRepository>{};

  static int _instanceIDCount = 0;

  final int instanceID = ++_instanceIDCount;

  EntityRepositoryProvider() {
    _globalProvider.notifyKnownEntityRepositoryProvider(this);
  }

  EntityRepositoryProvider._global();

  @override
  FutureOr<InitializationResult> initialize() => InitializationResult.ok(this);

  @override
  bool close() {
    // ignore: discarded_futures
    var closed = super.close() as bool;
    // Its repositories are no longer found through it:
    if (closed) notifyRegistryChanged();
    return closed;
  }

  /// See [registryGeneration].
  static int _registryGeneration = 0;

  /// A counter of the changes to the repositories' registry, in any
  /// [EntityRepositoryProvider] (of this `Isolate`): a repository registered
  /// or closed, a provider made known to another or closed. A cache of a
  /// repository lookup's result (also of a miss: e.g. `DBAdapter`'s
  /// `isEncryptedField`) is valid while it doesn't change.
  @internal
  static int get registryGeneration => _registryGeneration;

  /// Increments [registryGeneration]: called by every
  /// [registerEntityRepository] and [notifyKnownEntityRepositoryProvider]
  /// (also of the implementations outside this class, as `DBAdapter`), and
  /// by the providers' and repositories' `close`.
  @internal
  static void notifyRegistryChanged() => ++_registryGeneration;

  void registerEntityRepository<O extends Object>(
    EntityRepository<O> entityRepository,
  ) {
    checkNotClosed();

    _entityRepositories[entityRepository.type] = entityRepository;
    notifyRegistryChanged();
  }

  List<EntityRepository> get registeredEntityRepositories =>
      _entityRepositories.values.toList();

  Map<EntityRepository, Object> get registeredEntityRepositoriesInformation =>
      _entityRepositories.values
          .map((e) => MapEntry(e, e.information(extended: true)))
          .toMapFromEntries();

  /// Looks up an [EntityRepository] from [provider]: [local] (its own
  /// repositories), then [ask] for its [parentProvider] (if any), for each of
  /// its [knownProviders] (several candidates resolved by [type]) and for the
  /// [globalProvider].
  ///
  /// Each provider is asked at most once per lookup, however many providers
  /// know it (the [globalProvider] knows them all): [traversed] are the
  /// providers already asked, `null` to start a lookup. The set is passed
  /// down to [ask], never stored, so a lookup started elsewhere (e.g. by
  /// [initialize]) is independent. Only allocated when the lookup goes past
  /// [local].
  ///
  /// (A per-provider "calling" flag only blocked a provider while it was on
  /// the stack, so a miss walked every order of the known providers: N!.)
  @internal
  static EntityRepository<O>? lookupEntityRepository<O extends Object>(
    EntityRepositoryProvider provider, {
    required EntityRepository<O>? Function() local,
    required EntityRepository<O>? Function(
      EntityRepositoryProvider provider,
      Set<EntityRepositoryProvider> traversed,
    )
    ask,
    required Iterable<EntityRepositoryProvider> knownProviders,
    EntityRepositoryProvider? parentProvider,
    Type? type,
    Set<EntityRepositoryProvider>? traversed,
    void Function()? initialize,
  }) {
    if (provider.isClosed) return null;
    if (traversed != null && traversed.contains(provider)) return null;

    initialize?.call();

    var entityRepository = local();
    if (entityRepository != null) return entityRepository;

    final asked = traversed ?? <EntityRepositoryProvider>{};
    asked.add(provider);

    return (parentProvider != null ? ask(parentProvider, asked) : null) ??
        knownProviders._lookupEntityRepository<O>(
          (p) => ask(p, asked),
          type: type,
          entityRepositoryProvider: provider,
          removeClosedProviders: true,
        ) ??
        (identical(provider, globalProvider)
            ? null
            : ask(globalProvider, asked));
  }

  /// - [traversed]: internal, the providers already asked in the current
  ///   lookup (see [lookupEntityRepository]).
  EntityRepository<O>? getEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
    Set<EntityRepositoryProvider>? traversed,
  }) => lookupEntityRepository<O>(
    this,
    knownProviders: _knownEntityRepositoryProviders,
    type: type,
    traversed: traversed,
    // A lookup visits every known provider: one initializing elsewhere is
    // fine (its repositories are registered on construction).
    initialize: checkInitialized,
    local: () => _getLocalEntityRepository<O>(obj: obj, type: type, name: name),
    ask: (p, traversed) => p.getEntityRepository<O>(
      obj: obj,
      type: type,
      name: name,
      traversed: traversed,
    ),
  );

  /// This provider's own repository (not the known providers').
  EntityRepository<O>? _getLocalEntityRepository<O extends Object>({
    O? obj,
    Type? type,
    String? name,
  }) {
    if (isClosed) return null;

    var entityRepository = _openRepositoryOrNull<O>(_entityRepositories[O]);
    if (entityRepository != null) return entityRepository;

    Type? objType;

    if (obj != null) {
      objType = obj.runtimeType;
      if (objType != O) {
        entityRepository = _openRepositoryOrNull<O>(
          _entityRepositories[objType],
        );
        if (entityRepository != null) return entityRepository;
      }
    }

    if (type != null && type != O && type != objType) {
      entityRepository = _openRepositoryOrNull<O>(_entityRepositories[type]);
      if (entityRepository != null) return entityRepository;
    }

    if (name != null) {
      var nameSimplified = EntityAccessor.simplifiedName(name);

      return _openRepositoryOrNull<O>(
        _entityRepositories.values
            .where((e) => e.name == name || e.nameSimplified == nameSimplified)
            .firstOrNull,
      );
    }

    return null;
  }

  /// Returns [entityRepository] as an [EntityRepository] of [O], or `null`
  /// if it's `null` or closed. Used by the local lookups
  /// ([_getLocalEntityRepository], [_getLocalEntityRepositoryByType]).
  static EntityRepository<O>? _openRepositoryOrNull<O extends Object>(
    EntityRepository? entityRepository,
  ) => entityRepository != null && !entityRepository.isClosed
      ? entityRepository as EntityRepository<O>
      : null;

  EntityRepository<O>? getEntityRepositoryByTypeInfo<O extends Object>(
    TypeInfo typeInfo,
  ) {
    var entityType = typeInfo.entityType;
    if (entityType == null) return null;

    return getEntityRepositoryByType<O>(entityType);
  }

  /// - [traversed]: internal, the providers already asked in the current
  ///   lookup (see [lookupEntityRepository]).
  EntityRepository<O>? getEntityRepositoryByType<O extends Object>(
    Type type, {
    Set<EntityRepositoryProvider>? traversed,
  }) => lookupEntityRepository<O>(
    this,
    knownProviders: _knownEntityRepositoryProviders,
    type: type,
    traversed: traversed,
    // A lookup visits every known provider: one initializing elsewhere is
    // fine (its repositories are registered on construction).
    initialize: checkInitialized,
    local: () => _getLocalEntityRepositoryByType<O>(type),
    ask: (p, traversed) =>
        p.getEntityRepositoryByType<O>(type, traversed: traversed),
  );

  /// This provider's own repository (not the known providers').
  EntityRepository<O>? _getLocalEntityRepositoryByType<O extends Object>(
    Type type,
  ) {
    if (isClosed) return null;

    return _openRepositoryOrNull<O>(_entityRepositories[type]);
  }

  final Set<EntityRepositoryProvider> _knownEntityRepositoryProviders =
      <EntityRepositoryProvider>{};

  void notifyKnownEntityRepositoryProvider(EntityRepositoryProvider provider) {
    if (!identical(provider, globalProvider)) {
      if (_knownEntityRepositoryProviders.add(provider)) {
        notifyRegistryChanged();
      }
    }
  }

  @override
  FutureOr<O?> getEntityByID<O>(
    dynamic id, {
    Type? type,
    bool sync = false,
    EntityResolutionRules? resolutionRules,
  }) {
    if (id == null || type == null) return null;
    var entityRepository = getEntityRepositoryByType(type);
    if (entityRepository != null) {
      if (sync) return null;
      return entityRepository
          .selectByID(id, resolutionRules: resolutionRules)
          .resolveMapped((o) => o as O?);
    }

    var enumReflection = ReflectionFactory().getRegisterEnumReflection(type);
    if (enumReflection != null) {
      return null;
    }

    _log.warning(
      "Can't get entity by ID($id). Can't find `EntityRepository` for type: $type @ $this",
    );

    return null;
  }

  Map<Type, EntityRepository> allRepositories({
    Map<Type, EntityRepository>? allRepositories,
    Set<EntityRepositoryProvider>? traversedProviders,
  }) {
    allRepositories ??= <Type, EntityRepository>{};
    traversedProviders ??= <EntityRepositoryProvider>{};

    // Already traversed (a cycle among known providers): nothing to add.
    if (!traversedProviders.add(this)) return allRepositories;

    for (var e in _entityRepositories.entries) {
      allRepositories.putIfAbsent(e.key, () => e.value);
    }

    for (var e in _knownEntityRepositoryProviders) {
      e.allRepositories(
        allRepositories: allRepositories,
        traversedProviders: traversedProviders,
      );
    }

    return allRepositories;
  }

  @override
  String toString() {
    return '$runtimeTypeNameUnsafe${_entityRepositories.keys.toList()}';
  }
}

/// The lookups across providers: each one asked (resolving several
/// candidates). [traversed] (internal): the providers already asked in the
/// current lookup (see [EntityRepositoryProvider.lookupEntityRepository]).
extension IterableEntityRepositoryProviderExtension
    on Iterable<EntityRepositoryProvider> {
  EntityRepository<T>? getEntityRepository<T extends Object>({
    T? obj,
    Type? type,
    String? name,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _asReiterable()._getEntityRepositoryImpl<T>(
    obj: obj,
    type: type,
    name: name,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  EntityRepository<T>? getEntityRepositoryByTypeInfo<T extends Object>(
    TypeInfo typeInfo, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _asReiterable()._getEntityRepositoryByTypeInfoImpl<T>(
    typeInfo,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  EntityRepository<T>? getEntityRepositoryByType<T extends Object>(
    Type type, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _asReiterable()._getEntityRepositoryByTypeImpl<T>(
    type,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  Map<Type, EntityRepository> allRepositories({
    Map<Type, EntityRepository>? allRepositories,
    Set<EntityRepositoryProvider>? traversedProviders,
  }) => _asReiterable()._allRepositoriesImpl(
    allRepositories: allRepositories,
    traversedProviders: traversedProviders,
  );

  /// Returns this [Iterable] if it's a [List] or a [Set], otherwise a
  /// (fixed-length) [List] copy of it.
  ///
  /// The lookups (`_lookupEntityRepository`, `_allRepositoriesImpl`) read
  /// [length] and [first] and then iterate again: a lazy [Iterable] (e.g. a
  /// `where`/`map` view) would be re-evaluated on each pass. A [List]/[Set]
  /// is also kept as is so `removeClosedProviders` can remove from it.
  Iterable<EntityRepositoryProvider> _asReiterable() {
    var self = this;
    if (self is List<EntityRepositoryProvider> ||
        self is Set<EntityRepositoryProvider>) {
      return self;
    }
    return self.toList(growable: false);
  }
}

extension ListEntityRepositoryProviderExtension
    on List<EntityRepositoryProvider> {
  EntityRepository<T>? getEntityRepository<T extends Object>({
    T? obj,
    Type? type,
    String? name,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _getEntityRepositoryImpl<T>(
    obj: obj,
    type: type,
    name: name,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  EntityRepository<T>? getEntityRepositoryByTypeInfo<T extends Object>(
    TypeInfo typeInfo, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _getEntityRepositoryByTypeInfoImpl<T>(
    typeInfo,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  EntityRepository<T>? getEntityRepositoryByType<T extends Object>(
    Type type, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _getEntityRepositoryByTypeImpl<T>(
    type,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  Map<Type, EntityRepository> allRepositories({
    Map<Type, EntityRepository>? allRepositories,
    Set<EntityRepositoryProvider>? traversedProviders,
  }) => _allRepositoriesImpl(
    allRepositories: allRepositories,
    traversedProviders: traversedProviders,
  );
}

extension SetEntityRepositoryProviderExtension
    on Set<EntityRepositoryProvider> {
  EntityRepository<T>? getEntityRepository<T extends Object>({
    T? obj,
    Type? type,
    String? name,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _getEntityRepositoryImpl<T>(
    obj: obj,
    type: type,
    name: name,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  EntityRepository<T>? getEntityRepositoryByTypeInfo<T extends Object>(
    TypeInfo typeInfo, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _getEntityRepositoryByTypeInfoImpl<T>(
    typeInfo,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  EntityRepository<T>? getEntityRepositoryByType<T extends Object>(
    Type type, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _getEntityRepositoryByTypeImpl<T>(
    type,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
    traversed: traversed,
  );

  Map<Type, EntityRepository> allRepositories({
    Map<Type, EntityRepository>? allRepositories,
    Set<EntityRepositoryProvider>? traversedProviders,
  }) => _allRepositoriesImpl(
    allRepositories: allRepositories,
    traversedProviders: traversedProviders,
  );
}

extension _IterableEntityRepositoryProviderExtension
    on Iterable<EntityRepositoryProvider> {
  /// [ask]s each provider (not closed), resolving several candidates.
  EntityRepository<T>? _lookupEntityRepository<T extends Object>(
    EntityRepository<T>? Function(EntityRepositoryProvider provider) ask, {
    Type? type,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
  }) {
    final length = this.length;
    if (length == 0) {
      return null;
    } else if (length == 1) {
      return ask(first);
    }

    var notClosed = _whereNotClosed(length, removeClosedProviders);

    var entityRepositories = notClosed
        .map(ask)
        .nonNulls
        .toList(growable: false);

    return _resolveEntityRepository<T>(
      entityRepositories,
      type,
      entityRepositoryProvider,
      entityHandlerProvider,
    );
  }

  EntityRepository<T>? _getEntityRepositoryImpl<T extends Object>({
    T? obj,
    Type? type,
    String? name,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _lookupEntityRepository<T>(
    (p) => p.getEntityRepository<T>(
      obj: obj,
      type: type,
      name: name,
      traversed: traversed,
    ),
    type: type,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
  );

  /// The providers not closed. With [removeClosedProviders], the closed ones
  /// are also removed from this [List]/[Set] (when any, comparing with the
  /// original [length]). Used by [_lookupEntityRepository].
  Iterable<EntityRepositoryProvider> _whereNotClosed(
    int length,
    bool removeClosedProviders,
  ) {
    var notClosed = where((e) => !e.isClosed);

    if (removeClosedProviders) {
      notClosed = notClosed.toList(growable: false);

      if (notClosed.length != length) {
        var itr = this;
        if (itr is List<EntityRepositoryProvider>) {
          itr.removeWhere((e) => e.isClosed);
        } else if (itr is Set<EntityRepositoryProvider>) {
          itr.removeWhere((e) => e.isClosed);
        }
      }
    }

    return notClosed;
  }

  EntityRepository<T>? _getEntityRepositoryByTypeInfoImpl<T extends Object>(
    TypeInfo typeInfo, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) {
    var entityType = typeInfo.entityType;
    if (entityType == null) return null;

    return _getEntityRepositoryByTypeImpl<T>(
      entityType,
      entityRepositoryProvider: entityRepositoryProvider,
      entityHandlerProvider: entityHandlerProvider,
      removeClosedProviders: removeClosedProviders,
      traversed: traversed,
    );
  }

  EntityRepository<T>? _getEntityRepositoryByTypeImpl<T extends Object>(
    Type type, {
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    bool removeClosedProviders = false,
    Set<EntityRepositoryProvider>? traversed,
  }) => _lookupEntityRepository<T>(
    (p) => p.getEntityRepositoryByType<T>(type, traversed: traversed),
    type: type,
    entityRepositoryProvider: entityRepositoryProvider,
    entityHandlerProvider: entityHandlerProvider,
    removeClosedProviders: removeClosedProviders,
  );

  EntityRepository<T>? _resolveEntityRepository<T extends Object>(
    List<EntityRepository<T>> entityRepositories,
    Type? type,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
  ) {
    var entityRepositoriesLength = entityRepositories.length;
    if (entityRepositoriesLength == 0) return null;

    if (entityRepositoriesLength > 1) {
      entityRepositories = entityRepositories.toSet().toList();
      entityRepositoriesLength = entityRepositories.length;
    }

    if (entityRepositoriesLength == 1) {
      return entityRepositories.first;
    } else if (entityRepositoriesLength > 1) {
      EntityHandler? entityHandler;
      if (entityHandlerProvider != null) {
        entityHandler = entityHandlerProvider.getEntityHandler(type: type);
      }

      if (entityRepositoryProvider != null) {
        var sameProvider = entityRepositories
            .where(
              (r) =>
                  r.provider == entityRepositoryProvider &&
                  (entityHandler == null || r.entityHandler == entityHandler),
            )
            .toList();
        if (sameProvider.length == 1) {
          return sameProvider.first;
        }
      } else if (entityHandler != null) {
        var sameProvider = entityRepositories
            .where((r) => r.entityHandler == entityHandler)
            .toList();
        if (sameProvider.length == 1) {
          return sameProvider.first;
        }
      }

      throw StateError(
        "Multiple `EntityRepository` candidates: $entityRepositories",
      );
    } else {
      return null;
    }
  }

  Map<Type, EntityRepository> _allRepositoriesImpl({
    Map<Type, EntityRepository>? allRepositories,
    Set<EntityRepositoryProvider>? traversedProviders,
  }) {
    var length = this.length;
    if (length == 0) {
      return <Type, EntityRepository>{};
    } else if (length == 1) {
      return first.allRepositories(
        allRepositories: allRepositories,
        traversedProviders: traversedProviders,
      );
    }

    allRepositories ??= <Type, EntityRepository>{};
    traversedProviders ??= <EntityRepositoryProvider>{};

    for (var e in this) {
      e.allRepositories(
        allRepositories: allRepositories,
        traversedProviders: traversedProviders,
      );
    }

    return allRepositories;
  }
}

extension EntityRepositoryProviderExtension on EntityRepositoryProvider {
  FutureOr<Map<String, List<Object>>> storeAllFromJsonEncoded(
    String jsonEncoded, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
    Map<String, dynamic>? variables,
  }) {
    var json = Json.decode(jsonEncoded);
    if (json == null) return <String, List<Object>>{};

    var map = (json as Map).map((key, value) {
      return MapEntry(key.toString(), _toEntitiesJson(value as Iterable));
    });

    return storeAllFromJson(
      map,
      transaction: transaction,
      resolutionRules: resolutionRules,
      variables: variables,
    );
  }

  FutureOr<Map<String, List<Object>>> storeAllFromJson(
    Map<String, Iterable<Map<String, dynamic>>> entries, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
    Map<String, dynamic>? variables,
  }) async {
    var results = <String, List<Object>>{};

    // The `%name%` placeholders in the entries (see
    // `resolveEntitySourceValueVariables`):
    if (variables != null && variables.isNotEmpty) {
      entries = resolveEntitiesSourceVariables(entries, variables);
    }

    var allRepositoriesBuildOrder = allRepositories().values.toList(
      growable: false,
    );

    var entriesRepositoriesOrdered = entries.entries
        .map((e) {
          var typeName = e.key;
          var entities = e.value;
          var entityRepository = getEntityRepository(name: typeName);
          return MapEntry(typeName, (entities, entityRepository));
        })
        .sorted((a, b) {
          var rep1 = a.value.$2;
          var rep2 = b.value.$2;

          var idx1 = rep1 != null
              ? allRepositoriesBuildOrder.indexOf(rep1)
              : -1;
          var idx2 = rep2 != null
              ? allRepositoriesBuildOrder.indexOf(rep2)
              : -1;

          if (idx1 < 0) {
            idx1 = 9999999;
          }

          if (idx2 < 0) {
            idx2 = 9999999;
          }

          return idx1.compareTo(idx2);
        })
        .toMapFromEntries();

    _log.info('Repositories build order:');
    for (var e in entriesRepositoriesOrdered.entries) {
      var typeName = e.key;
      _log.info('  -- $typeName');
    }

    for (var e in entriesRepositoriesOrdered.entries) {
      var typeName = e.key;
      var typeEntries = e.value.$1;
      var entityRepository = e.value.$2;

      if (typeEntries.isEmpty) {
        results[typeName] = [];
        continue;
      }

      _log.info(
        'Populating `$typeName`: ${typeEntries.length} JSON entries...$_logSectionOpen',
      );

      if (entityRepository == null) {
        throw StateError(
          "Can't find `EntityRepository` for type name: $typeName",
        );
      }

      try {
        var os = await entityRepository.storeAllFromJson(
          typeEntries,
          transaction: transaction,
          resolutionRules: resolutionRules,
        );
        results[typeName] = os;

        _log.info(
          'Populated `$typeName` entries: ${os.length}$_logSectionClose',
        );
      } catch (e, s) {
        _log.severe('Error population `$typeName` entries.', e, s);
        rethrow;
      }
    }

    return results;
  }

  static const _logSectionOpen =
      '\n<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<';
  static const _logSectionClose =
      '\n>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>';

  FutureOr<Map<String, List<Object>>> populateFromSource(
    Object? source, {
    String? workingPath,
    EntityResolutionRules? resolutionRules,
    Object? variables,
  }) {
    var sourceMap = resolveEntitiesSource(source, workingPath: workingPath);
    var variablesMap = resolveSource(variables, workingPath: workingPath);

    return sourceMap.resolveOther(variablesMap, (sourceMap, variablesMap) {
      _log.info(
        'Populating adapter ($this) [entries: ${sourceMap.length}; variables: ${variablesMap.length}]...$_logSectionOpen',
      );

      // A restore (e.g. of a dump): the values stored encrypted are
      // decrypted, to be encrypted again when stored
      // (`EntityRepository.decryptRestoredEntries`).
      var restoredSourceMap = sourceMap.map(
        (name, entries) => MapEntry(
          name,
          getEntityRepository(name: name)?.decryptRestoredEntries(entries) ??
              entries,
        ),
      );

      // `storeAllFromJson` resolves the `variables` in the entries:
      return storeAllFromJson(
        restoredSourceMap,
        resolutionRules: resolutionRules,
        variables: variablesMap,
      ).resolveMapped((res) {
        _log.info('Populate source finished. $_logSectionClose');
        return res;
      });
    });
  }

  Map<String, Iterable<Map<String, dynamic>>> resolveEntitiesSourceVariables(
    Map<String, Iterable<Map<String, dynamic>>> source,
    Map<String, dynamic> variables,
  ) {
    if (variables.isEmpty) {
      return source;
    }

    var source2 = source.map(
      (table, entries) => MapEntry<String, Iterable<Map<String, dynamic>>>(
        table,
        entries.map((e) => resolveEntitySourceVariables(e, variables)).toList(),
      ),
    );

    return source2;
  }

  Map<String, dynamic> resolveEntitySourceVariables(
    Map<String, dynamic> entity,
    Map<String, dynamic> variables,
  ) {
    if (variables.isEmpty) {
      return entity;
    }

    var entity2 = entity.map((k, v) {
      var val = resolveEntitySourceValueVariables(k, v, variables);
      return MapEntry<String, dynamic>(k, val);
    });

    return entity2;
  }

  Object? resolveEntitySourceValueVariables(
    String key,
    Object? value,
    Map<String, dynamic> variables,
  ) {
    if (value == null) return null;

    if (variables.isEmpty) {
      return value;
    }

    if (value is String) {
      // A `%name%` placeholder: the variable value (the placeholder itself
      // if the variable isn't defined).
      if (value.startsWith('%') && value.endsWith('%')) {
        var varName = value.substring(1, value.length - 1);
        return variables[varName] ?? value;
      }
    } else if (value is Map<String, dynamic>) {
      // Kept apart from a generic `Map` so the result stays typed as a
      // `Map<String, dynamic>`:
      return value.map(
        (k, v) => MapEntry<String, dynamic>(
          k,
          resolveEntitySourceValueVariables(k, v, variables),
        ),
      );
    } else if (value is Map) {
      return value.map(
        (k, v) =>
            MapEntry(k, resolveEntitySourceValueVariables(k, v, variables)),
      );
    } else if (value is List) {
      return value
          .map((e) => resolveEntitySourceValueVariables(key, e, variables))
          .toList();
    }

    // Any other value (a plain `String`, a `num`, a `bool`...) has no
    // variable to resolve:
    return value;
  }

  FutureOr<Map<String, Iterable<Map<String, dynamic>>>> resolveEntitiesSource(
    Object? source, {
    String? workingPath,
  }) => resolveSource(source, workingPath: workingPath).resolveMapped((json) {
    return json.map((k, v) {
      var key = k.toString();
      var values = v is Iterable ? v : [v];
      return MapEntry(key, _toEntitiesJson(values));
    });
  });

  /// Converts each element of [values] (a decoded JSON object, a [Map]) to
  /// a `Map<String, dynamic>` (keys as [String]s). Used to coerce the
  /// decoded seed JSON by [storeAllFromJsonEncoded] and
  /// [resolveEntitiesSource].
  static List<Map<String, dynamic>> _toEntitiesJson(Iterable values) => values
      .map(
        (e) => (e as Map).map(
          (key, value) =>
              MapEntry<String, dynamic>(key.toString(), value as dynamic),
        ),
      )
      .toList();

  FutureOr<Map<String, dynamic>> resolveSource(
    Object? source, {
    String? workingPath,
  }) {
    if (source == null) {
      return <String, dynamic>{};
    } else if (source is Map<String, dynamic>) {
      return source;
    } else if (source is String) {
      if (RegExp(r'^\S+\.json$').hasMatch(source)) {
        var apiPlatform = APIPlatform.get();

        var filePath = apiPlatform.resolveFilePath(
          source,
          parentPath: workingPath,
        );

        if (filePath == null) {
          throw StateError("Can't resolve source file path: $source");
        }

        _log.info('Reading $this source file: $filePath');

        var fileData = apiPlatform.readFileAsString(filePath);

        if (fileData != null) {
          return fileData.resolveMapped((data) {
            if (data != null) {
              return Json.decode<dynamic>(data);
            } else {
              return <String, dynamic>{};
            }
          });
        }
      } else {
        return Json.decode<dynamic>(source);
      }
    }

    return <String, List<Object>>{};
  }
}

abstract class EntityRepository<O extends Object> extends EntityAccessor<O>
    with Initializable, Closable, EntityRulesResolver
    implements EntitySource<O>, EntityStorage<O> {
  static FutureOr<Map<String, dynamic>> resolveSubEntitiesFields(
    Map<String, dynamic> fields,
    Map<String, Type> subEntitiesFields, {
    Object? Function(String field, Map<String, dynamic> map)? fromMap,
    Object? Function(String field)? empty,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) {
    if (subEntitiesFields.isEmpty) return fields;

    entityCache ??= JsonEntityCacheSimple();

    var entries = subEntitiesFields.entries.toList(growable: false);

    var futures = entries.map((e) {
      var f = e.key;
      var t = e.value;

      var fromMapField = fromMap != null ? (m) => fromMap(f, m) : null;
      var emptyField = empty != null ? () => empty(f) : null;

      return resolveEntityFromMap(
        parentMap: fields,
        entityField: f,
        fromMap: fromMapField,
        empty: emptyField,
        entityType: t,
        entityRepositoryProvider: entityRepositoryProvider,
        entityHandlerProvider: entityHandlerProvider,
        entityProvider: entityProvider,
        entityCache: entityCache,
        resolutionRules: resolutionRules,
      );
    });

    return futures.resolveAllJoined((resolvedEntities) {
      var map2 = Map<String, dynamic>.from(fields);

      for (var i = 0; i < entries.length; ++i) {
        var f = entries[i].key;
        var o = resolvedEntities[i];
        map2[f] = o;
      }

      return map2;
    });
  }

  static FutureOr<E?> resolveEntityFromMap<E extends Object>({
    Object? entityMap,
    Map<String, dynamic>? parentMap,
    String? entityField,
    E? Function(Map<String, dynamic> map)? fromMap,
    E? Function()? empty,
    Type? entityType,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) {
    entityCache ??= JsonEntityCacheSimple();

    if (entityMap == null) {
      if (parentMap == null || entityField == null) {
        throw ArgumentError(
          'If `entityValue` is null, `parentMap` and `entityField` should be provided',
        );
      }

      entityMap = parentMap[entityField];
    }

    FutureOr<E?> entity;

    if (entityMap is Map<String, dynamic>) {
      if (fromMap != null) {
        entity = fromMap(entityMap);
      }

      if (entity == null) {
        var entityRepository = _resolveEntityRepository<E>(
          entityField,
          entityType,
          entityRepositoryProvider,
          entityHandlerProvider,
        );
        entity = entityRepository?.fromMap(
          entityMap,
          entityProvider: entityProvider,
          entityCache: entityCache,
          resolutionRules: resolutionRules,
        );
      }

      if (entity == null) {
        entityHandlerProvider ??= EntityHandlerProvider.globalProvider;
        var entityHandler = entityHandlerProvider.getEntityHandler<E>(
          type: entityType,
        );
        entity = entityHandler?.createFromMap(
          entityMap,
          entityProvider: entityProvider,
          entityCache: entityCache,
          resolutionRules: resolutionRules,
        );
      }
    } else if (entityMap is num || entityMap is String) {
      var entityRepository = _resolveEntityRepository<E>(
        entityField,
        entityType,
        entityRepositoryProvider,
        entityHandlerProvider,
      );
      entity = entityRepository?.selectByID(
        entityMap,
        resolutionRules: resolutionRules,
      );
    }

    if (entity == null && empty != null) {
      return empty();
    } else {
      return entity;
    }
  }

  static EntityRepository<E>? _resolveEntityRepository<E extends Object>(
    String? entityField,
    Type? entityType,
    EntityRepositoryProvider? entityRepositoryProvider,
    EntityHandlerProvider? entityHandlerProvider,
  ) {
    if (entityRepositoryProvider == null && entityHandlerProvider != null) {
      var entityRepository = entityHandlerProvider.getEntityRepository<E>(
        type: entityType,
        name: entityField,
      );
      if (entityRepository != null) {
        return entityRepository;
      }
    }

    entityRepositoryProvider ??= EntityRepositoryProvider.globalProvider;

    var entityRepository = entityRepositoryProvider.getEntityRepository<E>(
      type: entityType,
      name: entityField,
    );
    return entityRepository;
  }

  final EntityRepositoryProvider provider;

  final EntityHandler<O> entityHandler;
  final Type type;

  late final InstanceTracker<O, Map<String, Object?>> _entitiesTracker;

  EntityRepository(
    EntityRepositoryProvider? provider,
    String name,
    this.entityHandler, {
    Type? type,
  }) : provider = provider ?? EntityRepositoryProvider.globalProvider,
       type = type ?? O,
       super(name) {
    if (!EntityHandler.isValidEntityType(this.type)) {
      throw StateError('Invalid EntityRepository type: $type ?? $O');
    }

    _entitiesTracker = InstanceTracker<O, Map<String, Object?>>(
      name,
      _getTrackingEntityFields,
    );

    this.provider.registerEntityRepository(this);

    entityHandler.notifyKnownEntityRepositoryProvider(this.provider);
  }

  Map<String, Object?> _getTrackingEntityFields(O o) {
    var fields = getEntityFields(o);

    var fieldsCp = fields.map(
      (key, value) => MapEntry(key, _trackingValueCopy(value)),
    );
    return fieldsCp;
  }

  /// The common values (`null`, [num], [String], [bool]) inline, the others
  /// by [_trackingValueCopyOther].
  @pragma('vm:prefer-inline')
  Object? _trackingValueCopy(Object? o) {
    if (o == null || o is num || o is String || o is bool) return o;
    return _trackingValueCopyOther(o);
  }

  @pragma('vm:never-inline')
  Object? _trackingValueCopyOther(Object o) {
    if (o is DynamicNumber || o is DateTime || o is Time || o is Enum) {
      return o;
    }

    if (o is EntityReferenceBase) {
      return o.copy();
    }

    // `EntityHandler.equalsValues` compares an entity with an ID by that ID
    // alone, so the ID is all the snapshot needs — not a (reflective) deep
    // copy of the entity and everything it references.
    var id = _trackingEntityID(o);
    if (id != null) return id;

    if (o is List && o.isNotEmpty) {
      var ids = List<Object?>.filled(o.length, null);
      for (var i = 0; i < o.length; ++i) {
        var e = o[i];
        var eId = e != null ? _trackingEntityID(e) : null;
        if (eId == null) {
          ids = const [];
          break;
        }
        ids[i] = eId;
      }
      if (ids.isNotEmpty) return ids;
    }

    var v2 = deepCopy(o);
    return v2;
  }

  /// The ID of [o] if it's an entity with an ID, otherwise `null`.
  Object? _trackingEntityID(Object o) {
    if (TypeParser.isCollectionValue(o) || TypeParser.isPrimitiveValue(o)) {
      return null;
    }

    var handler = entityHandler.getEntityHandler(obj: o);
    return handler?.getID(o);
  }

  @override
  bool close() {
    // ignore: discarded_futures
    var closed = super.close() as bool;
    // No longer found by a repository lookup:
    if (closed) EntityRepositoryProvider.notifyRegistryChanged();
    return closed;
  }

  bool isOfEntityType(Object? o) {
    if (o == null) return false;
    return o is O || o.runtimeType == type;
  }

  /// The [entries] (JSON) of a restore of stored values (e.g. a dump), by
  /// [EntityRepositoryProvider.populateFromSource], with the values stored
  /// encrypted (`EntityField.encrypted()`) decrypted: storing them encrypts
  /// them again, as any value. A store never keeps an already encrypted
  /// value as is (a client can't submit another row's encrypted value as its
  /// own secret): only a restore decrypts them.
  ///
  /// Default: [entries] as they are (overridden by `DBEntityRepository`).
  Iterable<Map<String, dynamic>> decryptRestoredEntries(
    Iterable<Map<String, dynamic>> entries,
  ) => entries;

  FutureOr<List<O>> storeAllFromJson(
    Iterable<Map<String, dynamic>> entitiesJson, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  }) => executeInitialized(
    () => _storeAllFromJsonImpl(entitiesJson, transaction, resolutionRules),
    parent: provider,
  );

  /// Up to this many JSON entries, [storeAllFromJson] creates and stores
  /// them all at once; above it, in blocks of [_storeAllFromJsonBlockSize]
  /// (logging the progress of a long population).
  static const int _storeAllFromJsonSingleBlockMaxLength = 100;

  /// The block size of a [storeAllFromJson] above
  /// [_storeAllFromJsonSingleBlockMaxLength] entries: bounds the entities
  /// created (and held) before each `storeAll`.
  static const int _storeAllFromJsonBlockSize = 50;

  FutureOr<List<O>> _storeAllFromJsonImpl(
    Iterable<Map<String, dynamic>> entitiesJson,
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  ) => Transaction.executeBlock((transaction) {
    if (entitiesJson.length <= _storeAllFromJsonSingleBlockMaxLength) {
      return _createAndStoreAll(entitiesJson, transaction, resolutionRules);
    }

    var entitiesJsonBlocks = entitiesJson
        .splitBeforeIndexed((i, e) => i % _storeAllFromJsonBlockSize == 0)
        .toList();

    final entitiesJsonLength = entitiesJson.length;
    int processCount = 0;

    final initTime = DateTime.now();

    return entitiesJsonBlocks
        .forEachAsync((entitiesBlock) {
          var count = processCount;
          var progress = (processCount / entitiesJsonLength) * 100;
          processCount += entitiesBlock.length;

          final elapsedTime = DateTime.now().difference(initTime);

          final estimatedTime = Duration(
            milliseconds: count == 0
                ? 0
                : ((elapsedTime.inMilliseconds / count) * entitiesJsonLength)
                      .toInt(),
          );

          _log.info(
            'Populating `$name`...  $count / $entitiesJsonLength (${progress.toStringAsFixed(2)}%) -- ${elapsedTime.toHumanReadable()} / ${estimatedTime.toHumanReadable()}',
          );

          return _createAndStoreAll(
            entitiesBlock,
            transaction,
            resolutionRules,
          );
        })
        .resolveMapped((results) {
          return results.expand((l) => l).toList();
        });
  }, transaction: transaction);

  /// Creates the entities of [entitiesJson] (see [createFromMap]) and then
  /// stores them all in [transaction], returning them. Used by
  /// [_storeAllFromJsonImpl] for all the entries at once, or for each block.
  FutureOr<List<O>> _createAndStoreAll(
    Iterable<Map<String, dynamic>> entitiesJson,
    Transaction transaction,
    EntityResolutionRules? resolutionRules,
  ) {
    var osAsync = entitiesJson
        .map(
          (e) => createFromMap(
            e,
            entityCache: transaction,
            entityProvider: provider,
            resolutionRules: resolutionRules,
          ),
        )
        .resolveAll();

    return osAsync.resolveMapped((os) {
      return storeAll(os, transaction: transaction).resolveWithValue(os);
    });
  }

  FutureOr<O> storeFromJson(
    Map<String, dynamic> json, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  }) => executeInitialized(
    () => _storeFromJsonImpl(json, transaction, resolutionRules),
    parent: provider,
  );

  FutureOr<O> _storeFromJsonImpl(
    Map<String, dynamic> json,
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  ) => Transaction.executeBlock((transaction) {
    var oAsync = createFromMap(
      json,
      entityCache: transaction,
      resolutionRules: resolutionRules,
    );

    return oAsync.resolveMapped((o) {
      return store(o, transaction: transaction).resolveWithValue(o);
    });
  }, transaction: transaction);

  FutureOr<O> createFromMap(
    Map<String, dynamic> fields, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) {
    try {
      var ret = entityHandler.createFromMap(
        fields,
        entityProvider: entityProvider,
        entityCache: entityCache,
        resolutionRules: resolutionRules,
      );

      return ret.then(
        (o) => o,
        onError: (e, s) {
          _logCreateFromMapError(fields, e, s);
          throw e;
        },
      );
    } catch (e, s) {
      _logCreateFromMapError(fields, e, s);
      rethrow;
    }
  }

  /// Logs an error of [createFromMap] (sync or async) with the [fields].
  void _logCreateFromMapError(
    Map<String, dynamic> fields,
    Object error,
    StackTrace stackTrace,
  ) => _log.severe(
    "Error creating `${entityHandler.type}` from fields Map: $fields",
    error,
    stackTrace,
  );

  @override
  Object? getEntityID(O o) => entityHandler.getID(o);

  Object? getEntityMapID(Map<String, dynamic>? o) =>
      entityHandler.getIDFromMap(o);

  Map<String, Object?> getEntityFields(O o) => entityHandler.getFields(o);

  FutureOr<O> fromMap(
    Map<String, dynamic> fields, {
    EntityProvider? entityProvider,
    EntityCache? entityCache,
    EntityResolutionRules? resolutionRules,
  }) => entityHandler.createFromMap(
    fields,
    entityProvider: entityProvider,
    entityCache: entityCache,
    resolutionRules: resolutionRules,
  );

  bool isTrackingEntity(O o) => _entitiesTracker.isTrackedInstance(o);

  O trackEntity(O o, {bool stored = false}) {
    var entity = _entitiesTracker.trackInstance(o);

    if (stored) {
      notifyStoredEntities([entity]);
    }

    return entity;
  }

  void untrackEntity(O? o, {bool deleted = false}) {
    _entitiesTracker.untrackInstance(o);

    if (deleted && o != null) {
      notifyDeletedEntities([o]);
    }
  }

  O? trackEntityNullable(O? o) {
    if (o == null) return null;
    return trackEntity(o);
  }

  List<O> trackEntities(Iterable<O> os, {bool stored = false}) {
    var entities = _entitiesTracker.trackInstances(os);

    if (stored) {
      notifyStoredEntities(entities);
    }

    return entities;
  }

  List<O?> trackEntitiesNullable(Iterable<O?> os, {bool stored = false}) {
    var entities = _entitiesTracker.trackInstancesNullable(os);

    if (stored) {
      notifyStoredEntities(entities.nonNulls);
    }

    return entities;
  }

  void untrackEntities(Iterable<O?> os, {bool deleted = false}) {
    _entitiesTracker.untrackInstances(os);

    if (deleted) {
      notifyDeletedEntities(os.nonNulls);
    }
  }

  final EventStream<O> onStore = EventStream<O>();

  void notifyStoredEntities(Iterable<O> entities) {
    if (onStore.isUsed) {
      for (var e in entities) {
        onStore.add(e);
      }
    }
  }

  final EventStream<O> onDelete = EventStream<O>();

  void notifyDeletedEntities(Iterable<O> entities) {
    if (onDelete.isUsed) {
      for (var e in entities) {
        onDelete.add(e);
      }
    }
  }

  List<String>? getEntityChangedFields(O o) {
    var prevFields = _entitiesTracker.getTrackedInstanceInfo(o);
    if (prevFields == null) {
      return null;
    }

    var fields = getEntityFields(o);

    var changed = fields.entries.where((e) => _isFieldChanged(e, prevFields));

    var changedFields = changed.map((e) => e.key).toList();
    return changedFields;
  }

  bool entityHasChangedFields(O o) {
    var prevFields = _entitiesTracker.getTrackedInstanceInfo(o);
    if (prevFields == null) {
      return false;
    }

    var fields = getEntityFields(o);

    return fields.entries.any((e) => _isFieldChanged(e, prevFields));
  }

  /// Returns `true` if the [field] value differs from its tracked value in
  /// [prevFields] (see [EntityHandler.equalsFieldValues]). The per-field
  /// predicate of [getEntityChangedFields] and [entityHasChangedFields].
  bool _isFieldChanged(
    MapEntry<String, Object?> field,
    Map<String, Object?> prevFields,
  ) {
    var key = field.key;
    var prevVal = prevFields[key];
    return !entityHandler.equalsFieldValues(key, field.value, prevVal);
  }

  @override
  FutureOr<O?> selectByID(
    dynamic id, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  }) {
    if (id == null) return null;

    checkNotClosed();

    var cachedEntity = transaction?.getCachedEntityByID(id, type: type);
    if (cachedEntity != null) {
      return cachedEntity;
    }

    return select(
          ConditionID(id),
          transaction: transaction,
          resolutionRules: resolutionRules,
        )
        .resolveMapped((sel) {
          return sel.isNotEmpty ? sel.first : null;
        })
        .resolveMapped(trackEntityNullable);
  }

  @override
  FutureOr<List<O?>> selectByIDs(
    List<dynamic> ids, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  }) {
    if (ids.isEmpty) return <O?>[];

    checkNotClosed();

    var idsUnique = ids.length == 1 ? ids : ids.toSet().toList();

    if (idsUnique.length == 1) {
      var id = idsUnique.first;

      var cachedEntity = transaction?.getCachedEntityByID(id, type: type);
      if (cachedEntity != null) {
        return <O>[cachedEntity];
      }

      var ret = selectByID(
        id,
        transaction: transaction,
        resolutionRules: resolutionRules,
      );
      return ret.resolveMapped((o) => _idsToUniqueEntityList(ids, o));
    }

    var cachedEntities = transaction?.getCachedEntitiesByIDs<O>(
      idsUnique,
      type: type,
      removeCachedIDs: true,
    );

    if (idsUnique.isEmpty) {
      var entities = _idsToEntitiesList(ids, null, cachedEntities);
      trackEntitiesNullable(entities);
      return entities;
    }

    var ret = select(
      ConditionIdIN(idsUnique),
      transaction: transaction,
      resolutionRules: resolutionRules,
    );

    return ret
        .resolveMapped(
          (results) => _idsToEntitiesList(
            ids,
            entityHandler.toEntitiesByIdMap(results),
            cachedEntities,
          ),
        )
        .resolveMapped(trackEntitiesNullable);
  }

  List<O?> _idsToEntitiesList(
    List<Object?> ids,
    Map<dynamic, O>? entitiesByID, [
    Map<dynamic, Object>? cachedEntities,
  ]) =>
      ids.map((id) => entitiesByID?[id] ?? cachedEntities?[id] as O?).toList();

  List<O?> _idsToUniqueEntityList(List<Object?> ids, O? o) {
    if (o == null) return List<O?>.filled(ids.length, null);
    var oID = getEntityID(o);
    if (ids.length == 1) return <O?>[o];
    return ids.map((id) => id == oID ? o : null).toList();
  }

  FutureOr<dynamic> ensureStored(
    O o, {
    Transaction? transaction,
    TransactionOperation? operation,
  });

  FutureOr<bool> ensureReferencesStored(
    O o, {
    Transaction? transaction,
    TransactionOperation? operation,
  });

  @override
  final ConditionParseCache<O> _parseCache = ConditionParseCache.get<O>();

  @override
  FutureOr<int> countByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    checkNotClosed();

    var condition = _parseCache.parseQuery(query);

    return count(
      matcher: condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
    );
  }

  /// {@macro bones_api.select_pagination}
  @override
  FutureOr<O?> selectFirstByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  }) => selectByQuery(
    query,
    parameters: parameters,
    positionalParameters: positionalParameters,
    namedParameters: namedParameters,
    transaction: transaction,
    limit: 1,
    // The page size of a "first" select is 1, so `page: n` is the Nth entity:
    offset: resolveSelectOffset(page: page, offset: offset, limit: 1),
    orderByID: orderByID,
    orderDirection: orderDirection,
    orderBy: orderBy,
    resolutionRules: resolutionRules,
  ).resolveMapped((result) => result.firstOrNull);

  /// {@macro bones_api.select_pagination}
  @override
  FutureOr<Iterable<O>> selectByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  }) {
    checkNotClosed();

    var condition = _parseCache.parseQuery(query);

    return select(
      condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
      resolutionRules: resolutionRules,
    );
  }

  /// {@macro bones_api.select_pagination}
  @override
  FutureOr<Iterable<I>> selectIDsByQuery<I extends Object>(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    checkNotClosed();

    var condition = _parseCache.parseQuery(query);

    return selectIDsBy(
      condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );
  }

  /// {@macro bones_api.paginate}
  ///
  /// - [resolutionRules]: applied to every loaded page.
  @override
  EntityPagination<O> paginateByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    required int limit,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
    EntityPaginationListener<O>? onEvent,
  }) => EntityPagination<O>(
    limit: limit,
    onEvent: onEvent,
    query: query,
    pageLoader: (page, limit) => selectByQuery(
      query,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      page: page,
      orderByID: orderByID ?? true,
      orderDirection: orderDirection,
      orderBy: orderBy,
      resolutionRules: resolutionRules,
    ).resolveMapped((os) => os.toList()),
  );

  /// {@macro bones_api.paginate}
  ///
  /// - [resolutionRules]: applied to every loaded page.
  @override
  EntityPagination<O> paginate(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    required int limit,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
    EntityPaginationListener<O>? onEvent,
  }) => EntityPagination<O>(
    limit: limit,
    onEvent: onEvent,
    query: '$matcher',
    pageLoader: (page, limit) => select(
      matcher,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
      limit: limit,
      page: page,
      orderByID: orderByID ?? true,
      orderDirection: orderDirection,
      orderBy: orderBy,
      resolutionRules: resolutionRules,
    ).resolveMapped((os) => os.toList()),
  );

  /// {@macro bones_api.paginate}
  ///
  /// - [resolutionRules]: applied to every loaded page.
  @override
  EntityPagination<O> paginateAll({
    required int limit,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
    EntityPaginationListener<O>? onEvent,
  }) => EntityPagination<O>(
    limit: limit,
    onEvent: onEvent,
    query: 'ALL',
    pageLoader: (page, limit) => selectAll(
      transaction: transaction,
      limit: limit,
      page: page,
      orderByID: orderByID ?? true,
      orderDirection: orderDirection,
      orderBy: orderBy,
      resolutionRules: resolutionRules,
    ).resolveMapped((os) => os.toList()),
  );

  @override
  FutureOr<O?> deleteEntity(O o, {Transaction? transaction}) =>
      deleteByID(getEntityID(o), transaction: transaction);

  @override
  FutureOr<O?> tryDeleteEntity(O o, {Transaction? transaction}) =>
      tryCall<O>(() => deleteEntity(o, transaction: transaction));

  @override
  FutureOr<O?> deleteByID(dynamic id, {Transaction? transaction}) {
    if (id == null) return null;
    return delete(
      ConditionID(id),
      transaction: transaction,
    ).resolveMapped((del) => del.firstOrNull);
  }

  @override
  FutureOr<O?> tryDeleteByID(dynamic id, {Transaction? transaction}) =>
      tryCall<O>(() => deleteByID(id, transaction: transaction));

  @override
  FutureOr<Iterable<O>> deleteByQuery(
    String query, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    checkNotClosed();

    var condition = _parseCache.parseQuery(query);

    return delete(
      condition,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      transaction: transaction,
    );
  }

  @override
  FutureOr<Iterable> deleteEntityCascade(O o, {Transaction? transaction}) {
    checkNotClosed();

    return Transaction.executeBlock(
      (transaction) => EntityStorage.deleteCascadeGeneric(
        o,
        transaction: transaction,
        entityHandler: entityHandler,
        entityRepository: this,
        repositoryProvider: provider,
      ),
      transaction: transaction,
    );
  }

  Map<String, dynamic> information({bool extended = false});

  @override
  String toString() {
    var info = information();
    return '$runtimeTypeNameUnsafe[$type:$name]@${provider.runtimeTypeNameUnsafe}$info';
  }
}

/// A [Transaction] abortion error.
class TransactionAbortedError extends Error {
  String? reason;
  Object? payload;

  Object? error;
  StackTrace? errorStackTrace;

  TransactionAbortedError({
    this.reason,
    this.payload,
    this.error,
    this.errorStackTrace,
  });

  TransactionAbortedError withErrorStackTrace(StackTrace? errorStackTrace) {
    if (errorStackTrace == null ||
        identical(this.errorStackTrace, errorStackTrace)) {
      return this;
    }

    return TransactionAbortedError(
      reason: reason,
      payload: payload,
      error: error,
      errorStackTrace: errorStackTrace,
    );
  }

  @override
  String toString() {
    var l = [
      if (reason != null) 'reason: $reason',
      if (error != null) 'error: $error',
    ];

    return 'TransactionAbortedError> ${l.join(' ; ')}';
  }
}

typedef ErrorFilter = bool Function(Object, StackTrace);

typedef TransactionErrorResolver = Object? Function(
  Object error,
  StackTrace stackTrace,
  Object? operation,
  Object? previousError,
);

typedef TransactionExecution<R, C> = FutureOr<R> Function(C context);

/// Base interface for DB [Exception]s.
abstract class DBException implements Exception {
  /// DB [Exception] message.
  String get message;

  /// DB [Exception] operation.
  Object? get operation;
}

extension DBExceptionExtension on DBException {
  /// [message] and [operation].
  String get messageAndOperation {
    var m = message;
    var op = operation;
    return op == null ? m : '$m->$op';
  }
}

/// An [EntityRepository] transaction.
class Transaction extends JsonEntityCacheSimple implements EntityProvider {
  static final ZoneField<Transaction> _executingTransaction =
      ZoneField<Transaction>(_errorZone);

  /// The current executing transaction.
  /// See [execute] and [executeBlock].
  static Transaction? get executingTransaction => _executingTransaction.get();

  /// Runs [body] outside the [executingTransaction]: its repository
  /// operations run in their own transactions (committed on their own), and
  /// a [Transaction.execute] in it is a new transaction.
  ///
  /// Code in a zone forked inside a transaction's block (a `runZoned`,
  /// `runZonedGuarded`, another error zone) is inside the transaction, and
  /// joins it. Use this for work that must not: e.g. a fire-and-forget write
  /// (an audit log) that must commit even if the transaction aborts, or that
  /// may run after the transaction has committed (an operation added to a
  /// committing transaction makes its commit fail).
  ///
  /// ```dart
  /// await Transaction().execute(() async {
  ///   await orderRepository.store(order);
  ///   // Not waited for, and committed apart:
  ///   Transaction.runDetached(() => auditRepository.store(auditLog));
  /// });
  /// ```
  static R runDetached<R>(R Function() body) =>
      _executingTransaction.runDetached(body);

  static final WeakList<Transaction> _openInstances = WeakList<Transaction>();

  /// Returns the `Transaction` that are open.
  static List<Transaction> get openInstances => _openInstances.toList();

  /// The operations, in the order they were added (an operation's `id` is
  /// its position). See [_operationsSetCache].
  final List<TransactionOperation> _operations = <TransactionOperation>[];

  /// Cache of the [_operations] as an identity set, for O(1) membership
  /// checks: `_operations.contains` on every [addOperation] made a bulk
  /// store (`storeAll`, thousands of operations) O(n²).
  /// ([TransactionOperation] doesn't override `==`: identity is the same
  /// equality `List.contains` used.)
  ///
  /// `null` until the list grows past [_operationsSetThreshold] (see
  /// [_isOperationIn]): most transactions hold one or a few operations,
  /// where a scan is cheaper than allocating and filling a set (an eager
  /// set cost a `count` ~4% in the benchmark). Kept in sync by
  /// [addOperation] (through [_trackOperationIn]) and reset by [dispose].
  Set<TransactionOperation>? _operationsSetCache;

  List<TransactionOperation> get operations =>
      UnmodifiableListView(_operations);

  /// `true` if [op] and every operation added before it only read.
  bool isReadOnlyUntil(TransactionOperation op) {
    if (!op.type.isRead) return false;

    for (var o in _operations) {
      if (identical(o, op)) return true;
      if (!o.type.isRead) return false;
    }

    return false;
  }

  /// Returns the 1st [operations].
  TransactionOperation? get mainOperation => _operations.firstOrNull;

  /// Returns `canPropagate` of the [mainOperation].
  /// See [TransactionOperation.canPropagate].
  bool get canPropagate => mainOperation?.canPropagate ?? false;

  /// Returns the executor of this transaction.
  Object? get executor => mainOperation?.executor;

  /// The executed operations, in execution order.
  /// See [_executedOperationsSetCache].
  final List<TransactionOperation> _executedOperations =
      <TransactionOperation>[];

  /// Cache of the [_executedOperations] as an identity set, for O(1)
  /// membership checks: `_executedOperations.contains` on every executed
  /// operation made a bulk store O(n²).
  ///
  /// Created lazily as [_operationsSetCache] (see [_isOperationIn]); kept
  /// in sync by [_markOperationExecuted] (through [_trackOperationIn]) and
  /// reset by [dispose].
  Set<TransactionOperation>? _executedOperationsSetCache;

  /// The list size above which [_isOperationIn] uses an identity set
  /// instead of scanning the list. Up to it a scan is at most a few
  /// pointer comparisons; past it, the set keeps a bulk store linear.
  static const int _operationsSetThreshold = 16;

  /// `true` if [op] is in [operations] (by identity). Uses [set] when it's
  /// been created (the list grew past [_operationsSetThreshold]), otherwise
  /// scans the list. Used with [_operations]/[_operationsSetCache] and
  /// [_executedOperations]/[_executedOperationsSetCache].
  static bool _isOperationIn(
    TransactionOperation op,
    List<TransactionOperation> operations,
    Set<TransactionOperation>? set,
  ) {
    if (set != null) return set.contains(op);
    for (var o in operations) {
      if (identical(o, op)) return true;
    }
    return false;
  }

  /// Keeps an identity-set cache in sync after [op] was added to
  /// [operations]: adds it to [set] when the set exists, or creates the
  /// set (with the whole list) once the list grows past
  /// [_operationsSetThreshold]. Returns the set to store back in the cache
  /// field (`null` while the list is small).
  static Set<TransactionOperation>? _trackOperationIn(
    TransactionOperation op,
    List<TransactionOperation> operations,
    Set<TransactionOperation>? set,
  ) {
    if (set != null) return set..add(op);
    if (operations.length <= _operationsSetThreshold) return null;
    return Set<TransactionOperation>.identity()..addAll(operations);
  }

  /// `true` if [op] was added to this transaction ([operations]).
  bool _hasOperation(TransactionOperation op) =>
      _isOperationIn(op, _operations, _operationsSetCache);

  /// `true` if [op] was executed ([executedOperations]).
  bool _hasExecutedOperation(TransactionOperation op) =>
      _isOperationIn(op, _executedOperations, _executedOperationsSetCache);

  /// Returns the list of [operations] that were fully executed.
  List<TransactionOperation> get executedOperations =>
      UnmodifiableListView(_executedOperations);

  /// Returns true if this transaction will automatically commit once
  /// all operations have been executed.
  final bool autoCommit;

  late final Completer _transactionCompleter;

  Future get transactionFuture => _transactionCompleter.future;

  late final Completer _resultCompleter;

  Future get resultFuture => _resultCompleter.future;

  late final Completer<bool> _openCompleter;

  @override
  bool get allowEntityFetch => true;

  bool _external;

  final Transaction? parentTransaction;

  Transaction({bool autoCommit = false}) : this._(autoCommit, true);

  Transaction._(
    this.autoCommit, [
    this._external = false,
    this.parentTransaction,
  ]) : super() {
    _transactionCompleter = _errorZone.createCompleter();
    _resultCompleter = _errorZone.createCompleter();
    _openCompleter = _errorZone.createCompleter<bool>();
  }

  Transaction.autoCommit() : this._(true, true);

  factory Transaction.executingOrNew({required bool autoCommit}) {
    return executingTransaction ?? Transaction._(autoCommit, true);
  }

  Iterable<T> operationsWithEntity<T extends TransactionOperationWithEntity>(
    Object entity,
  ) => _operations.whereType<T>().where((op) => identical(op.entity, entity));

  T? firstOperationWithEntity<T extends TransactionOperationWithEntity>(
    Object entity,
  ) => _operations.whereType<T>().firstWhereOrNull(
    (op) => identical(op.entity, entity),
  );

  /// Executes [block] inside a [Transaction] and [commit]s it.
  /// - If the parameter [transaction] is provided it will be used as the [Transaction] instance.
  /// - If [allowExecutingTransaction] is `true` (default) and [transaction] is not provided
  ///   [executingTransaction] will be used.
  /// - If [transaction] is null and [allowExecutingTransaction] is false, or
  ///   no [executingTransaction] can be found, a new [Transaction] instance
  ///   will be created.
  /// - See [execute].
  static FutureOr<R> executeBlock<R>(
    FutureOr<R> Function(Transaction transaction) block, {
    Transaction? transaction,
    bool allowExecutingTransaction = true,
  }) {
    if (transaction == null && allowExecutingTransaction) {
      transaction = executingTransaction;
    }

    if (transaction != null) {
      return block(transaction);
    }

    transaction = Transaction();

    return transaction._executeImpl(() => block(transaction!)).resolveMapped((
      r,
    ) {
      if (r == null) {
        try {
          return r as R;
        } catch (e, s) {
          var abortError =
              transaction!.abortError ?? transaction._resolveAbortError(e, s);
          var abortStackTrace = abortError.errorStackTrace;
          if (abortStackTrace != null) {
            Error.throwWithStackTrace(abortError, abortStackTrace);
          } else {
            throw abortError;
          }
        }
      }

      return r;
    });
  }

  static Zone? _errorZoneInstance;

  static Zone get _errorZone {
    return _errorZoneInstance ??= createErrorZone(
      uncaughtErrorTitle: '',
      onUncaughtError: _onErrorZoneUncaughtError,
    );
  }

  static final Expando<Transaction> _errorsTransactions =
      Expando<Transaction>();

  static void _onErrorZoneUncaughtError(Object error, StackTrace stackTrace) {
    if (error is TransactionAbortedError ||
        isFilteredError(error, stackTrace)) {
      return;
    }

    var transaction = _errorsTransactions[error];

    var message = transaction != null ? '$transaction' : null;

    printZoneError(
      error,
      stackTrace,
      title: '[Transaction ERROR]',
      message: message,
    );
  }

  static final Set<ErrorFilter> _errorFilters = <ErrorFilter>{};

  static void registerErrorFilter(ErrorFilter errorFilter) {
    _errorFilters.add(errorFilter);
  }

  static bool isFilteredError(Object error, StackTrace stackTrace) {
    if (_errorFilters.isEmpty) return false;

    for (var f in _errorFilters) {
      if (f(error, stackTrace)) {
        return true;
      }
    }

    return false;
  }

  bool get isExecuting => identical(Transaction.executingTransaction, this);

  bool _committed = false;

  bool get isCommitted => _committed;

  bool get isCommitting => _commitCalled && (!_committed && !_aborted);

  /// Returns the [operations] length.
  int get length => _operations.length;

  /// Returns `true` if this transaction doesn't have [operations].
  bool get isEmpty => _operations.isEmpty;

  /// Alias to ![isEmpty].
  bool get isNotEmpty => _operations.isNotEmpty;

  int get notExecutedOperationsSize =>
      _operations.length - _executedOperations.length;

  /// Returns `true` if [op] is being executed.
  bool isLastExecutingOperation(TransactionOperation op) {
    if (isEmpty) return false;

    var notExecuted = notExecutedOperationsSize;
    if (notExecuted > 1) {
      return false;
    }

    if (!_hasOperation(op)) {
      throw StateError("Operation not in transaction: $op");
    }

    if (notExecuted == 1) {
      return !_hasExecutedOperation(op);
    } else {
      return _executedOperations.last == op;
    }
  }

  bool _opening = false;

  /// Returns `true` if this transaction is in the middle of the `open` process.
  bool get isOpening => _opening;

  FutureOr<void> Function()? _transactionCloser;

  /// Opens this transaction. This is called by the [DBAdapter] implementation.
  FutureOr<Object?> open(
    FutureOr<Object> Function() opener,
    FutureOr<void> Function()? closer,
  ) {
    if (_opening) {
      throw StateError("Transaction already opening:\n$this");
    } else if (_open) {
      throw StateError("Transaction already open:\n$this");
    }

    _initTime ??= DateTime.now();

    _addToAPIRequest();

    _opening = true;
    _transactionCloser = closer;

    return asyncTry(
      opener,
      then: (c) {
        _openImpl(c!);
        return c;
      },
      onError: (e, s) {
        _logTransaction.severe("Error opening transaction:\n$this", e, s);
      },
    );
  }

  DateTime? _initTime;

  /// The time of transaction initialization.
  DateTime? get initTime => _initTime;

  DateTime? _endTime;

  /// The time of transaction completion.
  DateTime? get endTime => _endTime;

  /// The duration of the transaction execution.
  Duration? get duration {
    var init = _initTime;
    var end = _endTime;
    return init != null && end != null ? end.difference(init) : null;
  }

  bool _open = false;

  /// Returns `true` if this transaction was open.
  bool get isOpen => _open;

  Object? _context;

  Object? get context => _context;

  void _openImpl(Object context) {
    _context = context;
    _open = true;
    _opening = false;

    _openCompleter.complete(true);
    _openInstances.add(this);
  }

  FutureOr<R> onOpen<R>(FutureOr<R> Function() f) {
    if (_open) {
      return f();
    } else {
      return _openCompleter.future.then((_) {
        return f();
      });
    }
  }

  FutureOr? _transactionResult;

  Zone? _transactionResultZone;

  /// The result of this transaction in the [DBAdapter] (its `COMMIT`, or its
  /// rollback when aborted), set by the adapter when it opens this
  /// transaction.
  ///
  /// A `Future` is always listened to inside the `Zone` where it was set,
  /// since Dart never delivers the error of a `Future` across error zones:
  /// a transaction can be opened (by its operations) outside [execute], in
  /// the caller's error zone, and committed inside [execute], in the
  /// transaction's error `Zone`.
  FutureOr? get transactionResult => _transactionResult;

  set transactionResult(FutureOr? value) {
    _transactionResult = value;
    _transactionResultZone = value is Future ? Zone.current : null;
  }

  /// The [transactionResult] [future], receivable in the current `Zone`: if
  /// it was set in another error zone, it's listened to inside that zone and
  /// forwarded to a `Future` of the current `Zone` (its value or error).
  Future<Object?> _transactionResultFuture(Future future) {
    final resultZone = _transactionResultZone;
    final currentZone = Zone.current;

    if (resultZone == null || currentZone.inSameErrorZone(resultZone)) {
      return future;
    }

    final completer = currentZone.createCompleter<Object?>();
    // Listened to inside `resultZone` (the same error zone as `future`), to
    // also receive its error:
    resultZone.run(
      () => future.then(completer.complete, onError: completer.completeError),
    );
    return completer.future;
  }

  Object? _result;

  /// Returns the final result of this transaction.
  Object? get result => _result;

  void addOperation(TransactionOperation op) {
    if (_hasOperation(op)) {
      throw StateError("Operation already in transaction: $op");
    }

    if (_committed) {
      throw StateError("Transaction already committed:\n$this");
    }

    if (_aborted) {
      throw StateError("Transaction already aborted:\n$this");
    }

    if (_commitCalled) {
      throw StateError("Transaction is committing:\n$this");
    }

    _initTime ??= DateTime.now();

    if (_operations.isEmpty) {
      _addToAPIRequest();
    }

    _operations.add(op);
    _operationsSetCache = _trackOperationIn(
      op,
      _operations,
      _operationsSetCache,
    );
    op.id = _operations.length;
  }

  FutureOr<R> finishOperation<R>(
    TransactionOperation op,
    R result, {
    bool allowAutoCommit = true,
  }) {
    var autoCommitRet = _markOperationExecuted(op, result, allowAutoCommit);

    if (autoCommitRet is Future) {
      return autoCommitRet.then((_) => _finishOperationReturn(op, result));
    } else {
      return _finishOperationReturn(op, result);
    }
  }

  FutureOr<R> _finishOperationReturn<R>(TransactionOperation op, R result) {
    if (op.transactionRoot && !op.externalTransaction && length > 1) {
      return resultFuture.then((_) => result);
    } else if (_commitCalled) {
      return resultFuture.then((_) => result);
    } else {
      return result;
    }
  }

  void finishOperationVoid<R>(
    TransactionOperation op,
    R result, {
    bool allowAutoCommit = true,
  }) {
    // ignore: discarded_futures
    _markOperationExecuted(op, result, allowAutoCommit);
  }

  Completer<TransactionOperation?>? _waitingExecutedOperation;

  Object? _lastResult;

  /// If returns something will be from [_doAutoCommit].
  FutureOr<Object?> _markOperationExecuted(
    TransactionOperation op,
    Object? result,
    bool allowAutoCommit,
  ) {
    if (_hasExecutedOperation(op)) {
      throw StateError("Operation already executed in transaction: $op");
    }

    if (_committed) {
      throw StateError("Transaction already committed:\n$this");
    }

    op._endTime = DateTime.now();

    _executedOperations.add(op);
    _executedOperationsSetCache = _trackOperationIn(
      op,
      _executedOperations,
      _executedOperationsSetCache,
    );

    if (!_aborted) {
      _lastResult = result;
    }

    var waitingExecutedOperation = _waitingExecutedOperation;
    if (waitingExecutedOperation != null &&
        !waitingExecutedOperation.isCompleted) {
      waitingExecutedOperation.complete(op);
      _waitingExecutedOperation = null;
    }

    if (allowAutoCommit) {
      return _doAutoCommit();
    }

    return null;
  }

  /// Waits for all [operation]s to execute.
  FutureOr<bool> waitAllExecuted() {
    if (_executedOperations.length == _operations.length) {
      return true;
    }
    return _waitAllExecutedImpl();
  }

  Future<bool> _waitAllExecutedImpl() async {
    while (_executedOperations.length < _operations.length) {
      var completer = _waitingExecutedOperation ??=
          Completer<TransactionOperation>();
      await completer.future;
    }
    return true;
  }

  /// Waits [operation] to be executed in this [Transaction].
  Future<bool> waitOperation(
    TransactionOperation? operation, {
    TransactionOperation? parentOperation,
    Duration timeout = const Duration(seconds: 40),
  }) async {
    if (operation == null) return false;

    if (!identical(operation.transaction, this)) {
      throw StateError(
        "Operation from different transaction: ${operation.transaction.id} != $id",
      );
    }

    if (!_hasOperation(operation)) {
      throw StateError(
        "Operation not in transaction:\n-- Operation> $operation\n-- $this",
      );
    }

    if (_hasExecutedOperation(operation)) {
      return true;
    }

    // Avoid recursive loop:
    if (parentOperation != null &&
        parentOperation.isParentOperation(operation)) {
      return false;
    }

    var initTime = DateTime.now();

    while (_executedOperations.length < _operations.length) {
      var elapsedTime = DateTime.now().difference(initTime);
      var remainingTime = timeout - elapsedTime;

      if (remainingTime.inMilliseconds <= 0) {
        return false;
      }

      var completer = _waitingExecutedOperation ??=
          Completer<TransactionOperation?>();

      var executedOp = await completer.future.timeout(
        remainingTime,
        onTimeout: () => null,
      );

      if (executedOp == operation) {
        return true;
      }

      if (_hasExecutedOperation(operation)) {
        return true;
      }
    }

    return _hasExecutedOperation(operation);
  }

  FutureOr<Object?> _doAutoCommit() {
    if (autoCommit && _executedOperations.length == _operations.length) {
      return commit();
    }
    return null;
  }

  bool get isFinished => _committed || _aborted;

  bool _commitCalled = false;

  /// Commits this transaction, returning the final result.
  FutureOr<R?> commit<R>() {
    if (_aborted) {
      if (_commitCalled) {
        return null;
      }

      _commitCalled = true;

      return _abortImpl().resolveMapped((_) => null);
    }

    if (_commitCalled) {
      FutureOr<dynamic> retFuture;
      var transactionResult = this.transactionResult;
      if (transactionResult is Future) {
        retFuture = _transactionResultFuture(transactionResult);
      } else if (transactionResult != null) {
        retFuture = transactionResult;
      } else {
        retFuture = _transactionCompleter.future;
      }
      // A commit that failed meanwhile completes the `transactionFuture` with
      // its `TransactionAbortedError`: `null`, as `commit` of an aborted
      // transaction.
      return retFuture.resolveMapped(
        (r) => r is TransactionAbortedError ? null : r as R?,
      );
    }

    _commitCalled = true;

    return waitAllExecuted().resolveMapped((_) => _commitImpl<R>());
  }

  FutureOr<R?> _commitImpl<R>() {
    var result = _lastResult;
    _result = result;

    var closer = _transactionCloser;
    if (closer != null) {
      FutureOr<void> closerResult;
      try {
        closerResult = closer();
      } catch (e, s) {
        _commitFailed(e, s);
        rethrow;
      }

      if (closerResult is Future) {
        return closerResult.then(
          (_) => _commitCompleteGuarded<R>(result),
          onError: (Object e, StackTrace s) {
            _commitFailed(e, s);
            Error.throwWithStackTrace(e, s);
          },
        );
      }
    }

    return _commitCompleteGuarded<R>(result);
  }

  /// [_commitComplete], finishing this transaction with [_commitFailed] on any
  /// error (sync or async): the adapter's `COMMIT` (`transactionResult`), or a
  /// [StateError] of [_commitCompleteFinish].
  FutureOr<R?> _commitCompleteGuarded<R>(Object? result) {
    try {
      var ret = _commitComplete<R>(result);
      if (ret is Future<R?>) {
        return ret.then(
          (r) => r,
          onError: (Object e, StackTrace s) {
            _commitFailed(e, s);
            Error.throwWithStackTrace(e, s);
          },
        );
      }
      return ret;
    } catch (e, s) {
      _commitFailed(e, s);
      rethrow;
    }
  }

  /// Finishes this transaction after a failed commit (its closer or its
  /// [transactionResult] failed): it's aborted, with a [TransactionAbortedError]
  /// (`reason: 'Commit failed'`) wrapping the commit [error].
  ///
  /// The [transactionFuture] (if not completed yet) and the [resultFuture]
  /// complete as for [abort] (without `completeError`: they belong to the
  /// transaction's error `Zone`). The commit [error] itself is propagated to
  /// the caller of [commit] (and of [execute]) by the caller of this method.
  void _commitFailed(Object error, StackTrace stackTrace) {
    if (_committed || _aborted) return;

    _endTime ??= DateTime.now();

    // Not already notified (and logged) by `notifyExecutionError` (an
    // adapter's `COMMIT` failure, in its `transactionResult`):
    var notified =
        identical(_error, error) ||
        (_extraErrors?.any((e) => identical(e, error)) ?? false);

    if (!notified) {
      if (_error == null) {
        _error = error;
      } else {
        (_extraErrors ??= []).add(error);
      }

      _logTransaction.severe(
        '[transaction:$id] Commit failed> ops: ${_operations.length} ; root: ${_operations.firstOrNull}',
        error,
        stackTrace,
      );
    }

    var abortError = _resolveAbortError(
      error,
      stackTrace,
      'Commit failed',
      _result,
    );

    _abortError = abortError;
    _aborted = true;

    if (!_transactionCompleter.isCompleted) {
      _transactionCompleter.complete(abortError);
    }

    _close();

    if (!_resultCompleter.isCompleted) {
      _resultCompleter.complete(null);
    }
  }

  FutureOr<R?> _commitComplete<R>(Object? result) {
    if (_executedOperations.length < _operations.length) {
      throw StateError(
        "Not all operations in Transaction finished yet:\n$this",
      );
    }

    var transactionResult = this.transactionResult;
    if (transactionResult != null) {
      if (transactionResult is Future) {
        var parentStackTrace = _debugStackTrace();

        // A failed `COMMIT` of the adapter: see `_commitCompleteGuarded`.
        // The transaction may have been opened (and its `transactionResult`
        // set) in another error zone: see `_transactionResultFuture`.
        var ret = _transactionResultFuture(transactionResult)
            .then((r) => _commitCompleteFinish<R>(r, parentStackTrace));

        _transactionCompleter.complete(result);
        return ret;
      } else {
        _transactionCompleter.complete(result);
        return _commitCompleteFinish<R>(result);
      }
    } else {
      var parentStackTrace = _debugStackTrace();

      var ret = _transactionCompleter.future.then(
        (r) => _commitCompleteFinish<R>(r, parentStackTrace),
      );

      _transactionCompleter.complete(result);
      return ret;
    }
  }

  /// The current [StackTrace], only with asserts enabled (debug, tests). It
  /// only locates the unexpected error of [_commitCompleteFinish], and
  /// capturing it on every commit is expensive.
  static StackTrace? _debugStackTrace() {
    StackTrace? stackTrace;
    assert(() {
      stackTrace = StackTrace.current;
      return true;
    }());
    return stackTrace;
  }

  R? _commitCompleteFinish<R>(Object? result, [StackTrace? parentStackTrace]) {
    if (_executedOperations.length < _operations.length) {
      var error = StateError(
        "Not all operations in Transaction finished yet:\n$this",
      );

      if (parentStackTrace != null) {
        Error.throwWithStackTrace(error, parentStackTrace);
      } else {
        throw error;
      }
    }

    _endTime ??= DateTime.now();

    _addToAPIRequest();

    _committed = true;

    _close();

    _resultCompleter.complete(result);

    if (_logTransaction.isLoggable(logging.Level.INFO)) {
      var duration = this.duration ?? Duration(milliseconds: -1);

      _logTransaction.info(
        '[transaction:$id] Committed> time: ${duration.inMilliseconds} ms ;  ops: ${_operations.length} ; root: ${_operations.firstOrNull} > result: ${_toStringTruncated(result)}',
      );

      if (duration.inMilliseconds > 500) {
        _logTransaction.warning(
          'SLOW TRANSACTION (${duration.inMilliseconds} ms):\n${toString(withExecutedOperations: false)}',
        );
      } else if (_operations.length > 15) {
        _logTransaction.warning(
          'LONG TRANSACTION (${_operations.length}):\n${toString(withExecutedOperations: false)}',
        );
      }
    }

    return result as R?;
  }

  void _addToAPIRequest() {
    var (apiRoot: _, apiRequest: apiRequest) = APIRoot.getByAPIRequestZone(
      Zone.current,
    );
    apiRequest?.addTransaction(this);
  }

  void _close({Zone? zone}) {
    zone ??= Zone.current;

    if (identical(_executingTransaction.get(zone), this)) {
      _executingTransaction.disposeContextZone(zone);
    }

    _openInstances.remove(this);
  }

  bool _aborted = false;

  /// Returns `true` if this transaction as aborted. See [abort].
  bool get isAborted => _aborted;

  TransactionAbortedError? _abortError;

  /// Returns the abort error ([TransactionAbortedError]).
  TransactionAbortedError? get abortError => _abortError;

  /// Aborts this transaction.
  FutureOr<TransactionAbortedError?> abort({
    String? reason,
    Object? payload,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (_commitCalled) {
      return null;
    }

    if (_aborted) {
      return _abortError;
    }

    payload ??= _lastResult;

    var abortError = _resolveAbortError(error, stackTrace, reason, payload);

    _abortError = abortError;
    _aborted = true;

    for (var op in _operations.where((op) => !_hasExecutedOperation(op))) {
      finishOperationVoid(op, null, allowAutoCommit: false);
    }

    return abortError;
  }

  TransactionAbortedError _resolveAbortError(
    Object? error,
    StackTrace? stackTrace, [
    String? reason,
    Object? payload,
  ]) {
    if (error is TransactionAbortedError) {
      stackTrace ??=
          error.errorStackTrace ?? error.stackTrace ?? StackTrace.current;

      var abortError = error.withErrorStackTrace(stackTrace);
      return abortError;
    } else {
      if (error is Error) {
        stackTrace ??= error.stackTrace ?? StackTrace.current;
      } else {
        stackTrace ??= StackTrace.current;
      }

      return TransactionAbortedError(
        reason: reason,
        payload: payload,
        error: error,
        errorStackTrace: stackTrace,
      );
    }
  }

  FutureOr<TransactionAbortedError> _abortImpl() {
    var abortError = _abortError!;

    // Can't call `completeError` since the `Completer`
    // was created in a separated hidden error `Zone` (`_errorZone`).
    // The error won't be caught by the adapter,
    // since it's running in another `Zone` and
    // will wait for the completion forever.
    _transactionCompleter.complete(abortError);

    _close();

    var transactionResult = this.transactionResult;
    if (transactionResult != null) {
      if (transactionResult is Future) {
        // Opened in another error zone: see `_transactionResultFuture`.
        return _transactionResultFuture(transactionResult).then(
          (r) {
            _resultCompleter.complete(null);
            return abortError;
          },
          // The adapters fail the `transactionResult` of an aborted
          // transaction (a rollback):
          onError: (e) {
            _resultCompleter.complete(null);
            return abortError;
          },
        );
      } else {
        return transactionResult.resolveMapped((r) {
          _resultCompleter.complete(null);
          return abortError;
        });
      }
    } else {
      return _transactionCompleter.future.then(
        (r) {
          _resultCompleter.complete(null);
          return abortError;
        },
        onError: (e) {
          _resultCompleter.complete(null);
          return abortError;
        },
      );
    }
  }

  /// Executes the transaction operations dispatches inside [block] then [commit]s.
  ///
  /// If the commit fails (synchronously or asynchronously) its error reaches
  /// the caller, and this transaction is finished as aborted (see
  /// [abortError]).
  FutureOr<R?> execute<R>(FutureOr<R> Function() block) => _executeImpl(block);

  /// Executes the transaction operations dispatches inside [block] then [commit]s.
  /// If any error occurs in [block] it returns the value returned by [onError].
  /// A commit error is not passed to [onError]: it reaches the caller (see
  /// [execute]).
  FutureOr<R> executeOrError<R>(
    FutureOr<R> Function() block, {
    required R Function(
      Transaction transaction,
      Object error,
      StackTrace stackTrace,
    )
    onError,
  }) => _executeImpl(block, onError: onError).resolveMapped((r) => r as R);

  FutureOr<R?> _executeImpl<R>(
    FutureOr<R> Function() block, {
    R Function(Transaction transaction, Object error, StackTrace stackTrace)?
    onError,
  }) {
    if (isFinished) {
      throw StateError('Transaction already finished: $this');
    }

    if (executingTransaction != null) {
      throw StateError(
        'Already executing a Transaction: _executingTransaction',
      );
    }

    var zone = _executingTransaction.createContextZone();
    _executingTransaction.set(this, contextZone: zone);

    if (onError != null) {
      return _runInZone<R?>(
        zone,
        () => asyncTry<R>(
          block,
          onError: (e, s) => _executeCommit(
            zone,
            e,
            s,
          ).resolveMapped((val) => onError(this, e, s)),
          onFinally: () => _executeCommit(zone),
        ),
      );
    } else {
      return _runInZone<R?>(
        zone,
        () => asyncTry<R>(
          block,
          onError: (e, s) => _executeCommit(zone, e, s),
          onFinally: () => _executeCommit(zone),
        ),
      );
    }
  }

  /// Runs [action] in [zone] (a context zone of the transaction's error
  /// `Zone`), returning its outcome to the caller's `Zone`.
  ///
  /// Dart never delivers the error of a `Future` across error zones: a
  /// `Future` that fails inside the transaction's error `Zone` (as an
  /// asynchronous commit failure) would only be reported there (as an uncaught
  /// error), and a caller in another error zone would wait for it forever. So
  /// an asynchronous result is listened to inside [zone] and forwarded to a
  /// [Completer] of the caller's `Zone`.
  ///
  /// A synchronous result (or error) is returned (or thrown) synchronously
  /// (`FutureOr`).
  static FutureOr<R> _runInZone<R>(Zone zone, FutureOr<R> Function() action) {
    final callerZone = Zone.current;
    if (callerZone.inSameErrorZone(zone)) {
      return zone.run(action);
    }

    Completer<R>? completer;

    final ret = zone.run(() {
      final ret = action();
      if (ret is Future<R>) {
        final c = completer = callerZone.createCompleter<R>();
        // Listened to inside `zone` (the same error zone as `ret`), to also
        // receive its error:
        ret.then(c.complete, onError: c.completeError);
      }
      return ret;
    });

    return completer?.future ?? ret;
  }

  FutureOr<void> _executeCommit(
    Zone zone, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (_commitCalled) return null;

    if (error != null) {
      stackTrace ??= StackTrace.current;

      _onExecutionError(
        error,
        stackTrace,
        ['COMMIT', this],
        null,
        null,
        rethrowError: false,
      );
    }

    return asyncTry(commit, onFinally: () => _close(zone: zone));
  }

  final List<FutureOr> _executionsFutures = <FutureOr>[];

  FutureOr<R> addExecution<R, C>(
    TransactionExecution<R, C> exec, {
    TransactionErrorResolver? errorResolver,
    Object? operation,
    String? Function()? debugInfo,
  }) {
    if (isFinished) {
      throw StateError("Transaction already finished:\n$this");
    }

    if (_executionsFutures.isEmpty) {
      var ret = _executeSafe(exec, operation, errorResolver, debugInfo);
      _executionsFutures.add(ret);
      return ret;
    } else {
      var last = _executionsFutures.last;

      var ret = last.resolveWith(() {
        return _executeSafe(exec, operation, errorResolver, debugInfo);
      });

      _executionsFutures.add(ret);
      return ret;
    }
  }

  FutureOr<R> _executeSafe<R, C>(
    TransactionExecution<R, C> exec,
    Object? operation,
    TransactionErrorResolver? errorResolver,
    String? Function()? debugInfo,
  ) {
    try {
      var ret = exec(context! as C);
      if (ret is Future<R>) {
        var future = ret;
        return future.catchError(
          (e, s) =>
              _onExecutionError<R>(e, s, operation, errorResolver, debugInfo),
        );
      } else {
        return ret;
      }
    } catch (e, s) {
      return _onExecutionError<R>(e, s, operation, errorResolver, debugInfo);
    }
  }

  FutureOr<R> notifyExecutionError<R>(
    Object error,
    StackTrace stackTrace, {
    TransactionErrorResolver? errorResolver,
    Object? operation,
    String? Function()? debugInfo,
  }) {
    return _onExecutionError<R>(
      error,
      stackTrace,
      operation,
      errorResolver,
      debugInfo,
    );
  }

  Object? _error;

  Object? get error => _error;

  List<Object>? _extraErrors;

  List<Object>? get extraErrors => _extraErrors;

  FutureOr<R> _onExecutionError<R>(
    Object error,
    StackTrace stackTrace,
    Object? operation,
    TransactionErrorResolver? errorResolver,
    String? Function()? debugInfo, {
    bool rethrowError = true,
  }) {
    final previousError = _error;

    final errorResolved = errorResolver != null
        ? errorResolver(
                error,
                stackTrace,
                debugInfo != null ? [operation, debugInfo] : operation,
                previousError,
              ) ??
              error
        : error;

    _errorsTransactions[errorResolved] = this;

    var extraN = 0;

    if (previousError == null) {
      _error = errorResolved;
    } else {
      var extraErrors = _extraErrors ??= [];
      extraErrors.add(errorResolved);
      extraN = extraErrors.length;
    }

    final info = debugInfo != null ? debugInfo() : null;

    _log.severe(
      "${extraN > 0 ? 'EXTRA($extraN) ' : ''}"
      "ERROR executing transaction operation:${operation != null ? ' $operation' : ''}"
      "${info != null && info.isNotEmpty ? '\n$info' : ''}",
      errorResolved,
      stackTrace,
    );

    if (!_aborted) {
      abort(error: errorResolved, stackTrace: stackTrace);
    }

    // Once committing (an error of the `COMMIT` itself, notified by the
    // adapter), `commit` would only return the failing `transactionResult`
    // again, unlistened (a duplicated uncaught error):
    if (!_commitCalled) {
      _doAutoCommit();
    }

    // Also an extra error (after the first one): the operation failed (and
    // its error is not a result).
    if (rethrowError) {
      Error.throwWithStackTrace(errorResolved, stackTrace);
    } else {
      return errorResolved as R;
    }
  }

  @override
  FutureOr<O?> getEntityByID<O>(
    id, {
    Type? type,
    bool sync = false,
    EntityResolutionRules? resolutionRules,
  }) => getCachedEntityByID(id, type: type);

  @override
  void cacheEntity<O>(O entity, [Function(O o)? idGetter]) {
    super.cacheEntity(entity, idGetter);

    var parentTransaction = this.parentTransaction;
    if (parentTransaction != null) {
      parentTransaction.cacheEntity(entity, idGetter);
    }
  }

  @override
  void cacheEntities<O>(List<O> entities, [Function(O o)? idGetter]) {
    super.cacheEntities(entities, idGetter);

    var parentTransaction = this.parentTransaction;
    if (parentTransaction != null) {
      parentTransaction.cacheEntities(entities, idGetter);
    }
  }

  String get info {
    final mainOperation = this.mainOperation;

    if (mainOperation != null) {
      var typeName = mainOperation.type.name;
      var repositoryName = mainOperation.repositoryName;
      return 'T#$id $typeName@$repositoryName';
    } else {
      return 'Transaction#$id';
    }
  }

  /// Disposes of the internals of this [Transaction] (only when [isFinished]).
  /// Returns `true` if it was successfully disposed.
  bool dispose() {
    if (!isFinished) {
      return false;
    }

    _result = null;
    _context = null;
    _transactionCloser = null;
    _lastResult = null;

    _executionsFutures.clear();
    _executedOperations.clear();
    _executedOperationsSetCache = null;
    _operations.clear();
    _operationsSetCache = null;

    clearCachedEntities();

    return true;
  }

  bool _inToString = false;

  @override
  String toString({
    bool compact = false,
    bool withOperations = true,
    bool withExecutedOperations = true,
  }) {
    // The `abortError` can wrap an error that describes this transaction
    // (a failed commit's `DBAdapterException`, with `toString` as debug
    // info): avoid an infinite recursion.
    if (_inToString) {
      return 'Transaction[#$id]{...}';
    }

    _inToString = true;
    try {
      return _toStringImpl(
        compact: compact,
        withOperations: withOperations,
        withExecutedOperations: withExecutedOperations,
      );
    } finally {
      _inToString = false;
    }
  }

  String _toStringImpl({
    required bool compact,
    required bool withOperations,
    required bool withExecutedOperations,
  }) {
    final duration = this.duration;
    final error = this.error;

    return [
      'Transaction[#$id]{\n',
      '  open: $isOpen\n',
      '  executing: $isExecuting\n',
      '  committed: ${isCommitted ? 'true' : (isCommitting ? 'committing...' : 'false')}\n',
      '  aborted: $isAborted\n',
      if (abortError != null) '  abortError: $abortError\n',
      if (error != null)
        '  error: ${error is DBException ? error.messageAndOperation : ''}\n',
      if (extraErrors != null)
        '  extraErrors:\n    -- ${extraErrors!.map((e) => e is DBException ? e.messageAndOperation : e).join('\n    -- ')}\n',
      '  cachedEntities: $totalCachedEntities\n',
      '  external: $_external\n',
      if (duration != null) '  duration: ${duration.inMilliseconds} ms\n',
      if (withOperations) ...[
        if (compact) '  operations: ${operations.length}\n',
        if (!compact) '  operations: [\n',
        if (!compact && _operations.isNotEmpty)
          '    ${_operations.join(',\n    ')}',
        if (!compact) '\n  ],\n',
      ],
      if (withExecutedOperations) ...[
        if (compact) '  executedOperations: ${executedOperations.length}\n',
        if (!compact) '  executedOperations: [\n',
        if (!compact && _executedOperations.isNotEmpty)
          '    ${_executedOperations.join(',\n    ')}',
        if (!compact) '\n  ]\n',
      ],
      if (_commitCalled) '  result: ${_toStringTruncated(_result)}\n',
      '}',
    ].join();
  }
}

abstract class TransactionOperation implements RecursiveToString {
  final TransactionOperationType type;
  final String repositoryName;

  /// If `true` indicates that this operation can generated multiple operations,
  /// usually sub-entities requests/resolution.
  final bool canPropagate;

  Object? command;

  int? id;

  /// If this operation's matcher must not be in its `toString` (also in its
  /// [Transaction]'s logs): set by the repositories when its condition was
  /// rejected for an encrypted field (an `EncryptedFieldConditionError`), as
  /// it may have a secret value. See [_matcherToString].
  bool redactMatcher = false;

  /// The `matcher` of a select, count or delete operation in its `toString`
  /// (redacted if [redactMatcher]).
  String _matcherToString(Object? matcher) => redactMatcher
      ? '<a condition on an encrypted field (not shown)>'
      : '$matcher';

  final Object executor;

  late final Transaction transaction;
  bool _transactionResolved = false;

  late final bool externalTransaction;
  late final bool transactionRoot;

  final DateTime initTime = DateTime.now();

  late final TransactionOperation? parentOperation;

  TransactionOperation(
    this.type,
    this.repositoryName,
    this.canPropagate,
    this.executor, {
    Transaction? transaction,
    TransactionOperation? parentOperation,
  }) {
    var resolvedTransaction = resolveTransaction(
      transaction: transaction,
      operation: this,
    );
    this.transaction = resolvedTransaction;
    _transactionResolved = true;

    if (parentOperation != null &&
        parentOperation._transactionResolved &&
        identical(parentOperation.transaction, this.transaction)) {
      this.parentOperation = parentOperation;
    } else {
      this.parentOperation = null;
    }

    externalTransaction = identical(resolvedTransaction, transaction);

    transactionRoot =
        resolvedTransaction.isEmpty && !resolvedTransaction.isExecuting;

    resolvedTransaction.addOperation(this);
  }

  static Transaction resolveTransaction({
    Transaction? transaction,
    TransactionOperation? operation,
  }) {
    if (transaction == null &&
        operation != null &&
        operation._transactionResolved) {
      return operation.transaction;
    }

    transaction ??= Transaction.executingTransaction;

    if (transaction == null) {
      return Transaction._(true);
    }

    var transactionExecutor = transaction.executor;

    if (transactionExecutor != null &&
        operation != null &&
        operation.executor != transactionExecutor &&
        operation is! TransactionOperationSubTransaction) {
      var subTransaction = Transaction._(true, false, transaction);

      var opSubTransaction = TransactionOperationSubTransaction(
        operation.repositoryName,
        operation.executor,
        transaction,
        subTransaction,
        parentOperation: operation,
      );

      // ignore: discarded_futures
      subTransaction.transactionFuture.then((result) {
        // ignore: discarded_futures
        opSubTransaction.finish(result);
      });

      return subTransaction;
    }

    return transaction;
  }

  /// Returns `true` if [op] is a parent of this operation.
  /// - Checks if matches [parentOperation] or calls [parentOperation.isParentOperation].
  bool isParentOperation(TransactionOperation? op) {
    if (op == null) return false;
    return _isParentOperationImpl(op, IdenticalSet());
  }

  bool _isParentOperationImpl(
    TransactionOperation op,
    IdenticalSet<Object> callChain,
  ) {
    if (!_transactionResolved) return false;

    final parentOperation = this.parentOperation;
    if (parentOperation == null) return false;

    if (identical(parentOperation, op)) {
      return true;
    } else {
      // Avoid recursive loop:
      if (!callChain.add(this)) {
        return false;
      }

      return parentOperation._isParentOperationImpl(op, callChain);
    }
  }

  DateTime? _endTime;

  DateTime? get endTime => _endTime;

  bool get isExecuted => _endTime != null;

  Duration? get duration => _endTime?.difference(initTime);

  String get durationMsInfo {
    var duration = this.duration;
    return duration == null ? '' : '(${duration.inMilliseconds} ms)';
  }

  int get transactionId => transaction.id;

  TransactionExecution? execution;

  String get _commandToString => command == null ? '' : ', command: $command';

  FutureOr<R> finish<R>(R result) => transaction.finishOperation(this, result);

  Future<bool> waitFinish({
    TransactionOperation? parentOperation,
    Duration timeout = const Duration(seconds: 40),
  }) => transaction.waitOperation(
    this,
    parentOperation: parentOperation,
    timeout: timeout,
  );

  String get _executedStatus => isExecuted ? '(executed)' : '';

  /// The common head of the subclasses' [toStringSimple] and [toString]:
  /// `<className><executed>[#<id>@#<transaction id>:<type>@<repository><target>]`.
  /// - [className]: only [TransactionOperationSubTransaction] shows its own.
  /// - [target]: a suffix after the repository name (e.g. the value
  ///   repository of [TransactionOperationSelectRelationships]).
  String _describe({
    String className = 'TransactionOperation',
    String target = '',
  }) =>
      '$className$_executedStatus[#$id@#${transaction.id}:${type.name}@$repositoryName$target]';

  @override
  String toString({Set<Object>? processedObjects});
}

class TransactionOperationSubTransaction<O> extends TransactionOperation {
  final Transaction subTransaction;

  TransactionOperationSubTransaction(
    String repositoryName,
    Object executor,
    Transaction parentTransaction,
    this.subTransaction, {
    super.parentOperation,
  }) : super(
         TransactionOperationType.subTransaction,
         repositoryName,
         true,
         executor,
         transaction: parentTransaction,
       );

  /// The [toStringSimple]/[toString] prefix of a sub-transaction
  /// ([_describe]): with its full class name, as it always was (not the
  /// `TransactionOperation[...]` of the other operations).
  String get _describeSubTransaction =>
      _describe(className: 'TransactionOperationSubTransaction');

  @override
  String toStringSimple() => '$_describeSubTransaction->$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '$_describeSubTransaction->${subTransaction.toString(compact: true)}$durationMsInfo',
  )!;
}

class TransactionOperationSelect<O> extends TransactionOperation {
  final EntityMatcher matcher;

  TransactionOperationSelect(
    String repositoryName,
    bool canPropagate,
    Object executor,
    this.matcher, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.select,
         repositoryName,
         canPropagate,
         executor,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{matcher: ${_matcherToString(matcher)}$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationCount<O> extends TransactionOperation {
  final EntityMatcher? matcher;

  TransactionOperationCount(
    String repositoryName,
    Object executor, {
    this.matcher,
    super.transaction,
    super.parentOperation,
  }) : super(TransactionOperationType.count, repositoryName, false, executor);

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{matcher: ${_matcherToString(matcher)}$_commandToString}$durationMsInfo',
  )!;
}

abstract class TransactionOperationWithEntity<O> extends TransactionOperation {
  final O entity;

  TransactionOperationWithEntity(
    super.type,
    super.repositoryName,
    super.canPropagate,
    super.executor,
    this.entity, {
    super.transaction,
    super.parentOperation,
  });

  /// The [entity] in the `toString` of the subclasses: masked if it has
  /// encrypted fields ([EntityHandler.describeEntityOf]), as these
  /// operations are logged on errors (and are in the `DBAdapterException`s).
  String get _entityToString => EntityHandler.describeEntityOf(entity);
}

abstract class TransactionOperationSaveEntity<O>
    extends TransactionOperationWithEntity<O> {
  TransactionOperationSaveEntity(
    super.type,
    super.repositoryName,
    super.canPropagate,
    super.executor,
    super.entity, {
    super.transaction,
    super.parentOperation,
  });
}

class TransactionOperationStore<O> extends TransactionOperationSaveEntity<O> {
  TransactionOperationStore(
    String repositoryName,
    bool canPropagate,
    Object executor,
    O entity, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.store,
         repositoryName,
         canPropagate,
         executor,
         entity,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{entity: $_entityToString$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationUpdate<O> extends TransactionOperationSaveEntity<O> {
  TransactionOperationUpdate(
    String repositoryName,
    bool canPropagate,
    Object executor,
    O entity, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.update,
         repositoryName,
         canPropagate,
         executor,
         entity,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{entity: $_entityToString$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationStoreRelationship<O, E>
    extends TransactionOperationWithEntity<O> {
  final List<E> others;

  /// Whether [entity] was just inserted, with an ID generated by that
  /// insert: an adapter that never reuses generated IDs knows it has no
  /// relationships to remove (see `DBSQLAdapter.generatedIDsHaveNoRelationships`).
  final bool newEntity;

  TransactionOperationStoreRelationship(
    String repositoryName,
    Object executor,
    O entity,
    this.others, {
    this.newEntity = false,
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.storeRelationship,
         repositoryName,
         false,
         executor,
         entity,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{entity: $_entityToString, other: ${EntityHandler.describeEntityOf(others)}$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationConstrainRelationship<O, E>
    extends TransactionOperation {
  final O entity;
  final List<E> others;

  TransactionOperationConstrainRelationship(
    String repositoryName,
    Object executor,
    this.entity,
    this.others, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.constrainRelationship,
         repositoryName,
         false,
         executor,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{entity: ${EntityHandler.describeEntityOf(entity)}, other: ${EntityHandler.describeEntityOf(others)}$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationSelectRelationship<O>
    extends TransactionOperationWithEntity<O> {
  TransactionOperationSelectRelationship(
    String repositoryName,
    Object executor,
    O entity, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.selectRelationship,
         repositoryName,
         false,
         executor,
         entity,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{entity: $_entityToString$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationSelectRelationships<O> extends TransactionOperation {
  final String valueRepositoryName;
  final List<O> entities;

  TransactionOperationSelectRelationships(
    String repositoryName,
    this.valueRepositoryName,
    Object executor,
    this.entities, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.selectRelationships,
         repositoryName,
         false,
         executor,
       );

  @override
  String toStringSimple() =>
      '${_describe(target: '->$valueRepositoryName')}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe(target: '->$valueRepositoryName')}{entities: $entities$_commandToString}$durationMsInfo',
  )!;
}

class TransactionOperationDelete<O> extends TransactionOperation {
  final EntityMatcher matcher;

  TransactionOperationDelete(
    String repositoryName,
    bool canPropagate,
    Object executor,
    this.matcher, {
    super.transaction,
    super.parentOperation,
  }) : super(
         TransactionOperationType.delete,
         repositoryName,
         canPropagate,
         executor,
       );

  @override
  String toStringSimple() => '${_describe()}$durationMsInfo';

  @override
  String toString({
    Set<Object>? processedObjects,
  }) => RecursiveToString.recursiveToString(
    processedObjects,
    this,
    () =>
        '${_describe()}{matcher: ${_matcherToString(matcher)}$_commandToString}$durationMsInfo',
  )!;
}

enum TransactionOperationType {
  subTransaction,
  select,
  count,
  store,
  storeRelationship,
  constrainRelationship,
  selectRelationship,
  selectRelationships,
  update,
  delete,
}

extension TransactionOperationTypeExtension on TransactionOperationType {
  /// The same as [Enum.name] (each value's name is its identifier), kept as
  /// public API. (`Enum.name` is itself an extension of the SDK, `EnumName`:
  /// on a [TransactionOperationType] value this more specific extension is
  /// the one called, so it returns the same value as before.)
  String get name => (this as Enum).name;

  /// `true` for an operation that only reads.
  bool get isRead => switch (this) {
    TransactionOperationType.select ||
    TransactionOperationType.count ||
    TransactionOperationType.selectRelationship ||
    TransactionOperationType.selectRelationships => true,
    _ => false,
  };
}

class TransactionEntityProvider
    with EntityRulesResolver
    implements EntityProvider {
  final Transaction transaction;

  final EntityRepositoryProvider entityRepositoryProvider;

  final EntityResolutionRules? resolutionRules;

  TransactionEntityProvider(
    this.transaction,
    this.entityRepositoryProvider,
    this.resolutionRules,
  );

  @override
  EntityResolutionRules? getContextEntityResolutionRules() {
    var context = super.getContextEntityResolutionRules();
    return context ?? resolutionRules;
  }

  @override
  FutureOr<O?> getEntityByID<O>(
    id, {
    Type? type,
    bool sync = false,
    EntityResolutionRules? resolutionRules,
  }) {
    var oAsync = transaction.getEntityByID<O>(id, type: type, sync: sync);

    return oAsync.resolveMapped((o) {
      if (o != null || sync) return o;

      var t = type ?? O;
      if (!EntityHandler.isValidEntityType(t)) {
        return null;
      }

      final resolutionRulesResolved = resolveEntityResolutionRules(
        resolutionRules ?? this.resolutionRules,
      );

      var allowEntityFetch = resolutionRulesResolved.allowEntityFetch;

      if (!allowEntityFetch) {
        return null;
      }

      var entityRepository = entityRepositoryProvider.getEntityRepository(
        type: t,
      );
      if (entityRepository == null) return null;

      var sel = entityRepository.selectByID(
        id,
        transaction: transaction,
        resolutionRules: resolutionRulesResolved,
      );

      return sel.resolveMapped((o) => o as O?);
    });
  }
}

abstract class IterableEntityRepository<O extends Object>
    extends EntityRepository<O>
    with EntityFieldAccessor<O> {
  IterableEntityRepository(
    String name,
    EntityHandler<O> entityHandler, {
    EntityRepositoryProvider? provider,
  }) : super(provider, name, entityHandler);

  Iterable<O> iterable();

  dynamic nextID();

  void put(O o);

  void remove(O o);

  /// The stored entity with [id], or `null`.
  /// (Scans [iterable]: an implementation can index it by ID.)
  O? getStoredByID(Object id) => iterable().firstWhereOrNull(
    (e) => getID(e, entityHandler: entityHandler) == id,
  );

  /// Replaces the stored entity [stored] by [o] (with the same ID).
  /// (Removes [stored] and puts [o]: an implementation can keep its
  /// position.)
  void replace(O stored, O o) {
    remove(stored);
    put(o);
  }

  @override
  bool hasReferencedEntities() {
    final fieldsEntity = entityHandler.fieldsWithTypeEntityOrReference();
    final fieldsEntityRef = entityHandler.fieldsWithEntityReference();

    final fieldsListEntity = entityHandler
        .fieldsWithTypeListEntityOrReference();
    final fieldsListEntityRef = entityHandler.fieldsWithEntityReferenceList();

    if (fieldsEntity.isEmpty && fieldsListEntity.isEmpty) return false;

    var fieldsEntityNoRef = fieldsEntity.length - fieldsEntityRef.length;
    if (fieldsEntityNoRef > 0) return true;

    var fieldsListEntityNoRef =
        fieldsListEntity.length - fieldsListEntityRef.length;
    if (fieldsListEntityNoRef > 0) return true;

    // From here, every entity field is a reference field (`EntityReference`
    // or `EntityReferenceList`), and there's at least one:
    // - Only `EntityReferenceList` fields: `false` (the operation doesn't
    //   propagate for them).
    // - Any `EntityReference` field: `true` (it can hold a loaded entity).
    if (fieldsEntityRef.isEmpty && fieldsListEntityRef.isNotEmpty) return false;

    return true;
  }

  @override
  FutureOr<int> count({
    EntityMatcher<O>? matcher,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    checkNotClosed();

    if (matcher == null) {
      return iterable().length;
    }

    return iterable()
        .where(
          (o) => _matchesEntity(
            matcher,
            o,
            parameters,
            positionalParameters,
            namedParameters,
          ),
        )
        .length;
  }

  /// [matcher].`matchesEntity` for [o] with this [entityHandler]: the
  /// entity predicate of the [iterable] scans, shared by [count] and
  /// [matches] (used by the selects and deletes).
  bool _matchesEntity(
    EntityMatcher<dynamic> matcher,
    O o,
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
  ) => matcher.matchesEntity(
    o,
    entityHandler: entityHandler,
    parameters: parameters,
    positionalParameters: positionalParameters,
    namedParameters: namedParameters,
  );

  @override
  Object? getEntityID(O o) => getID(o, entityHandler: entityHandler);

  @override
  FutureOr<bool> existsID(dynamic id, {Transaction? transaction}) {
    checkNotClosed();
    if (id == null) return false;
    return getStoredByID(id) != null;
  }

  @override
  FutureOr<Iterable<I>> existIDs<I extends Object>(
    List<I?> ids, {
    Transaction? transaction,
  }) {
    checkNotClosed();

    var osIDs = iterable().map((o) {
      var oId = getID(o, entityHandler: entityHandler);
      var matches = ids.contains(oId);
      return matches ? oId as I : null;
    }).nonNulls;

    return osIDs;
  }

  @override
  Iterable<O> select(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  }) {
    checkNotClosed();

    var os = matches(
      matcher,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );

    return trackEntities(os);
  }

  @override
  Iterable<I> selectIDsBy<I extends Object>(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    checkNotClosed();

    var os = matches(
      matcher,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );

    var ids = entityHandler.getIDs<I>(os);

    return ids.nonNulls.toList();
  }

  @override
  FutureOr<Iterable<O>> selectAll({
    Transaction? transaction,
    int? limit,
    int? offset,
    int? page,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
    EntityResolutionRules? resolutionRules,
  }) {
    checkNotClosed();

    var os = all(
      limit: limit,
      offset: resolveSelectOffset(page: page, offset: offset, limit: limit),
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );

    return trackEntities(os);
  }

  @override
  O? selectByID(
    id, {
    Transaction? transaction,
    EntityResolutionRules? resolutionRules,
  }) {
    checkNotClosed();

    var o = id == null ? null : getStoredByID(id);

    return trackEntityNullable(o);
  }

  @override
  bool isStored(O o, {Transaction? transaction}) {
    var id = entityHandler.getID(o);
    return id != null;
  }

  @override
  FutureOr<dynamic> store(O o, {Transaction? transaction}) =>
      _storeImpl(o, transaction, null);

  FutureOr<dynamic> _storeImpl(
    O o,
    Transaction? transaction,
    TransactionOperation? parentOperation,
  ) {
    checkNotClosed();

    checkEntityFields(o);

    var canPropagate = hasReferencedEntities();

    var op = TransactionOperationStore(
      name,
      canPropagate,
      this,
      o,
      transaction: transaction,
      parentOperation: parentOperation,
    );

    return ensureReferencesStored(
      o,
      transaction: op.transaction,
      operation: op,
    ).resolveWith(() {
      var oId = getID(o, entityHandler: entityHandler);

      if (oId == null) {
        // An insert:
        oId = nextID();
        setID(o, oId, entityHandler: entityHandler);
        put(o);
      } else {
        // An update (or an insert with a defined ID):
        var stored = getStoredByID(oId);

        if (stored == null) {
          put(o);
        } else if (!identical(stored, o)) {
          // Another instance (e.g. an updated copy): replaces the stored one.
          replace(stored, o);
        }
      }

      op.finish(oId);

      trackEntity(o, stored: true);

      return oId;
    });
  }

  @override
  void checkEntityFields(O o) {
    entityHandler.checkAllFieldsValues(o);

    var fieldsEntityAnnotations = entityHandler.getAllFieldsEntityAnnotations(
      o,
    );

    var uniques = fieldsEntityAnnotations?.entries
        .where((e) => e.value.hasUnique)
        .toList();
    if (uniques == null || uniques.isEmpty) return;

    for (var e in uniques) {
      var field = e.key;
      var value = _uniqueComparableValue(getField(o, field));
      // As the SQL databases: a `null` value (or a null reference) never
      // conflicts.
      if (value == null) continue;

      if (_containsOtherEntryWithFieldValue(o, field, value)) {
        throw EntityFieldInvalid(
          "unique",
          value,
          fieldName: field,
          entityType: type,
          tableName: name,
        );
      }
    }
  }

  /// The [value] of a unique field as compared by [checkEntityFields] and
  /// [_containsOtherEntryWithFieldValue]: an `EntityReference` by its
  /// referenced ID (or its entity, if not stored yet), and `null` for a null
  /// reference (that, as `null`, never conflicts). `EntityReference.==` would
  /// make two null references equal, and a reference set by entity differ
  /// from one set by ID.
  static Object? _uniqueComparableValue(Object? value) => switch (value) {
    EntityReference() => value.isNull ? null : (value.id ?? value.entity),
    EntityReferenceList() => value.isNull ? null : value,
    _ => value,
  };

  /// Whether an entry other than [o] (not the same instance, nor with the
  /// same ID: a re-stored entity) has the [field] [value] (already as
  /// [_uniqueComparableValue]).
  bool _containsOtherEntryWithFieldValue(O o, String field, Object value) {
    var id = entityHandler.getID(o);

    return iterable().any((elem) {
      if (identical(elem, o)) return false;
      if (id != null && entityHandler.getID(elem) == id) return false;

      var elemValue = _uniqueComparableValue(getField(elem, field));
      return elemValue == value;
    });
  }

  @override
  FutureOr<List<dynamic>> storeAll(Iterable<O> os, {Transaction? transaction}) {
    checkNotClosed();

    return Transaction.executeBlock((transaction) {
      var result = os.map((o) => store(o, transaction: transaction)).toList();

      return result;
    }, transaction: transaction);
  }

  @override
  FutureOr<bool> setRelationship<E extends Object>(
    O o,
    String field,
    List<E> values, {
    TypeInfo? fieldType,
    Transaction? transaction,
  }) {
    checkNotClosed();

    fieldType = _relationshipFieldType(o, field, fieldType);

    var op = TransactionOperationStoreRelationship(
      name,
      this,
      o,
      values,
      transaction: transaction,
    );

    var valuesType = fieldType.arguments0!.type;
    var valuesRepository = provider.getEntityRepository<E>(type: valuesType)!;
    var valuesEntityHandler = valuesRepository.entityHandler;

    var oId = getID(o, entityHandler: entityHandler);
    var valuesIds = values.map((e) => valuesEntityHandler.getID(e));

    var valuesIdsNotNull = valuesIds.nonNulls;

    return putRelationship(oId, valuesType, valuesIdsNotNull).resolveMapped((
      ok,
    ) {
      op.finish(ok);
      return ok;
    });
  }

  /// Returns [fieldType] (or [field]'s type, when `null`), which must be a
  /// list of entities (or an [EntityReferenceList]): throws a [StateError]
  /// otherwise. The shared validation of [setRelationship] and
  /// [selectRelationship].
  TypeInfo _relationshipFieldType(O? o, String field, TypeInfo? fieldType) {
    fieldType ??= entityHandler.getFieldType(o, field, resolveFiledName: true)!;

    if (!fieldType.isListEntityOrReference) {
      throw StateError("Field `$field` not a `List` entity type: $fieldType");
    }

    return fieldType;
  }

  FutureOr<bool> putRelationship(
    Object oId,
    Type valuesType,
    Iterable<Object> valuesIds,
  );

  @override
  FutureOr<Iterable<dynamic>> selectRelationship<E>(
    O? o,
    String field, {
    Object? oId,
    TypeInfo? fieldType,
    Transaction? transaction,
  }) {
    checkNotClosed();

    fieldType = _relationshipFieldType(o, field, fieldType);

    oId ??= getID(o!, entityHandler: entityHandler)!;

    var valuesType = fieldType.arguments0!.type;

    var op = TransactionOperationSelectRelationship(
      name,
      this,
      o ?? oId,
      transaction: transaction,
    );

    var valuesIds = getRelationship(oId!, valuesType);
    op.finish(valuesIds);

    return valuesIds;
  }

  @override
  FutureOr<Map<dynamic, Iterable<dynamic>>> selectRelationships<E>(
    List<O>? os,
    String field, {
    List<dynamic>? oIds,
    TypeInfo? fieldType,
    Transaction? transaction,
  }) {
    oIds ??= os!
        .map((o) => getID(o, entityHandler: entityHandler)! as Object)
        .toList();

    if (oIds.isEmpty) {
      return <dynamic, Iterable<dynamic>>{};
    }

    var entries = oIds.map((oId) {
      var objs = selectRelationship(
        null,
        field,
        oId: oId,
        fieldType: fieldType,
        transaction: transaction,
      );
      return MapEntry(oId, objs);
    }).toList();

    var results = Map<dynamic, FutureOr<Iterable<dynamic>>>.fromEntries(
      entries,
    );
    return results.resolveAllValues();
  }

  List<Object> getRelationship(Object oId, Type valuesType);

  @override
  FutureOr<dynamic> ensureStored(
    O o, {
    Transaction? transaction,
    TransactionOperation? operation,
  }) {
    checkNotClosed();

    transaction ??= Transaction.executingOrNew(autoCommit: true);

    var id = getID(o, entityHandler: entityHandler);

    if (id == null || entityHasChangedFields(o)) {
      return _ensureStoredImpl(o, transaction, operation);
    } else {
      return ensureReferencesStored(
        o,
        transaction: transaction,
      ).resolveWithValue(id);
    }
  }

  FutureOr<dynamic> _ensureStoredImpl(
    dynamic o,
    Transaction? transaction,
    TransactionOperation? parentOperation,
  ) {
    if (transaction != null) {
      var storeOp = transaction
          .firstOperationWithEntity<TransactionOperationStore>(o);

      if (storeOp != null) {
        return storeOp.waitFinish(parentOperation: parentOperation).then((ok) {
          var id = getEntityID(storeOp.entity) ?? getEntityID(o);
          if (id == null && !ok) {
            throw RecursiveRelationshipLoopError.fromTransaction(
              transaction,
              storeOp,
              parentOperation,
              o,
            );
          }
          return id;
        });
      }
    }

    return _storeImpl(o, transaction, parentOperation);
  }

  @override
  FutureOr<bool> ensureReferencesStored(
    O o, {
    Transaction? transaction,
    TransactionOperation? operation,
  }) {
    checkNotClosed();

    transaction ??= Transaction.executingOrNew(autoCommit: true);

    var fieldsNames = entityHandler.fieldsNames(o);

    var futures = fieldsNames.map((fieldName) {
      var value = entityHandler.getField(o, fieldName);
      if (value == null) return null;

      var fieldType = entityHandler.getFieldType(
        o,
        fieldName,
        resolveFiledName: false,
      )!;

      // A `List` of entities (a `List` is not an entity type itself):
      if (value is List && fieldType.isList && fieldType.hasArguments) {
        var elementType = fieldType.arguments.first;
        if (!EntityHandler.isValidEntityType(elementType.type)) {
          return null;
        }

        var elementRepository = provider.getEntityRepositoryByTypeInfo(
          elementType,
        );
        if (elementRepository == null) return null;

        var futures = value.nonNulls.map((e) {
          return elementRepository.ensureStored(
            e,
            transaction: transaction,
            operation: operation,
          );
        }).toList();

        return futures.resolveAll();
      }

      if (!EntityHandler.isValidEntityType(fieldType.type)) {
        return null;
      }

      var repository = provider.getEntityRepository(
        type: fieldType.type,
        obj: value,
      );
      if (repository == null) return null;

      return repository.ensureStored(
        value,
        transaction: transaction,
        operation: operation,
      );
    });

    return futures.resolveAllWithValue(true);
  }

  @override
  FutureOr<O?> deleteByID(dynamic id, {Transaction? transaction}) {
    if (id == null) return null;

    checkNotClosed();

    var o = selectByID(id, transaction: transaction);
    if (o == null) return null;

    remove(o);
    return o;
  }

  @override
  FutureOr<O?> tryDeleteByID(dynamic id, {Transaction? transaction}) =>
      tryCall<O>(() => deleteByID(id, transaction: transaction));

  @override
  FutureOr<O?> deleteEntity(O o, {Transaction? transaction}) =>
      deleteByID(getEntityID(o), transaction: transaction);

  @override
  FutureOr<O?> tryDeleteEntity(O o, {Transaction? transaction}) =>
      tryCall<O>(() => deleteEntity(o, transaction: transaction));

  @override
  FutureOr<Iterable<O>> delete(
    EntityMatcher<O> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    Transaction? transaction,
  }) {
    checkNotClosed();

    var del = matches(
      matcher,
      parameters: parameters,
      positionalParameters: positionalParameters,
      namedParameters: namedParameters,
    );

    for (var o in del) {
      remove(o);
    }

    untrackEntities(del, deleted: true);

    return del;
  }

  /// {@macro bones_api.select_pagination}
  List<O> matches(
    EntityMatcher<dynamic> matcher, {
    Object? parameters,
    List? positionalParameters,
    Map<String, Object?>? namedParameters,
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    var itr = iterable().where(
      (o) => _matchesEntity(
        matcher,
        o,
        parameters,
        positionalParameters,
        namedParameters,
      ),
    );

    return _applyOrderAndPagination(
      itr,
      limit: limit,
      offset: offset,
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderBy: orderBy,
    );
  }

  /// {@macro bones_api.select_pagination}
  List<O> all({
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) => _applyOrderAndPagination(
    iterable(),
    limit: limit,
    offset: offset,
    orderByID: orderByID,
    orderDirection: orderDirection,
    orderBy: orderBy,
  );

  List<O> _applyOrderAndPagination(
    Iterable<O> itr, {
    int? limit,
    int? offset,
    bool? orderByID,
    OrderDirection? orderDirection,
    String? orderBy,
  }) {
    // The `orderBy` field, validated and resolved once (see
    // `EntityHandler.resolveOrderByField`), read from each entity:
    var orderByField = orderBy == null
        ? null
        : entityHandler.resolveOrderByField(orderBy);

    return applySelectOrderAndPagination(
      itr,
      (o) => getID(o, entityHandler: entityHandler),
      limit: limit,
      offset: offset,
      orderByID: orderByID,
      orderDirection: orderDirection,
      orderByGetter: orderByField == null
          ? null
          : (O o) => entityHandler.getField(o, orderByField),
      // Preserves the pre-existing behavior of this repository,
      // where a `limit` of 0 means "no limit":
      zeroLimitIsUnlimited: true,
    ).toList();
  }

  @override
  Map<String, dynamic> information({bool extended = false}) {
    // ignore: discarded_futures
    var lengthRet = length();

    return {
      'name': name,
      'length': lengthRet is Future ? '? <async>' : lengthRet,
      'nextID': nextID(),
    };
  }
}

class SetEntityRepository<O extends Object>
    extends IterableEntityRepository<O> {
  SetEntityRepository(super.name, super.entityHandler, {super.provider});

  // The entries by ID, in the insertion order (a `LinkedHashMap`): a lookup by
  // ID without a scan, and a replaced entry keeps its position.
  final Map<Object, O> _entries = <Object, O>{};

  // The entries without an ID (only put directly: `store` defines the ID).
  final Set<O> _entriesWithoutID = <O>{};

  @override
  Iterable<O> iterable() => _entriesWithoutID.isEmpty
      ? _entries.values
      : _entries.values.followedBy(_entriesWithoutID);

  // The greatest `int` ID put (an ID is never reused, also after a remove).
  int _lastID = 0;

  @override
  int nextID() => _lastID + 1;

  @override
  int length({Transaction? transaction}) =>
      _entries.length + _entriesWithoutID.length;

  @override
  O? getStoredByID(Object id) => _entries[id];

  @override
  void put(O o) {
    var id = entityHandler.getID(o);

    if (id == null) {
      _entriesWithoutID.add(o);
      return;
    }

    // (If put before without an ID: now by its ID, not twice.)
    _entriesWithoutID.remove(o);

    _entries[id] = o;

    if (id is int && id > _lastID) {
      _lastID = id;
    }
  }

  @override
  void replace(O stored, O o) {
    var id = entityHandler.getID(o);

    // The same ID: the same position.
    if (id != null && identical(_entries[id], stored)) {
      _entries[id] = o;
    } else {
      super.replace(stored, o);
    }
  }

  @override
  void remove(O o) {
    var id = entityHandler.getID(o);

    if (id != null && identical(_entries[id], o)) {
      _entries.remove(id);
    } else if (!_entriesWithoutID.remove(o)) {
      // (Its ID changed after it was put.)
      _entries.removeWhere((k, e) => identical(e, o));
    }
  }

  final Map<Type, Map<Object, Set<Object>>> _relationships =
      <Type, Map<Object, Set<Object>>>{};

  @override
  FutureOr<bool> putRelationship(
    Object oId,
    Type valuesType,
    Iterable<Object> valuesIds,
  ) {
    var typeRelationships = _relationships.putIfAbsent(
      valuesType,
      () => <Object, Set<Object>>{},
    );

    typeRelationships[oId] = valuesIds.toSet();

    return true;
  }

  @override
  List<Object> getRelationship(Object oId, Type valuesType) {
    var typeRelationships = _relationships[valuesType];

    var idReferences = typeRelationships?[oId];

    return idReferences?.toList() ?? <Object>[];
  }
}

/// A [Transaction]'s result in its logs and `toString` (the first 10 of a
/// `List`): its entities described by [EntityHandler.describeEntityOf]
/// (masked if they have encrypted fields: loaded, they hold the plain values).
String _toStringTruncated(Object? o) {
  if (o is List && o.length > 10) {
    return '${EntityHandler.describeEntityOf(o.sublist(0, 10))}...${o.length}';
  }
  return EntityHandler.describeEntityOf(o);
}
