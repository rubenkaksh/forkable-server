import 'package:serverpod/serverpod.dart';

import '../errors/app_exceptions.dart';

/// Returns the authenticated user's identifier (UUID string under the
/// Serverpod 4 modular-auth stack) or throws [UnauthorizedException].
///
/// Use this at the top of every endpoint that requires a caller identity.
/// Never trust the client for authorization (plan §16).
String requireAuthenticatedUser(Session session) {
  final auth = session.authenticated;
  if (auth == null) {
    throw UnauthorizedException();
  }
  return auth.userIdentifier;
}

/// Fixed identity for unauthenticated calls in development only.
const devUserId = 'dev-user';

/// Like [requireAuthenticatedUser], but in the development run mode an
/// unauthenticated caller acts as [devUserId], so the app is usable without
/// signing in. Temporary (user request 2026-09-25); staging, production and
/// tests still require authentication.
String requireUserOrDevUser(Session session) {
  if (session.authenticated == null &&
      session.serverpod.runMode == ServerpodRunMode.development) {
    return devUserId;
  }
  return requireAuthenticatedUser(session);
}
