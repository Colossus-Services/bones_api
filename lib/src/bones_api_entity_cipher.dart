import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pointycastle/api.dart' show AEADParameters, KeyParameter;
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/gcm.dart';

/// The cipher of the `EntityField.encrypted()` fields: a `DBEntityRepository`
/// encrypts their values when storing an entity, and decrypts them when
/// loading it (the entity always holds the plain value).
///
/// - [global]: the cipher used by every `DBEntityRepository` of the isolate.
///   `APIRoot` registers it from its `APIConfig`
///   ([EntityFieldCipherAESGCM.fromConfig], key `entity_field_encryption`).
/// - An encrypted value starts with [prefix]. A stored value without it is a
///   plain value stored before the field was encrypted (or with no cipher, in
///   development): it's loaded as is, and re-encrypted by
///   `DBEntityRepository.encryptPlainFields`.
/// - The `aad` (associated data) binds a value to its field
///   ([fieldAAD]): an encrypted value copied to another field or entity
///   fails to decrypt.
abstract class EntityFieldCipher {
  /// The prefix of an encrypted value.
  static const String prefix = 'enc:';

  /// The [EntityFieldCipher] of the `DBEntityRepository`s of this isolate, or
  /// `null` when none is configured: storing a non-empty encrypted field then
  /// throws an [EntityFieldCipherException] (unless [allowPlainStorage]), and
  /// so does loading an encrypted value.
  static EntityFieldCipher? global;

  /// If `true`, with no [global] cipher a non-empty encrypted field is stored
  /// plain (with a warning) instead of failing. Default: `false` (fail
  /// closed: a process that never configured a cipher, e.g. a script, can't
  /// store a secret in clear). `APIRoot` sets it only in development
  /// (`APIConfig.development`) with no key configured.
  static bool allowPlainStorage = false;

  /// Returns `true` if [value] looks like an encrypted value (starts with
  /// [prefix]). Only a format check: a plain value can start with [prefix]
  /// too (see [isDecryptable]).
  static bool isEncrypted(String? value) =>
      value != null && value.startsWith(prefix);

  /// Returns `true` if [value] is an encrypted value that this cipher
  /// decrypts with [aad]: an [isEncrypted] value that is not just a plain
  /// value starting with [prefix].
  bool isDecryptable(String value, {required String aad}) {
    if (!isEncrypted(value)) return false;
    try {
      decrypt(value, aad: aad);
      return true;
    } on EntityFieldCipherException {
      return false;
    }
  }

  /// The `aad` of the field [fieldName] of the entity [entityName].
  static String fieldAAD(String entityName, String fieldName) =>
      '$entityName.$fieldName';

  /// Encrypts [plain], bound to [aad] (see [fieldAAD]).
  String encrypt(String plain, {required String aad});

  /// Decrypts [value] (an [isEncrypted] value), bound to [aad].
  /// - Throws an [EntityFieldCipherException] if it can't be decrypted
  ///   (unknown key, another [aad], or a corrupted value).
  String decrypt(String value, {required String aad});
}

/// An [EntityFieldCipher] error. Its [message] never has the value
/// (plain or encrypted).
class EntityFieldCipherException implements Exception {
  final String message;

  EntityFieldCipherException(this.message);

  @override
  String toString() => 'EntityFieldCipherException: $message';
}

/// An [EntityFieldCipher] with AES-256-GCM.
///
/// An encrypted value is `enc:v1:<keyId>:<base64url(nonce ‖ ciphertext ‖ tag)>`
/// (a random 12 bytes nonce, a 16 bytes tag):
/// - [currentKeyId]: the key that encrypts.
/// - [keys]: every key that decrypts, by ID. A key rotation adds a new key
///   and makes it the current one; the old one is kept to decrypt the
///   values it encrypted.
class EntityFieldCipherAESGCM extends EntityFieldCipher {
  /// The version of the encrypted value's format.
  static const String formatVersion = 'v1';

  static const int keyLength = 32;
  static const int nonceLength = 12;
  static const int tagLength = 16;

  /// The maximum length of a key ID ([encryptedLength]).
  static const int keyIdMaxLength = 32;

  /// A key ID: it's a part of the encrypted value, separated by `:`.
  static final RegExp _keyIdPattern = RegExp(
    '^[A-Za-z0-9_-]{1,$keyIdMaxLength}\$',
  );

  /// The maximum length of the encrypted value of a value of up to
  /// [plainLength] characters (e.g. a column's size): each character taken
  /// as 4 bytes (its maximum in UTF-8), with the prefix, the longest key ID,
  /// the nonce and the tag, in base64.
  static int encryptedLength(int plainLength) {
    var dataLength = nonceLength + (plainLength * 4) + tagLength;
    var base64Length = ((dataLength + 2) ~/ 3) * 4;
    var prefixLength =
        EntityFieldCipher.prefix.length +
        formatVersion.length +
        1 +
        keyIdMaxLength +
        1;
    return prefixLength + base64Length;
  }

  final Map<String, Uint8List> keys;

  final String currentKeyId;

  final math.Random _random;

