import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/network/api_service.dart';
import '../../../../core/utils/prayer_time_format.dart';
import '../../../prayer_times/data/prayer_times_provider.dart';

class MasjidDetailsScreen extends ConsumerStatefulWidget {
  final String masjidId;
  final Map<String, dynamic>? initialMasjid;

  const MasjidDetailsScreen({
    super.key,
    required this.masjidId,
    this.initialMasjid,
  });

  @override
  ConsumerState<MasjidDetailsScreen> createState() =>
      _MasjidDetailsScreenState();
}

class _MasjidDetailsScreenState extends ConsumerState<MasjidDetailsScreen> {
  bool _isLoading = true;
  bool _isBusy = false;
  bool _isLeaving = false;
  Map<String, dynamic>? _masjid;
  Map<String, dynamic>? _prayerTimes;
  bool _isConnected = false;
  bool _isAssociated = false;
  bool _consentChecked = false;
  String? _associationConsentAt;

  @override
  void initState() {
    super.initState();
    _masjid = widget.initialMasjid;
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        ApiService.instance.getMasjidById(widget.masjidId),
        ApiService.instance
            .getTodayPrayerTimes(widget.masjidId)
            .catchError((_) => null),
        ApiService.instance.getMyMasjids().catchError((_) => <dynamic>[]),
      ]);

      final fetchedMasjid = results[0] as Map<String, dynamic>?;
      final fetchedTimes = results[1] as Map<String, dynamic>?;
      final myMasjids = (results[2] as List<dynamic>)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      Map<String, dynamic>? membership;
      for (final m in myMasjids) {
        if (m['id']?.toString() == widget.masjidId) {
          membership = m;
          break;
        }
      }

      final isConnected =
          membership != null && membership['isMember'] != false;
      final isAssociated = membership?['isAssociated'] == true;

      if (!mounted) return;
      setState(() {
        _masjid = fetchedMasjid ?? widget.initialMasjid;
        _prayerTimes = fetchedTimes;
        _isConnected = isConnected;
        _isAssociated = isAssociated;
        _consentChecked = isAssociated;
        _associationConsentAt = membership?['associationConsentAt']?.toString();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  Future<void> _openMaps() async {
    final m = _masjid;
    if (m == null) return;
    final mapUrl = m['mapUrl']?.toString().trim();
    final lat = m['latitude'];
    final lng = m['longitude'];
    Uri? uri;
    if (mapUrl != null && mapUrl.isNotEmpty) {
      uri = Uri.tryParse(mapUrl);
    } else if (lat != null && lng != null) {
      uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
      );
    } else {
      final query = [
        m['name']?.toString().trim(),
        m['address']?.toString().trim(),
        m['city']?.toString().trim(),
      ].where((s) => s != null && s.isNotEmpty).join(', ');
      if (query.isNotEmpty) {
        uri = Uri.parse(
          'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(query)}',
        );
      }
    }
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Location link is unavailable.')),
      );
    }
  }

  Future<void> _connectOrUpdateAssociation() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      if (!_isConnected) {
        await ApiService.instance.joinMasjid(
          widget.masjidId,
          isPrimary: true,
          isAssociated: _consentChecked,
        );
        if (_masjid != null) {
          await ref.read(prayerTimesProvider.notifier).switchMasjid(_masjid!);
        } else {
          await ref
              .read(prayerTimesProvider.notifier)
              .refreshFromBackend(specificMasjidId: widget.masjidId);
        }
        await _loadDetails();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade800,
            content: Text(
              _consentChecked
                  ? 'Connected and associated with ${_masjid?['name'] ?? 'masjid'}.'
                  : 'Connected to ${_masjid?['name'] ?? 'masjid'} for prayer times and notices.',
            ),
          ),
        );
      } else {
        await ApiService.instance.setMasjidAssociationConsent(
          widget.masjidId,
          _consentChecked,
        );
        await ref
            .read(prayerTimesProvider.notifier)
            .refreshFromBackend(specificMasjidId: widget.masjidId);
        await _loadDetails();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _consentChecked
                  ? 'Association confirmed. Sandha is enabled for this masjid.'
                  : 'Association removed. Sandha is disabled for this masjid.',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ApiService.getErrorMessage(
              e,
              fallback: 'Could not update masjid connection.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _setActiveOnHome() async {
    if (_masjid == null || _isBusy) return;
    setState(() => _isBusy = true);
    try {
      await ref.read(prayerTimesProvider.notifier).switchMasjid(_masjid!);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('"${_masjid?['name'] ?? 'Masjid'}" set active on Home.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _confirmLeave() async {
    final name = _masjid?['name']?.toString() ?? 'this masjid';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave Masjid?'),
        content: Text(
          'Are you sure you want to disconnect from "$name"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isLeaving = true);
    try {
      await ApiService.instance.leaveMasjid(widget.masjidId);
      final remaining = await ApiService.instance.getMyMasjids();
      final remainingMembers = remaining
          .whereType<Map>()
          .where((item) => item['isMember'] != false)
          .toList();
      final activeId =
          ref.read(prayerTimesProvider).activeMasjid?['id']?.toString();
      if (activeId == widget.masjidId) {
        if (remainingMembers.isNotEmpty) {
          await ref.read(prayerTimesProvider.notifier).switchMasjid(
                Map<String, dynamic>.from(remainingMembers.first),
              );
        } else {
          await ref.read(prayerTimesProvider.notifier).selectLocalTimes();
        }
      } else {
        await ref.read(prayerTimesProvider.notifier).refreshFromBackend();
      }
      await _loadDetails();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Disconnected from "$name".')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ApiService.getErrorMessage(
              e,
              fallback: 'Could not leave masjid.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLeaving = false);
    }
  }

  Widget _prayerRow(String label, dynamic adhan, dynamic jamaah) {
    final adhanText = formatPrayerTime(adhan?.toString());
    final jamaahText = formatPrayerTime(jamaah?.toString());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              adhanText,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              jamaahText,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = _masjid ?? {};
    final name = (m['name'] ?? 'Masjid').toString();
    final nameTa = m['nameTa']?.toString().trim();
    final address = m['address']?.toString().trim() ?? '';
    final city = m['city']?.toString().trim() ?? '';
    final state = m['state']?.toString().trim() ?? '';
    final phone = m['phone']?.toString().trim() ?? '';
    final adminName = m['adminName']?.toString().trim() ?? '';
    final isVerified = m['isVerified'] == true;
    final activeId =
        ref.watch(prayerTimesProvider).activeMasjid?['id']?.toString();
    final isActiveOnHome = activeId == widget.masjidId;

    final fullAddress = [
      if (address.isNotEmpty) address,
      if (city.isNotEmpty) city,
      if (state.isNotEmpty) state,
    ].join(', ');

    final consentDate = _associationConsentAt != null
        ? DateTime.tryParse(_associationConsentAt!)?.toLocal()
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loadDetails,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: AppSpacing.screenPadding.copyWith(bottom: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header Card
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: AppColors.outline),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                radius: 24,
                                backgroundColor: AppColors.primaryContainer,
                                child: Icon(
                                  Icons.mosque,
                                  color: AppColors.primary,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    if (nameTa != null && nameTa.isNotEmpty)
                                      Text(
                                        nameTa,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (isVerified)
                                _statusChip(
                                  'Verified',
                                  Icons.verified,
                                  AppColors.primary,
                                  AppColors.primaryContainer,
                                ),
                              _statusChip(
                                _isConnected ? 'Connected' : 'Not Connected',
                                _isConnected
                                    ? Icons.check_circle_outline
                                    : Icons.link_off,
                                _isConnected
                                    ? Colors.green.shade800
                                    : Colors.grey.shade700,
                                _isConnected
                                    ? Colors.green.shade50
                                    : Colors.grey.shade200,
                              ),
                              if (_isConnected)
                                _statusChip(
                                  _isAssociated
                                      ? 'Associated (Sandha Enabled)'
                                      : 'Not Associated',
                                  _isAssociated
                                      ? Icons.handshake_outlined
                                      : Icons.info_outline,
                                  _isAssociated
                                      ? AppColors.primary
                                      : Colors.amber.shade900,
                                  _isAssociated
                                      ? AppColors.primaryContainer
                                      : Colors.amber.withValues(alpha: 0.14),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Location & Contact Card
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: AppColors.outline),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Masjid Information',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (fullAddress.isNotEmpty)
                            _infoRow(Icons.location_on_outlined, fullAddress),
                          if (phone.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            _infoRow(Icons.phone_outlined, phone),
                          ],
                          if (adminName.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            _infoRow(
                              Icons.person_outline,
                              'Contact: $adminName',
                            ),
                          ],
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _openMaps,
                            icon: const Icon(Icons.directions, size: 18),
                            label: const Text('Open in Google Maps'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Today's Prayer Times Card
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: AppColors.outline),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            "Today's Prayer Times",
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_prayerTimes == null)
                            const Text(
                              'No prayer schedule has been published for today yet.',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                              ),
                            )
                          else ...[
                            const Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: Text(
                                    'PRAYER',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    'ADHAN',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    'IQAMAH',
                                    textAlign: TextAlign.end,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 14),
                            _prayerRow(
                              'Fajr',
                              _prayerTimes!['fajrAdhan'],
                              _prayerTimes!['fajrJamaah'],
                            ),
                            _prayerRow(
                              'Dhuhr',
                              _prayerTimes!['dhuhrAdhan'],
                              _prayerTimes!['dhuhrJamaah'],
                            ),
                            _prayerRow(
                              'Asr',
                              _prayerTimes!['asrAdhan'],
                              _prayerTimes!['asrJamaah'],
                            ),
                            _prayerRow(
                              'Maghrib',
                              _prayerTimes!['maghribAdhan'],
                              _prayerTimes!['maghribJamaah'],
                            ),
                            _prayerRow(
                              'Isha',
                              _prayerTimes!['ishaAdhan'],
                              _prayerTimes!['ishaJamaah'],
                            ),
                            if (_prayerTimes!['jummahKhutbah'] != null ||
                                _prayerTimes!['jummahJamaah'] != null)
                              _prayerRow(
                                'Jummah',
                                _prayerTimes!['jummahKhutbah'],
                                _prayerTimes!['jummahJamaah'],
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Association Consent Card (Optional)
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: AppColors.outline),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Association & Consent (Optional)',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _isAssociated && consentDate != null
                                ? 'You confirmed association on ${consentDate.day.toString().padLeft(2, '0')}/${consentDate.month.toString().padLeft(2, '0')}/${consentDate.year}.'
                                : 'Only check this if you are associated with $name and want Sandha enabled. You can still connect for prayer times and announcements without checking this.',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _consentChecked,
                            onChanged: _isBusy || _isLeaving
                                ? null
                                : (val) => setState(
                                      () => _consentChecked = val == true,
                                    ),
                            title: Text(
                              'I confirm that I am associated with $name and want Sandha enabled for my account.',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          if (_isConnected) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: _isBusy || _isLeaving
                                  ? null
                                  : _connectOrUpdateAssociation,
                              icon: _isBusy
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.save_outlined, size: 18),
                              label: const Text('Save Association Preference'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
      bottomNavigationBar: _isLoading
          ? null
          : Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(
                  top: BorderSide(color: AppColors.outline),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 8,
                    offset: const Offset(0, -2),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: !_isConnected
                    ? SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: _isBusy || _isLeaving
                              ? null
                              : _connectOrUpdateAssociation,
                          icon: _isBusy
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.add_link, size: 18),
                          label: const Text('Connect to Masjid'),
                        ),
                      )
                    : Row(
                        children: [
                          if (!isActiveOnHome) ...[
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: FilledButton.icon(
                                  onPressed: _isBusy || _isLeaving
                                      ? null
                                      : _setActiveOnHome,
                                  icon: const Icon(Icons.home_outlined,
                                      size: 18),
                                  label: const Text('Set Active'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.red,
                                  side: const BorderSide(color: Colors.red),
                                ),
                                onPressed: _isBusy || _isLeaving
                                    ? null
                                    : _confirmLeave,
                                icon: _isLeaving
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.red,
                                        ),
                                      )
                                    : const Icon(Icons.logout, size: 18),
                                label: const Text('Disconnect'),
                              ),
                            ),
                          ),
                        ],
                      ),
                ),
              ),
            ),
    );
  }

  Widget _infoRow(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: AppColors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
          ),
        ),
      ],
    );
  }

  Widget _statusChip(String label, IconData icon, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
