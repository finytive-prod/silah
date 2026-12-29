import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/l10n/language_provider.dart';
import '../../../../core/network/api_service.dart';
import '../../../prayer_times/data/prayer_times_provider.dart';
import '../../../prayer_times/presentation/screens/home_screen.dart';
import 'masjid_details_screen.dart';

class ConnectMasjidScreen extends ConsumerStatefulWidget {
  final int refreshTrigger;
  const ConnectMasjidScreen({super.key, this.refreshTrigger = 0});

  @override
  ConsumerState<ConnectMasjidScreen> createState() =>
      _ConnectMasjidScreenState();
}

class _ConnectMasjidScreenState extends ConsumerState<ConnectMasjidScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _resultsScrollController = ScrollController();
  List<dynamic> _allMasjids = [];
  List<dynamic> _filteredMasjids = [];
  final Set<String> _connectedMasjidIds = <String>{};
  bool _isLoadingConnectedMasjids = true;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _isProcessing = false;
  String? _connectingMasjidId;
  bool _isSearching = false;
  bool _searchTooShort = false;
  bool _hasMore = false;
  String? _loadError;
  int _page = 1;
  int _totalMasjids = 0;
  String _sort = 'NAME_ASC';
  double? _userLatitude;
  double? _userLongitude;
  int _searchRequestId = 0;
  Timer? _searchDebounce;
  MobileScannerController? _scannerController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _scannerController = MobileScannerController();
    _resultsScrollController.addListener(_onResultsScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMasjids(reset: true);
      _loadConnectedMasjids();
    });
  }

  @override
  void didUpdateWidget(covariant ConnectMasjidScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      _loadConnectedMasjids();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scannerController?.dispose();
    _searchDebounce?.cancel();
    _resultsScrollController
      ..removeListener(_onResultsScroll)
      ..dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onResultsScroll() {
    if (_resultsScrollController.hasClients &&
        _resultsScrollController.position.extentAfter < 360 &&
        _hasMore &&
        !_isLoadingMore &&
        !_isLoading) {
      _loadMasjids();
    }
  }

  List<dynamic> get _orderedFilteredMasjids {
    final activeId =
        ref.read(prayerTimesProvider).activeMasjid?['id']?.toString();
    final active = <dynamic>[];
    final connected = <dynamic>[];
    final others = <dynamic>[];
    for (final masjid in _filteredMasjids) {
      final id = masjid['id']?.toString();
      if (id != null && id == activeId) {
        active.add(masjid);
      } else if (id != null && _connectedMasjidIds.contains(id)) {
        connected.add(masjid);
      } else {
        others.add(masjid);
      }
    }
    return [...active, ...connected, ...others];
  }

  Future<void> _loadConnectedMasjids() async {
    final masjids = await ApiService.instance.getMyMasjids();
    if (!mounted) return;
    setState(() {
      _connectedMasjidIds
        ..clear()
        ..addAll(masjids
            .whereType<Map<String, dynamic>>()
            .where((masjid) => masjid['isMember'] != false)
            .map((masjid) => masjid['id']?.toString())
            .whereType<String>());
      _isLoadingConnectedMasjids = false;
    });
  }

  Future<void> _loadMasjids({bool reset = false}) async {
    if (!reset && (_isLoadingMore || !_hasMore)) return;
    final requestId = reset ? ++_searchRequestId : _searchRequestId;
    final requestedPage = reset ? 1 : _page + 1;
    final query = _searchCtrl.text.trim();
    final search = query.length >= 3 ? query : null;
    setState(() {
      _loadError = null;
      if (reset) {
        _isLoading = true;
        _isLoadingMore = false;
        _isSearching = search != null;
        _hasMore = false;
        _allMasjids = [];
        _filteredMasjids = [];
        _totalMasjids = 0;
      } else {
        _isLoadingMore = true;
      }
    });
    try {
      final result = await ApiService.instance.getMasjidsPage(
        search: search,
        page: requestedPage,
        limit: 20,
        sort: _sort,
        latitude: _sort == 'NEAREST' ? _userLatitude : null,
        longitude: _sort == 'NEAREST' ? _userLongitude : null,
      );
      if (!mounted || requestId != _searchRequestId) return;
      final items = (result['items'] as List<dynamic>? ?? const []);
      setState(() {
        if (reset) {
          _allMasjids = items;
        } else {
          final knownIds =
              _allMasjids.map((masjid) => masjid['id']?.toString()).toSet();
          _allMasjids.addAll(items
              .where((masjid) => !knownIds.contains(masjid['id']?.toString())));
        }
        _filteredMasjids = _allMasjids;
        _page = (result['page'] as num?)?.toInt() ?? requestedPage;
        _totalMasjids =
            (result['total'] as num?)?.toInt() ?? _allMasjids.length;
        _hasMore = result['hasMore'] == true;
        _isLoading = false;
        _isLoadingMore = false;
        _isSearching = false;
      });
    } catch (error) {
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _isLoading = false;
        _isLoadingMore = false;
        _isSearching = false;
        _loadError = error.toString();
      });
    }
  }

  Future<void> _selectSort(String? sort) async {
    if (sort == null) return;
    if (sort == 'NEAREST') {
      try {
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw Exception('Turn on location services to find nearby masjids.');
        }
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          throw Exception('Location permission is needed for nearby search.');
        }
        final position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 12),
          ),
        );
        if (!mounted) return;
        setState(() {
          _userLatitude = position.latitude;
          _userLongitude = position.longitude;
          _sort = sort;
        });
        await _loadMasjids(reset: true);
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
      return;
    }
    setState(() => _sort = sort);
    await _loadMasjids(reset: true);
  }

  void _onSearchChanged(String query) {
    final q = query.trim().toLowerCase();
    _searchDebounce?.cancel();
    final requestId = ++_searchRequestId;

    final localMatches = _allMasjids.where((m) {
      final name = (m['name'] ?? '').toString().toLowerCase();
      final nameTa = (m['nameTa'] ?? '').toString().toLowerCase();
      final city = (m['city'] ?? '').toString().toLowerCase();
      final address = (m['address'] ?? '').toString().toLowerCase();
      return name.contains(q) ||
          nameTa.contains(q) ||
          city.contains(q) ||
          address.contains(q);
    }).toList();

    if (q.isEmpty) {
      _searchRequestId++;
      setState(() {
        _filteredMasjids = _allMasjids;
        _isSearching = false;
        _searchTooShort = false;
      });
      _loadMasjids(reset: true);
      return;
    }

    if (q.length < 3) {
      setState(() {
        _filteredMasjids = localMatches;
        _isLoading = false;
        _isLoadingMore = false;
        _isSearching = false;
        _searchTooShort = true;
        _hasMore = false;
        _loadError = null;
      });
      return;
    }

    setState(() {
      _filteredMasjids = localMatches;
      _isSearching = true;
      _searchTooShort = false;
    });
    _searchDebounce = Timer(const Duration(seconds: 1), () async {
      if (!mounted || requestId != _searchRequestId) return;
      await _loadMasjids(reset: true);
    });
  }

  Future<void> _openMasjidDetails(
    String masjidId, {
    Map<String, dynamic>? initialMasjid,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MasjidDetailsScreen(
          masjidId: masjidId,
          initialMasjid: initialMasjid,
        ),
      ),
    );
    if (!mounted) return;
    await _loadConnectedMasjids();
  }

  Future<void> _handleJoinMasjid(String masjidId, String masjidName) async {
    if (_isProcessing) return;
    final masjid = _allMasjids.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id']?.toString() == masjidId,
          orElse: () => null,
        );
    await _openMasjidDetails(masjidId, initialMasjid: masjid);
  }

  Future<void> _completeMasjidJoin(String masjidId, String masjidName) async {
    if (mounted) {
      setState(() {
        _isProcessing = false;
        _connectingMasjidId = null;
      });
    }
    final masjid = _allMasjids.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id']?.toString() == masjidId,
          orElse: () => null,
        );
    await _openMasjidDetails(masjidId, initialMasjid: masjid);
  }

  Future<void> _openMasjidLocation(Map<String, dynamic> masjid) async {
    final mapUrl = masjid['mapUrl']?.toString();
    if (mapUrl != null &&
        mapUrl.trim().isNotEmpty &&
        mapUrl.startsWith('http')) {
      final uri = Uri.parse(mapUrl.trim());
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }

    final lat = masjid['latitude'];
    final lng = masjid['longitude'];
    String query;
    if (lat != null && lng != null) {
      query = '$lat,$lng';
    } else {
      query = Uri.encodeComponent(
          '${masjid['name'] ?? ''}, ${masjid['city'] ?? ''}');
    }
    final mapsUri =
        Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    if (await canLaunchUrl(mapsUri)) {
      await launchUrl(mapsUri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _onQrDetected(BarcodeCapture capture) async {
    if (_isProcessing) return;
    final barcode = capture.barcodes.firstOrNull;
    if (barcode == null || barcode.rawValue == null) return;

    final token = barcode.rawValue!.trim();
    setState(() => _isProcessing = true);

    try {
      final masjid = await ApiService.instance.getMasjidByQr(token);
      if (masjid != null && mounted) {
        await _completeMasjidJoin(
          masjid['id'].toString(),
          masjid['name']?.toString() ?? 'Masjid',
        );
      } else if (mounted) {
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.red,
            content: Text('Invalid or unrecognized Masjid QR code'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ApiService.getErrorMessage(e,
                fallback: 'Could not connect from this QR code')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(languageProvider);
    final lang = ref.read(languageProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: Text(
            lang.tr(en: 'Connect with Masjid', ta: 'பள்ளிவாசலுடன் இணையவும்')),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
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
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.secondary,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: [
            Tab(
              icon: const Icon(Icons.search),
              text: lang.tr(en: 'Search & Add', ta: 'தேடி இணைக்கவும்'),
            ),
            Tab(
              icon: const Icon(Icons.qr_code_scanner),
              text: lang.tr(en: 'Scan QR Code', ta: 'QR ஸ்கேன்'),
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: TabBarView(
          controller: _tabController,
          children: [
            // Tab 1: Search & Add
            _buildSearchAndAddTab(lang),

            // Tab 2: Scan QR Code
            _buildQrScannerTab(lang),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchAndAddTab(LanguageNotifier lang) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 8),
                  TextField(
                    controller: _searchCtrl,
                    onChanged: _onSearchChanged,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search,
                          color: AppColors.primary, size: 20),
                      hintText: lang.tr(
                        en: 'Search masjid by name or city...',
                        ta: 'பள்ளிவாசல் பெயர் அல்லது ஊர் தேடுக...',
                      ),
                      isDense: true,
                      suffixIcon: _searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip:
                                  lang.tr(en: 'Clear search', ta: 'நீக்கு'),
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                _onSearchChanged('');
                              },
                            ),
                      filled: true,
                      fillColor: const Color(0xFFF7F8FA),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.outline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.outline),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.sort, size: 16, color: Colors.grey.shade600),
                      const SizedBox(width: 6),
                      Text(
                        lang.tr(en: 'Sort by', ta: 'வரிசை'),
                        style: TextStyle(
                            color: Colors.grey.shade600, fontSize: 12),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButton<String>(
                          value: _sort,
                          underline: const SizedBox.shrink(),
                          isExpanded: true,
                          isDense: true,
                          style: const TextStyle(
                              fontSize: 13,
                              color: Colors.black87,
                              fontWeight: FontWeight.w500),
                          items: [
                            DropdownMenuItem(
                              value: 'NAME_ASC',
                              child: Text(
                                  lang.tr(en: 'Name A–Z', ta: 'பெயர் A–Z')),
                            ),
                            DropdownMenuItem(
                              value: 'NAME_DESC',
                              child: Text(
                                  lang.tr(en: 'Name Z–A', ta: 'பெயர் Z–A')),
                            ),
                            DropdownMenuItem(
                              value: 'NEAREST',
                              child: Text(lang.tr(
                                  en: 'Nearest to me', ta: 'அருகிலுள்ளவை')),
                            ),
                          ],
                          onChanged: _selectSort,
                        ),
                      ),
                      if (_sort == 'NEAREST' && _userLatitude != null)
                        Text(
                          lang.tr(en: 'Nearby', ta: 'அருகில்'),
                          style: const TextStyle(
                            color: AppColors.primary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  if (_searchTooShort)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 4),
                      child: Text(
                        lang.tr(
                          en: 'Type at least 3 characters. Results search after you pause typing.',
                          ta: 'குறைந்தது 3 எழுத்துகள் உள்ளிடுங்கள். தட்டச்சை நிறுத்தியதும் தேடப்படும்.',
                        ),
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_isSearching) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _isLoading && _filteredMasjids.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _filteredMasjids.isEmpty
                  ? _buildMasjidSearchEmptyState(lang)
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                              child: Text(
                                _isSearching
                                    ? lang.tr(
                                        en: 'Searching masjids…',
                                        ta: 'பள்ளிவாசல்கள் தேடப்படுகின்றன…',
                                      )
                                    : lang.tr(
                                        en: '$_totalMasjids masjid${_totalMasjids == 1 ? '' : 's'} found',
                                        ta: '$_totalMasjids பள்ளிவாசல்கள் கிடைத்தன',
                                      ),
                                style: TextStyle(
                                  color: Colors.grey.shade700,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Expanded(
                              child: ListView.builder(
                                controller: _resultsScrollController,
                                padding:
                                    const EdgeInsets.fromLTRB(12, 4, 12, 16),
                                itemCount: _filteredMasjids.length +
                                    (_isLoadingMore || _loadError != null
                                        ? 1
                                        : 0),
                                itemBuilder: (context, index) {
                                  if (index >= _filteredMasjids.length) {
                                    if (_loadError != null) {
                                      return Center(
                                        child: Padding(
                                          padding: const EdgeInsets.all(14),
                                          child: OutlinedButton.icon(
                                            onPressed: () => _loadMasjids(),
                                            icon: const Icon(Icons.refresh,
                                                size: 16),
                                            label: Text(lang.tr(
                                              en: 'Could not load more · Retry',
                                              ta: 'மேலும் ஏற்ற முடியவில்லை · மீண்டும் முயற்சி',
                                            )),
                                          ),
                                        ),
                                      );
                                    }
                                    return const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Center(
                                        child: CircularProgressIndicator(),
                                      ),
                                    );
                                  }
                                  return _buildMasjidResultCard(
                                    _orderedFilteredMasjids[index],
                                    lang,
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildMasjidSearchEmptyState(LanguageNotifier lang) {
    final query = _searchCtrl.text.trim();
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mosque_outlined, size: 56, color: Colors.grey.shade400),
            const SizedBox(height: 14),
            Text(
              _loadError != null
                  ? lang.tr(
                      en: 'Could not load masjids',
                      ta: 'பள்ளிவாசல்களை ஏற்ற முடியவில்லை',
                    )
                  : _isSearching
                      ? lang.tr(en: 'Searching masjids…', ta: 'தேடுகிறது…')
                      : query.isEmpty
                          ? lang.tr(
                              en: 'No masjids are available right now',
                              ta: 'தற்போது பள்ளிவாசல்கள் இல்லை',
                            )
                          : lang.text('No masjids match your search'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            if (_loadError != null) ...[
              const SizedBox(height: 8),
              Text(
                lang.tr(
                  en: 'Check your connection and retry.',
                  ta: 'இணைப்பைச் சரிபார்த்து மீண்டும் முயற்சிக்கவும்.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _loadMasjids(reset: true),
                icon: const Icon(Icons.refresh),
                label: Text(lang.tr(en: 'Retry', ta: 'மீண்டும் முயற்சி')),
              ),
            ] else if (query.isNotEmpty && !_isSearching) ...[
              const SizedBox(height: 6),
              Text(
                lang.tr(
                  en: 'Check the spelling or try a nearby city name.',
                  ta: 'எழுத்துப்பிழையைச் சரிபார்த்து, ஊர் பெயரையும் முயற்சிக்கவும்.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMasjidResultCard(
    dynamic masjid,
    LanguageNotifier lang,
  ) {
    final map = Map<String, dynamic>.from(masjid as Map);
    final name = (map['name'] ?? 'Masjid').toString();
    final city = (map['city'] ?? '').toString().trim();
    final address = (map['address'] ?? '').toString().trim();
    final location = [
      if (address.isNotEmpty) address,
      if (city.isNotEmpty && city.toLowerCase() != address.toLowerCase()) city,
    ].join(' • ');
    final distanceKm = (map['distanceKm'] as num?)?.toDouble();
    final masjidId = map['id']?.toString();
    final activeId =
        ref.watch(prayerTimesProvider).activeMasjid?['id']?.toString();
    final isActive = masjidId != null && masjidId == activeId;
    final isConnected =
        masjidId != null && _connectedMasjidIds.contains(masjidId);
    final isThisConnecting =
        _isProcessing && masjidId != null && _connectingMasjidId == masjidId;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: isActive
          ? AppColors.primaryContainer.withValues(alpha: 0.35)
          : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isActive ? AppColors.primary : AppColors.outline,
          width: isActive ? 1.6 : 1,
        ),
      ),
      child: InkWell(
        onTap: masjidId == null
            ? null
            : () => _openMasjidDetails(masjidId, initialMasjid: map),
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: isActive
                        ? AppColors.primary
                        : AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.mosque,
                      color: isActive ? Colors.white : AppColors.primary,
                      size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (isActive) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'ACTIVE',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (location.isNotEmpty)
                            Expanded(
                              child: Text(
                                location,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ),
                          if (distanceKm != null) ...[
                            if (location.isNotEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 4),
                                child: Text('•',
                                    style: TextStyle(
                                        fontSize: 11, color: Colors.grey)),
                              ),
                            Text(
                              distanceKm < 1
                                  ? '${(distanceKm * 1000).round()}m'
                                  : '${distanceKm.toStringAsFixed(1)}km',
                              style: const TextStyle(
                                color: AppColors.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SizedBox(
                  height: 32,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _openMasjidLocation(map),
                    icon: const Icon(Icons.directions_outlined, size: 16),
                    label: Text(lang.tr(en: 'Location', ta: 'இடம்'),
                        style: const TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 32,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _isProcessing ||
                            _isLoadingConnectedMasjids ||
                            masjidId == null ||
                            isConnected
                        ? null
                        : () => _handleJoinMasjid(masjidId, name),
                    icon: _isLoadingConnectedMasjids
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : isThisConnecting
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Icon(
                                isConnected
                                    ? Icons.check_circle_outline
                                    : Icons.add_link,
                                size: 16),
                    label: Text(
                      _isLoadingConnectedMasjids
                          ? lang.tr(en: 'Checking…', ta: 'சரிபார்க்கிறது…')
                          : isConnected
                              ? lang.tr(en: 'Connected', ta: 'இணைக்கப்பட்டது')
                              : isThisConnecting
                                  ? lang.tr(
                                      en: 'Connecting…', ta: 'இணைக்கிறது…')
                                  : lang.tr(en: 'Connect', ta: 'இணை'),
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildQrScannerTab(LanguageNotifier lang) {
    return Stack(
      children: [
        MobileScanner(
          controller: _scannerController,
          onDetect: _onQrDetected,
          errorBuilder: (context, error) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.videocam_off_outlined,
                        size: 52, color: Colors.white70),
                    const SizedBox(height: 12),
                    Text(
                      'Camera could not start (${error.errorCode.name}). Please allow Camera permission in Settings and try again.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => _scannerController?.start(),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry Camera'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        // Overlay Instruction
        Positioned(
          bottom: 40,
          left: 20,
          right: 20,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.qr_code_scanner,
                    color: AppColors.secondary, size: 36),
                const SizedBox(height: 8),
                Text(
                  lang.tr(
                    en: 'Point camera at Masjid QR Code to instantly connect',
                    ta: 'உடனடியாக இணைய பள்ளிவாசல் QR குறியீட்டை ஸ்கேன் செய்யவும்',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600),
                ),
                if (_isProcessing) ...[
                  const SizedBox(height: 12),
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                        color: AppColors.secondary, strokeWidth: 2),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
