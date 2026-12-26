import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:masjid_namaz_app/core/constants/app_colors.dart';
import 'package:masjid_namaz_app/core/constants/app_spacing.dart';
import 'package:masjid_namaz_app/core/network/api_service.dart';
import 'package:masjid_namaz_app/core/services/notification_service.dart';
import 'package:masjid_namaz_app/core/services/sms_otp_service.dart';
import 'package:masjid_namaz_app/core/l10n/language_provider.dart';
import 'package:masjid_namaz_app/features/admin/presentation/screens/admin_dashboard_screen.dart';
import 'package:masjid_namaz_app/features/admin/presentation/screens/super_admin_dashboard_screen.dart';
import 'package:masjid_namaz_app/features/prayer_times/presentation/screens/home_screen.dart';
import 'package:masjid_namaz_app/features/auth/presentation/screens/onboarding_screen.dart';
import 'package:masjid_namaz_app/features/auth/presentation/screens/otp_verification_screen.dart';
import 'package:masjid_namaz_app/features/auth/presentation/screens/contact_us_screen.dart';

String _formatPhoneNumber(String phone) =>
    phone.startsWith('+') ? phone : '+91 $phone';

class OtpLoginScreen extends ConsumerStatefulWidget {
  /// Requires SMS OTP verification in release builds (Play Store / AAB / release APK)
  /// and defaults to `false` in debug/profile builds.
  /// Override explicitly with `--dart-define=REQUIRE_OTP_VERIFICATION=true|false`.
  static const bool requireOtpVerification = bool.fromEnvironment(
    'REQUIRE_OTP_VERIFICATION',
    defaultValue: kReleaseMode,
  );

  const OtpLoginScreen({super.key});

  @override
  ConsumerState<OtpLoginScreen> createState() => _OtpLoginScreenState();
}

class _OtpLoginScreenState extends ConsumerState<OtpLoginScreen> {
  static const MethodChannel _deviceChannel = MethodChannel('silah/device');
  static const String _manualEntryValue = '__manual__';

  final TextEditingController _phoneController = TextEditingController();
  List<String> _simNumbers = const [];
  String? _selectedPhone;
  bool _isDetectingSims = false;
  bool _simPermissionDenied = false;
  bool _useManualEntry = false;
  bool _isLoading = false;
  String? _errorMessage;
  StreamSubscription<String>? _smsOtpSub;
  String? _pendingPhoneForOtp;
  bool _navigatedToOtp = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String get _activePhone {
    if (!_useManualEntry && _simNumbers.isNotEmpty) {
      return (_selectedPhone ?? '').trim();
    }
    return _phoneController.text.trim();
  }

