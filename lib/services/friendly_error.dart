import 'package:supabase_flutter/supabase_flutter.dart';

import 'expense_write_service.dart';
import 'logger_service.dart';

const _generic = 'Something went wrong. Please try again.';

/// Turns any error into one short sentence that is safe to show a user: no
/// exception class names, error codes or JSON. The raw error is logged.
///
/// Messages the app wrote itself (`throw Exception('User not found.')`, or a
/// database `RAISE EXCEPTION`) are passed through as they are.
String friendlyError(Object error, {String fallback = _generic}) {
  LoggerService.warning('Showing friendly error for: $error');

  if (error is AuthException) return _auth(error, fallback);
  if (ExpenseWriteService.isNetworkError(error)) {
    return "Can't reach the server. Check your internet connection and try again.";
  }
  if (error is PostgrestException) return _postgrest(error, fallback);
  if (error is StorageException) return fallback;

  if (error is Exception) {
    final text = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
    return _looksUserWritten(text) ? text : fallback;
  }
  return fallback;
}

String _auth(AuthException e, String fallback) {
  final code = (e.code ?? '').toLowerCase();
  final msg = e.message.toLowerCase();
  bool has(String s) => msg.contains(s) || code.contains(s);

  if (has('invalid_credentials') || has('invalid login credentials')) {
    return 'Incorrect email or password.';
  }
  if (has('email_not_confirmed') || has('email not confirmed')) {
    return 'Please confirm your email first. Check your inbox for the link.';
  }
  if (has('user_already_exists') ||
      has('already registered') ||
      has('already exists')) {
    return 'This email is already registered. Please sign in instead.';
  }
  if (has('same_password') || has('different from the old')) {
    return 'Your new password must be different from the old one.';
  }
  if (has('weak_password') || has('password should be') ||
      has('at least 6')) {
    return 'That password is too weak. Use at least 6 characters.';
  }
  if (has('rate_limit') || has('rate limit') || has('too many') ||
      e.statusCode == '429') {
    return 'Too many attempts. Please wait a minute and try again.';
  }
  if (has('otp_expired') || has('expired') || has('invalid or expired')) {
    return 'That code or link has expired. Please request a new one.';
  }
  if (has('validation_failed') || has('invalid email') ||
      has('unable to validate email')) {
    return 'Please enter a valid email address.';
  }
  if (has('user_not_found') || has('user not found')) {
    return "We couldn't find an account with that email.";
  }
  if (has('signup_disabled') || has('signups not allowed')) {
    return 'Sign-ups are turned off right now.';
  }
  if (has('session_not_found') || has('session_expired') || has('jwt') ||
      has('refresh_token')) {
    return 'Your session has expired. Please sign in again.';
  }
  if (has('over_request_rate_limit')) {
    return 'Too many attempts. Please wait a minute and try again.';
  }
  return fallback;
}

String _postgrest(PostgrestException e, String fallback) {
  final code = e.code ?? '';
  final msg = e.message.toLowerCase();
  if (code == '42501' || msg.contains('row-level security') ||
      msg.contains('permission denied')) {
    return "You don't have permission to do that.";
  }
  if (code == '23505') return 'That already exists.';
  if (code == '23503') return 'That is linked to something that no longer exists.';
  if (code == '23514' || code == '22P02') {
    return 'Some of the details look invalid. Please check and try again.';
  }
  if (code == 'PGRST301' || msg.contains('jwt')) {
    return 'Your session has expired. Please sign in again.';
  }
  // RAISE EXCEPTION in our own functions: written for people.
  if (code == 'P0001' && _looksUserWritten(e.message)) return e.message;
  return fallback;
}

/// Plain sentences are fine to show; anything with code-like noise is not.
bool _looksUserWritten(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 160) return false;
  const noise = [
    'Instance of', 'Exception', 'Error', 'null', 'type \'', 'code:',
    'details:', 'hint:', '{', '}', '#0', 'package:', 'dart:', 'SQL',
    'relation "', 'column "', 'function ', 'JWT',
  ];
  return !noise.any(t.contains);
}
