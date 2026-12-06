import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/services/friendly_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('wrong password', () {
    expect(
        friendlyError(const AuthException('Invalid login credentials',
            statusCode: '400', code: 'invalid_credentials')),
        'Incorrect email or password.');
  });

  test('unconfirmed email, existing account, rate limit, expired', () {
    expect(friendlyError(const AuthException('Email not confirmed')),
        contains('confirm your email'));
    expect(friendlyError(const AuthException('User already registered')),
        contains('already registered'));
    expect(
        friendlyError(const AuthException('x', code: 'over_email_send_rate_limit')),
        contains('Too many attempts'));
    expect(friendlyError(const AuthException('Invalid or expired recovery code')),
        contains('expired'));
  });

  test('unknown auth errors never leak the raw text', () {
    final m = friendlyError(const AuthException('weird_internal_thing_42'));
    expect(m, 'Something went wrong. Please try again.');
  });

  test('network problems', () {
    expect(friendlyError(TimeoutException('x')), contains('internet'));
  });

  test('database errors', () {
    expect(
        friendlyError(const PostgrestException(
            message: 'new row violates row-level security policy',
            code: '42501')),
        contains('permission'));
    expect(
        friendlyError(const PostgrestException(
            message: 'duplicate key value violates unique constraint "x"',
            code: '23505')),
        'That already exists.');
    expect(
        friendlyError(const PostgrestException(
            message: 'Shares must add up to the total', code: 'P0001')),
        'Shares must add up to the total');
    expect(
        friendlyError(const PostgrestException(
            message: 'relation "foo" does not exist', code: '42P01')),
        'Something went wrong. Please try again.');
  });

  test('app-written exceptions pass through, technical ones do not', () {
    expect(friendlyError(Exception('User not found.')), 'User not found.');
    expect(friendlyError(Exception('type \'Null\' is not a subtype of String')),
        'Something went wrong. Please try again.');
    expect(friendlyError(StateError('bad')),
        'Something went wrong. Please try again.');
  });
}
