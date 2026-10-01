import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The lowercase hex SHA-256 of [bytes] — 64 characters.
///
/// The product's **one** hash. Two things key on it and both need the same
/// answer for the same input on every platform: a D21 asset's identity, which
/// is the hash of its exact stored bytes (format spec §5.6), and a script's
/// source hash, which the D32 §6.1 AST cache and the §7.6 run record key on.
/// It lives in core because both callers are here or below core's consumers,
/// and a hash computed in two packages is two hashes the day one of them
/// changes its encoding.
String webworkSha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// [webworkSha256Hex] over the UTF-8 encoding of [text].
String webworkSha256OfText(String text) => webworkSha256Hex(utf8.encode(text));