  EntityFieldCipherAESGCM({
    required Map<String, Uint8List> keys,
    required this.currentKeyId,
  }) : keys = Map.unmodifiable(keys),
       _random = math.Random.secure() {
    if (keys.isEmpty) {
      throw ArgumentError.value(keys.length, 'keys', 'No keys');
    }

    for (var e in keys.entries) {
      if (!_keyIdPattern.hasMatch(e.key)) {
        throw ArgumentError.value(
          e.key,
          'keys',
          'Invalid key ID (allowed: `A-Z`, `a-z`, `0-9`, `_` and `-`; up to '
              '$keyIdMaxLength characters)',
        );
      }

      // The key itself is never in the error.
      if (e.value.length != keyLength) {
        throw ArgumentError(
          'Invalid length of the key `${e.key}`: ${e.value.length} bytes '
          '(expected: $keyLength bytes, AES-256)',
        );
      }
    }

    if (!keys.containsKey(currentKeyId)) {
      throw ArgumentError.value(
        currentKeyId,
        'currentKeyId',
        'Not one of the `keys`',
      );
    }
  }

  /// The configuration key of [fromConfig] (in an `APIConfig`).
  static const String configKey = 'entity_field_encryption';

  /// An [EntityFieldCipherAESGCM] from a [config]:
  /// ```yaml
  /// entity_field_encryption:
  ///   current: k1
  ///   keys:
  ///     k1: <base64 of 32 random bytes: `openssl rand -base64 32`>
  /// ```
  /// - Throws an [ArgumentError] for an invalid [config].
  factory EntityFieldCipherAESGCM.fromConfig(Map config) {
    var keysConfig = config['keys'];
    if (keysConfig is! Map || keysConfig.isEmpty) {
      throw ArgumentError('`$configKey.keys`: no keys');
    }

    var keys = <String, Uint8List>{};
    for (var e in keysConfig.entries) {
      var keyId = '${e.key}'.trim();
      Uint8List key;
      try {
        key = base64.decode(base64.normalize('${e.value}'.trim()));
      } on FormatException {
        // The key itself is never in the error.
        throw ArgumentError('`$configKey.keys.$keyId`: not a base64 key');
      }
      keys[keyId] = key;
    }

    var current = '${config['current'] ?? ''}'.trim();
    if (current.isEmpty) {
      if (keys.length != 1) {
        throw ArgumentError(
          '`$configKey.current`: required with more than one key',
        );
      }
      current = keys.keys.first;
    }

    return EntityFieldCipherAESGCM(keys: keys, currentKeyId: current);
  }

  @override
  String encrypt(String plain, {required String aad}) {
    var nonce = Uint8List(nonceLength);
    for (var i = 0; i < nonceLength; ++i) {
      nonce[i] = _random.nextInt(256);
    }

    var gcm = _gcm(true, keys[currentKeyId]!, nonce, aad);
    var cipherText = gcm.process(Uint8List.fromList(utf8.encode(plain)));

    var data = Uint8List(nonceLength + cipherText.length)
      ..setAll(0, nonce)
      ..setAll(nonceLength, cipherText);

    var dataBase64 = base64Url.encode(data).replaceAll('=', '');

    return '${EntityFieldCipher.prefix}$formatVersion:$currentKeyId:$dataBase64';
  }

  @override
  String decrypt(String value, {required String aad}) {
    if (!EntityFieldCipher.isEncrypted(value)) {
      throw EntityFieldCipherException('Not an encrypted value (`$aad`)');
    }

    var parts = value.substring(EntityFieldCipher.prefix.length).split(':');
    if (parts.length != 3) {
      throw EntityFieldCipherException('Invalid encrypted value (`$aad`)');
    }

    var version = parts[0];
    if (version != formatVersion) {
      throw EntityFieldCipherException(
        'Unsupported encrypted value version `$version` (`$aad`)',
      );
    }

    var keyId = parts[1];
    var key = keys[keyId];
    if (key == null) {
      throw EntityFieldCipherException(
        'Unknown key `$keyId` (`$aad`): add it to `$configKey.keys`',
      );
    }

    Uint8List data;
    try {
      data = base64Url.decode(base64Url.normalize(parts[2]));
    } on FormatException {
      throw EntityFieldCipherException('Invalid encrypted value (`$aad`)');
    }

    if (data.length < nonceLength + tagLength) {
      throw EntityFieldCipherException('Invalid encrypted value (`$aad`)');
    }

    var nonce = Uint8List.sublistView(data, 0, nonceLength);
    var cipherText = Uint8List.sublistView(data, nonceLength);

    var gcm = _gcm(false, key, nonce, aad);

    try {
      var plain = gcm.process(cipherText);
      return utf8.decode(plain);
    } catch (_) {
      // A wrong key or `aad`, or a corrupted value: the tag doesn't match.
      throw EntityFieldCipherException(
        "Can't decrypt the value (`$aad`, key `$keyId`)",
      );
    }
  }

  static GCMBlockCipher _gcm(
    bool forEncryption,
    Uint8List key,
    Uint8List nonce,
    String aad,
  ) => GCMBlockCipher(AESEngine())
    ..init(
      forEncryption,
      AEADParameters(
        KeyParameter(key),
        tagLength * 8,
        nonce,
        Uint8List.fromList(utf8.encode(aad)),
      ),
    );

  @override
  String toString() =>
      'EntityFieldCipherAESGCM{currentKeyId: $currentKeyId, keys: ${keys.keys.toList()}}';
}
