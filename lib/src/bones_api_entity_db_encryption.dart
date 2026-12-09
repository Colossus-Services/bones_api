import 'package:logging/logging.dart' as logging;

import 'bones_api_entity.dart';
import 'bones_api_entity_cipher.dart';

final _log = logging.Logger('DBEntityFieldsEncryption');

/// The encryption of the `EntityField.encrypted()` fields of an entity
/// stored in the table [tableName] (see [EntityFieldCipher]):
/// - [encryptFields]: the fields to store (by `DBRepositoryAdapter.doInsert`
///   and `doUpdate`, the single path into every `DBAdapter`).
/// - [decryptRows]: the rows loaded (by `DBEntityRepository.resolveEntities`,
///   before the entities are built from them).
///
/// The cipher is [EntityFieldCipher.global], read at each call: `APIRoot`
/// registers it after the repositories may have been created.
class DBEntityFieldsEncryption {
  /// The table of the entity: with the field name, the `aad` of its
  /// encrypted values ([EntityFieldCipher.fieldAAD]). Renaming the table or
  /// the field requires decrypting and encrypting its values again.
  final String tableName;

  /// The encrypted fields' names.
  final Set<String> encryptedFields;

  DBEntityFieldsEncryption(this.tableName, Iterable<String> encryptedFields)
    : encryptedFields = Set.unmodifiable(encryptedFields);

  /// A [DBEntityFieldsEncryption] for the encrypted fields of
  /// [entityHandler], or `null` if it has none.
  static DBEntityFieldsEncryption? forEntity(
    String tableName,
    EntityHandler entityHandler,
  ) {
    var encryptedFields = entityHandler.encryptedFields();
    if (encryptedFields.isEmpty) return null;
    return DBEntityFieldsEncryption(tableName, encryptedFields);
  }

  bool get isEmpty => encryptedFields.isEmpty;

  /// Cache of [encryptedFieldOf]: the encrypted field of each key, or `null`
  /// for a key that is not an encrypted field. Keyed by the key (a table's
  /// columns or an entity's fields: a small fixed set).
  final Map<String, String?> _encryptedFieldsOfKeysCache = {};

  /// The encrypted field of [key], or `null` if it's not one: [key] is a
  /// field (e.g. `securityEncoded`, a row key of an object adapter, or a
  /// query key) or a column (e.g. `security_encoded`, a row key of a SQL
  /// adapter). Matches the field's name, or its simplified name
  /// ([EntityAccessor.simplifiedName]), as a column is resolved to its field.
  String? encryptedFieldOf(String key) =>
      _encryptedFieldsOfKeysCache.putIfAbsent(key, () {
        if (encryptedFields.contains(key)) return key;
        var keySimple = EntityAccessor.simplifiedName(key);
        for (var f in encryptedFields) {
          if (EntityAccessor.simplifiedName(f) == keySimple) return f;
        }
        return null;
      });

  String _aad(String field) => EntityFieldCipher.fieldAAD(tableName, field);

  /// The [fields] to store, with the encrypted fields' values encrypted.
  /// - [fields] is not changed: a copy is returned when a value is encrypted.
  /// - A `null` or empty value is stored as is (nothing secret).
  /// - Any other value is encrypted, also a plain value that merely starts
  ///   with [EntityFieldCipher.prefix], and one already encrypted (stored as
  ///   an opaque value): a client can't submit another row's encrypted value
  ///   as its own secret. A restore (e.g. of a dump) decrypts its values
  ///   first ([decryptRestoredEntries]).
  /// - Without a cipher ([EntityFieldCipher.global]): throws an
  ///   [EntityFieldCipherException], unless
  ///   [EntityFieldCipher.allowPlainStorage] (development): the plain value is
  ///   stored, with a warning.
  Map<String, dynamic> encryptFields(Map<String, dynamic> fields) {
    Map<String, dynamic>? encrypted;

    for (var f in encryptedFields) {
      if (!fields.containsKey(f)) continue;

      var value = fields[f];
      if (value == null) continue;

      if (value is! String) {
        throw StateError(
          "An encrypted field must be a `String`: `$tableName.$f` "
          "(${value.runtimeType})",
        );
      }

      if (value.isEmpty) continue;

      var cipher = EntityFieldCipher.global;
      if (cipher == null) {
        if (!EntityFieldCipher.allowPlainStorage) {
          throw EntityFieldCipherException(
            "Can't store the encrypted field `$tableName.$f`: no "
            "`EntityFieldCipher` configured "
            "(`${EntityFieldCipherAESGCM.configKey}`)",
          );
        }

        _log.warning(
          'Storing the encrypted field `$tableName.$f` NOT ENCRYPTED: no '
          '`EntityFieldCipher` configured (`${EntityFieldCipherAESGCM.configKey}`).',
        );
        continue;
      }

      var aad = _aad(f);

      encrypted ??= Map<String, dynamic>.of(fields);
      encrypted[f] = cipher.encrypt(value, aad: aad);
    }

    return encrypted ?? fields;
  }

