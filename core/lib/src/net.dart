import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Shared HTTP client; tests replace it with a MockClient.
http.Client httpClient = http.Client();

/// Lower-case hex SHA-256 of [bytes].
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();
