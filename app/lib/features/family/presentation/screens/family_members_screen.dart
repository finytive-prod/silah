import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/l10n/language_provider.dart';
import '../../../../core/network/api_service.dart';

const Map<String, String> familyRelationshipLabels = {
  'SPOUSE': 'Spouse',
  'SON': 'Son',
  'DAUGHTER': 'Daughter',
  'FATHER': 'Father',
  'MOTHER': 'Mother',
  'BROTHER': 'Brother',
  'SISTER': 'Sister',
  'GRANDFATHER': 'Grandfather',
  'GRANDMOTHER': 'Grandmother',
  'OTHER': 'Other',
};

String formatFamilyRelationship(String? code) =>
    familyRelationshipLabels[code?.toUpperCase()] ?? code ?? 'Member';

class FamilyMembersScreen extends ConsumerStatefulWidget {
  const FamilyMembersScreen({super.key});

  @override
  ConsumerState<FamilyMembersScreen> createState() =>
      _FamilyMembersScreenState();
}

class _FamilyMembersScreenState extends ConsumerState<FamilyMembersScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  String _role = 'HEAD';
  bool _canPaySandha = true;
  Map<String, dynamic>? _familyHead;
  List<Map<String, dynamic>> _members = [];

  @override
  void initState() {
    super.initState();
    _loadFamily();
  }

  Future<void> _loadFamily() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final info = await ApiService.instance.getFamilyInfo();
      if (!mounted) return;
      final rawMembers = info['members'] as List<dynamic>? ?? const [];
      setState(() {
        _role = info['role']?.toString() ?? 'HEAD';
        _canPaySandha = info['canPaySandha'] != false;
        _familyHead = info['familyHead'] is Map
            ? Map<String, dynamic>.from(info['familyHead'] as Map)
            : null;
        _members = rawMembers
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = ApiService.getErrorMessage(
          e,
          fallback: 'Could not load family details. Please try again.',
        );
      });
    }
  }

  Future<void> _openAddMemberDialog() async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    String selectedRelationship = 'SPOUSE';
    String? dialogError;
    bool saving = false;

    final added = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Family Member'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameController,
                  enabled: !saving,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Full name *',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: selectedRelationship,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Relationship *',
                    prefixIcon: Icon(Icons.family_restroom_outlined),
                  ),
                  items: familyRelationshipLabels.entries
                      .map(
                        (entry) => DropdownMenuItem<String>(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: saving
                      ? null
                      : (value) {
                          if (value != null) {
                            setDialogState(() => selectedRelationship = value);
                          }
                        },
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: phoneController,
                  enabled: !saving,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[\d+]')),
                    LengthLimitingTextInputFormatter(13),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Mobile number (optional)',
                    hintText: '10-digit number to link account',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'If they use Silah with this number, their account is automatically linked under your household.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    dialogError!,
                    style: const TextStyle(
                      color: AppColors.emergency,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final name = nameController.text.trim();
                      final phone = phoneController.text.trim();
                      if (name.isEmpty) {
                        setDialogState(
                            () => dialogError = 'Please enter a name.');
                        return;
                      }
                      if (phone.isNotEmpty) {
                        final digits = phone.replaceAll(RegExp(r'\D'), '');
                        if (digits.length < 10) {
                          setDialogState(() => dialogError =
                              'Enter a valid 10-digit mobile number or leave it blank.');
                          return;
                        }
                      }
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await ApiService.instance.addFamilyMember(
                          name: name,
                          relationship: selectedRelationship,
                          phone: phone.isEmpty ? null : phone,
                        );
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext, true);
                        }
                      } catch (e) {
                        setDialogState(() {
                          saving = false;
                          dialogError = ApiService.getErrorMessage(
                            e,
                            fallback: 'Could not add family member.',
                          );
                        });
                      }
                    },
              child: saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Add'),
            ),
          ],
        ),
      ),
    );

    nameController.dispose();
    phoneController.dispose();

    if (added == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Family member added.')),
        );
      }
      await _loadFamily();
    }
  }

  Future<void> _openEditMemberDialog(Map<String, dynamic> member) async {
    final id = member['id']?.toString();
    if (id == null) return;
    final nameController =
        TextEditingController(text: member['name']?.toString() ?? '');
    final phoneController =
        TextEditingController(text: member['phone']?.toString() ?? '');
    final rawRel = member['relationship']?.toString().toUpperCase();
    String selectedRelationship =
        familyRelationshipLabels.containsKey(rawRel) ? rawRel! : 'OTHER';
    String? dialogError;
    bool saving = false;

    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Edit Family Member'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameController,
                  enabled: !saving,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Full name *',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: selectedRelationship,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Relationship *',
                    prefixIcon: Icon(Icons.family_restroom_outlined),
                  ),
                  items: familyRelationshipLabels.entries
                      .map(
                        (entry) => DropdownMenuItem<String>(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: saving
                      ? null
                      : (value) {
                          if (value != null) {
                            setDialogState(() => selectedRelationship = value);
                          }
                        },
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: phoneController,
                  enabled: !saving,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[\d+]')),
                    LengthLimitingTextInputFormatter(13),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Mobile number (optional)',
                    hintText: '10-digit number to link account',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    dialogError!,
                    style: const TextStyle(
                      color: AppColors.emergency,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final name = nameController.text.trim();
                      final phone = phoneController.text.trim();
                      if (name.isEmpty) {
                        setDialogState(
                            () => dialogError = 'Please enter a name.');
                        return;
                      }
                      if (phone.isNotEmpty) {
                        final digits = phone.replaceAll(RegExp(r'\D'), '');
                        if (digits.length < 10) {
                          setDialogState(() => dialogError =
                              'Enter a valid 10-digit mobile number or leave it blank.');
                          return;
                        }
                      }
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await ApiService.instance.updateFamilyMember(
                          memberId: id,
                          name: name,
                          relationship: selectedRelationship,
                          phone: phone,
                        );
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext, true);
                        }
                      } catch (e) {
                        setDialogState(() {
                          saving = false;
                          dialogError = ApiService.getErrorMessage(
                            e,
                            fallback: 'Could not update family member.',
                          );
                        });
                      }
                    },
              child: saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );

    nameController.dispose();
    phoneController.dispose();

    if (updated == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Family member updated.')),
        );
      }
      await _loadFamily();
    }
  }

  Future<void> _confirmRemoveMember(Map<String, dynamic> member) async {
    final id = member['id']?.toString();
    final name = member['name']?.toString() ?? 'this member';
    if (id == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove family member?'),
        content: Text('Remove $name from your household?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.emergency,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await ApiService.instance.removeFamilyMember(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$name removed from your household.')),
      );
      await _loadFamily();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ApiService.getErrorMessage(e,
                fallback: 'Could not remove family member.'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(languageProvider);
    final lang = ref.read(languageProvider.notifier);
    final isFamilyMember = _role == 'MEMBER';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          lang.tr(en: 'Family Members', ta: 'குடும்ப உறுப்பினர்கள்'),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loadFamily,
          ),
        ],
      ),
      floatingActionButton: (!_isLoading && !isFamilyMember && _errorMessage == null)
          ? FloatingActionButton.extended(
              onPressed: _openAddMemberDialog,
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Add Member'),
            )
          : null,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _errorMessage != null
                  ? Padding(
                      padding: AppSpacing.screenPadding,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.error_outline,
                              size: 48, color: AppColors.emergency),
                          const SizedBox(height: 12),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: AppColors.textPrimary),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _loadFamily,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _loadFamily,
                      child: ListView(
                        padding: AppSpacing.screenPadding.copyWith(bottom: 96),
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          _buildRoleBanner(isFamilyMember),
                          const SizedBox(height: 20),
                          if (isFamilyMember)
                            _buildFamilyHeadCard()
                          else if (_members.isEmpty)
                            _buildEmptyState()
                          else ...[
                            Text(
                              'Your Family (${_members.length})',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ..._members.map(_buildMemberCard),
                          ],
                        ],
                      ),
                    ),
        ),
      ),
    );
  }

  Widget _buildRoleBanner(bool isFamilyMember) {
    final headName = _familyHead?['name']?.toString() ?? 'your family head';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isFamilyMember
            ? Colors.amber.withValues(alpha: 0.12)
            : AppColors.primaryContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isFamilyMember
              ? Colors.amber.shade700.withValues(alpha: 0.4)
              : AppColors.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isFamilyMember ? Icons.info_outline : Icons.verified_user_outlined,
            color: isFamilyMember ? Colors.amber.shade900 : AppColors.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isFamilyMember ? 'Family Member Account' : 'Family Head Account',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: isFamilyMember
                        ? Colors.amber.shade900
                        : AppColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isFamilyMember
                      ? 'Only $headName (Family Head) pays Sandha for your household and manages family members.'
                      : _canPaySandha
                          ? 'Only you (Family Head) pay Sandha for your household. Family members linked here do not pay separately.'
                          : 'Sandha payments are managed by the family head.',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFamilyHeadCard() {
    final name = _familyHead?['name']?.toString() ?? 'Family Head';
    final phone = _familyHead?['phone']?.toString() ?? '';
    final avatarUrl = _familyHead?['avatarUrl']?.toString().trim();
    final hasAvatar = avatarUrl != null && avatarUrl.isNotEmpty;
    final relationship =
        formatFamilyRelationship(_familyHead?['relationship']?.toString());

    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: AppColors.primaryContainer,
          backgroundImage: hasAvatar ? NetworkImage(avatarUrl) : null,
          child: hasAvatar
              ? null
              : const Icon(Icons.person, color: AppColors.primary),
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          [
            if (phone.isNotEmpty) phone,
            'Listed as: $relationship',
          ].join(' · '),
        ),
        trailing: Chip(
          label: const Text('Family Head'),
          backgroundColor: AppColors.primaryContainer,
          labelStyle: const TextStyle(
            color: AppColors.primary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
      child: Column(
        children: [
          Icon(Icons.family_restroom_outlined,
              size: 64, color: Colors.grey.shade400),
          const SizedBox(height: 14),
          const Text(
            'No family members added yet',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Add your spouse, children, parents, or other household members and specify your relationship. Only you pay Sandha for the family.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildMemberCard(Map<String, dynamic> member) {
    final name = member['name']?.toString() ?? 'Member';
    final phone = member['phone']?.toString();
    final relationship =
        formatFamilyRelationship(member['relationship']?.toString());
    final isLinked = member['isLinkedAccount'] == true;
    final memberUser = member['memberUser'];
    final avatarUrl = (memberUser is Map
            ? memberUser['avatarUrl']
            : member['avatarUrl'])
        ?.toString()
        .trim();
    final hasAvatar = avatarUrl != null && avatarUrl.isNotEmpty;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: AppColors.primaryContainer,
              backgroundImage: hasAvatar ? NetworkImage(avatarUrl) : null,
              child: hasAvatar
                  ? null
                  : const Icon(Icons.person_outline, color: AppColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          relationship,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                      if (phone != null && phone.isNotEmpty)
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            phone,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isLinked
                        ? 'Linked Silah account · Sandha handled by you'
                        : 'No linked Silah account yet · Sandha handled by you',
                    style: TextStyle(
                      fontSize: 11,
                      color: isLinked
                          ? AppColors.primary
                          : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined, color: AppColors.primary),
              tooltip: 'Edit member',
              onPressed: () => _openEditMemberDialog(member),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, color: AppColors.emergency),
              tooltip: 'Remove member',
              onPressed: () => _confirmRemoveMember(member),
            ),
          ],
        ),
      ),
    );
  }
}