  @override
  void initState() {
    super.initState();
    if (_isAndroid) {
      _isDetectingSims = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadSimNumbers();
      });
    } else {
      _useManualEntry = true;
    }
  }

  Future<void> _loadSimNumbers({bool requestPermission = true}) async {
    if (!_isAndroid) {
      if (!mounted) return;
      setState(() {
        _isDetectingSims = false;
        _simNumbers = const [];
        _useManualEntry = true;
      });
      return;
    }

    setState(() {
      _isDetectingSims = true;
      _errorMessage = null;
    });

    try {
      final rawResult = await _deviceChannel.invokeMapMethod<String, dynamic>(
        'getSimPhoneNumbers',
        {'requestPermission': requestPermission},
      );
      if (!mounted) return;

      final permissionGranted = rawResult?['permissionGranted'] == true;
      final rawNumbers = rawResult?['numbers'] as List<dynamic>? ?? const [];
      final seen = <String>{};
      final numbers = <String>[];

      for (final item in rawNumbers) {
        if (item is! Map) continue;
        final phone = item['phone']?.toString().trim() ?? '';
        if (phone.isEmpty || !seen.add(phone)) continue;
        numbers.add(phone);
      }

      setState(() {
        _isDetectingSims = false;
        _simPermissionDenied = !permissionGranted;
        _simNumbers = numbers;
        if (numbers.isNotEmpty) {
          _useManualEntry = false;
          if (_selectedPhone != null && numbers.contains(_selectedPhone)) {
            // Keep previously selected number if still present.
          } else if (numbers.length == 1) {
            _selectedPhone = numbers.first;
          } else {
            _selectedPhone = null;
          }
        } else {
          _selectedPhone = null;
          _useManualEntry = true;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isDetectingSims = false;
        _simNumbers = const [];
        _selectedPhone = null;
        _useManualEntry = true;
      });
    }
  }

  @override
  void dispose() {
    _smsOtpSub?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  void _openOtpScreen({
    required String phone,
    int expiresInSeconds = 300,
    DateTime? expiresAt,
  }) {
    if (!mounted || _navigatedToOtp) return;
    _navigatedToOtp = true;
    _smsOtpSub?.cancel();
    _smsOtpSub = null;
    _pendingPhoneForOtp = null;
    setState(() => _isLoading = false);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OtpVerificationScreen(
          phone: phone,
          initialValiditySeconds: expiresInSeconds,
          expiresAt: expiresAt,
        ),
      ),
    ).then((_) {
      _navigatedToOtp = false;
    });
  }

  Future<void> _handleContinue() async {
    final lang = ref.read(languageProvider.notifier);
    final phone = _activePhone;
    if (!_useManualEntry && _simNumbers.isNotEmpty && phone.isEmpty) {
      setState(() => _errorMessage = lang.tr(
            en: 'Please select a mobile number',
            ta: 'உங்கள் மொபைல் எண்ணை தேர்வு செய்யவும்',
          ));
      return;
    }
    final digitsOnly = phone.replaceAll(RegExp(r'\D'), '');
    if (phone.isEmpty || digitsOnly.length < 10) {
      setState(() => _errorMessage = lang.tr(
            en: 'Please enter a valid 10-digit mobile number',
            ta: 'சரியான 10 இலக்க மொபைல் எண்ணை உள்ளிடவும்',
          ));
      return;
    }

    if (!OtpLoginScreen.requireOtpVerification) {
      await _handleDirectContinue(phone);
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _navigatedToOtp = false;
      _pendingPhoneForOtp = phone;
    });

    try {
      await SmsOtpService.instance.startListening(requestPermission: true);
      _smsOtpSub?.cancel();
      _smsOtpSub = SmsOtpService.instance.otpStream.listen((_) {
        final targetPhone = _pendingPhoneForOtp;
        if (targetPhone != null && !_navigatedToOtp) {
          _openOtpScreen(phone: targetPhone);
        }
      });

      final sendRes = await ApiService.instance.sendOtp(phone);
      if (!mounted || _navigatedToOtp) return;

      final expiresInSeconds =
          (sendRes['expiresInSeconds'] as num?)?.toInt() ?? 300;
      final expiresAt = sendRes['expiresAt'] is String
          ? DateTime.tryParse(sendRes['expiresAt'] as String)?.toLocal()
          : null;

      _openOtpScreen(
        phone: phone,
        expiresInSeconds: expiresInSeconds,
        expiresAt: expiresAt,
      );
    } catch (e) {
      _smsOtpSub?.cancel();
      _smsOtpSub = null;
      _pendingPhoneForOtp = null;
      await SmsOtpService.instance.stopListening();
      if (mounted && !_navigatedToOtp) {
        setState(() {
          _isLoading = false;
          _errorMessage = ApiService.getErrorMessage(e,
              fallback: 'Could not send OTP. Please try again.');
        });
      }
    }
  }

  Future<void> _handleDirectContinue(String phone) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final checkRes = await ApiService.instance.checkUser(phone);
      final exists = checkRes['exists'] == true;
      final isOnboarded = checkRes['isOnboarded'] == true;
      final isMasjidAdmin = checkRes['isMasjidAdmin'] == true;
      final isSuperAdmin = checkRes['isSuperAdmin'] == true;

      if (exists && (isOnboarded || isMasjidAdmin || isSuperAdmin)) {
        final login = await ApiService.instance.loginDirect(phone);
        if (login['success'] != true ||
            ApiService.instance.currentUser == null) {
          throw StateError(
              'The account could not be signed in. Please try again.');
        }
        final user = await ApiService.instance.getProfile() ??
            ApiService.instance.currentUser;
        if (!mounted) return;

        NotificationService.instance.configureAfterLogin();
        setState(() => _isLoading = false);

        if (user?['isSuperAdmin'] == true) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
                builder: (_) => const SuperAdminDashboardScreen()),
          );
        } else if ((user?['adminRoles'] as List<dynamic>?)?.isNotEmpty ==
            true) {
          final adminRoles = user!['adminRoles'] as List<dynamic>;
          final firstAdminRole =
              adminRoles.first is Map ? adminRoles.first as Map : null;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => AdminDashboardScreen(
                masjidId: firstAdminRole?['masjidId']?.toString(),
                masjidName: firstAdminRole?['masjidName']?.toString(),
              ),
            ),
          );
        } else {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const HomeScreen()),
          );
        }
      } else {
        if (!mounted) return;
        setState(() => _isLoading = false);
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => OnboardingScreen(phone: phone)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = ApiService.getErrorMessage(e,
              fallback: 'Connection error. Please try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(languageProvider);
    final lang = ref.read(languageProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else {
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const HomeScreen()),
              );
            }
          },
        ),
        title: Text(lang.tr(en: 'Sign In', ta: 'உள்நுழைவு')),
        actions: const [],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: AppSpacing.screenPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  // Logo
                  Center(
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.primary.withValues(alpha: 0.15),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: Image.asset(
                          'asset/logo.png',
                          width: 76,
                          height: 76,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    lang.tr(
                      en: 'Assalamu Alaikum wa Rahmatullah',
                      ta: 'அஸ்ஸலாமு அலைக்கும் வரஹ்மத்துல்லாஹ்',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    (!_useManualEntry && _simNumbers.isNotEmpty)
                        ? lang.tr(
                            en: 'Select your mobile number to continue',
                            ta: 'தொடர உங்கள் மொபைல் எண்ணை தேர்வு செய்யவும்',
                          )
                        : lang.tr(
                            en: 'Enter your mobile number to continue',
                            ta: 'தொடர உங்கள் மொபைல் எண்ணை உள்ளிடவும்',
                          ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 14, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 28),

                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(
                            color: AppColors.emergency,
                            fontWeight: FontWeight.w600),
                        textAlign: TextAlign.center,
                      ),
                    ),

                  _buildPhoneSelector(lang),
                  const SizedBox(height: 20),

                  ElevatedButton(
                    onPressed:
                        (_isLoading || _isDetectingSims) ? null : _handleContinue,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: _isLoading
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : Text(
                            OtpLoginScreen.requireOtpVerification
                                ? lang.tr(en: 'Send OTP', ta: 'OTP அனுப்பு')
                                : lang.tr(
                                    en: 'Login / Continue',
                                    ta: 'உள்நுழைக / தொடர்க',
                                  ),
                          ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: _isLoading
                        ? null
                        : () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ContactUsScreen(
                                  initialPhone: _activePhone,
                                ),
                              ),
                            ),
                    icon: const Icon(Icons.support_agent_outlined),
                    label: Text(lang.tr(
                        en: 'Contact Us', ta: 'எங்களை தொடர்பு கொள்ளுங்கள்')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhoneSelector(LanguageNotifier lang) {
    if (_isDetectingSims) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          color: AppColors.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.outline),
        ),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                lang.tr(
                  en: 'Detecting SIM phone numbers...',
                  ta: 'SIM எண்களைக் கண்டறிகிறது...',
                ),
                style: const TextStyle(
                  fontSize: 15,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (!_useManualEntry && _simNumbers.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('sim_dropdown_${_selectedPhone ?? ''}'),
            initialValue: _selectedPhone,
            isExpanded: true,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            decoration: InputDecoration(
              labelText: lang.tr(
                en: 'Mobile number',
                ta: 'மொபைல் எண்',
              ),
            ),
            hint: Text(
              lang.tr(
                en: 'Select mobile number',
                ta: 'மொபைல் எண்ணை தேர்வு செய்யவும்',
              ),
            ),
            selectedItemBuilder: (context) {
              return [
                ..._simNumbers.map(
                  (phone) => Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        _formatPhoneNumber(phone),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    lang.tr(
                      en: 'Enter another number',
                      ta: 'வேறு எண்ணை உள்ளிடவும்',
                    ),
                  ),
                ),
              ];
            },
            items: [
              ..._simNumbers.map(
                (phone) => DropdownMenuItem<String>(
                  value: phone,
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      _formatPhoneNumber(phone),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              DropdownMenuItem<String>(
                value: _manualEntryValue,
                child: Text(
                  lang.tr(
                    en: 'Enter another number',
                    ta: 'வேறு எண்ணை உள்ளிடவும்',
                  ),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
            onChanged: _isLoading
                ? null
                : (value) {
                    if (value == _manualEntryValue) {
                      setState(() {
                        _useManualEntry = true;
                        _selectedPhone = null;
                        _phoneController.clear();
                        _errorMessage = null;
                      });
                    } else {
                      setState(() {
                        _selectedPhone = value;
                        _errorMessage = null;
                      });
                    }
                  },
          ),
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: _isLoading
                  ? null
                  : () => _loadSimNumbers(requestPermission: true),
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(lang.tr(
                en: 'Refresh list',
                ta: 'பட்டியலைப் புதுப்பி',
              )),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.surfaceCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.outline),
          ),
          child: Row(
            children: [
              const Text('+91',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              const Text('|',
                  style: TextStyle(color: Colors.grey, fontSize: 18)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                  onChanged: (value) {
                    if (value.length == 10) {
                      FocusScope.of(context).unfocus();
                    }
                  },
                  style: const TextStyle(fontSize: 18, letterSpacing: 1.1),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    hintText:
                        lang.tr(en: 'Mobile number', ta: 'மொபைல் எண்'),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_simNumbers.isNotEmpty) ...[
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _isLoading
                  ? null
                  : () {
                      setState(() {
                        _useManualEntry = false;
                        _errorMessage = null;
                        _selectedPhone = _simNumbers.length == 1
                            ? _simNumbers.first
                            : null;
                      });
                    },
              child: Text(lang.tr(
                en: 'Select from phone list',
                ta: 'எண் பட்டியலில் இருந்து தேர்வு செய்யவும்',
              )),
            ),
          ),
        ] else if (_isAndroid) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  _simPermissionDenied
                      ? lang.tr(
                          en: 'Allow phone permission to list SIM numbers.',
                          ta: 'SIM எண்களைப் பெற தொலைபேசி அனுமதியை வழங்கவும்.',
                        )
                      : lang.tr(
                          en: 'No SIM numbers detected. Enter your number above.',
                          ta: 'SIM எண்கள் கண்டறியப்படவில்லை. மேலே எண்ணை உள்ளிடவும்.',
                        ),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              TextButton(
                onPressed: _isLoading
                    ? null
                    : () => _loadSimNumbers(requestPermission: true),
                child: Text(
                  _simPermissionDenied
                      ? lang.tr(en: 'Allow', ta: 'அனுமதி')
                      : lang.tr(en: 'Retry', ta: 'மீண்டும் முயற்சி'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