  /// The [rows] loaded, with the encrypted fields' values decrypted.
  /// - A row is never changed (an adapter may hold it, e.g. a memory
  ///   adapter): a decrypted row is a copy.
  /// - A plain value (not [EntityFieldCipher.isEncrypted]: stored before the
  ///   field was encrypted, or with no cipher) is loaded as is.
  /// - Throws an [EntityFieldCipherException] for an encrypted value that
  ///   can't be decrypted, or with no cipher.
  List<Map<String, dynamic>> decryptRows(List<Map<String, dynamic>> rows) {
    List<Map<String, dynamic>>? decryptedRows;

    for (var i = 0; i < rows.length; ++i) {
      var row = rows[i];
      var decrypted = _decryptRow(row);
      if (!identical(decrypted, row)) {
        decryptedRows ??= List<Map<String, dynamic>>.of(rows);
        decryptedRows[i] = decrypted;
      }
    }

    return decryptedRows ?? rows;
  }

  Map<String, dynamic> _decryptRow(Map<String, dynamic> row) {
    Map<String, dynamic>? decrypted;

    for (var e in row.entries) {
      var value = e.value;
      if (value is! String || !EntityFieldCipher.isEncrypted(value)) continue;

      var f = encryptedFieldOf(e.key);
      if (f == null) continue;

      var cipher = EntityFieldCipher.global;
      if (cipher == null) {
        throw EntityFieldCipherException(
          "Can't decrypt the field `$tableName.$f`: no `EntityFieldCipher` "
          "configured (`${EntityFieldCipherAESGCM.configKey}`)",
        );
      }

      decrypted ??= Map<String, dynamic>.of(row);
      decrypted[e.key] = cipher.decrypt(value, aad: _aad(f));
    }

    return decrypted ?? row;
  }

  /// The [entries] (JSON) of a restore (e.g. a dump), with each value
  /// encrypted for its field decrypted: stored, it's encrypted again
  /// ([encryptFields] never keeps an encrypted value). Used by
  /// `DBEntityRepository.decryptRestoredEntries`.
  /// - An entry is never changed: a decrypted entry is a copy.
  /// - A value that doesn't decrypt for its field (a plain value that merely
  ///   starts with [EntityFieldCipher.prefix], or encrypted for another field
  ///   or with an unknown key) is kept: stored, it's encrypted as is.
  /// - Without a cipher ([EntityFieldCipher.global]): [entries] as they are.
  Iterable<Map<String, dynamic>> decryptRestoredEntries(
    Iterable<Map<String, dynamic>> entries,
  ) {
    var cipher = EntityFieldCipher.global;
    if (cipher == null) return entries;

    return entries.map((entry) {
      Map<String, dynamic>? decrypted;

      for (var e in entry.entries) {
        var value = e.value;
        if (value is! String || !EntityFieldCipher.isEncrypted(value)) {
          continue;
        }

        var f = encryptedFieldOf(e.key);
        if (f == null) continue;

        String plain;
        try {
          plain = cipher.decrypt(value, aad: _aad(f));
        } on EntityFieldCipherException {
          continue;
        }

        decrypted ??= Map<String, dynamic>.of(entry);
        decrypted[e.key] = plain;
      }

      return decrypted ?? entry;
    }).toList();
  }

  /// The plain (not encrypted) non-empty values of the encrypted fields of
  /// [row] (a loaded row, not decrypted), by field: the values that
  /// `DBEntityRepository.encryptPlainFields` encrypts.
  Map<String, String> plainFieldsOfRow(Map<String, dynamic> row) {
    var plain = <String, String>{};
    for (var e in row.entries) {
      var value = e.value;
      if (value is! String ||
          value.isEmpty ||
          EntityFieldCipher.isEncrypted(value)) {
        continue;
      }

      var f = encryptedFieldOf(e.key);
      if (f != null) plain[f] = value;
    }
    return plain;
  }

  @override
  String toString() =>
      'DBEntityFieldsEncryption{tableName: $tableName, encryptedFields: $encryptedFields}';
}
