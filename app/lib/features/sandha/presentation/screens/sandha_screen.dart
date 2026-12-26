import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/l10n/language_provider.dart';
import '../../../../core/network/api_service.dart';
import '../../../../core/services/upi_payment_service.dart';
import '../../../family/presentation/screens/family_members_screen.dart';
import '../../../masjid/presentation/screens/connect_masjid_screen.dart';
import '../../../prayer_times/data/prayer_times_provider.dart';

class SandhaScreen extends ConsumerStatefulWidget {
  final VoidCallback? onBack;
  const SandhaScreen({super.key, this.onBack});

  @override
  ConsumerState<SandhaScreen> createState() => _SandhaScreenState();
}

class _SandhaScreenState extends ConsumerState<SandhaScreen> {
  bool _isLoading = true;
  List<dynamic> _enrollments = [];
  List<dynamic> _plans = [];
  bool _paymentBusy = false;
  bool _canPaySandha = true;
  bool _isAssociatedWithMasjid = false;
  bool _consentChecked = false;
  bool _consentBusy = false;
  String? _familyHeadName;
  int _familyMemberCount = 0;

  @override
  void initState() {
    super.initState();
    _fetchSandhaData();
  }

  String _periodStart() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
  }

  String _periodEnd() {
    final now = DateTime.now();
    final end = DateTime(now.year, now.month + 1, 0);
    return '${end.year}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}';
  }

  Future<void> _paySandha(Map<String, dynamic> enrollment) async {
    if (!_canPaySandha) {
      _message(
        'Only ${_familyHeadName ?? 'the family head'} can pay Sandha for your household.',
      );
      return;
    }
    final masjidId =
        ref.read(prayerTimesProvider).activeMasjid?['id']?.toString();
    final plan = Map<String, dynamic>.from(enrollment['plan'] as Map? ?? {});
    final upiId = plan['upiId']?.toString();
    final memberId = enrollment['id']?.toString();
    if (masjidId == null ||
        memberId == null ||
        upiId == null ||
        upiId.isEmpty) {
      _message('The masjid has not set its UPI payment details yet.');
      return;
    }
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final payments = (enrollment['payments'] as List<dynamic>? ?? []);
    final settled = payments
        .where((p) =>
            p['periodStart']?.toString().startsWith(month) == true &&
            (p['status'] == 'PAID' || p['status'] == 'PARTIAL'))
        .fold<double>(
            0, (sum, p) => sum + (double.tryParse('${p['amount']}') ?? 0));
    final pending = payments.any((p) =>
        p['periodStart']?.toString().startsWith(month) == true &&
        p['status'] == 'PENDING');
    if (pending) {
      _message(
          'Your payment screenshot for this month is waiting for admin review.');
      return;
    }
    final balance = ((double.tryParse('${plan['amount']}') ?? 0) - settled)
        .clamp(0, double.infinity)
        .toDouble();
    if (balance <= 0) {
      _message('This month’s Sandha is already marked paid.');
      return;
    }
    final payeeName = (plan['payeeName'] ?? 'Masjid Sandha').toString();
    final txnRef = UpiPaymentService.instance.generateTransactionRef();
    final request = UpiPaymentRequest(
      upiId: upiId,
      payeeName: payeeName,
      amount: balance,
      transactionNote: 'Sandha $month',
      transactionRef: txnRef,
    );

    UpiAppInfo? selectedApp;
    if (Platform.isAndroid) {
      final apps = await UpiPaymentService.instance.getInstalledApps();
      if (!mounted) return;
      if (apps.isEmpty) {
        _message('No UPI app found on this device. Contact the masjid admin.');
        return;
      }
      selectedApp = await _showUpiAppPicker(
        apps: apps,
        request: request,
      );
      if (selectedApp == null || !mounted) return;
    }

    setState(() => _paymentBusy = true);
    try {
      final result = await UpiPaymentService.instance.startTransaction(
        request,
        packageName: selectedApp?.packageName,
      );
      if (!mounted) return;

      if (result.status == UpiPaymentStatus.launched) {
        _message(
          result.message ??
              'Payment app opened with ₹${balance.toStringAsFixed(2)}. After paying, upload your receipt below.',
        );
        return;
      }

      if (result.status == UpiPaymentStatus.cancelled) {
        _message('Payment cancelled.');
        return;
      }

      if (result.isCompletedOrPending) {
        await ApiService.instance.submitSandhaUpiPayment(masjidId, {
          'planMemberId': memberId,
          'amount': balance,
          'periodStart': _periodStart(),
          'periodEnd': _periodEnd(),
          'txnRef': result.txnRef ?? txnRef,
          if (result.txnId != null) 'txnId': result.txnId,
          if (result.approvalRefNo != null)
            'approvalRefNo': result.approvalRefNo,
          if (result.responseCode != null) 'responseCode': result.responseCode,
          'upiStatus': result.backendStatus,
          if (selectedApp != null) 'appName': selectedApp.appName,
        });
        await _fetchSandhaData();
        final refText =
            result.txnId ?? result.approvalRefNo ?? result.txnRef ?? txnRef;
        _message(
          result.status == UpiPaymentStatus.success
              ? 'Payment submitted (Ref: $refText). It will show as paid after admin verification.'
              : 'Payment is pending with your UPI app (Ref: $refText). Submitted for admin review.',
        );
        return;
      }

      final codeSuffix =
          result.responseCode != null ? ' (Code: ${result.responseCode})' : '';
      _message(
        result.message ?? 'UPI payment failed$codeSuffix. Please try again.',
      );
    } catch (error) {
      _message(ApiService.getErrorMessage(
        error,
        fallback:
            'Could not save your UPI payment status. If money was debited, upload your receipt below.',
      ));
    } finally {
      if (mounted) setState(() => _paymentBusy = false);
    }
  }

  Future<UpiAppInfo?> _showUpiAppPicker({
    required List<UpiAppInfo> apps,
    required UpiPaymentRequest request,
  }) {
    return showModalBottomSheet<UpiAppInfo>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Pay Sandha with UPI',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              request.payeeName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          Text(
                            '₹${request.amount.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 17,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${request.upiId} · ${request.transactionNote}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Select a UPI app',
                  style: Theme.of(sheetContext).textTheme.labelLarge?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: apps.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final app = apps[index];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        leading: app.iconBytes != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.memory(
                                  app.iconBytes!,
                                  width: 40,
                                  height: 40,
                                  fit: BoxFit.cover,
                                ),
                              )
                            : const CircleAvatar(
                                backgroundColor: AppColors.primaryContainer,
                                child: Icon(
                                  Icons.account_balance_wallet_outlined,
                                  color: AppColors.primary,
                                ),
                              ),
                        title: Text(
                          app.appName,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          color: AppColors.textSecondary,
                        ),
                        onTap: () => Navigator.of(sheetContext).pop(app),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _uploadReceipt(Map<String, dynamic> enrollment) async {
    if (!_canPaySandha) {
      _message(
        'Only ${_familyHeadName ?? 'the family head'} can pay Sandha for your household.',
      );
      return;
    }
    final masjidId =
        ref.read(prayerTimesProvider).activeMasjid?['id']?.toString();
    if (masjidId == null) return;
    final plan = Map<String, dynamic>.from(enrollment['plan'] as Map? ?? {});
    final memberId = enrollment['id']?.toString();
    if (memberId == null) return;
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final payments = enrollment['payments'] as List<dynamic>? ?? [];
    final settled = payments
        .where((p) =>
            p['periodStart']?.toString().startsWith(month) == true &&
            (p['status'] == 'PAID' || p['status'] == 'PARTIAL'))
        .fold<double>(
            0, (sum, p) => sum + (double.tryParse('${p['amount']}') ?? 0));
    final balance = ((double.tryParse('${plan['amount']}') ?? 0) - settled)
        .clamp(0, double.infinity)
        .toDouble();
    if (balance <= 0) return;
    final image = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (image == null) return;
    setState(() => _paymentBusy = true);
    try {
      final uploaded =
          await ApiService.instance.uploadSandhaProof(masjidId, image.path);
      await ApiService.instance.submitSandhaProof(masjidId, {
        'planMemberId': memberId,
        'amount': balance,
        'periodStart': _periodStart(),
        'periodEnd': _periodEnd(),
        'proofPath': uploaded['path'],
      });
      await _fetchSandhaData();
      _message(
          'Receipt submitted. Sandha will show as paid after admin verification.');
    } catch (error) {
      _message(ApiService.getErrorMessage(error,
          fallback: 'Could not submit the receipt.'));
    } finally {
      if (mounted) setState(() => _paymentBusy = false);
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _fetchSandhaData() async {
    setState(() => _isLoading = true);
    final masjid = ref.read(prayerTimesProvider).activeMasjid;
    final masjidId = masjid?['id'];

    bool canPaySandha = true;
    String? familyHeadName;
    int familyMemberCount = 0;
    try {
      final familyInfo = await ApiService.instance.getFamilyInfo();
      canPaySandha = familyInfo['canPaySandha'] != false;
      final head = familyInfo['familyHead'];
      if (head is Map) {
        familyHeadName = head['name']?.toString();
      }
      final members = familyInfo['members'];
      if (members is List) {
        familyMemberCount = members.length;
      }
    } catch (_) {}

    if (masjidId != null) {
      final isAssociated = masjid?['isAssociated'] == true;
      final enrollments =
          await ApiService.instance.getUserSandhaStatus(masjidId);
      final plans = await ApiService.instance.getMasjidSandhaPlans(masjidId);
      if (mounted) {
        setState(() {
          _enrollments = enrollments;
          _plans = plans;
          _canPaySandha = canPaySandha;
          _isAssociatedWithMasjid = isAssociated;
          _consentChecked = isAssociated;
          _familyHeadName = familyHeadName;
          _familyMemberCount = familyMemberCount;
          _isLoading = false;
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _enrollments = [];
          _plans = [];
          _canPaySandha = canPaySandha;
          _isAssociatedWithMasjid = false;
          _consentChecked = false;
          _familyHeadName = familyHeadName;
          _familyMemberCount = familyMemberCount;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _submitAssociationConsent() async {
    final masjidId =
        ref.read(prayerTimesProvider).activeMasjid?['id']?.toString();
    if (masjidId == null || !_consentChecked || _consentBusy) return;
    setState(() => _consentBusy = true);
    try {
      await ApiService.instance.setMasjidAssociationConsent(masjidId, true);
      await ref
          .read(prayerTimesProvider.notifier)
          .refreshFromBackend(specificMasjidId: masjidId);
      if (!mounted) return;
      setState(() {
        _isAssociatedWithMasjid = true;
        _consentBusy = false;
      });
      _message('Masjid association confirmed. Sandha is now enabled.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _consentBusy = false);
      _message(ApiService.getErrorMessage(
        e,
        fallback: 'Could not save your consent. Please try again.',
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(languageProvider);
    final lang = ref.read(languageProvider.notifier);
    final activeMasjid = ref.watch(prayerTimesProvider).activeMasjid;
    final masjidName = activeMasjid?['name'] ?? 'Masjid';

    return Scaffold(
      appBar: AppBar(
        leading: (widget.onBack != null || Navigator.canPop(context))
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back',
                onPressed: () {
                  if (widget.onBack != null) {
                    widget.onBack!();
                  } else if (Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },
              )
            : null,
        title: Text(lang.tr(en: 'Sandha', ta: 'சந்தா விவரம்')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchSandhaData,
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _enrollments.isEmpty && _plans.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.volunteer_activism_outlined,
                                size: 64, color: Colors.grey.shade400),
                            const SizedBox(height: 16),
                            Text(
                              lang.tr(
                                en: activeMasjid == null
                                    ? 'Connect a masjid to view Sandha'
                                    : 'No contribution plans yet',
                                ta: activeMasjid == null
                                    ? 'சந்தா விவரங்களைப் பார்க்க பள்ளிவாசலுடன் இணையுங்கள்'
                                    : 'சந்தா திட்டம் எதுவும் இல்லை',
                              ),
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              lang.tr(
                                en: activeMasjid == null
                                    ? 'Connect to a masjid to view its Sandha updates.'
                                    : 'No Sandha plans are active for $masjidName yet. Your masjid administration will post contribution details here.',
                                ta: activeMasjid == null
                                    ? 'சந்தா விவரங்களைப் பார்க்க ஒரு பள்ளிவாசலுடன் இணையுங்கள்.'
                                    : '$masjidName பள்ளிவாசலில் சந்தா திட்டங்கள் இன்னும் இல்லை. நிர்வாகம் திட்டத்தை வெளியிட்டதும் இங்கே காணலாம்.',
                              ),
                              style: TextStyle(
                                  color: Colors.grey.shade600, fontSize: 13),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 18),
                            if (activeMasjid == null)
                              FilledButton.icon(
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const ConnectMasjidScreen(),
                                  ),
                                ),
                                icon: const Icon(Icons.mosque_outlined),
                                label: Text(lang.tr(
                                  en: 'Find a masjid',
                                  ta: 'பள்ளிவாசலைத் தேடு',
                                )),
                              )
                            else
                              OutlinedButton.icon(
                                onPressed: _fetchSandhaData,
                                icon: const Icon(Icons.refresh),
                                label: Text(lang.tr(
                                  en: 'Refresh plans',
                                  ta: 'திட்டங்களை மீண்டும் ஏற்று',
                                )),
                              ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _fetchSandhaData,
                      child: SingleChildScrollView(
                        padding: AppSpacing.screenPadding,
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_canPaySandha &&
                                activeMasjid != null &&
                                !_isAssociatedWithMasjid) ...[
                              Card(
                                margin: const EdgeInsets.only(bottom: 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const Text(
                                        'Confirm Masjid Association',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Sandha is enabled only for members who confirm they are associated with $masjidName.',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      CheckboxListTile(
                                        contentPadding: EdgeInsets.zero,
                                        value: _consentChecked,
                                        controlAffinity:
                                            ListTileControlAffinity.leading,
                                        onChanged: _consentBusy
                                            ? null
                                            : (val) => setState(() =>
                                                _consentChecked = val == true),
                                        title: Text(
                                          'I confirm that I am associated with $masjidName and want Sandha enabled for my account.',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      FilledButton(
                                        onPressed:
                                            (!_consentChecked || _consentBusy)
                                                ? null
                                                : _submitAssociationConsent,
                                        child: _consentBusy
                                            ? const SizedBox.square(
                                                dimension: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: Colors.white,
                                                ),
                                              )
                                            : const Text('Confirm & Enable Sandha'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            if (!_canPaySandha) ...[
                              Container(
                                padding: const EdgeInsets.all(14),
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: Colors.amber.shade700
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.family_restroom_outlined,
                                        color: Colors.amber.shade900),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Only your family head (${_familyHeadName ?? 'Family Head'}) pays Sandha for your household. Family members do not pay separately.',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.amber.shade900,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ] else if (_familyMemberCount > 0) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryContainer,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.2),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.family_restroom_outlined,
                                        color: AppColors.primary, size: 20),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Paying as Family Head · $_familyMemberCount family member${_familyMemberCount == 1 ? '' : 's'}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const FamilyMembersScreen(),
                                        ),
                                      ).then((_) => _fetchSandhaData()),
                                      child: const Text('Manage'),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            // Current Plan Card
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppColors.outline),
                                boxShadow: [
                                  BoxShadow(
                                      color: Colors.black.withOpacity(0.04),
                                      blurRadius: 10,
                                      offset: const Offset(0, 4)),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      Text(
                                        lang.tr(
                                          en: 'Monthly contribution',
                                          ta: 'மாதாந்திர சந்தா',
                                        ),
                                        softWrap: true,
                                        style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.textPrimary),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: _enrollments.isNotEmpty
                                              ? AppColors.primaryContainer
                                              : Colors.grey.shade100,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          _enrollments.isNotEmpty
                                              ? lang.tr(
                                                  en: 'Active',
                                                  ta: 'செயலில் உள்ளது',
                                                )
                                              : lang.tr(
                                                  en: 'Not enrolled',
                                                  ta: 'பதிவு செய்யப்படவில்லை',
                                                ),
                                          style: TextStyle(
                                            color: _enrollments.isNotEmpty
                                                ? AppColors.primary
                                                : Colors.grey.shade700,
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _enrollments.isNotEmpty
                                        ? '${_enrollments.first['plan']?['name'] ?? lang.tr(en: 'General Fund', ta: 'பொது நிதி')} • ₹${_enrollments.first['plan']?['amount'] ?? _enrollments.first['plan']?['monthlyAmount'] ?? '0'} / ${lang.tr(en: 'month', ta: 'மாதம்')}'
                                        : lang.tr(
                                            en: '$masjidName Community Fund',
                                            ta: '$masjidName சமூக நிதி',
                                          ),
                                    style: const TextStyle(
                                        color: AppColors.textSecondary),
                                  ),
                                  const Divider(height: 24),
                                  Text(
                                    lang.tr(
                                      en: 'Your monthly contribution supports masjid care and community services.',
                                      ta: 'பள்ளிவாசல் பராமரிப்பு மற்றும் சமூக நலத்திற்கான உங்கள் மாதாந்திர பங்களிப்பு.',
                                    ),
                                    style: TextStyle(
                                        color: Colors.grey.shade600,
                                        fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),

                            // Active Plans in Masjid
                            if (_plans.isNotEmpty) ...[
                              Text(
                                lang.tr(
                                    en: 'Available plans',
                                    ta: 'கிடைக்கும் திட்டங்கள்'),
                                style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.textPrimary),
                              ),
                              const SizedBox(height: 10),
                              ..._plans.map((p) {
                                final planAmount =
                                    p['amount'] ?? p['monthlyAmount'] ?? '0';
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  child: ListTile(
                                    leading: const CircleAvatar(
                                      backgroundColor:
                                          AppColors.primaryContainer,
                                      child: Icon(Icons.currency_rupee,
                                          color: AppColors.primary, size: 20),
                                    ),
                                    title: Text(
                                        p['name'] ??
                                            lang.tr(
                                              en: 'Sandha plan',
                                              ta: 'சந்தா திட்டம்',
                                            ),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    subtitle: Text(p['description'] ??
                                        lang.tr(
                                          en: 'Monthly contribution',
                                          ta: 'மாதாந்திர பங்களிப்பு',
                                        )),
                                    trailing: Text(
                                      lang.tr(
                                        en: '₹$planAmount/mo',
                                        ta: '₹$planAmount/மாதம்',
                                      ),
                                      style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.primary),
                                    ),
                                  ),
                                );
                              }),
                            ],
                            if (_enrollments.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text('Your monthly payments',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.textPrimary)),
                              const SizedBox(height: 8),
                              ..._enrollments.map((raw) {
                                final enrollment =
                                    Map<String, dynamic>.from(raw as Map);
                                final payments =
                                    enrollment['payments'] as List<dynamic>? ??
                                        [];
                                final now = DateTime.now();
                                final month =
                                    '${now.year}-${now.month.toString().padLeft(2, '0')}';
                                final monthPayments = payments
                                    .where((p) =>
                                        p['periodStart']
                                            ?.toString()
                                            .startsWith(month) ==
                                        true)
                                    .toList();
                                final status = monthPayments
                                        .any((p) => p['status'] == 'PAID')
                                    ? 'Paid'
                                    : monthPayments.any(
                                            (p) => p['status'] == 'PENDING')
                                        ? 'Waiting for verification'
                                        : 'Due';
                                final receiptPending = monthPayments
                                    .any((p) => p['status'] == 'PENDING');
                                return Card(
                                    child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              Text(
                                                  '${enrollment['plan']?['name'] ?? 'Sandha'} · $month',
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600)),
                                              const SizedBox(height: 4),
                                              Text('Status: $status'),
                                              if (monthPayments.isNotEmpty)
                                                ...monthPayments.map((p) => Text(
                                                    '₹${p['amount']} · ${p['status']}',
                                                    style: TextStyle(
                                                        color: AppColors
                                                            .textSecondary))),
                                              const SizedBox(height: 8),
                                              if (_canPaySandha &&
                                                  _isAssociatedWithMasjid)
                                                Wrap(
                                                    spacing: 8,
                                                    runSpacing: 8,
                                                    children: [
                                                      FilledButton.icon(
                                                          onPressed: _paymentBusy ||
                                                                  receiptPending ||
                                                                  status ==
                                                                      'Paid'
                                                              ? null
                                                              : () => _paySandha(
                                                                  enrollment),
                                                          icon: const Icon(
                                                              Icons.payment),
                                                          label: const Text(
                                                              'Pay with UPI')),
                                                      OutlinedButton.icon(
                                                          onPressed: _paymentBusy ||
                                                                  receiptPending ||
                                                                  status ==
                                                                      'Paid'
                                                              ? null
                                                              : () =>
                                                                  _uploadReceipt(
                                                                      enrollment),
                                                          icon: const Icon(
                                                              Icons
                                                                  .upload_file),
                                                          label: Text(
                                                              _paymentBusy
                                                                  ? 'Uploading…'
                                                                  : 'Upload receipt'))
                                                    ])
                                              else
                                                Text(
                                                  'Handled by ${_familyHeadName ?? 'Family Head'}',
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                    color: Colors.amber.shade900,
                                                  ),
                                                ),
                                            ])));
                              }),
                            ],
                          ],
                        ),
                      ),
                    ),
        ),
      ),
    );
  }
}
