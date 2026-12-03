// Non-web platforms: there is no browser storage; the token stays in memory (see AuthService).

String? readWebToken() => null;

void writeWebToken(String token) {}

void clearWebToken() {}
