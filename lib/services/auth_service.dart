import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'session_service.dart';
import 'friendly_error.dart';

class AuthService {
  final SupabaseClient? _client;
  AuthService([this._client]);

  SupabaseClient get supabase => _client ?? Supabase.instance.client;

  // Sign out function
  Future<void> signOut(BuildContext context) async {
    try {
      // SessionService clears every account-scoped cache and provider.
      await SessionService.instance.signOut();

      // Clear navigation stack and go to splash screen
      if (context.mounted) {
        Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error signing out: ${friendlyError(e)}')),
        );
      }
    }
  }

  /// Sends a password reset email using Supabase Auth.
  Future<void> sendPasswordResetEmail(String email) async {
    await supabase.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: kIsWeb ? null : 'io.supabase.shaire://reset-password/',
    );
  }

  /// Verifies an OTP recovery code and sets a new password.
  Future<void> verifyRecoveryCodeAndResetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final response = await supabase.auth.verifyOTP(
      email: email.trim(),
      token: code.trim(),
      type: OtpType.recovery,
    );
    if (response.session == null && response.user == null) {
      throw const AuthException('Invalid or expired recovery code');
    }
    await supabase.auth.updateUser(
      UserAttributes(password: newPassword),
    );
  }

  /// Updates the user's password (e.g. after arriving via password recovery link).
  Future<void> updatePassword(String newPassword) async {
    await supabase.auth.updateUser(
      UserAttributes(password: newPassword),
    );
  }
}
