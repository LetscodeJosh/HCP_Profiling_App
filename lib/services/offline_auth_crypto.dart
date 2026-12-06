import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Cryptographic utilities for the SQLite Offline Login Credential Vault.
/// Uses RFC 8018 PBKDF2-HMAC-SHA256 with cryptographically random 128-bit salts
/// and constant-time digest comparison so plaintext passwords are NEVER stored at rest.
class OfflineAuthCrypto {
  OfflineAuthCrypto._();

  static const String algorithmName = 'PBKDF2-HMAC-SHA256';
  static const int productionIterations = 100000;
  static const int saltLengthBytes = 16;
  static const int derivedKeyLengthBytes = 32;

  /// Optional test override to keep VM unit tests fast while preserving production strength.
  @visibleForTesting
  static int? iterationsOverrideForTesting;

  static int get activeIterations => iterationsOverrideForTesting ?? productionIterations;

  /// Generates a 16-byte cryptographically secure random salt (base64-encoded).
  static String generateSaltBase64() {
    final rng = Random.secure();
    final bytes = Uint8List(saltLengthBytes);
    for (int i = 0; i < saltLengthBytes; i++) {
      bytes[i] = rng.nextInt(256);
    }
    return base64Encode(bytes);
  }

  /// Derives a 256-bit PBKDF2-HMAC-SHA256 password verifier (runs off the UI thread when > 5,000 iterations).
  static Future<({String hashBase64, String saltBase64, int iterations})> hashPassword(
    String password, {
    String? saltBase64,
    int? iterations,
  }) async {
    final effectiveSalt = saltBase64 ?? generateSaltBase64();
    final effectiveIterations = iterations ?? activeIterations;
    final params = <String, dynamic>{
      'password': password,
      'salt': effectiveSalt,
      'iterations': effectiveIterations,
    };

    final String derived = effectiveIterations > 5000
        ? await compute(_derivePbkdf2Base64, params)
        : _derivePbkdf2Base64(params);

    return (
      hashBase64: derived,
      saltBase64: effectiveSalt,
      iterations: effectiveIterations,
    );
  }

  /// Constant-time PBKDF2-HMAC-SHA256 password verification.
  static Future<bool> verifyPassword({
    required String password,
    required String expectedHashBase64,
    required String saltBase64,
    required int iterations,
  }) async {
    if (expectedHashBase64.isEmpty || saltBase64.isEmpty || iterations <= 0) {
      return false;
    }
    try {
      final computed = await hashPassword(
        password,
        saltBase64: saltBase64,
        iterations: iterations,
      );
      final a = base64Decode(computed.hashBase64);
      final b = base64Decode(expectedHashBase64);
      return constantTimeEquals(a, b);
    } catch (_) {
      return false;
    }
  }

  /// Constant-time byte array comparison resistant to timing side-channels.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Top-level isolate-safe RFC 8018 PBKDF2-HMAC-SHA256 derivation (single 32-byte SHA-256 block).
String _derivePbkdf2Base64(Map<String, dynamic> params) {
  final String password = params['password'] as String;
  final Uint8List salt = base64Decode(params['salt'] as String);
  final int iterations = params['iterations'] as int;

  final hmac = Hmac(sha256, utf8.encode(password));
  // Block index 1 (big-endian 4 bytes) produces 32 bytes (exact SHA-256 output length)
  final block1Input = Uint8List(salt.length + 4);
  block1Input.setAll(0, salt);
  block1Input[salt.length] = 0;
  block1Input[salt.length + 1] = 0;
  block1Input[salt.length + 2] = 0;
  block1Input[salt.length + 3] = 1;

  List<int> u = hmac.convert(block1Input).bytes;
  final result = Uint8List.fromList(u);

  for (int i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (int j = 0; j < result.length; j++) {
      result[j] ^= u[j];
    }
  }

  return base64Encode(result);
}
