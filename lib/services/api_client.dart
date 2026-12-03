import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// Every call to the backend's /api/* (except login) goes through here, so each request
/// carries `Authorization: Bearer <token>`. If the server answers 401 to a request that had a
/// token, the session is over (expired, revoked, or not an admin): we log out and
/// [AuthService.onSessionExpired] sends the app back to the login screen.
class ApiClient {
  ApiClient._();

  static Future<http.Response> get(String url, {Duration? timeout}) =>
      _send((headers) => http.get(Uri.parse(url), headers: headers), timeout: timeout);

  static Future<http.Response> post(String url, {Object? json}) => _send(
        (headers) => http.post(Uri.parse(url), headers: headers, body: json == null ? null : jsonEncode(json)),
        json: json != null,
      );

  static Future<http.Response> patch(String url, {Object? json}) => _send(
        (headers) => http.patch(Uri.parse(url), headers: headers, body: json == null ? null : jsonEncode(json)),
        json: json != null,
      );

  static Future<http.Response> delete(String url) =>
      _send((headers) => http.delete(Uri.parse(url), headers: headers));

  static Future<http.Response> _send(
    Future<http.Response> Function(Map<String, String> headers) request, {
    bool json = false,
    Duration? timeout,
  }) async {
    final headers = await AuthService.instance.authHeaders();
    if (json) headers['Content-Type'] = 'application/json';
    var future = request(headers);
    if (timeout != null) future = future.timeout(timeout);
    final res = await future;
    if (res.statusCode == 401 && headers.containsKey('Authorization')) {
      await AuthService.instance.handleUnauthorized();
    }
    return res;
  }
}
