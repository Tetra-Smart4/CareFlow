import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/supabase_config.dart';
import '../core/utils/phone_utils.dart';
import '../repositories/auth_repository.dart';
import 'notification_service.dart';
import 'offline_sync_service.dart';

class AuthResult {
  final bool success;
  final String? error;
  final String? destinationRoute;
  final Object? destinationArgs;
  final bool requiresEmailConfirmation;

  const AuthResult({
    required this.success,
    this.error,
    this.destinationRoute,
    this.destinationArgs,
    this.requiresEmailConfirmation = false,
  });
}

class AuthService {
  final AuthRepository _repo = AuthRepository();

  SupabaseClient get _client => Supabase.instance.client;

  static const String genericInvalidCredentialsMessage =
      'Invalid email/phone number or password.';

  static String normalizeEmail(String email) => email.trim().toLowerCase();

  static String? normalizePhone(String? phone) =>
      PhoneUtils.normalizePhoneIn(phone);

  static bool looksLikePhone(String raw) => PhoneUtils.looksLikePhone(raw);

  static bool looksLikeEmail(String raw) => PhoneUtils.looksLikeEmail(raw);

  static bool isDuplicatePhoneError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('idx_uq_profiles_phone_normalized') ||
        lower.contains('phone_normalized') ||
        (lower.contains('23505') && lower.contains('phone')) ||
        (lower.contains('duplicate key') && lower.contains('phone')) ||
        lower.contains('mobile number is already');
  }

  static String friendlyRegistrationError(
    Object error, {
    bool hasPhone = false,
  }) {
    if (isDuplicatePhoneError(error)) {
      return 'This mobile number is already registered with another CareFlow account. Please log in with it or use a different number.';
    }
    if (error is AuthException) {
      final lower = error.message.trim().toLowerCase();
      if (lower.contains('database error saving new user') && hasPhone) {
        return 'Could not create account. This mobile number may already be registered with another CareFlow account — try logging in with it instead.';
      }
      return friendlyAuthError(error);
    }
    if (error is PostgrestException) {
      final lower = '${error.code ?? ''} ${error.message}'.toLowerCase();
      if (lower.contains('23505') &&
          (lower.contains('phone') || lower.contains('mobile'))) {
        return 'This mobile number is already registered with another CareFlow account. Please log in with it or use a different number.';
      }
      return error.message.trim().isNotEmpty
          ? error.message.trim()
          : 'Could not save your account details. Please try again.';
    }
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    return text.isNotEmpty
        ? text
        : 'Unable to create account. Please try again.';
  }

  static String friendlyAuthError(AuthException e) {
    final raw = e.message.trim();
    final lower = raw.toLowerCase();
    if (isDuplicatePhoneError(raw)) {
      return 'This mobile number is already registered with another CareFlow account. Please log in with it or use a different number.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Your email is not confirmed yet. Please verify your email inbox first, then log in.';
    }
    if (lower.contains('invalid login credentials') ||
        lower.contains('invalid_credentials')) {
      return 'Invalid email/phone number or password ($raw). Please double-check your details or confirm your email if you just signed up.';
    }
    if (lower.contains('user already registered')) {
      return 'An account with this email is already registered. Please log in instead.';
    }
    if (lower.contains('rate limit') || lower.contains('too many requests')) {
      return 'Too many attempts ($raw). Please wait a moment and try again.';
    }
    return raw.isNotEmpty ? raw : 'Authentication failed. Please try again.';
  }

  Future<bool> signIn(String email, String password) async {
    if (!SupabaseConfig.isConfigured) return true;
    await _repo.signIn(email, password);
    return true;
  }

  Future<bool> signUp(String email, String password) async {
    if (!SupabaseConfig.isConfigured) return true;
    await _repo.signUp(email, password);
    return true;
  }

  Future<void> signOut() async {
    String? userId;
    try {
      userId = currentUser?.id;
    } catch (_) {}
    try {
      await NotificationService.instance.clearCurrentDeviceToken();
    } catch (_) {}
    if (userId != null && userId.isNotEmpty) {
      try {
        await OfflineSyncService.instance.clearUserCacheOnSignOut(userId);
      } catch (_) {}
    }
    if (SupabaseConfig.isConfigured) await _repo.signOut();
  }

  User? get currentUser {
    if (!SupabaseConfig.isConfigured) return null;
    try {
      return _repo.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// Signs in a user with either Email OR Phone number + Password.
  ///
  /// - Email inputs authenticate directly via Supabase `signInWithPassword`.
  /// - Phone inputs call the zero-SMS `careflow-auth-login` Edge Function and
  ///   hydrate the persistent local Supabase session with `setSession(...)`
  ///   so offline-first startup continues working seamlessly.
  Future<AuthResult> login({
    String? email,
    String? identifier,
    required String password,
    String? expectedRole,
  }) async {
    try {
      final rawIdentifier = (identifier ?? email ?? '').trim();
      if (rawIdentifier.isEmpty || password.isEmpty) {
        return const AuthResult(
          success: false,
          error: genericInvalidCredentialsMessage,
        );
      }

      User? user;
      if (rawIdentifier.contains('@')) {
        if (!PhoneUtils.looksLikeEmail(rawIdentifier)) {
          return const AuthResult(
            success: false,
            error: genericInvalidCredentialsMessage,
          );
        }
        final authResponse = await _repo.signIn(
          normalizeEmail(rawIdentifier),
          password,
        );
        user = authResponse.user;
      } else if (PhoneUtils.looksLikePhone(rawIdentifier)) {
        final normalizedPhone = PhoneUtils.normalizePhoneIn(rawIdentifier);
        if (normalizedPhone == null) {
          return const AuthResult(
            success: false,
            error: genericInvalidCredentialsMessage,
          );
        }

        final fnRes = await _client.functions
            .invoke(
              'careflow-auth-login',
              body: {
                'identifier': normalizedPhone,
                'password': password,
              },
            )
            .timeout(const Duration(seconds: 15));

        final data = fnRes.data;
        if (data is! Map) {
          return const AuthResult(
            success: false,
            error: genericInvalidCredentialsMessage,
          );
        }

        final refreshToken = (data['refresh_token'] ?? '').toString().trim();
        if (refreshToken.isEmpty) {
          return AuthResult(
            success: false,
            error: (data['error'] ?? genericInvalidCredentialsMessage)
                .toString(),
          );
        }

        final hydrated = await _client.auth.setSession(refreshToken);
        user = hydrated.user ?? _client.auth.currentUser;
      } else {
        return const AuthResult(
          success: false,
          error: genericInvalidCredentialsMessage,
        );
      }

      if (user == null) {
        return const AuthResult(
          success: false,
          error: 'Login succeeded, but no authenticated user was returned.',
        );
      }

      var profile = await _client
          .from('profiles')
          .select('id, full_name, role, clinic_name, status')
          .eq('id', user.id)
          .maybeSingle();

      if (profile == null) {
        await _provisionProfileFromMetadata(user);
        profile = await _client
            .from('profiles')
            .select('id, full_name, role, clinic_name, status')
            .eq('id', user.id)
            .maybeSingle();
      }

      if (profile == null) {
        await _client.auth.signOut();
        return const AuthResult(
          success: false,
          error: 'Your account profile was not found. Please contact the clinic or platform administrator.',
        );
      }

      final databaseRole = profile['role']?.toString().trim().toLowerCase();
      if (databaseRole == 'platform_admin') {
        await _client.auth.signOut();
        return const AuthResult(
          success: false,
          error: 'Platform Administrator sign-in is disabled in the public CareFlow app.',
        );
      }

      final normalizedDbRole = databaseRole == 'admin'
          ? 'clinic'
          : databaseRole;
      final normalizedExpected = expectedRole == 'admin'
          ? 'clinic'
          : expectedRole?.trim().toLowerCase();

      const validPublicRoles = {
        'patient',
        'doctor',
        'clinic',
        'family',
        'staff',
      };
      if (normalizedDbRole == null ||
          !validPublicRoles.contains(normalizedDbRole)) {
        await _client.auth.signOut();
        return const AuthResult(
          success: false,
          error:
              'This account has an unrecognized role. Please contact support.',
        );
      }

      if (normalizedExpected != null &&
          normalizedExpected.isNotEmpty &&
          normalizedExpected != normalizedDbRole) {
        await _client.auth.signOut();
        final actualLabel = _roleDisplayLabel(normalizedDbRole);
        final expectedLabel = _roleDisplayLabel(normalizedExpected);
        return AuthResult(
          success: false,
          error:
              'This account is registered as $actualLabel, not $expectedLabel.',
        );
      }

      if (normalizedDbRole == 'doctor') {
        final docStatus = await getDoctorApprovalStatus(user.id);
        if (docStatus != 'approved') {
          await _client.auth.signOut();
          if (docStatus == 'rejected' || docStatus == 'suspended') {
            return AuthResult(
              success: false,
              error:
                  'Your doctor account is $docStatus by Platform Administration. Please contact support.',
            );
          }
          return const AuthResult(
            success: false,
            error: 'Your doctor account is awaiting Platform Admin approval. You can log in once approved.',
          );
        }
      }

      if (normalizedDbRole == 'patient') {
        final pStatus = await getProfileStatus(user.id);
        if (pStatus == 'suspended' || pStatus == 'rejected') {
          await _client.auth.signOut();
          return AuthResult(
            success: false,
            error: 'Your account has been $pStatus by Platform Administration.',
          );
        }
      }

      final destination = await resolveRouteForRole(
        userId: user.id,
        role: databaseRole,
      );

      Object? destinationArgs;
      if (destination == '/clinic/rejected') {
        try {
          final clinic = await _client
              .from('clinics')
              .select('status, rejection_reason')
              .eq('id', user.id)
              .maybeSingle();
          final reason = clinic?['rejection_reason']?.toString().trim();
          final status = clinic?['status']?.toString().trim().toLowerCase();
          if (reason != null && reason.isNotEmpty) {
            destinationArgs = reason;
          } else if (status == 'suspended') {
            destinationArgs = 'Your clinic account has been suspended by platform administration.';
          }
        } catch (_) {}
      }

      try {
        await NotificationService.instance.onUserAuthenticated(user.id);
      } catch (_) {}

      return AuthResult(
        success: true,
        destinationRoute: destination,
        destinationArgs: destinationArgs,
      );
    } on FunctionException catch (e) {
      if (e.status == 400 || e.status == 401 || e.status == 403) {
        return const AuthResult(
          success: false,
          error: genericInvalidCredentialsMessage,
        );
      }
      final details = e.details;
      final serverMsg = details is Map
          ? (details['error'] ?? '').toString().trim()
          : '';
      return AuthResult(
        success: false,
        error: serverMsg.isNotEmpty
            ? serverMsg
            : 'Unable to sign in right now. Please try again.',
      );
    } on AuthException catch (e) {
      return AuthResult(success: false, error: friendlyAuthError(e));
    } catch (e) {
      return AuthResult(
        success: false,
        error: 'Unable to sign in: ${e.toString()}',
      );
    }
  }

  String _roleDisplayLabel(String role) {
    switch (role) {
      case 'clinic':
        return 'Clinic';
      case 'doctor':
        return 'Doctor';
      case 'family':
        return 'Family';
      case 'staff':
        return 'Staff';
      default:
        return 'Patient';
    }
  }

  Future<void> _provisionProfileFromMetadata(User user) async {
    final meta = user.userMetadata ?? const <String, dynamic>{};
    final metaRole = meta['role']?.toString().trim().toLowerCase() ?? '';
    if (metaRole != 'patient' && metaRole != 'clinic') {
      return;
    }

    final cleanEmail = normalizeEmail(user.email ?? '');
    final fullName = (meta['full_name']?.toString().trim().isNotEmpty == true)
        ? meta['full_name'].toString().trim()
        : (metaRole == 'clinic' ? 'Clinic Administrator' : 'Patient');
    final phone = meta['phone']?.toString().trim();
    final city = meta['city']?.toString().trim();
    final address = meta['address']?.toString().trim();
    final clinicName = meta['clinic_name']?.toString().trim();

    if (metaRole == 'patient') {
      await _upsertPatientRecords(
        userId: user.id,
        email: cleanEmail,
        fullName: fullName,
        phone: phone ?? '',
        address: address,
        city: city,
      );
    } else if (metaRole == 'clinic') {
      await _upsertClinicRecords(
        userId: user.id,
        email: cleanEmail,
        clinicName: (clinicName != null && clinicName.isNotEmpty)
            ? clinicName
            : fullName,
        contactName:
            meta['contact_person']?.toString().trim().isNotEmpty == true
            ? meta['contact_person'].toString().trim()
            : fullName,
        phone: phone ?? '',
        address: address,
        city: city,
        clinicType: meta['clinic_type']?.toString(),
        licenseNumber: (meta['registration_number'] ?? meta['license_number'])
            ?.toString(),
        specialties: meta['specialties']?.toString(),
        about: meta['description']?.toString(),
        latitude: (meta['latitude'] as num?)?.toDouble(),
        longitude: (meta['longitude'] as num?)?.toDouble(),
      );
    }
  }

  /// Registers a patient account and immediately provisions `profiles` (role='patient')
  /// and `patients` rows when an active session is returned.
  Future<AuthResult> registerPatient({
    required String email,
    required String password,
    required String fullName,
    String phone = '',
    DateTime? dateOfBirth,
    String? gender,
    String? address,
    String? city,
    String? state,
    String? pincode,
    double? latitude,
    double? longitude,
    String? locationSummary,
  }) async {
    try {
      final cleanEmail = normalizeEmail(email);
      final cleanFullName = fullName.trim();
      final rawPhone = phone.trim();
      final normalizedPhone = PhoneUtils.normalizePhoneIn(rawPhone);
      final cleanPhone = normalizedPhone ?? rawPhone;
      final effectiveAddress =
          (locationSummary != null && locationSummary.trim().isNotEmpty)
          ? locationSummary.trim()
          : address?.trim();

      final res = await _repo.signUp(
        cleanEmail,
        password,
        data: {
          'full_name': cleanFullName,
          'role': 'patient',
          if (cleanPhone.isNotEmpty) 'phone': cleanPhone,
          'phone_normalized': ?normalizedPhone,
          if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
          if (effectiveAddress != null && effectiveAddress.isNotEmpty)
            'address': effectiveAddress,
          'latitude': ?latitude,
          'longitude': ?longitude,
        },
      );

      final user = res.user;
      if (user == null) {
        return const AuthResult(
          success: false,
          error: 'Signup completed without a user record.',
        );
      }

      if (res.session != null) {
        await _upsertPatientRecords(
          userId: user.id,
          email: cleanEmail,
          fullName: cleanFullName,
          phone: cleanPhone,
          dateOfBirth: dateOfBirth,
          gender: gender,
          address: effectiveAddress,
          city: city,
          state: state,
          pincode: pincode,
        );
        try {
          await NotificationService.instance.onUserAuthenticated(user.id);
        } catch (_) {}
        return const AuthResult(
          success: true,
          destinationRoute: '/patient/dashboard',
          requiresEmailConfirmation: false,
        );
      }

      return const AuthResult(
        success: true,
        destinationRoute: '/auth/patient-login',
        requiresEmailConfirmation: true,
      );
    } on AuthException catch (e) {
      return AuthResult(
        success: false,
        error: friendlyRegistrationError(e, hasPhone: phone.trim().isNotEmpty),
      );
    } on PostgrestException catch (e) {
      return AuthResult(
        success: false,
        error: friendlyRegistrationError(e, hasPhone: phone.trim().isNotEmpty),
      );
    } catch (e) {
      return AuthResult(
        success: false,
        error: friendlyRegistrationError(e, hasPhone: phone.trim().isNotEmpty),
      );
    }
  }

  Future<void> _upsertPatientRecords({
    required String userId,
    required String email,
    required String fullName,
    String phone = '',
    DateTime? dateOfBirth,
    String? gender,
    String? address,
    String? city,
    String? state,
    String? pincode,
  }) async {
    final dobStr = dateOfBirth == null
        ? null
        : '${dateOfBirth.year.toString().padLeft(4, '0')}-${dateOfBirth.month.toString().padLeft(2, '0')}-${dateOfBirth.day.toString().padLeft(2, '0')}';
    final rawPhone = phone.trim();
    final normalizedPhone = PhoneUtils.normalizePhoneIn(rawPhone);
    final effectivePhone = normalizedPhone ?? rawPhone;

    final profilePayload = <String, dynamic>{
      'id': userId,
      'full_name': fullName.trim(),
      'email': email,
      'role': 'patient',
      'status': 'active',
      if (effectivePhone.isNotEmpty) 'phone': effectivePhone,
      'phone_normalized': ?normalizedPhone,
      'date_of_birth': ?dobStr,
      if (gender != null && gender.trim().isNotEmpty) 'gender': gender.trim(),
      if (address != null && address.trim().isNotEmpty)
        'address': address.trim(),
      if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
      if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
      if (pincode != null && pincode.trim().isNotEmpty)
        'pincode': pincode.trim(),
    };

    try {
      await _client.from('profiles').upsert(profilePayload);
    } catch (e) {
      if (isDuplicatePhoneError(e)) rethrow;
      try {
        await _client.from('profiles').upsert({
          'id': userId,
          'full_name': fullName.trim(),
          'email': email,
          'role': 'patient',
          'status': 'active',
          if (effectivePhone.isNotEmpty) 'phone': effectivePhone,
          if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        });
      } catch (inner) {
        if (isDuplicatePhoneError(inner)) rethrow;
      }
    }

    try {
      await _client.from('patients').upsert({'id': userId});
    } catch (_) {}
  }

  /// Registers a clinic account with `clinics.status = 'pending'` awaiting platform admin approval.
  Future<AuthResult> registerClinic({
    required String email,
    required String password,
    required String clinicName,
    required String contactName,
    required String phone,
    String? address,
    String? city,
    String? state,
    String? pincode,
    String? clinicType,
    String? about,
    String? licenseNumber,
    String? operatingHours,
    String? specialties,
    double? latitude,
    double? longitude,
    String? locationSummary,
  }) async {
    try {
      final cleanEmail = normalizeEmail(email);
      final cleanClinic = clinicName.trim();
      final cleanContact = contactName.trim();
      final rawPhone = phone.trim();
      final normalizedPhone = PhoneUtils.normalizePhoneIn(rawPhone);
      final cleanPhone = normalizedPhone ?? rawPhone;
      final effectiveAddress =
          (locationSummary != null &&
              locationSummary.trim().isNotEmpty &&
              (address == null || address.trim().isEmpty))
          ? locationSummary.trim()
          : address?.trim();

      final detailsParts = <String>[
        if (licenseNumber != null && licenseNumber.trim().isNotEmpty)
          'License: ${licenseNumber.trim()}',
        if (operatingHours != null && operatingHours.trim().isNotEmpty)
          'Hours: ${operatingHours.trim()}',
        if (specialties != null && specialties.trim().isNotEmpty)
          'Specialties: ${specialties.trim()}',
        if (about != null && about.trim().isNotEmpty) about.trim(),
      ];
      final combinedDescription = detailsParts.join(' | ');

      final res = await _repo.signUp(
        cleanEmail,
        password,
        data: {
          'full_name': cleanContact,
          'contact_person': cleanContact,
          'clinic_name': cleanClinic,
          'role': 'clinic',
          if (cleanPhone.isNotEmpty) 'phone': cleanPhone,
          'phone_normalized': ?normalizedPhone,
          if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
          if (effectiveAddress != null && effectiveAddress.isNotEmpty)
            'address': effectiveAddress,
          if (licenseNumber != null && licenseNumber.trim().isNotEmpty)
            'registration_number': licenseNumber.trim(),
          if (specialties != null && specialties.trim().isNotEmpty)
            'specialties': specialties.trim(),
          if (clinicType != null && clinicType.trim().isNotEmpty)
            'clinic_type': clinicType.trim(),
          if (combinedDescription.isNotEmpty)
            'description': combinedDescription,
          'latitude': ?latitude,
          'longitude': ?longitude,
        },
      );

      final user = res.user;
      if (user == null) {
        return const AuthResult(
          success: false,
          error: 'Clinic registration did not return a user record.',
        );
      }

      if (res.session != null) {
        await _upsertClinicRecords(
          userId: user.id,
          email: cleanEmail,
          clinicName: cleanClinic,
          contactName: cleanContact,
          phone: cleanPhone,
          address: effectiveAddress,
          city: city,
          state: state,
          pincode: pincode,
          clinicType: clinicType,
          licenseNumber: licenseNumber,
          specialties: specialties,
          about: combinedDescription,
          latitude: latitude,
          longitude: longitude,
        );
        return const AuthResult(
          success: true,
          destinationRoute: '/clinic/pending',
          requiresEmailConfirmation: false,
        );
      }

      return const AuthResult(
        success: true,
        destinationRoute: '/auth/admin-login',
        requiresEmailConfirmation: true,
      );
    } on AuthException catch (e) {
      return AuthResult(
        success: false,
        error: friendlyRegistrationError(e, hasPhone: phone.trim().isNotEmpty),
      );
    } on PostgrestException catch (e) {
      return AuthResult(
        success: false,
        error: friendlyRegistrationError(e, hasPhone: phone.trim().isNotEmpty),
      );
    } catch (e) {
      return AuthResult(
        success: false,
        error: friendlyRegistrationError(e, hasPhone: phone.trim().isNotEmpty),
      );
    }
  }

  Future<void> _upsertClinicRecords({
    required String userId,
    required String email,
    required String clinicName,
    required String contactName,
    required String phone,
    String? address,
    String? city,
    String? state,
    String? pincode,
    String? clinicType,
    String? licenseNumber,
    String? specialties,
    String? about,
    double? latitude,
    double? longitude,
  }) async {
    final cleanContact = contactName.trim();
    final cleanClinic = clinicName.trim();
    final cleanPhone = phone.trim();
    final cleanHex = userId.replaceAll('-', '').toUpperCase();
    final clinicCode =
        'CLN-${cleanHex.length >= 8 ? cleanHex.substring(0, 8) : cleanHex}';

    final profilePayload = <String, dynamic>{
      'id': userId,
      'full_name': cleanContact,
      'email': email,
      'role': 'clinic',
      'clinic_name': cleanClinic,
      'status': 'pending',
      if (cleanPhone.isNotEmpty) 'phone': cleanPhone,
      if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
      if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
      if (pincode != null && pincode.trim().isNotEmpty)
        'pincode': pincode.trim(),
    };

    try {
      await _client.from('profiles').upsert(profilePayload);
    } on PostgrestException catch (_) {
      // Fallback if optional profile columns aren't present on an older schema
      await _client.from('profiles').upsert({
        'id': userId,
        'full_name': cleanContact,
        'email': email,
        'role': 'clinic',
        'clinic_name': cleanClinic,
        'status': 'pending',
        if (cleanPhone.isNotEmpty) 'phone': cleanPhone,
      });
    }

    final clinicPayload = <String, dynamic>{
      'id': userId,
      'clinic_id': clinicCode,
      'owner_id': userId,
      'user_id': userId,
      'name': cleanClinic,
      'contact_person': cleanContact,
      'email': email,
      'phone': cleanPhone,
      'status': 'pending',
      'is_approved': false,
      if (address != null && address.trim().isNotEmpty)
        'address': address.trim(),
      if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
      if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
      if (pincode != null && pincode.trim().isNotEmpty)
        'pincode': pincode.trim(),
      if (licenseNumber != null && licenseNumber.trim().isNotEmpty)
        'registration_number': licenseNumber.trim(),
      if (specialties != null && specialties.trim().isNotEmpty)
        'specialties': specialties.trim(),
      if (clinicType != null && clinicType.trim().isNotEmpty)
        'clinic_type': clinicType.trim(),
      if (about != null && about.trim().isNotEmpty) 'description': about.trim(),
      'latitude': ?latitude,
      'longitude': ?longitude,
    };

    try {
      await _client.from('clinics').upsert(clinicPayload);
    } on PostgrestException catch (_) {
      // Fallback if newer optional columns haven't been pushed yet, still surfacing any real RLS/DB error
      await _client.from('clinics').upsert({
        'id': userId,
        'clinic_id': clinicCode,
        'name': cleanClinic,
        'email': email,
        'phone': cleanPhone,
        'status': 'pending',
        if (address != null && address.trim().isNotEmpty)
          'address': address.trim(),
        if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        if (clinicType != null && clinicType.trim().isNotEmpty)
          'clinic_type': clinicType.trim(),
        if (about != null && about.trim().isNotEmpty)
          'description': about.trim(),
        'latitude': ?latitude,
        'longitude': ?longitude,
      });
    }

    // Best-effort notification insert for platform_admin accounts (primary trigger also handles this atomically)
    try {
      await _client.rpc(
        'careflow_notify_pending_clinic',
        params: {'p_clinic_id': userId},
      );
    } catch (_) {
      // Non-fatal: PostgreSQL AFTER INSERT trigger already inserts notifications under SECURITY DEFINER
    }
  }

  /// Fetches clinic approval status (`pending`, `approved`, `rejected`, `suspended`).
  Future<String> getClinicApprovalStatus(String userId) async {
    try {
      var clinic = await _client
          .from('clinics')
          .select('status, is_approved')
          .eq('id', userId)
          .maybeSingle();
      clinic ??= await _client
          .from('clinics')
          .select('status, is_approved')
          .or('owner_id.eq.$userId,user_id.eq.$userId')
          .limit(1)
          .maybeSingle();
      if (clinic != null) {
        final status = clinic['status']?.toString().trim().toLowerCase();
        if (clinic['is_approved'] == true || status == 'approved') {
          return 'approved';
        }
        if (status != null && status.isNotEmpty) return status;
      }
    } catch (_) {}
    return 'pending';
  }

  /// Fetches doctor approval status (`pending_admin`, `approved`, `rejected`, `suspended`).
  Future<String> getDoctorApprovalStatus(String userId) async {
    try {
      final doc = await _client
          .from('doctors')
          .select('approval_status')
          .eq('id', userId)
          .maybeSingle();
      final docStatus = doc?['approval_status']
          ?.toString()
          .trim()
          .toLowerCase();
      if (docStatus != null && docStatus.isNotEmpty) {
        if (docStatus == 'active') return 'approved';
        return docStatus;
      }
    } catch (_) {}

    try {
      final profile = await _client
          .from('profiles')
          .select('status')
          .eq('id', userId)
          .maybeSingle();
      final pStatus = profile?['status']?.toString().trim().toLowerCase();
      if (pStatus == 'active') return 'approved';
      if (pStatus != null && pStatus.isNotEmpty) return pStatus;
    } catch (_) {}

    return 'pending_admin';
  }

  /// Fetches profile status (`active`, `suspended`, `rejected`, `pending`).
  Future<String> getProfileStatus(String userId) async {
    try {
      final profile = await _client
          .from('profiles')
          .select('status')
          .eq('id', userId)
          .maybeSingle();
      final status = profile?['status']?.toString().trim().toLowerCase();
      if (status != null && status.isNotEmpty) return status;
    } catch (_) {}
    return 'active';
  }

  /// Resolves the destination route for an authenticated user ID and DB role,
  /// enforcing clinic and doctor Platform Admin approval status.
  /// Platform Admin routing is isolated strictly to [forAdminApp] = true.
  Future<String> resolveRouteForRole({
    required String userId,
    required String? role,
    bool forAdminApp = false,
  }) async {
    final normalized = role?.trim().toLowerCase();
    if (forAdminApp) {
      if (normalized == 'platform_admin') {
        return '/admin/platform';
      }
      return '/admin/login';
    }

    if (normalized == 'platform_admin') {
      return '/auth/roles';
    }
    if (normalized == 'doctor') {
      final docStatus = await getDoctorApprovalStatus(userId);
      if (docStatus == 'approved') {
        return '/doctor/dashboard';
      }
      return '/auth/doctor-login';
    }
    if (normalized == 'family') {
      return '/family/dashboard';
    }
    if (normalized == 'staff') {
      return '/staff/dashboard';
    }
    if (normalized == 'clinic' || normalized == 'admin') {
      final approvalStatus = await getClinicApprovalStatus(userId);
      if (approvalStatus == 'pending') return '/clinic/pending';
      if (approvalStatus == 'rejected' || approvalStatus == 'suspended') {
        return '/clinic/rejected';
      }
      return '/clinic/dashboard';
    }
    final pStatus = await getProfileStatus(userId);
    if (pStatus == 'suspended' || pStatus == 'rejected') {
      return '/auth/patient-login';
    }
    return '/patient/dashboard';
  }

  /// Returns the appropriate dashboard route for the currently authenticated
  /// user based on their persistent session and role in `profiles`.
  Future<String> getInitialRoute({bool forAdminApp = false}) async {
    final user = currentUser;
    if (user == null) return forAdminApp ? '/admin/login' : '/auth/roles';
    try {
      final profile = await _client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      final role = profile?['role']?.toString().toLowerCase().trim();
      return await resolveRouteForRole(
        userId: user.id,
        role: role,
        forAdminApp: forAdminApp,
      );
    } catch (_) {
      return forAdminApp ? '/admin/login' : '/patient/dashboard';
    }
  }

  /// Sends a free Supabase Auth recovery email / OTP code (zero SMS cost).
  /// Keeps `login` / `careflow-auth-login` / `setSession` completely intact.
  Future<AuthResult> sendPasswordResetOtp({required String email}) async {
    final cleanEmail = normalizeEmail(email);
    if (!PhoneUtils.looksLikeEmail(cleanEmail)) {
      return const AuthResult(
        success: false,
        error: 'Please enter a valid email address.',
      );
    }
    try {
      await _client.auth.resetPasswordForEmail(cleanEmail);
      return const AuthResult(success: true);
    } on AuthException catch (e) {
      return AuthResult(success: false, error: friendlyAuthError(e));
    } catch (_) {
      return const AuthResult(
        success: false,
        error: 'Unable to send OTP email right now. Please try again.',
      );
    }
  }

  /// Verifies the Email recovery OTP code and updates the account password
  /// inside the app without requiring a browser redirect.
  Future<AuthResult> verifyPasswordResetOtpAndUpdatePassword({
    required String email,
    required String otp,
    required String newPassword,
  }) async {
    final cleanEmail = normalizeEmail(email);
    final cleanOtp = otp.trim();
    if (!PhoneUtils.looksLikeEmail(cleanEmail)) {
      return const AuthResult(
        success: false,
        error: 'Please enter a valid email address.',
      );
    }
    if (cleanOtp.length < 6) {
      return const AuthResult(
        success: false,
        error: 'Please enter the 6-digit OTP code from your email.',
      );
    }
    if (newPassword.length < 6) {
      return const AuthResult(
        success: false,
        error: 'New password must be at least 6 characters.',
      );
    }
    try {
      await _client.auth.verifyOTP(
        email: cleanEmail,
        token: cleanOtp,
        type: OtpType.recovery,
      );
      await _client.auth.updateUser(UserAttributes(password: newPassword));
      return const AuthResult(success: true);
    } on AuthException catch (e) {
      return AuthResult(success: false, error: friendlyAuthError(e));
    } catch (_) {
      return const AuthResult(
        success: false,
        error: 'Unable to verify OTP or update password. Please try again.',
      );
    }
  }
}
