// Web: keep the API token in sessionStorage, not localStorage.
// sessionStorage survives a page refresh but is wiped when the tab or browser is closed,
// so a token is not left behind on a shared computer.

import 'package:web/web.dart' as web;

const _key = 'cage_auth_token';

String? readWebToken() {
  try {
    final v = web.window.sessionStorage.getItem(_key);
    return (v == null || v.isEmpty) ? null : v;
  } catch (_) {
    return null;
  }
}

void writeWebToken(String token) {
  try {
    web.window.sessionStorage.setItem(_key, token);
  } catch (_) {}
}

void clearWebToken() {
  try {
    web.window.sessionStorage.removeItem(_key);
  } catch (_) {}
}
