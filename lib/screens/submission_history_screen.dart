import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/local_submission_draft.dart';
import '../models/submission.dart';
import '../models/lookup_models.dart';
import '../models/hcp.dart';
import '../models/hcp_account.dart';
import '../services/api_service.dart';
import 'components/app_drawer.dart';
import 'components/user_initials_avatar.dart';
import 'hcp_wizard_screen.dart';

class SubmissionHistoryScreen extends StatefulWidget {
  final String? initialStatusFilter;

  const SubmissionHistoryScreen({Key? key, this.initialStatusFilter}) : super(key: key);

  @override
  State<SubmissionHistoryScreen> createState() => _SubmissionHistoryScreenState();
}

class _SubmissionHistoryScreenState extends State<SubmissionHistoryScreen> {
  List<HcpProfileSubmission> _submissions = [];
  Map<String, LocalSubmissionDraft> _localDraftsById = {};
  Map<String, DuplicateDraftSubmissionMatch> _alreadySubmittedDraftMatches = {};
  bool _isLoading = true;
  bool _isRefreshing = false;
  ApiService? _listeningApiService;
  int _lastObservedSyncVersion = 0;

  // Filter & Sort State
  bool _showFilters = true;
  bool _isAscending = false;
  String _sortField = 'Created On';

  final TextEditingController _idFilterCtrl = TextEditingController();
  final TextEditingController _doctorNameFilterCtrl = TextEditingController();
  final TextEditingController _typeFilterCtrl = TextEditingController();
  String _practiceFilter = 'All';
  String _statusFilter = 'All';
  String _programFilter = 'All';
  bool _onlyMySubmissions = false;

  // Selection & Bulk Approval State
  final Set<String> _selectedSubmissionNames = {};
  bool _isBulkApproving = false;

  @override
  void initState() {
    super.initState();
    final apiService = Provider.of<ApiService>(context, listen: false);
    _listeningApiService = apiService;
    _lastObservedSyncVersion = apiService.offlineSyncCompletedVersion;
    apiService.addListener(_onApiServiceChanged);

    if (apiService.isMedRep) {
      _onlyMySubmissions = true;
    }
    if (apiService.isAdmin || apiService.isSfe) {
      _programFilter = 'All';
    } else if (apiService.selectedProgram.isNotEmpty && apiService.selectedProgram != 'All') {
      _programFilter = apiService.selectedProgram;
    }
    if (widget.initialStatusFilter != null && widget.initialStatusFilter!.isNotEmpty) {
      _statusFilter = widget.initialStatusFilter!;
    }
    _loadSubmissions();
  }

  void _onApiServiceChanged() {
    final api = _listeningApiService;
    if (!mounted || api == null) return;
    if (api.offlineSyncCompletedVersion != _lastObservedSyncVersion) {
      _lastObservedSyncVersion = api.offlineSyncCompletedVersion;
      _loadSubmissions();
    }
  }

  @override
  void dispose() {
    _listeningApiService?.removeListener(_onApiServiceChanged);
    _idFilterCtrl.dispose();
    _doctorNameFilterCtrl.dispose();
    _typeFilterCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSubmissions({bool forceRefresh = false}) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    if (forceRefresh) {
      apiService.invalidateResourceCaches(submissions: true);
    }

    // Instant stale-while-revalidate hydration from warm memory caches (<50ms perceived load)
    if (_submissions.isEmpty &&
        (apiService.cachedSubmissions.isNotEmpty || apiService.localSubmissionDrafts.isNotEmpty)) {
      final cachedDrafts = apiService.localSubmissionDrafts;
      _localDraftsById = {for (final d in cachedDrafts) d.draftId: d};
      _submissions = <HcpProfileSubmission>[
        ...cachedDrafts.map((d) => d.toDisplaySubmission()),
        ...apiService.cachedSubmissions,
      ];
    }

    final bool hasVisibleData = _submissions.isNotEmpty;
    if (mounted) {
      setState(() {
        _isLoading = !hasVisibleData;
        _isRefreshing = hasVisibleData;
      });
    }
    try {
      final results = await Future.wait([
        apiService.fetchSubmissions().catchError((_) => apiService.cachedSubmissions),
        apiService.fetchLocalSubmissionDrafts().catchError((_) => <LocalSubmissionDraft>[]),
        apiService.fetchTerritoryInfos().catchError((_) => <TerritoryInfo>[]),
        apiService.fetchSalesPersons().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      final serverItems = results[0] as List<HcpProfileSubmission>;
      final localDrafts = results[1] as List<LocalSubmissionDraft>;
      final draftMap = <String, LocalSubmissionDraft>{
        for (final d in localDrafts) d.draftId: d,
      };
      final submittedComparisonPool = <HcpProfileSubmission>[
        ...apiService.pendingOfflineSubmissions,
        ...serverItems,
      ];
      final dupMatches = <String, DuplicateDraftSubmissionMatch>{};
      for (final d in localDrafts) {
        final sub = d.submission;
        final match = ApiService.matchSubmittedDuplicateForDraft(
          existingSubmissions: submittedComparisonPool,
          draftHcpId: d.isNewDoctor ? '' : sub.hcpName,
          draftFirstName: sub.firstName,
          draftMiddleName: sub.middleName,
          draftLastName: sub.lastName,
          draftFullName: sub.hcpFullName ?? d.displayTitle,
          draftPrcNumber: sub.prcNumber,
          draftProgram: (sub.accountOrProgram ?? '').trim().isNotEmpty ? sub.accountOrProgram : d.program,
          draftHcpType: sub.hcpType,
          draftHcpPractice: sub.hcpPractice,
          draftOwner: d.ownerUser.isNotEmpty ? d.ownerUser : apiService.loggedInEmail,
          isNewDoctor: d.isNewDoctor,
        );
        if (match != null) {
          dupMatches[d.draftId] = match;
        }
      }
      final items = <HcpProfileSubmission>[
        ...localDrafts.map((d) => d.toDisplaySubmission()),
        ...serverItems,
      ];
      if (!mounted) return;
      setState(() {
        _localDraftsById = draftMap;
        _alreadySubmittedDraftMatches = dupMatches;
        _submissions = items;
        _isLoading = false;
        _isRefreshing = false;
        // Prune any selected items that no longer exist or are not pending approval
        _selectedSubmissionNames.removeWhere((id) =>
            !items.any((s) => s.name == id && (s.workflowState == 'Pending Approval' || s.status == 'Pending Approval')));
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isRefreshing = false;
      });
    }
  }

  Future<void> _handleBulkApprove(List<HcpProfileSubmission> selectedItems) async {
    if (selectedItems.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.check_circle_outline, color: Color(0xFF16A34A), size: 24),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Bulk Approve Submissions',
                style: TextStyle(color: Color(0xFF0F172A), fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to approve ${selectedItems.length} selected submission(s)?',
              style: const TextStyle(color: Color(0xFF1E293B), fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              'This will approve the profiles, commit any new doctors to the universal HCP Masterlist, and sync their HCP Accounts for their respective programs.',
              style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
            ),
            const SizedBox(height: 12),
            Container(
              constraints: const BoxConstraints(maxHeight: 140),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: selectedItems.length,
                separatorBuilder: (_, __) => const Divider(height: 8, thickness: 0.5),
                itemBuilder: (_, i) {
                  final s = selectedItems[i];
                  return Row(
                    children: [
                      const Icon(Icons.person_outline, size: 14, color: Color(0xFF64748B)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          (s.hcpFullName != null && s.hcpFullName!.isNotEmpty) ? s.hcpFullName! : (s.hcpName.isNotEmpty ? s.hcpName : s.name ?? ''),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color(0xFF0F172A)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('Pending Approval', style: TextStyle(fontSize: 10, color: Color(0xFFD97706), fontWeight: FontWeight.w600)),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.check, size: 18),
            label: Text('Approve All (${selectedItems.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(dlgCtx, true),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final apiService = Provider.of<ApiService>(context, listen: false);
    setState(() => _isBulkApproving = true);

    String progressMessage = 'Preparing bulk approval...';
    StateSetter? dialogSetState;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (loadingCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          dialogSetState = setModalState;
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            content: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  const CircularProgressIndicator(color: Color(0xFF16A34A)),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(
                      progressMessage,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: Color(0xFF0F172A)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    final result = await apiService.bulkApproveSubmissions(
      selectedItems,
      onProgress: (cur, tot, docName) {
        if (mounted && dialogSetState != null) {
          dialogSetState!(() {
            progressMessage = 'Approving ($cur/$tot): $docName...';
          });
        }
      },
    );

    if (mounted) {
      Navigator.pop(context); // Close loading dialog
      setState(() {
        _isBulkApproving = false;
        _selectedSubmissionNames.clear();
      });
      await _loadSubmissions();

      final int successCount = result['successCount'] ?? 0;
      final int failureCount = result['failureCount'] ?? 0;
      if (failureCount == 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF16A34A),
            content: Text('Successfully approved $successCount doctor profile submission(s)!'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFD97706),
            content: Text('Approved $successCount submission(s). $failureCount encountered an error.'),
          ),
        );
      }
    }
  }

  Future<void> _handleApplyWorkflowAction(BuildContext modalCtx, HcpProfileSubmission submission, String action, {String remarks = ''}) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final subName = submission.name ?? '';
    if (subName.isNotEmpty && apiService.isSubmissionInFlight(subName)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Action already in-flight for this submission. Please wait.')),
      );
      return;
    }
    final Color actionColor = action == 'Approve'
        ? const Color(0xFF16A34A)
        : action == 'Reject'
            ? const Color(0xFFDC2626)
            : const Color(0xFF2563EB);
    final String statusLabel = action == 'Approve'
        ? 'Approving & syncing masterlist...'
        : action == 'Reject'
            ? 'Applying rejection...'
            : action == 'Submit for Approval'
                ? 'Submitting for approval...'
                : 'Processing submission...';
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (loadingCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          content: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.8, color: actionColor),
                ),
                const SizedBox(width: 16),
                Flexible(
                  child: Text(
                    statusLabel,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final updatedSub = await apiService.applyWorkflowAction(submission, action, remarks: remarks);

      if (mounted) {
        Navigator.pop(context); // Close loading dialog immediately upon server confirmation
        Navigator.pop(modalCtx); // Close detail modal
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: actionColor,
            content: Text(
              action == 'Approve'
                  ? 'Submission Approved! Doctor registered in Masterlist and synced to HCP Account.'
                  : action == 'Select for Processing'
                      ? 'Action applied: Selected for Processing (State: Processed).'
                      : action == 'Submit for Approval'
                          ? 'Action applied: Submitted for Approval (State: Pending Approval).'
                          : action == 'Reject'
                              ? 'Action applied: Submission Rejected.'
                              : 'Workflow Action "$action" applied successfully.',
            ),
          ),
        );
        setState(() {
          final idx = _submissions.indexWhere((s) => s.name == submission.name);
          if (idx != -1) {
            _submissions[idx] = updatedSub;
          }
          _selectedSubmissionNames.remove(submission.name);
        });
        // Silently refresh related masterlists & submissions in background without blocking the user
        unawaited(_refreshAfterWorkflowAction(apiService, action));
      }
    } catch (e) {
      if (mounted) {
        Navigator.pop(context); // Close loading dialog
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
            content: Text(ApiService.formatUserFriendlyError(e, actionLabel: action.toLowerCase())),
          ),
        );
      }
    }
  }

  Future<void> _refreshAfterWorkflowAction(ApiService apiService, String action) async {
    try {
      await Future.wait([
        if (action == 'Approve') apiService.fetchDoctors().catchError((_) => <Hcp>[]),
        if (action == 'Approve') apiService.fetchHcpAccounts().catchError((_) => <HcpAccount>[]),
        _loadSubmissions(forceRefresh: true),
      ]);
    } catch (_) {}
  }

  bool _matchesProgram(HcpProfileSubmission item, String progFilter) {
    return LocationResolver.isSameProgram(item.accountOrProgram, progFilter);
  }

  int _getProgramTotalCount(ApiService apiService) {
    List<HcpProfileSubmission> list = List.from(_submissions);

    // 1. Role-based Program Isolation
    if (apiService.isAdmin || apiService.isSfe) {
      if (_programFilter != 'All') {
        list = list.where((item) => _matchesProgram(item, _programFilter)).toList();
      }
    } else {
      final userProg = apiService.selectedProgram.isNotEmpty && apiService.selectedProgram != 'All'
          ? apiService.selectedProgram
          : _programFilter;
      if (userProg.isNotEmpty && userProg.toLowerCase() != 'all') {
        list = list.where((item) => item.isSavedLocalDraft || _matchesProgram(item, userProg)).toList();
      }
    }

    // District / Territory Isolation for both DSM (managed district) and MedRep (assigned territory)
    // Local unsent Drafts are already owner-scoped to the signed-in user, so always keep them visible.
    if (!apiService.isAdmin && !apiService.isSfe) {
      list = list
          .where((item) => item.isSavedLocalDraft || apiService.canCurrentUserAccessSubmission(item))
          .toList();
    }

    // 2. Optional personal submissions filter for Admin / SFE
    if ((apiService.isAdmin || apiService.isSfe) && _onlyMySubmissions) {
      list = list.where((item) => apiService.matchesCurrentUserIdentity(
        email: ApiService.primarySubmissionEmail(item),
        salesPerson: item.salesPerson,
      )).toList();
    }

    return list.length;
  }

  String _formatSubmissionDate12Hr(String? dateStr) {
    if (dateStr == null || dateStr.trim().isEmpty || dateStr == 'N/A' || dateStr == 'No date') {
      return 'No date';
    }
    final raw = dateStr.trim();
    if (raw.toUpperCase().contains('AM') || raw.toUpperCase().contains('PM')) {
      return raw;
    }
    try {
      DateTime? dt = DateTime.tryParse(raw);
      if (dt == null && raw.contains(' ')) {
        final parts = raw.split(' ');
        if (parts.length >= 2) {
          final datePart = parts[0];
          final timePart = parts[1];
          dt = DateTime.tryParse('${datePart}T$timePart');
          if (dt == null && datePart.contains('-')) {
            final dp = datePart.split('-');
            if (dp.length == 3) {
              if (dp[0].length == 4) {
                // yyyy-MM-dd
                dt = DateTime.tryParse('${dp[0]}-${dp[1].padLeft(2, '0')}-${dp[2].padLeft(2, '0')}T$timePart');
              } else if (dp[2].length == 4) {
                // MM-dd-yyyy
                dt = DateTime.tryParse('${dp[2]}-${dp[0].padLeft(2, '0')}-${dp[1].padLeft(2, '0')}T$timePart');
              }
            }
          }
        }
      }
      if (dt != null) {
        final local = dt.toLocal();
        final int hour12 = local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
        final String period = local.hour >= 12 ? 'PM' : 'AM';
        final String month = local.month.toString().padLeft(2, '0');
        final String day = local.day.toString().padLeft(2, '0');
        final String year = local.year.toString();
        final String hour = hour12.toString().padLeft(2, '0');
        final String minute = local.minute.toString().padLeft(2, '0');
        final String second = local.second.toString().padLeft(2, '0');
        return '$month-$day-$year $hour:$minute:$second $period';
      }
    } catch (_) {}
    return raw;
  }

  List<HcpProfileSubmission> _getFilteredAndSortedSubmissions(ApiService apiService) {
    List<HcpProfileSubmission> list = List.from(_submissions);

    // 1. Role-based Program Isolation
    if (apiService.isAdmin || apiService.isSfe) {
      if (_programFilter != 'All') {
        list = list.where((item) => _matchesProgram(item, _programFilter)).toList();
      }
    } else {
      final userProg = apiService.selectedProgram.isNotEmpty && apiService.selectedProgram != 'All'
          ? apiService.selectedProgram
          : _programFilter;
      if (userProg.isNotEmpty && userProg.toLowerCase() != 'all') {
        list = list.where((item) => item.isSavedLocalDraft || _matchesProgram(item, userProg)).toList();
      }
    }

    // District / Territory Isolation for both DSM (managed district) and MedRep (assigned territory)
    // Local unsent Drafts are already owner-scoped to the signed-in user, so always keep them visible.
    if (!apiService.isAdmin && !apiService.isSfe) {
      list = list
          .where((item) => item.isSavedLocalDraft || apiService.canCurrentUserAccessSubmission(item))
          .toList();
    }

    // 2. Optional personal submissions filter for Admin / SFE
    if ((apiService.isAdmin || apiService.isSfe) && _onlyMySubmissions) {
      list = list.where((item) => apiService.matchesCurrentUserIdentity(
        email: ApiService.primarySubmissionEmail(item),
        salesPerson: item.salesPerson,
      )).toList();
    }

    if (_idFilterCtrl.text.trim().isNotEmpty) {
      final q = _idFilterCtrl.text.trim().toLowerCase();
      list = list.where((item) => (item.name ?? '').toLowerCase().contains(q)).toList();
    }
    if (_doctorNameFilterCtrl.text.trim().isNotEmpty) {
      final q = _doctorNameFilterCtrl.text.trim().toLowerCase();
      list = list.where((item) {
        final name = (item.hcpFullName ?? item.hcpName).toLowerCase();
        final fn = (item.firstName ?? '').toLowerCase();
        final ln = (item.lastName ?? '').toLowerCase();
        return name.contains(q) || fn.contains(q) || ln.contains(q);
      }).toList();
    }
    if (_typeFilterCtrl.text.trim().isNotEmpty) {
      final q = _typeFilterCtrl.text.trim().toLowerCase();
      list = list.where((item) => (item.hcpType ?? '').toLowerCase().contains(q)).toList();
    }
    if (_practiceFilter != 'All') {
      list = list.where((item) => (item.hcpPractice ?? '').toLowerCase() == _practiceFilter.toLowerCase()).toList();
    }
    if (_statusFilter != 'All') {
      list = list.where((item) {
        if (_statusFilter == 'Pending Sync') {
          return item.isOfflinePendingSync;
        }
        if (item.isOfflinePendingSync) {
          return false;
        }
        final wf = (item.workflowState ?? item.status ?? '').toLowerCase().trim();
        switch (_statusFilter) {
          case 'Draft':
            return wf == 'draft';
          case 'Processed':
            return wf == 'processed' || wf.contains('proc');
          case 'Pending Approval':
            return (wf.contains('pend') || wf.isEmpty) && item.docstatus == 0 && wf != 'draft' && wf != 'processed';
          case 'Approved':
            return (wf == 'approved' && !wf.contains('pend')) || item.docstatus == 1;
          case 'Rejected':
            return wf == 'rejected' || wf.contains('reject') || item.docstatus == 2;
          default:
            return true;
        }
      }).toList();
    }

    list.sort((a, b) {
      int cmp = 0;
      switch (_sortField) {
        case 'Name of Doctor':
          cmp = (a.hcpFullName ?? a.hcpName).compareTo(b.hcpFullName ?? b.hcpName);
          break;
        case 'First Name':
          cmp = (a.firstName ?? '').compareTo(b.firstName ?? '');
          break;
        case 'Middle Name':
          cmp = (a.middleName ?? '').compareTo(b.middleName ?? '');
          break;
        case 'Last Name':
          cmp = (a.lastName ?? '').compareTo(b.lastName ?? '');
          break;
        case 'ID':
          cmp = (a.name ?? '').compareTo(b.name ?? '');
          break;
        case 'Type':
          cmp = (a.hcpType ?? '').compareTo(b.hcpType ?? '');
          break;
        case 'Practice':
          cmp = (a.hcpPractice ?? '').compareTo(b.hcpPractice ?? '');
          break;
        case 'Status':
          final sa = a.status ?? a.workflowState ?? a.applicationStatus ?? '';
          final sb = b.status ?? b.workflowState ?? b.applicationStatus ?? '';
          cmp = sa.compareTo(sb);
          break;
        case 'Institution':
          cmp = (a.institution ?? '').compareTo(b.institution ?? '');
          break;
        case 'Last Updated On':
        case 'Created On':
        default:
          cmp = (a.submissionDate ?? '').compareTo(b.submissionDate ?? '');
          break;
      }
      return _isAscending ? cmp : -cmp;
    });

    return list;
  }

  void _startNewSubmission() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HcpWizardScreen()),
    ).then((_) => _loadSubmissions());
  }

  Future<void> _openLocalDraft(HcpProfileSubmission item) async {
    final draftId = item.localDraftId ?? item.name ?? '';
    if (draftId.isEmpty) return;
    final apiService = Provider.of<ApiService>(context, listen: false);
    final draft = _localDraftsById[draftId] ?? await apiService.getLocalSubmissionDraftById(draftId);
    if (!mounted) return;
    if (draft == null) {
      await _loadSubmissions();
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => HcpWizardScreen(localDraft: draft)),
    );
    if (!mounted) return;
    await _loadSubmissions();
  }

  Future<void> _confirmDeleteLocalDraft(HcpProfileSubmission item) async {
    final draftId = item.localDraftId ?? item.name ?? '';
    if (draftId.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Discard Local Draft?',
          style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 16),
        ),
        content: Text(
          'Delete "${item.hcpFullName ?? draftId}" from this device? This local draft has not been submitted to ERPNext.',
          style: const TextStyle(color: Color(0xFF475569), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final apiService = Provider.of<ApiService>(context, listen: false);
    await apiService.deleteLocalSubmissionDraft(draftId);
    if (!mounted) return;
    await _loadSubmissions();
  }

  Future<void> _handleSyncSingleOfflineItem(
    HcpProfileSubmission item, {
    BuildContext? modalContextToClose,
  }) async {
    final queueId = (item.localQueueId ?? item.name ?? '').trim();
    if (queueId.isEmpty) return;

    final apiService = Provider.of<ApiService>(context, listen: false);
    if (apiService.isSyncingOfflineQueue) return;

    final rawName = (item.hcpFullName ?? '').trim().isNotEmpty
        ? item.hcpFullName!.trim()
        : (item.hcpName.trim().isNotEmpty ? item.hcpName.trim() : queueId);

    final res = await apiService.syncSingleOfflineItem(queueId);
    if (!mounted) return;
    await _loadSubmissions();
    if (!mounted) return;

    if (res.syncedCount > 0 &&
        res.failedCount == 0 &&
        modalContextToClose != null &&
        modalContextToClose.mounted) {
      Navigator.of(modalContextToClose).pop();
    }

    String msg;
    Color bgColor;
    if (res.skippedOffline) {
      msg = 'Still offline — "$rawName" remains safely queued until internet returns.';
      bgColor = const Color(0xFF334155);
    } else if (res.requiresReauth) {
      msg = 'Session expired — log out and sign in again online to sync "$rawName". Your queued records stay safe.';
      bgColor = const Color(0xFF9A3412);
    } else if (res.syncedCount > 0 && res.failedCount == 0) {
      msg = 'Synced "$rawName" to ERPNext successfully!${res.remainingCount > 0 ? ' (${res.remainingCount} queued remaining)' : ''}';
      bgColor = const Color(0xFF059669);
    } else if (res.errors.isNotEmpty) {
      msg = 'Could not sync "$rawName": ${res.errors.first}';
      bgColor = const Color(0xFFD97706);
    } else {
      msg = '"$rawName" is already synced.';
      bgColor = const Color(0xFF059669);
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: bgColor,
        content: Text(msg),
      ),
    );
  }

  Widget _buildPerRowOfflineSyncButton({
    required HcpProfileSubmission item,
    required ApiService apiService,
    required Key buttonKey,
    bool compact = false,
  }) {
    final queueId = (item.localQueueId ?? item.name ?? '').trim();
    final isThisSyncing = apiService.isSyncingOfflineItem(queueId);
    final isDisabled = apiService.isSyncingOfflineQueue;
    final hasErr = (item.syncError ?? '').trim().isNotEmpty;

    final Color accent = hasErr ? const Color(0xFFD97706) : const Color(0xFF4F46E5);
    final Color bg = hasErr ? const Color(0xFFFFFBEB) : const Color(0xFFEEF2FF);
    final String label = isThisSyncing ? 'Syncing' : (hasErr ? 'Retry' : 'Sync');

    return Opacity(
      opacity: (isDisabled && !isThisSyncing) ? 0.45 : 1.0,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(6),
        onTap: isDisabled ? null : () => _handleSyncSingleOfflineItem(item),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 9,
            vertical: compact ? 4 : 5,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: accent),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isThisSyncing)
                SizedBox(
                  width: compact ? 10 : 11,
                  height: compact ? 10 : 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: accent,
                  ),
                )
              else
                Icon(
                  hasErr ? Icons.refresh_rounded : Icons.cloud_upload_outlined,
                  size: compact ? 11.5 : 13,
                  color: accent,
                ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: accent,
                  fontSize: compact ? 10.5 : 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSubmissionDetail(HcpProfileSubmission submission) {
    if (submission.isSavedLocalDraft) {
      _openLocalDraft(submission);
      return;
    }
    int activeDetailTab = 0;
    HcpProfileSubmission currentSub = submission;
    bool isFetchingFull = submission.name != null && !submission.isOfflinePendingSync;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final tabTitles = ['Step 1', 'Step 2', 'Step 3', 'Others', 'Review'];

          if (isFetchingFull && submission.name != null) {
            final apiService = Provider.of<ApiService>(context, listen: false);
            apiService.fetchSubmissionDetail(submission.name!).then((full) {
              setModalState(() {
                currentSub = full;
                isFetchingFull = false;
              });
            }).catchError((_) {
              setModalState(() {
                isFetchingFull = false;
              });
            });
            isFetchingFull = false;
          }

          return Container(
            height: MediaQuery.of(context).size.height * 0.9,
            decoration: const BoxDecoration(
              color: Color(0xFF18181B),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ERPNext Workflow Notification / Manager Review Banner
                Builder(
                  builder: (ctxBanner) {
                    final apiService = Provider.of<ApiService>(context, listen: false);
                    final bool isOfflineQueued = currentSub.isOfflinePendingSync;
                    final rawWf = (currentSub.workflowState ?? currentSub.status ?? '').toLowerCase().trim();
                    final bool isProcessed = !isOfflineQueued && (rawWf == 'processed' || rawWf.contains('proc'));
                    final bool isApproved = !isOfflineQueued && ((rawWf == 'approved' || currentSub.docstatus == 1) && !rawWf.contains('pend'));
                    final bool isPending = !isOfflineQueued && ((rawWf.contains('pend') || rawWf.isEmpty) && currentSub.docstatus == 0 && rawWf != 'draft' && !isProcessed);
                    final bool canApproveOrReject = !isOfflineQueued && (apiService.isManager || apiService.isAdmin || apiService.isSfe) && isPending;

                    final Color bannerBg = isOfflineQueued
                        ? const Color(0xFF4F46E5)
                        : (canApproveOrReject
                            ? const Color(0xFF1E3A8A)
                            : (isProcessed
                                ? const Color(0xFF1D4ED8)
                                : (isApproved ? const Color(0xFF047857) : const Color(0xFF0284C7))));
                    final IconData bannerIcon = isOfflineQueued
                        ? Icons.cloud_upload_rounded
                        : (canApproveOrReject
                            ? Icons.verified_user_rounded
                            : (isProcessed
                                ? Icons.task_alt_rounded
                                : (isApproved ? Icons.check_circle_rounded : Icons.info_outline_rounded)));
                    final String bannerText = isOfflineQueued
                        ? 'Saved Offline — Safely queued on this device and will sync automatically when internet returns.'
                        : (canApproveOrReject
                            ? 'Managerial Review — Action buttons (Approve / Reject) are available below.'
                            : (isProcessed
                                ? 'Submission Finalized & Processed — Auto-merged into HCP Masterlist & HCP Account.'
                                : (isApproved
                                    ? 'Submission Approved — Doctor profile active in universal HCP & program account.'
                                    : 'This form is locked in accordance with ERPNext Workflow.')));

                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: bannerBg,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            bannerIcon,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              bannerText,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildStatusBadge(currentSub),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () => Navigator.pop(ctx),
                            child: const Icon(Icons.close, color: Colors.white, size: 20),
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Dark Workflow Tab Bar (Centered across popup header)
                Container(
                  width: double.infinity,
                  color: const Color(0xFF09090B),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Center(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(tabTitles.length, (idx) {
                          final isSelected = activeDetailTab == idx;
                          return GestureDetector(
                            onTap: () => setModalState(() => activeDetailTab = idx),
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0xFF27272A) : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSelected ? const Color(0xFF3F3F46) : Colors.transparent,
                                ),
                              ),
                              child: Text(
                                tabTitles[idx],
                                style: TextStyle(
                                  color: isSelected ? Colors.white : const Color(0xFFA1A1AA),
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (currentSub.isRejected && (currentSub.rejectionRemarks ?? '').trim().isNotEmpty)
                          _buildRejectionRemarksCard(currentSub),
                        _buildDetailTabContent(activeDetailTab, currentSub),
                      ],
                    ),
                  ),
                ),

                // Role-Aware Workflow Action Footer Bar (Aligned with ERPNext HCP Profile Submission WF)
                Builder(
                  builder: (footerCtx) {
                    final apiService = Provider.of<ApiService>(context, listen: false);
                    if (currentSub.isOfflinePendingSync) {
                      final liveApi = Provider.of<ApiService>(footerCtx);
                      final detailQueueId = (currentSub.localQueueId ?? currentSub.name ?? '').trim();
                      final isThisSyncing = liveApi.isSyncingOfflineItem(detailQueueId);
                      final hasErr = currentSub.syncError != null && currentSub.syncError!.isNotEmpty;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: const BoxDecoration(
                          color: Color(0xFF18181B),
                          border: Border(top: BorderSide(color: Color(0xFF27272A))),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              hasErr ? Icons.sync_problem_rounded : Icons.cloud_upload_rounded,
                              color: hasErr ? const Color(0xFFFBBF24) : const Color(0xFF818CF8),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                hasErr
                                    ? 'Queued Offline (Retry scheduled): ${currentSub.syncError}'
                                    : 'Status: Pending Offline Sync — Tap Sync to upload just this record now.',
                                style: TextStyle(
                                  color: hasErr ? const Color(0xFFFDE68A) : const Color(0xFFA5B4FC),
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            if (detailQueueId.isNotEmpty) ...[
                              const SizedBox(width: 10),
                              ElevatedButton.icon(
                                key: Key('submission_detail_sync_offline_$detailQueueId'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: hasErr ? const Color(0xFFD97706) : const Color(0xFF4F46E5),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  minimumSize: const Size(0, 34),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                icon: isThisSyncing
                                    ? const SizedBox(
                                        width: 13,
                                        height: 13,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : Icon(hasErr ? Icons.refresh_rounded : Icons.sync_rounded, size: 15),
                                label: Text(
                                  isThisSyncing ? 'Syncing...' : (hasErr ? 'Retry Sync' : 'Sync'),
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                                onPressed: liveApi.isSyncingOfflineQueue
                                    ? null
                                    : () => _handleSyncSingleOfflineItem(
                                          currentSub,
                                          modalContextToClose: ctx,
                                        ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }
                    final rawWf = (currentSub.workflowState ?? currentSub.status ?? '').toLowerCase().trim();
                    final bool isDraft = rawWf == 'draft';
                    final bool isProcessed = rawWf == 'processed' || rawWf.contains('proc');
                    final bool isPending = (rawWf.contains('pend') || rawWf.isEmpty) && currentSub.docstatus == 0 && !isDraft && !isProcessed;
                    final bool isApproved = (rawWf == 'approved' || currentSub.docstatus == 1) && !isPending;
                    final bool isRejected = rawWf == 'rejected' || rawWf.contains('reject') || currentSub.docstatus == 2;

                    // 1. Draft -> Submit for Processing -> Processed (Sales User, System Manager, SFE)
                    final bool canSubmitForProcessing = (apiService.isMedRep || apiService.isAdmin || apiService.isSfe) && isDraft;

                    // 2. Draft / Rejected -> Submit for Approval -> Pending Approval (Sales User, Sales Manager, System Manager, SFE)
                    // Note: 'Processed' has NO transitions defined in ERPNext HCP Profile Submission WF.
                    final bool canSubmitForApproval = (apiService.isMedRep || apiService.isManager || apiService.isAdmin || apiService.isSfe) && (isDraft || isRejected);

                    // 3. Pending Approval -> Approve / Reject (Sales Manager, System Manager, SFE)
                    final bool canApproveOrReject = (apiService.isManager || apiService.isAdmin || apiService.isSfe) && isPending;

                    if (!canSubmitForProcessing && !canSubmitForApproval && !canApproveOrReject) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: const BoxDecoration(
                          color: Color(0xFF18181B),
                          border: Border(top: BorderSide(color: Color(0xFF27272A))),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isApproved
                                  ? Icons.check_circle_rounded
                                  : isRejected
                                      ? Icons.cancel_rounded
                                      : isProcessed
                                          ? Icons.playlist_add_check_rounded
                                          : Icons.info_outline_rounded,
                              color: isApproved
                                  ? const Color(0xFF10B981)
                                  : isRejected
                                      ? const Color(0xFFEF4444)
                                      : isProcessed
                                          ? const Color(0xFF3B82F6)
                                          : const Color(0xFFD97706),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isApproved
                                    ? 'Status: Approved & Masterlist Synced'
                                    : isRejected
                                        ? 'Status: Rejected'
                                        : isProcessed
                                            ? 'Status: Processed (Final — Masterlist & Account Synced)'
                                            : 'Status: Pending Approval (Awaiting Manager Review)',
                                style: TextStyle(
                                  color: isApproved
                                      ? const Color(0xFF10B981)
                                      : isRejected
                                          ? const Color(0xFFEF4444)
                                          : isProcessed
                                              ? const Color(0xFF3B82F6)
                                              : const Color(0xFFD97706),
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: const BoxDecoration(
                        color: Color(0xFF18181B),
                        border: Border(top: BorderSide(color: Color(0xFF27272A))),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Primary allowed actions row
                          Row(
                            children: [
                              // 1. Action: Submit for Processing (Draft -> Processed)
                              if (canSubmitForProcessing) ...[
                                Expanded(
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF2563EB),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(vertical: 14),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                                    label: const Text(
                                      'Submit for Processing',
                                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                    onPressed: () => _handleApplyWorkflowAction(ctx, currentSub, 'Submit for Processing'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],

                              // 2. Action: Submit for Approval (Draft / Rejected -> Pending Approval)
                              if (canSubmitForApproval && !isPending && !isApproved && !isProcessed) ...[
                                Expanded(
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFFD97706),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(vertical: 14),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    icon: Icon(isRejected ? Icons.edit_note_rounded : Icons.send_rounded, size: 18),
                                    label: Text(
                                      isRejected ? 'Edit' : 'Submit for Approval',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                    onPressed: () async {
                                      if (isRejected) {
                                        Navigator.pop(ctx);
                                        final result = await Navigator.push<bool>(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => HcpWizardScreen(
                                              existingSubmission: currentSub,
                                              isResubmission: true,
                                            ),
                                          ),
                                        );
                                        if (result == true) {
                                          _loadSubmissions();
                                        }
                                      } else {
                                        _handleApplyWorkflowAction(ctx, currentSub, 'Submit for Approval');
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],

                              // 3. Action: Reject & Approve (Pending Approval -> Approved / Rejected)
                              if (canApproveOrReject) ...[
                                Expanded(
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFEF4444),
                                      side: const BorderSide(color: Color(0xFFEF4444)),
                                      padding: const EdgeInsets.symmetric(vertical: 14),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    icon: const Icon(Icons.close, size: 18),
                                    label: const Text('Reject', style: TextStyle(fontWeight: FontWeight.bold)),
                                    onPressed: () async {
                                      final reason = await _showRejectionDialog(context, currentSub);
                                      if (reason != null && reason.trim().isNotEmpty) {
                                        _handleApplyWorkflowAction(ctx, currentSub, 'Reject', remarks: reason.trim());
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF16A34A),
                                      padding: const EdgeInsets.symmetric(vertical: 14),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    icon: const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 18),
                                    label: const Text(
                                      'Approve & Sync Masterlist',
                                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                    onPressed: () => _handleApplyWorkflowAction(ctx, currentSub, 'Approve'),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildRejectionRemarksCard(HcpProfileSubmission sub) {
    final remarks = (sub.rejectionRemarks ?? '').trim();
    final rejectedBy = sub.rejectedBy;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF2B1212),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.6), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cancel_outlined, color: Color(0xFFEF4444), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rejectedBy != null && rejectedBy.isNotEmpty
                      ? 'Rejection Note from $rejectedBy'
                      : 'DSM Rejection Note & Reason',
                  style: const TextStyle(
                    color: Color(0xFFFCA5A5),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFEF4444)),
                ),
                child: const Text(
                  'Action Required',
                  style: TextStyle(
                    color: Color(0xFFEF4444),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF18181B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF3F3F46)),
            ),
            child: SelectableText(
              remarks.isNotEmpty ? remarks : 'Submission was rejected. Please review doctor details and resubmit.',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              Icon(Icons.edit_note_rounded, color: Color(0xFFA1A1AA), size: 16),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Tap the "Edit" button below to modify the submission details and resubmit for approval.',
                  style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<String?> _showRejectionDialog(BuildContext context, HcpProfileSubmission submission) async {
    final docName = submission.hcpFullName ?? submission.hcpName;
    final noteController = TextEditingController();
    String? errorText;

    final suggestions = [
      'Incomplete doctor details',
      'PRC license invalid / unverified',
      'Missing or unclear consent proof',
      'Invalid workplace / clinic assignment',
      'Duplicate doctor submission',
      'Survey answers incomplete',
    ];

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF18181B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFF3F3F46)),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.cancel_outlined, color: Color(0xFFEF4444), size: 22),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reject Submission',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Managerial Review & Reason',
                        style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF27272A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF3F3F46)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.person, size: 16, color: Color(0xFF60A5FA)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              docName.isNotEmpty ? docName : 'Doctor Submission',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (submission.name != null)
                            Text(
                              submission.name!,
                              style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11, fontFamily: 'monospace'),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      'Please specify the reason for rejection. This note will be visible to the Medical Representative so they can make corrections and resubmit.',
                      style: TextStyle(color: Color(0xFFD4D4D8), fontSize: 13, height: 1.35),
                    ),
                    const SizedBox(height: 12),

                    const Text(
                      'Quick Reasons (tap to append):',
                      style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: suggestions.map((sug) {
                        return InkWell(
                          onTap: () {
                            setDialogState(() {
                              errorText = null;
                              final current = noteController.text.trim();
                              if (current.isEmpty) {
                                noteController.text = sug;
                              } else if (!current.contains(sug)) {
                                noteController.text = '$current. $sug';
                              }
                              noteController.selection = TextSelection.fromPosition(
                                TextPosition(offset: noteController.text.length),
                              );
                            });
                          },
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF27272A),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFF52525B)),
                            ),
                            child: Text(
                              sug,
                              style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 11),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),

                    TextField(
                      controller: noteController,
                      maxLines: 4,
                      minLines: 3,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5),
                      onChanged: (val) {
                        if (errorText != null && val.trim().isNotEmpty) {
                          setDialogState(() => errorText = null);
                        }
                      },
                      decoration: InputDecoration(
                        hintText: 'Enter rejection notes/instructions for the MedRep (required)...',
                        hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                        errorText: errorText,
                        errorStyle: const TextStyle(color: Color(0xFFEF4444), fontSize: 11.5),
                        filled: true,
                        fillColor: const Color(0xFF09090B),
                        contentPadding: const EdgeInsets.all(12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF3F3F46)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF3F3F46)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, null),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFFA1A1AA))),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.close_rounded, size: 18),
                label: const Text('Confirm Rejection', style: TextStyle(fontWeight: FontWeight.bold)),
                onPressed: () {
                  final text = noteController.text.trim();
                  if (text.isEmpty) {
                    setDialogState(() {
                      errorText = 'Please provide a reason for the rejection.';
                    });
                    return;
                  }
                  Navigator.pop(dialogCtx, text);
                },
              ),
            ],
          );
        },
      ),
    );
  }

  /// Renders a submission photo cleanly from local offline storage (`local-file://`),
  /// inline base64 data URI (`data:image/...`), or ERPNext server URL (`/files/...`, `/private/files/...`, `https://...`).
  Widget _buildSubmissionPhotoWidget({
    required ApiService apiService,
    required String photoRef,
    required BoxFit fit,
    String errorLabel = 'Image unavailable',
    Widget? fallbackWidget,
  }) {
    final trimmed = photoRef.trim();
    final Widget fallback = fallbackWidget ??
        Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.broken_image_outlined, color: Color(0xFFA1A1AA), size: 28),
              const SizedBox(height: 6),
              Text(errorLabel, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
        );

    if (trimmed.startsWith('local-file://')) {
      return FutureBuilder<Uint8List?>(
        future: apiService.readLocalMediaFile(trimmed),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
            );
          }
          final bytes = snapshot.data;
          if (bytes != null && bytes.isNotEmpty) {
            return Image.memory(
              bytes,
              fit: fit,
              width: double.infinity,
              errorBuilder: (_, __, ___) => fallback,
            );
          }
          return fallback;
        },
      );
    }

    if (trimmed.startsWith('data:image')) {
      final commaIdx = trimmed.indexOf(',');
      if (commaIdx != -1 && commaIdx + 1 < trimmed.length) {
        try {
          final cleaned = trimmed.substring(commaIdx + 1).replaceAll(RegExp(r'\s+'), '');
          final bytes = base64Decode(cleaned);
          if (bytes.isNotEmpty) {
            return Image.memory(
              bytes,
              fit: fit,
              width: double.infinity,
              errorBuilder: (_, __, ___) => fallback,
            );
          }
        } catch (_) {}
      }
      return fallback;
    }

    final fullUrl = apiService.formatFileUrl(trimmed);
    if (fullUrl.isEmpty) return fallback;
    return Image.network(
      fullUrl,
      headers: apiService.mediaAuthHeaders,
      fit: fit,
      width: double.infinity,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return const Center(
          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
        );
      },
      errorBuilder: (_, __, ___) => fallback,
    );
  }

  /// Opens a full-screen zoomable preview dialog for viewing the saved consent photo directly in the app.
  void _showSubmissionConsentPhotoDialog(BuildContext ctx, ApiService apiService, String photoRef) {
    showDialog<void>(
      context: ctx,
      builder: (dialogCtx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF18181B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF3F3F46)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFF0B192C),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.photo_camera_rounded, color: Colors.white, size: 18),
                        SizedBox(width: 8),
                        Text(
                          'Group Consent Photo',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => Navigator.pop(dialogCtx),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.7,
                  ),
                  width: double.infinity,
                  color: const Color(0xFF0F172A),
                  child: InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 4.0,
                    child: _buildSubmissionPhotoWidget(
                      apiService: apiService,
                      photoRef: photoRef,
                      fit: BoxFit.contain,
                      errorLabel: 'Unable to load full consent photo',
                    ),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFF18181B),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0066FF),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => Navigator.pop(dialogCtx),
                      child: const Text('Close', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailTabContent(int tabIdx, HcpProfileSubmission submission) {
    switch (tabIdx) {
      case 0: // Step 1 View
        final apiService = Provider.of<ApiService>(context, listen: false);
        final consentCompany = LocationResolver.resolveConsentCompanyDetails(
          activeProgram: (submission.accountOrProgram != null && submission.accountOrProgram!.trim().isNotEmpty)
              ? submission.accountOrProgram
              : apiService.selectedProgram,
          employeeCompany: apiService.employeeCompany,
          employeeBranch: apiService.employeeBranch,
          employeeDepartment: apiService.employeeDepartment,
        );
        final fullName = consentCompany['fullName']!;
        final shortName = consentCompany['shortName']!;
        final privacyUrl = consentCompany['privacyUrl']!;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('PRIVACY NOTICE AND CONSENT', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text(
              'Please read the agreement carefully and then sign or take a group photo as proof of consent.',
              style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
            ),
            const SizedBox(height: 14),

            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF3F3F46)),
              ),
              child: Text(
                'I agree that $fullName, including its contracted third parties to contact me through the Contact Details that I provided to $shortName and/or its authorized representative(s) and to collect, store, process and share with $shortName contracted third parties, my Contact Details and my Professional Details for any of the following purposes:\n\n'
                'a. to communicate with me in the manner preferred by $shortName, including through $shortName PROFESSIONAL HEALTH SPECIALISTS REPRESENTATIVES, websites, email, call centers, postal mail, webcasts, and other channels\n\n'
                'b. to provide me with information that I have requested, including scientific data, promotional and marketing communications and/or other information about $shortName products, services and activities\n\n'
                'c. to plan and implement $shortName promotional activities directed to me, including identifying topics and activities that may be of interest to me\n\n'
                'd. to respond to my requests or queries or to seek my views, on $shortName products, services, and activities\n\n'
                'e. to improve $shortName level of service and the content of its communications\n\n'
                'f. for $shortName own administrative and quality assurance purposes\n\n'
                'g. any other purpose that is related to the above list of purposes.\n\n'
                'I further acknowledge that I may obtain more information on the processing by $shortName of my Contact Details and Professional Details by accessing $shortName Privacy Statement at $privacyUrl\n\n'
                '1. Contact Details: my name, contact number, email address, office address, and office number\n'
                '2. Professional Details: such as my PRC number, professional associations, and medical specialties\n\n'
                'Note: $shortName is registered with the National Privacy Commission. All Data and Personal Details voluntarily provided by data subject are protected under the Data Privacy Act.',
                style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.5),
              ),
            ),
            const SizedBox(height: 16),

            Row(
              children: const [
                Icon(Icons.check_box, color: Color(0xFF38BDF8), size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '(Please check the box on the left as confirmation)',
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            const Text('LEGAL NOTICE', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text(
              'By signing or taking a photo, you accept and agree to Company\'s Terms of Use and Privacy Policy. Specifically, you provide your clear consent to: (i) Company\'s collection, use, transfer, and/or processing of any of your personal information...',
              style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 20),

            const Text('Affix signature and/or take a group photo', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Builder(
              builder: (ctx) {
                final apiService = Provider.of<ApiService>(context, listen: false);
                final photoUrl = submission.consentPhoto?.trim();
                final sig = submission.consentSignature?.trim();
                final hasSig = sig != null && sig.isNotEmpty;
                final hasPhoto = photoUrl != null && photoUrl.isNotEmpty;

                Widget? buildSignatureWidget(String sigVal) {
                  if (sigVal.startsWith('data:image/svg+xml')) {
                    return CustomPaint(
                      painter: _SvgSignaturePainter(sigVal),
                      size: const Size(double.infinity, 140),
                    );
                  }
                  if (sigVal.startsWith('data:image')) {
                    final commaIdx = sigVal.indexOf(',');
                    if (commaIdx != -1 && commaIdx + 1 < sigVal.length) {
                      try {
                        final cleaned = sigVal.substring(commaIdx + 1).replaceAll(RegExp(r'\s+'), '');
                        final bytes = base64Decode(cleaned);
                        if (bytes.isNotEmpty) {
                          return Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Text('Unable to render signature image', style: TextStyle(color: Colors.black54, fontSize: 12)),
                            ),
                          );
                        }
                      } catch (_) {}
                    }
                  }
                  if (sigVal.startsWith('http') || sigVal.startsWith('/files/') || sigVal.startsWith('/private/files/')) {
                    final fullUrl = apiService.formatFileUrl(sigVal);
                    return Image.network(
                      fullUrl,
                      headers: apiService.mediaAuthHeaders,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(
                        child: Text('Signature image unavailable offline', style: TextStyle(color: Colors.black54, fontSize: 12)),
                      ),
                    );
                  }
                  return null;
                }

                final Widget? sigWidget = hasSig ? buildSignatureWidget(sig) : null;

                if (!hasSig && !hasPhoto) {
                  return Container(
                    height: 90,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFF27272A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF3F3F46)),
                    ),
                    child: const Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.info_outline_rounded, color: Color(0xFFA1A1AA), size: 18),
                          SizedBox(width: 8),
                          Text('No signature or consent photo recorded', style: TextStyle(color: Colors.white54, fontSize: 12)),
                        ],
                      ),
                    ),
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasSig) ...[
                      const Text("Doctor's Consent Signature", style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Container(
                        height: 150,
                        width: double.infinity,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: sigWidget ?? const Center(
                            child: Text('Doctor Consent Signature Recorded', style: TextStyle(color: Colors.black54, fontSize: 12)),
                          ),
                        ),
                      ),
                    ],
                    if (hasSig && hasPhoto) const SizedBox(height: 12),
                    if (hasPhoto) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Group Consent Photo', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                          InkWell(
                            onTap: () => _showSubmissionConsentPhotoDialog(context, apiService, photoUrl),
                            borderRadius: BorderRadius.circular(6),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.zoom_in_rounded, color: Color(0xFF38BDF8), size: 14),
                                  SizedBox(width: 4),
                                  Text('View Full', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      InkWell(
                        onTap: () => _showSubmissionConsentPhotoDialog(context, apiService, photoUrl),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          height: 180,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: const Color(0xFF27272A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF3F3F46)),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildSubmissionPhotoWidget(
                                  apiService: apiService,
                                  photoRef: photoUrl,
                                  fit: BoxFit.cover,
                                  errorLabel: 'Unable to load consent photo',
                                ),
                                Positioned(
                                  bottom: 8,
                                  right: 8,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.7),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.open_in_full_rounded, size: 13, color: Colors.white),
                                        SizedBox(width: 4),
                                        Text('Tap to view', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        );

      case 1: // Step 2 View
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('DOCTOR\'S INFORMATION', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                _buildProfileActionBadge(submission.profileAction),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (ctx) {
                    final apiService = Provider.of<ApiService>(context, listen: false);
                    final docPhoto = submission.hcpPhoto?.trim();
                    final hasDocPhoto = docPhoto != null && docPhoto.isNotEmpty;

                    return ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 110,
                        height: 140,
                        color: const Color(0xFF27272A),
                        child: hasDocPhoto
                            ? _buildSubmissionPhotoWidget(
                                apiService: apiService,
                                photoRef: docPhoto,
                                fit: BoxFit.cover,
                                fallbackWidget: const Icon(Icons.person_rounded, color: Color(0xFF38BDF8), size: 64),
                              )
                            : const Icon(Icons.person_rounded, color: Color(0xFF38BDF8), size: 64),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildReadonlyField('HCP Full Name', (submission.hcpFullName != null && submission.hcpFullName!.isNotEmpty) ? submission.hcpFullName! : (submission.hcpName.isNotEmpty ? submission.hcpName : 'New Doctor')),
                      const SizedBox(height: 10),
                      _buildReadonlyField('HCP Master ID *', submission.hcpName.isNotEmpty ? submission.hcpName : 'Pending Registration (New Doctor)', isMandatory: true),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            const Text('BASIC INFO', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _buildReadonlyField('First Name *', submission.firstName ?? 'N/A', isMandatory: true)),
                const SizedBox(width: 8),
                Expanded(child: _buildReadonlyField('Middle Name *', submission.middleName ?? 'N/A', isMandatory: true)),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _buildReadonlyField('Last Name *', submission.lastName ?? 'N/A', isMandatory: true)),
                const SizedBox(width: 8),
                Expanded(child: _buildReadonlyField('Birth Date', submission.birthDate ?? 'N/A')),
              ],
            ),
            const SizedBox(height: 10),
            _buildReadonlyField(
              'PRC Number',
              (submission.prcNumber != null && submission.prcNumber!.trim().isNotEmpty)
                  ? submission.prcNumber!.trim()
                  : 'N/A',
            ),
            const SizedBox(height: 20),

            const Text('SPECIALIZATION / TYPE / PRACTICE', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _buildReadonlyField('Type *', LocationResolver.resolveHcpTypeName(submission.hcpType), isMandatory: true)),
                const SizedBox(width: 8),
                Expanded(child: _buildReadonlyField('Practice *', submission.hcpPractice ?? 'Dispensing', isMandatory: true)),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF3F3F46)),
              ),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: const Color(0xFF18181B),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text('Specialty Name', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                        Text('Sub Specialty Name', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  if (submission.specialties.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(12.0),
                      child: Text('Family Medicine • Sports Medicine', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    )
                  else
                    ...submission.specialties.map((s) => Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(LocationResolver.resolveSpecialtyName(s.specialtyName ?? s.hcpSpecialty).isNotEmpty ? LocationResolver.resolveSpecialtyName(s.specialtyName ?? s.hcpSpecialty) : 'General Practice', style: const TextStyle(color: Colors.white, fontSize: 13)),
                          Text(LocationResolver.resolveSpecialtyName(s.subSpecialtyName ?? s.subSpecialty).isNotEmpty ? LocationResolver.resolveSpecialtyName(s.subSpecialtyName ?? s.subSpecialty) : '-', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                        ],
                      ),
                    )),
                ],
              ),
            ),
            const SizedBox(height: 20),

            const Text('WORKPLACES / CONTACT INFO', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF3F3F46)),
              ),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: const Color(0xFF18181B),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text('Workplace Name', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                        Text('Location', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  if (submission.workplaces.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(12.0),
                      child: Text('Manila Doctors Hospital • Ermita', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    )
                  else
                    ...submission.workplaces.map((w) {
                      final rawWp = w.workplaceName ?? w.hcpWorkplace;
                      final wpName = LocationResolver.resolveInstitutionName(rawWp).isNotEmpty ? LocationResolver.resolveInstitutionName(rawWp) : 'Institution';
                      final locText = '${LocationResolver.resolveCityName(w.cityMunicipality ?? w.cityTitle)} ${LocationResolver.resolveProvinceName(w.provinceName ?? w.provinceTitle)}'.trim();
                      final api = Provider.of<ApiService>(context, listen: false);
                      final isWpRejected = LocationResolver.isRejectedInstitution(rawWp, api.cachedInstitutions);
                      final rejReason = LocationResolver.getRejectedInstitutionReason(rawWp, api.cachedInstitutions);
                      return Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    if (isWpRejected)
                                      Container(
                                        margin: const EdgeInsets.only(right: 6),
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(color: const Color(0xFFEF4444).withOpacity(0.2), borderRadius: BorderRadius.circular(4)),
                                        child: const Text('REJECTED', style: TextStyle(color: Color(0xFFF87171), fontSize: 9, fontWeight: FontWeight.bold)),
                                      ),
                                    Text(wpName, style: TextStyle(color: isWpRejected ? const Color(0xFFF87171) : Colors.white, fontSize: 13, fontWeight: isWpRejected ? FontWeight.bold : FontWeight.normal)),
                                  ],
                                ),
                                Text(locText, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                              ],
                            ),
                            if (isWpRejected && rejReason != null && rejReason.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'SFE Rejection Reason: $rejReason',
                                  style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 11, fontStyle: FontStyle.italic),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF3F3F46)),
              ),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: const Color(0xFF18181B),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text('Mobile / Phone Number', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                        Text('Email Address', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  if (submission.contacts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(12.0),
                      child: Text('12345 • email@email.com', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    )
                  else
                    ...submission.contacts.map((c) => Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(c.contactNumber ?? 'N/A', style: const TextStyle(color: Colors.white, fontSize: 13)),
                          Text(c.emailAddress ?? 'None', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                        ],
                      ),
                    )),
                ],
              ),
            ),
          ],
        );

      case 2: // Step 3 View
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SURVEY RESPONSE', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            _buildReadonlyField('Account / Program', submission.accountOrProgram ?? 'COREnergy'),
            if ((submission.surveyTemplateTitle ?? submission.surveyTemplate ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildReadonlyField(
                'Survey Template',
                (submission.surveyTemplateTitle != null && submission.surveyTemplateTitle!.trim().isNotEmpty)
                    ? ((submission.surveyTemplate != null &&
                            submission.surveyTemplate!.trim().isNotEmpty &&
                            submission.surveyTemplate!.trim() != submission.surveyTemplateTitle!.trim())
                        ? '${submission.surveyTemplateTitle!.trim()} (${submission.surveyTemplate!.trim()})'
                        : submission.surveyTemplateTitle!.trim())
                    : submission.surveyTemplate!.trim(),
              ),
            ],
            if ((submission.surveyResponse ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildReadonlyField('Survey Response ID', submission.surveyResponse!.trim()),
            ],
            const SizedBox(height: 16),
            if (submission.answers.isEmpty)
              const Text('No survey response recorded.', style: TextStyle(color: Colors.white54))
            else
              ...submission.answers.map((a) {
                final displayLines = SubmissionAnswer.parseDisplayLines(a.answer);
                final bool isMulti = a.answer.trim().startsWith('[') && displayLines.isNotEmpty;
                final questionLabel = a.questionText.trim().isNotEmpty
                    ? a.questionText.trim()
                    : a.surveyQuestion.trim();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(questionLabel, style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF27272A),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: isMulti
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: displayLines
                                    .map((choice) => Padding(
                                          padding: const EdgeInsets.only(bottom: 3),
                                          child: Text(
                                            '✓ $choice',
                                            style: const TextStyle(color: Colors.white, fontSize: 13),
                                          ),
                                        ))
                                    .toList(),
                              )
                            : Text(
                                displayLines.isNotEmpty ? displayLines.first : a.answer,
                                style: const TextStyle(color: Colors.white, fontSize: 13),
                              ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        );

      case 3: // Others View
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildReadonlyField('Submission Date (12-Hour)', _formatSubmissionDate12Hr(submission.submissionDate)),
            const SizedBox(height: 6),
            const Text('Asia/Manila (12-Hour Format)', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
            const SizedBox(height: 16),
            _buildReadonlyField('Territory Code', (submission.territory != null && submission.territory!.isNotEmpty) ? submission.territory! : '-'),
            const SizedBox(height: 12),
            _buildReadonlyField('Territory Manager / Medrep', (submission.salesPerson != null && submission.salesPerson!.isNotEmpty) ? submission.salesPerson! : (submission.medrepEmail ?? '-')),
            const SizedBox(height: 12),
            _buildReadonlyField('User ID', submission.userId ?? submission.medrepEmail ?? 'jptan@profinsights.biz'),
            const SizedBox(height: 12),
            _buildReadonlyField('Account / Program', submission.accountOrProgram ?? 'COREnergy'),
            const SizedBox(height: 12),
            _buildReadonlyField('Workflow State', submission.workflowState ?? 'Pending Approval'),
            const SizedBox(height: 12),
            _buildReadonlyField('Application Status', submission.applicationStatus ?? 'Not Applied'),
          ],
        );

      case 4: // Review View (User-Friendly Summary of Changes)
        Map<String, dynamic>? parsedChanges;
        if (submission.changesJson != null && submission.changesJson!.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(submission.changesJson!);
            if (decoded is Map) {
              parsedChanges = Map<String, dynamic>.from(decoded)..remove('geotag');
            }
          } catch (_) {}
        }

        final Map<String, dynamic>? changesMap = parsedChanges != null
            ? (parsedChanges['changes'] is Map
                ? Map<String, dynamic>.from(parsedChanges['changes'] as Map)
                : parsedChanges)
            : null;
        List<dynamic> readList(dynamic section, String key) {
          if (section is Map && section[key] is List) {
            return section[key] as List;
          }
          return const [];
        }
        dynamic readPreferred(dynamic section) {
          if (section is Map) {
            final pref = section['preferred'];
            if (pref is Map && pref.isNotEmpty) return pref;
            if (pref is String && pref.trim().isNotEmpty) return pref.trim();
          }
          return null;
        }

        final basicInfoList = changesMap != null && changesMap['basic_information'] is List
            ? (changesMap['basic_information'] as List)
            : const [];
        final specSection = changesMap?['specializations'];
        final specAdded = readList(specSection, 'added');
        final specRemoved = readList(specSection, 'removed');
        final specModified = readList(specSection, 'modified');
        final specPreferred = readPreferred(specSection);

        final wpSection = changesMap?['workplaces'];
        final wpAdded = readList(wpSection, 'added');
        final wpRemoved = readList(wpSection, 'removed');
        final wpModified = readList(wpSection, 'modified');
        final wpPreferred = readPreferred(wpSection);

        final contactSection = changesMap?['contact_information'];
        final contactAdded = readList(contactSection, 'added');
        final contactRemoved = readList(contactSection, 'removed');
        final contactModified = readList(contactSection, 'modified');
        final contactPreferred = readPreferred(contactSection);

        final bool isNewDoc = submission.isNewDoctorSubmission;
        final bool isExistingDoc = !isNewDoc;
        final bool hasRecordedChanges = basicInfoList.isNotEmpty ||
            specAdded.isNotEmpty ||
            specRemoved.isNotEmpty ||
            specModified.isNotEmpty ||
            specPreferred != null ||
            wpAdded.isNotEmpty ||
            wpRemoved.isNotEmpty ||
            wpModified.isNotEmpty ||
            wpPreferred != null ||
            contactAdded.isNotEmpty ||
            contactRemoved.isNotEmpty ||
            contactModified.isNotEmpty ||
            contactPreferred != null;

        final doctorDisplay = (submission.hcpFullName != null && submission.hcpFullName!.isNotEmpty)
            ? submission.hcpFullName!
            : '${submission.firstName ?? ''} ${submission.lastName ?? ''}'.trim();

        if (isNewDoc) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Summary of Changes', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.person_add_alt_1_rounded, color: Color(0xFFF59E0B), size: 14),
                            SizedBox(width: 4),
                            Text(
                              'New Doctor',
                              style: TextStyle(color: Color(0xFFF59E0B), fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: submission.applicationStatus == 'Applied' ? const Color(0xFF059669) : const Color(0xFF3F3F46),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Application: ${submission.applicationStatus ?? "Not Applied"}',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Doctor Profile Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF27272A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF3F3F46)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF10B981), size: 22),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            doctorDisplay.isNotEmpty ? doctorDisplay : 'New Doctor',
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFF10B981)),
                          ),
                          child: const Text('NEW DOCTOR', style: TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('Classification: ${LocationResolver.resolveHcpTypeName(submission.hcpType)} • Practice: ${submission.hcpPractice ?? "Both"}', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    if (submission.birthDate != null && submission.birthDate!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Birth Date: ${submission.birthDate}', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                    if (submission.prcNumber != null && submission.prcNumber!.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('PRC Number: ${submission.prcNumber!.trim()}', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                    if (submission.accountOrProgram != null && submission.accountOrProgram!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Assigned Program: ${submission.accountOrProgram}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Specializations List
              if (submission.specialties.isNotEmpty) ...[
                const Text('Specializations', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF27272A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF3F3F46)),
                  ),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        color: const Color(0xFF18181B),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: const [
                            Text('Specialty Name', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                            Text('Sub-Specialty', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                      ...submission.specialties.map((s) {
                        final rawSpec = s.specialtyName ?? s.hcpSpecialty;
                        final specName = LocationResolver.resolveSpecialtyName(rawSpec);
                        final rawSub = s.subSpecialtyName ?? s.subSpecialty;
                        final subName = LocationResolver.resolveSpecialtyName(rawSub);
                        return Padding(
                          padding: const EdgeInsets.all(12.0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  if (s.preferred)
                                    Container(
                                      margin: const EdgeInsets.only(right: 6),
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(color: const Color(0xFF10B981).withOpacity(0.2), borderRadius: BorderRadius.circular(4)),
                                      child: const Text('Primary', style: TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.bold)),
                                    ),
                                  Text(specName.isNotEmpty ? specName : (rawSpec ?? 'Specialty'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                                ],
                              ),
                              Text(subName.isNotEmpty ? subName : 'None', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Workplaces List
              if (submission.workplaces.isNotEmpty) ...[
                const Text('Workplaces & Locations', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF27272A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF3F3F46)),
                  ),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        color: const Color(0xFF18181B),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: const [
                            Text('Workplace / Institution', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                            Text('City & Province', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                      ...submission.workplaces.map((w) {
                        final rawWp = w.workplaceName ?? w.hcpWorkplace;
                        final wpName = LocationResolver.resolveInstitutionName(rawWp);
                        final cityName = LocationResolver.resolveCityName(w.cityMunicipality ?? w.cityTitle);
                        final provName = LocationResolver.resolveProvinceName(w.provinceName ?? w.provinceTitle);
                        final locStr = [cityName, provName].where((x) => x.isNotEmpty).join(', ');
                        final api = Provider.of<ApiService>(context, listen: false);
                        final isWpRejected = LocationResolver.isRejectedInstitution(rawWp, api.cachedInstitutions);
                        final rejReason = LocationResolver.getRejectedInstitutionReason(rawWp, api.cachedInstitutions);
                        return Padding(
                          padding: const EdgeInsets.all(12.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      if (isWpRejected)
                                        Container(
                                          margin: const EdgeInsets.only(right: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(color: const Color(0xFFEF4444).withOpacity(0.2), borderRadius: BorderRadius.circular(4)),
                                          child: const Text('REJECTED', style: TextStyle(color: Color(0xFFF87171), fontSize: 9, fontWeight: FontWeight.bold)),
                                        )
                                      else if (w.preferred)
                                        Container(
                                          margin: const EdgeInsets.only(right: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(color: const Color(0xFF10B981).withOpacity(0.2), borderRadius: BorderRadius.circular(4)),
                                          child: const Text('Primary', style: TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.bold)),
                                        ),
                                      Text(wpName.isNotEmpty ? wpName : (rawWp ?? 'Institution'), style: TextStyle(color: isWpRejected ? const Color(0xFFF87171) : Colors.white, fontSize: 13, fontWeight: isWpRejected ? FontWeight.bold : FontWeight.normal)),
                                    ],
                                  ),
                                  Text(locStr.isNotEmpty ? locStr : 'Location', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                                ],
                              ),
                              if (isWpRejected && rejReason != null && rejReason.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'SFE Rejection Reason: $rejReason',
                                    style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 11, fontStyle: FontStyle.italic),
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Contacts List
              if (submission.contacts.isNotEmpty) ...[
                const Text('Contact Information', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF27272A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF3F3F46)),
                  ),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        color: const Color(0xFF18181B),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: const [
                            Text('Phone Number', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                            Text('Email Address', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                      ...submission.contacts.map((c) => Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(c.contactNumber ?? 'N/A', style: const TextStyle(color: Colors.white, fontSize: 13)),
                            Text(c.emailAddress ?? 'None', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          ],
                        ),
                      )),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              _buildReviewSurveyAndAuditSummary(
                submission,
                isNewDoc: true,
                doctorDisplay: doctorDisplay,
              ),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Summary of Changes', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF2563EB)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_user_rounded, color: Color(0xFF60A5FA), size: 14),
                          SizedBox(width: 4),
                          Text(
                            'Existing Doctor',
                            style: TextStyle(color: Color(0xFF60A5FA), fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: submission.applicationStatus == 'Applied' ? const Color(0xFF059669) : const Color(0xFF3F3F46),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Application: ${submission.applicationStatus ?? "Not Applied"}',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),

            if (isExistingDoc && !hasRecordedChanges) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('No Changes Recorded', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 2),
                          Text(
                            'Profile for $doctorDisplay was verified with zero field alterations against the master record.',
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Basic Information Changes
            if (basicInfoList.isNotEmpty) ...[
              const Text('Basic Information', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF27272A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF3F3F46)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: basicInfoList.whereType<Map>().map((b) {
                    final fieldKey = (b['field'] ?? '').toString().trim();
                    final label = (b['label'] ?? _humanizeFieldName(fieldKey)).toString().trim();
                    final oldVal = _formatChangeScalarValue(b['old'], fieldName: fieldKey);
                    final newVal = _formatChangeScalarValue(b['new'], fieldName: fieldKey);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label.isNotEmpty ? label : 'Field',
                            style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'From: $oldVal  →  To: $newVal',
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Specializations Changes
            if (specAdded.isNotEmpty || specRemoved.isNotEmpty || specModified.isNotEmpty || specPreferred != null) ...[
              const Text('Specializations', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF27272A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF3F3F46)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (specAdded.isNotEmpty) ...[
                      const Row(
                        children: [
                          Icon(Icons.check, color: Color(0xFF38BDF8), size: 16),
                          SizedBox(width: 6),
                          Text('Added', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...specAdded.map((s) => Padding(
                            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                            child: Text(_formatSpecialtyChangeEntry(s), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          )),
                    ],
                    if (specRemoved.isNotEmpty) ...[
                      if (specAdded.isNotEmpty) const SizedBox(height: 8),
                      const Row(
                        children: [
                          Icon(Icons.remove_circle_outline, color: Color(0xFFEF4444), size: 16),
                          SizedBox(width: 6),
                          Text('Removed', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...specRemoved.map((s) => Padding(
                            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                            child: Text(_formatSpecialtyChangeEntry(s), style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
                          )),
                    ],
                    if (specModified.isNotEmpty) ...[
                      if (specAdded.isNotEmpty || specRemoved.isNotEmpty) const SizedBox(height: 8),
                      _buildModifiedEntriesSection(specModified, _formatSpecialtyChangeEntry),
                    ],
                    if (specPreferred != null) ...[
                      if (specAdded.isNotEmpty || specRemoved.isNotEmpty || specModified.isNotEmpty) const SizedBox(height: 8),
                      _buildPreferredChangeSection('Preferred Specialty', specPreferred, _formatSpecialtyChangeEntry),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Workplaces Changes
            if (wpAdded.isNotEmpty || wpRemoved.isNotEmpty || wpModified.isNotEmpty || wpPreferred != null) ...[
              const Text('Workplaces', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF27272A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF3F3F46)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (wpAdded.isNotEmpty) ...[
                      const Row(
                        children: [
                          Icon(Icons.check, color: Color(0xFF38BDF8), size: 16),
                          SizedBox(width: 6),
                          Text('Added', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...wpAdded.map((w) => Padding(
                            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                            child: Text(_formatWorkplaceChangeEntry(w), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          )),
                    ],
                    if (wpRemoved.isNotEmpty) ...[
                      if (wpAdded.isNotEmpty) const SizedBox(height: 8),
                      const Row(
                        children: [
                          Icon(Icons.remove_circle_outline, color: Color(0xFFEF4444), size: 16),
                          SizedBox(width: 6),
                          Text('Removed', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...wpRemoved.map((w) => Padding(
                            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                            child: Text(_formatWorkplaceChangeEntry(w), style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
                          )),
                    ],
                    if (wpModified.isNotEmpty) ...[
                      if (wpAdded.isNotEmpty || wpRemoved.isNotEmpty) const SizedBox(height: 8),
                      _buildModifiedEntriesSection(wpModified, _formatWorkplaceChangeEntry),
                    ],
                    if (wpPreferred != null) ...[
                      if (wpAdded.isNotEmpty || wpRemoved.isNotEmpty || wpModified.isNotEmpty) const SizedBox(height: 8),
                      _buildPreferredChangeSection('Preferred Workplace', wpPreferred, _formatWorkplaceChangeEntry),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Contact Information Changes
            if (contactAdded.isNotEmpty || contactRemoved.isNotEmpty || contactModified.isNotEmpty || contactPreferred != null) ...[
              const Text('Contact Information', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF27272A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF3F3F46)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (contactAdded.isNotEmpty) ...[
                      const Row(
                        children: [
                          Icon(Icons.check, color: Color(0xFF38BDF8), size: 16),
                          SizedBox(width: 6),
                          Text('Added', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...contactAdded.map((c) => Padding(
                            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                            child: Text(_formatContactChangeEntry(c), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          )),
                    ],
                    if (contactRemoved.isNotEmpty) ...[
                      if (contactAdded.isNotEmpty) const SizedBox(height: 8),
                      const Row(
                        children: [
                          Icon(Icons.remove_circle_outline, color: Color(0xFFEF4444), size: 16),
                          SizedBox(width: 6),
                          Text('Removed', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 13)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...contactRemoved.map((c) => Padding(
                            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                            child: Text(_formatContactChangeEntry(c), style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
                          )),
                    ],
                    if (contactModified.isNotEmpty) ...[
                      if (contactAdded.isNotEmpty || contactRemoved.isNotEmpty) const SizedBox(height: 8),
                      _buildModifiedEntriesSection(contactModified, _formatContactChangeEntry),
                    ],
                    if (contactPreferred != null) ...[
                      if (contactAdded.isNotEmpty || contactRemoved.isNotEmpty || contactModified.isNotEmpty) const SizedBox(height: 8),
                      _buildPreferredChangeSection('Preferred Contact', contactPreferred, _formatContactChangeEntry),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // User-Friendly Survey & Submission Audit Summary (matching HCP Profile Submission Review tab)
            _buildReviewSurveyAndAuditSummary(
              submission,
              isNewDoc: false,
              doctorDisplay: doctorDisplay,
            ),
            const SizedBox(height: 16),
          ],
        );

      default:
        return const SizedBox();
    }
  }

  String _humanizeFieldName(String rawField) {
    final cleaned = rawField.trim();
    if (cleaned.isEmpty) return 'Field';
    return cleaned
        .split('_')
        .where((part) => part.isNotEmpty)
        .map((part) {
          final lower = part.toLowerCase();
          if (lower == 'hcp') return 'HCP';
          if (lower == 'prc') return 'PRC';
          if (lower == 'id') return 'ID';
          return '${lower[0].toUpperCase()}${lower.substring(1)}';
        })
        .join(' ');
  }

  String _formatChangeScalarValue(dynamic raw, {String? fieldName}) {
    if (raw == null) return '[Empty]';
    final text = raw.toString().trim();
    if (text.isEmpty || text == '-' || text.toLowerCase() == 'null') {
      return '[Empty]';
    }
    final field = (fieldName ?? '').trim().toLowerCase();
    if (field == 'hcp_type') {
      final resolved = LocationResolver.resolveHcpTypeName(text);
      return resolved.isNotEmpty ? resolved : text;
    }
    if (field == 'hcp_specialty' || field == 'sub_specialty') {
      final resolved = LocationResolver.resolveSpecialtyName(text);
      return resolved.isNotEmpty ? resolved : text;
    }
    if (field == 'hcp_workplace' || field == 'institution') {
      final resolved = LocationResolver.resolveInstitutionName(text);
      return resolved.isNotEmpty ? resolved : text;
    }
    return text;
  }

  String _formatSpecialtyChangeEntry(dynamic entry) {
    if (entry is Map) {
      final rawSpec = (entry['specialty_name'] ?? entry['hcp_specialty'] ?? entry['specialty'] ?? '').toString().trim();
      final specName = LocationResolver.resolveSpecialtyName(rawSpec);
      final rawSub = (entry['sub_specialty_name'] ?? entry['sub_specialty'] ?? '').toString().trim();
      final subName = (rawSub.isNotEmpty && rawSub != '-') ? LocationResolver.resolveSpecialtyName(rawSub) : '';
      final primarySpec = specName.isNotEmpty ? specName : (rawSpec.isNotEmpty ? rawSpec : 'Specialty');
      return 'Specialty: $primarySpec${subName.isNotEmpty ? ', Sub: $subName' : ''}';
    }
    final raw = (entry ?? '').toString().trim();
    if (raw.isEmpty) return '[Empty]';
    final resolved = LocationResolver.resolveSpecialtyName(raw);
    return resolved.isNotEmpty ? resolved : raw;
  }

  String _formatWorkplaceChangeEntry(dynamic entry) {
    if (entry is Map) {
      final rawWp = (entry['workplace_name'] ?? entry['hcp_workplace'] ?? entry['workplace'] ?? '').toString().trim();
      final wpName = LocationResolver.resolveInstitutionName(rawWp);
      final rawCity = (entry['city_title'] ?? entry['city_municipality'] ?? '').toString().trim();
      final cityName = rawCity.isNotEmpty ? LocationResolver.resolveCityName(rawCity) : '';
      final rawProv = (entry['province_title'] ?? entry['province_name'] ?? '').toString().trim();
      final provName = rawProv.isNotEmpty ? LocationResolver.resolveProvinceName(rawProv) : '';
      final locParts = [cityName, provName].where((v) => v.isNotEmpty).join(', ');
      final displayWp = wpName.isNotEmpty ? wpName : (rawWp.isNotEmpty ? rawWp : 'Workplace');
      return locParts.isNotEmpty ? '$displayWp ($locParts)' : displayWp;
    }
    final raw = (entry ?? '').toString().trim();
    if (raw.isEmpty) return '[Empty]';
    final resolved = LocationResolver.resolveInstitutionName(raw);
    return resolved.isNotEmpty ? resolved : raw;
  }

  String _formatContactChangeEntry(dynamic entry) {
    if (entry is Map) {
      final phone = (entry['contact_number'] ?? '').toString().trim();
      final email = (entry['email_address'] ?? '').toString().trim();
      return 'Contact No.: ${phone.isNotEmpty ? phone : "N/A"}, Email: ${email.isNotEmpty ? email : "None"}';
    }
    final raw = (entry ?? '').toString().trim();
    return raw.isNotEmpty ? raw : '[Empty]';
  }

  Widget _buildModifiedEntriesSection(List<dynamic> items, String Function(dynamic) formatter) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.edit_outlined, color: Color(0xFFF59E0B), size: 16),
            SizedBox(width: 6),
            Text('Updated', style: TextStyle(color: Color(0xFFF59E0B), fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 4),
        ...items.map((item) {
          if (item is Map && (item.containsKey('old') || item.containsKey('new') || item.containsKey('from') || item.containsKey('to'))) {
            final fromText = formatter(item['old'] ?? item['from']);
            final toText = formatter(item['new'] ?? item['to']);
            return Padding(
              padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
              child: Text('From: $fromText  →  To: $toText', style: const TextStyle(color: Colors.white70, fontSize: 13)),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
            child: Text(formatter(item), style: const TextStyle(color: Colors.white70, fontSize: 13)),
          );
        }),
      ],
    );
  }

  Widget _buildPreferredChangeSection(String title, dynamic preferredRaw, String Function(dynamic) formatter) {
    String detail;
    if (preferredRaw is Map &&
        (preferredRaw.containsKey('old') ||
            preferredRaw.containsKey('new') ||
            preferredRaw.containsKey('from') ||
            preferredRaw.containsKey('to'))) {
      final fromText = formatter(preferredRaw['old'] ?? preferredRaw['from']);
      final toText = formatter(preferredRaw['new'] ?? preferredRaw['to']);
      detail = 'From: $fromText  →  To: $toText';
    } else {
      detail = formatter(preferredRaw);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.star_rounded, color: Color(0xFF10B981), size: 16),
            const SizedBox(width: 6),
            Text(title, style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 22.0, bottom: 2.0),
          child: Text(detail, style: const TextStyle(color: Colors.white70, fontSize: 13)),
        ),
      ],
    );
  }

  Widget _buildReviewSummaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReviewSurveyAndAuditSummary(
    HcpProfileSubmission submission, {
    required bool isNewDoc,
    required String doctorDisplay,
  }) {
    final targetDisplay = submission.hcpName.trim().isNotEmpty && doctorDisplay.isNotEmpty
        ? '${submission.hcpName.trim()} ($doctorDisplay)'
        : (doctorDisplay.isNotEmpty ? doctorDisplay : (submission.hcpName.trim().isNotEmpty ? submission.hcpName.trim() : 'New Doctor'));
    final workflowActionLabel = isNewDoc
        ? 'Submit for Approval (Requires SFE Approval)'
        : 'Submit for Processing (Direct Auto-Merge)';
    final medrepDisplay = (submission.salesPerson != null && submission.salesPerson!.trim().isNotEmpty)
        ? submission.salesPerson!.trim()
        : (submission.medrepEmail ?? submission.userId ?? submission.owner ?? '-');
    final consentLabel = submission.consentPrivacyUnderstood ? 'Verified & Acknowledged' : 'Pending Confirmation';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (submission.answers.isNotEmpty) ...[
          const Text('Survey & Detailing Assessment', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF27272A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF3F3F46)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((submission.surveyTemplateTitle ?? submission.surveyTemplate ?? '').trim().isNotEmpty) ...[
                  Text(
                    (submission.surveyTemplateTitle ?? '').trim().isNotEmpty
                        ? submission.surveyTemplateTitle!.trim()
                        : submission.surveyTemplate!.trim(),
                    style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12.5, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                ],
                ...submission.answers.map((entry) {
                  final qText = entry.questionText.trim().isNotEmpty ? entry.questionText.trim() : entry.surveyQuestion.trim();
                  final ansText = SubmissionAnswer.formatAnswerForDisplay(entry.answer);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.quiz_outlined, size: 14, color: Color(0xFF38BDF8)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: RichText(
                            text: TextSpan(
                              style: const TextStyle(color: Colors.white, fontSize: 12.5),
                              children: [
                                TextSpan(text: '$qText: ', style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.white70)),
                                TextSpan(text: ansText, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        const Text('Submission & Audit Summary', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF27272A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF3F3F46)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildReviewSummaryRow('Doctor Target', targetDisplay),
              _buildReviewSummaryRow('Workflow Action', workflowActionLabel),
              _buildReviewSummaryRow('Workflow State', submission.workflowState ?? submission.status ?? 'Draft'),
              _buildReviewSummaryRow('Active Program', (submission.accountOrProgram ?? '').trim().isNotEmpty ? submission.accountOrProgram!.trim() : 'General'),
              _buildReviewSummaryRow('Profiling MedRep', medrepDisplay),
              _buildReviewSummaryRow('Specializations', '${submission.specialties.length} specialty affiliation(s) encoded'),
              _buildReviewSummaryRow('Workplaces', '${submission.workplaces.length} institution affiliation(s) encoded'),
              _buildReviewSummaryRow('Contacts', '${submission.contacts.length} communication channel(s) registered'),
              _buildReviewSummaryRow('Consent Status', consentLabel),
              if (submission.answers.isNotEmpty)
                _buildReviewSummaryRow('Survey Responses', '${submission.answers.length} question(s) answered in Step 3'),
              _buildReviewSummaryRow('Timestamp', _formatSubmissionDate12Hr(submission.submissionDate)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReadonlyField(String label, String value, {bool isMandatory = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
            if (isMandatory)
              const Text(' *', style: TextStyle(color: Color(0xFFFF453A), fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF27272A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF3F3F46)),
          ),
          child: Text(value, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(HcpProfileSubmission item) {
    if (item.isSavedLocalDraft) {
      final draftKey = item.localDraftId ?? item.name ?? '';
      final dupMatch = _alreadySubmittedDraftMatches[draftKey];
      if (dupMatch != null) {
        return Container(
          key: Key('submission_draft_already_submitted_badge_$draftKey'),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFDC2626),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.block_rounded, color: Colors.white, size: 12),
                SizedBox(width: 4),
                Text(
                  'Already Submitted',
                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        );
      }
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF0F766E),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.save_outlined, color: Colors.white, size: 12),
              SizedBox(width: 4),
              Text(
                'Draft (Local)',
                style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      );
    }
    if (item.isOfflinePendingSync) {
      final hasErr = item.syncError != null && item.syncError!.trim().isNotEmpty;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: hasErr ? const Color(0xFFB45309) : const Color(0xFF4F46E5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasErr ? Icons.sync_problem_rounded : Icons.cloud_upload_rounded,
              color: Colors.white,
              size: 12,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                hasErr ? 'Sync Retry' : 'Pending Sync',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
    }

    final wf = (item.workflowState ?? item.status ?? '').toLowerCase().trim();
    String displayStatus;
    Color bgColor;

    if (wf.contains('reject') || item.docstatus == 2) {
      displayStatus = 'Rejected';
      bgColor = const Color(0xFFEF4444);
    } else if (wf == 'pending approval' || wf.contains('pend')) {
      displayStatus = 'Pending Approval';
      bgColor = const Color(0xFFD97706);
    } else if (wf == 'approved' || (wf.contains('appr') && !wf.contains('pend')) || item.docstatus == 1) {
      displayStatus = 'Approved';
      bgColor = const Color(0xFF10B981);
    } else if (wf == 'processed' || wf.contains('proc')) {
      displayStatus = 'Processed';
      bgColor = const Color(0xFF2563EB);
    } else if (wf == 'draft') {
      displayStatus = 'Draft';
      bgColor = const Color(0xFF64748B);
    } else {
      displayStatus = (item.workflowState != null && item.workflowState!.isNotEmpty)
          ? item.workflowState!
          : (item.docstatus == 1 ? 'Approved' : 'Pending Approval');
      bgColor = const Color(0xFFD97706);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        displayStatus,
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildConsentBadge(bool understood) {
    return Center(
      child: understood
          ? const Icon(Icons.check_box_rounded, color: Color(0xFF38BDF8), size: 18)
          : const Icon(Icons.check_box_outline_blank_rounded, color: Color(0xFF94A3B8), size: 18),
    );
  }

  Widget _buildProfileActionBadge(String? profileAction) {
    final raw = (profileAction ?? '').trim();
    final bool isExisting = raw.toLowerCase().contains('exist');
    final String label = isExisting ? 'Existing HCP' : 'New HCP';
    final Color dotColor = isExisting ? const Color(0xFF10B981) : Colors.white;
    const Color badgeBg = Color(0xFF334155);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: badgeBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildApplicationStatusBadge(String? applicationStatus) {
    final raw = (applicationStatus ?? '').trim();
    final bool isApplied = raw.toLowerCase() == 'applied' || raw.toLowerCase() == 'processed';
    final String label = raw.isNotEmpty ? raw : 'Not Applied';
    final Color dotColor = isApplied ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8);
    const Color badgeBg = Color(0xFF334155);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: badgeBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterAndSortBar(ApiService apiService) {
    return Container(
      color: const Color(0xFF0B192C),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        children: [
          Row(
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E293B),
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF334155)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: Icon(_showFilters ? Icons.filter_alt_off : Icons.filter_alt, size: 16, color: Colors.white70),
                label: Text(_showFilters ? 'Filter ×' : '= Filter', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                onPressed: () {
                  setState(() {
                    _showFilters = !_showFilters;
                  });
                },
              ),
              const SizedBox(width: 8),
              if (apiService.isAdmin || apiService.isSfe) ...[
                // Admin and SFE accounts can toggle between My Submissions and All Scope
                InkWell(
                  onTap: () {
                    setState(() {
                      _onlyMySubmissions = !_onlyMySubmissions;
                    });
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _onlyMySubmissions ? const Color(0xFF0066FF).withOpacity(0.2) : const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _onlyMySubmissions ? const Color(0xFF38BDF8) : const Color(0xFF334155)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _onlyMySubmissions ? Icons.person_rounded : Icons.groups_rounded,
                          size: 14,
                          color: _onlyMySubmissions ? const Color(0xFF38BDF8) : Colors.white70,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _onlyMySubmissions ? 'My Submissions' : 'All Scope',
                          style: TextStyle(
                            color: _onlyMySubmissions ? const Color(0xFF38BDF8) : Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else if (apiService.isMedRep) ...[
                // MedRep view is permanently locked to My Submissions (no toggle allowed)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0066FF).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.person_rounded,
                        size: 14,
                        color: Color(0xFF38BDF8),
                      ),
                      SizedBox(width: 4),
                      Text(
                        'My Submissions',
                        style: TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                // Manager view is locked to Program Scope for reviews & approvals
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.groups_rounded,
                        size: 14,
                        color: Colors.white70,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'Program Scope',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF1E293B),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: Color(0xFF334155))),
                ),
                icon: Icon(
                  _isAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                  size: 16,
                  color: Colors.white,
                ),
                tooltip: _isAscending ? 'Sort Ascending' : 'Sort Descending',
                onPressed: () {
                  setState(() {
                    _isAscending = !_isAscending;
                  });
                },
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _sortField,
                    dropdownColor: const Color(0xFF0F172A),
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    icon: const Icon(Icons.arrow_drop_down, color: Colors.white70),
                    items: const [
                      DropdownMenuItem(value: 'Last Updated On', child: Text('Last Updated On')),
                      DropdownMenuItem(value: 'Name of Doctor', child: Text('Name of Doctor')),
                      DropdownMenuItem(value: 'ID', child: Text('ID')),
                      DropdownMenuItem(value: 'Created On', child: Text('Created On')),
                      DropdownMenuItem(value: 'Status', child: Text('Status')),
                      DropdownMenuItem(value: 'First Name', child: Text('First Name')),
                      DropdownMenuItem(value: 'Middle Name', child: Text('Middle Name')),
                      DropdownMenuItem(value: 'Last Name', child: Text('Last Name')),
                      DropdownMenuItem(value: 'Type', child: Text('Type')),
                      DropdownMenuItem(value: 'Practice', child: Text('Practice')),
                      DropdownMenuItem(value: 'Institution', child: Text('Institution')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _sortField = val;
                        });
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
          if (_showFilters) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  SizedBox(
                    width: 130,
                    height: 36,
                    child: TextField(
                      controller: _idFilterCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'ID',
                        hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 160,
                    height: 36,
                    child: TextField(
                      controller: _doctorNameFilterCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'Name of Doctor',
                        hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 120,
                    height: 36,
                    child: TextField(
                      controller: _typeFilterCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'Type',
                        hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _practiceFilter,
                        dropdownColor: const Color(0xFF0F172A),
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        items: const [
                          DropdownMenuItem(value: 'All', child: Text('Practice: All')),
                          DropdownMenuItem(value: 'Prescribing', child: Text('Prescribing')),
                          DropdownMenuItem(value: 'Dispensing', child: Text('Dispensing')),
                          DropdownMenuItem(value: 'Both', child: Text('Both')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _practiceFilter = val);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _statusFilter,
                        dropdownColor: const Color(0xFF0F172A),
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        items: const [
                          DropdownMenuItem(value: 'All', child: Text('Status: All')),
                          DropdownMenuItem(value: 'Pending Sync', child: Text('Pending Sync')),
                          DropdownMenuItem(value: 'Draft', child: Text('Draft')),
                          DropdownMenuItem(value: 'Processed', child: Text('Processed')),
                          DropdownMenuItem(value: 'Pending Approval', child: Text('Pending Approval')),
                          DropdownMenuItem(value: 'Approved', child: Text('Approved')),
                          DropdownMenuItem(value: 'Rejected', child: Text('Rejected')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _statusFilter = val);
                        },
                      ),
                    ),
                  ),
                  if (apiService.isAdmin || apiService.isSfe) ...[
                    const SizedBox(width: 8),
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _programFilter,
                          dropdownColor: const Color(0xFF0F172A),
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          items: [
                            const DropdownMenuItem(value: 'All', child: Text('Program: All')),
                            ...apiService.availablePrograms.map((p) => DropdownMenuItem(value: p, child: Text(p))),
                          ],
                          onChanged: (val) {
                            if (val != null) setState(() => _programFilter = val);
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOfflineSyncBanner(ApiService apiService) {
    final int queued = apiService.pendingOfflineSyncCount;
    final bool isOffline = apiService.isOffline;
    final bool isSyncing = apiService.isSyncingOfflineQueue;
    final bool needsReauth = apiService.syncRequiresReauth;

    if (queued == 0 && !isOffline && !isSyncing && !needsReauth) {
      return const SizedBox.shrink();
    }

    final Color bgColor = needsReauth
        ? const Color(0xFF9A3412)
        : (isOffline ? const Color(0xFF1E293B) : const Color(0xFF3730A3));
    final IconData icon = needsReauth
        ? Icons.lock_clock_rounded
        : (isOffline ? Icons.cloud_off_rounded : (isSyncing ? Icons.sync_rounded : Icons.cloud_upload_rounded));

    String title;
    String subtitle;
    if (needsReauth) {
      title = 'Sign-in Required to Sync ($queued pending)';
      subtitle = 'Your session expired while offline. Log back in online to sync all saved profiles cleanly.';
    } else if (isSyncing) {
      title = 'Syncing Offline Records ($queued remaining)...';
      subtitle = 'Uploading institutions, photos, and doctor profiles accurately to ERPNext.';
    } else if (isOffline) {
      title = queued > 0 ? 'Offline Mode — $queued Record(s) Queued' : 'Offline Mode Active';
      subtitle = queued > 0
          ? 'All profiling data is stored safely on this device and will auto-sync once internet returns.'
          : 'You can continue profiling doctors offline; submissions will auto-sync once reconnected.';
    } else {
      title = '$queued Offline Record(s) Ready to Sync';
      subtitle = 'Internet is live — tap Sync Now or wait for automatic background sync.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      color: bgColor,
      child: Row(
        children: [
          isSyncing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : Icon(icon, color: Colors.white, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (queued > 0 && !isSyncing && !needsReauth) ...[
            const SizedBox(width: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: bgColor,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: const Size(0, 32),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.sync_rounded, size: 15),
              label: const Text('Sync Now', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
              onPressed: () async {
                final res = await apiService.syncOfflineQueue(manual: true);
                if (!mounted) return;
                await _loadSubmissions();
                if (!mounted) return;
                final msg = res.skippedOffline
                    ? 'Still offline — queued records remain safely stored until internet returns.'
                    : (res.requiresReauth
                        ? 'Please sign in again online to sync remaining offline records.'
                        : (res.syncedCount > 0 && res.remainingCount == 0
                            ? 'All ${res.syncedCount} offline record(s) synced accurately with zero leftover data!'
                            : 'Synced ${res.syncedCount} record(s), ${res.remainingCount} pending.'));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    backgroundColor: res.remainingCount == 0 && res.syncedCount > 0
                        ? const Color(0xFF059669)
                        : const Color(0xFF4F46E5),
                    content: Text(msg),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context);
    final filteredList = _getFilteredAndSortedSubmissions(apiService);
    final canApprove = (apiService.isManager || apiService.isAdmin || apiService.isSfe);
    final eligiblePendingList = filteredList.where((s) =>
        !s.isOfflinePendingSync &&
        (s.workflowState == 'Pending Approval' || s.status == 'Pending Approval') &&
        s.name != null &&
        s.name!.isNotEmpty
    ).toList();
    final isAllEligibleSelected = eligiblePendingList.isNotEmpty &&
        eligiblePendingList.every((s) => _selectedSubmissionNames.contains(s.name));
    final hasSomeSelected = eligiblePendingList.any((s) => _selectedSubmissionNames.contains(s.name));

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        centerTitle: true,
        title: const Text('HCP Profile Submissions', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: const Color(0xFF0B192C),
        foregroundColor: Colors.white,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(
            color: Colors.white.withOpacity(0.3),
            height: 1.0,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Center(
              child: UserInitialsAvatar(apiService: apiService, size: 32),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            onPressed: () => _loadSubmissions(forceRefresh: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      drawer: const AppDrawer(currentItem: DrawerItem.submissionsFact),
      body: Column(
        children: [
          if (_isRefreshing)
            const LinearProgressIndicator(
              minHeight: 2.5,
              color: Color(0xFF38BDF8),
              backgroundColor: Color(0xFF0B192C),
            ),
          _buildOfflineSyncBanner(apiService),
          _buildFilterAndSortBar(apiService),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isMobile = constraints.maxWidth < 650;
                return Column(
                  children: [
                    if (!isMobile)
                      Container(
                        decoration: const BoxDecoration(
                          color: Color(0xFF0B192C),
                          border: Border(
                            top: BorderSide(color: Colors.white38, width: 1.0),
                            bottom: BorderSide(color: Colors.white12, width: 1.0),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              const SizedBox(width: 16),
                              InkWell(
                                onTap: (canApprove && eligiblePendingList.isNotEmpty)
                                    ? () {
                                        setState(() {
                                          if (isAllEligibleSelected) {
                                            for (var s in eligiblePendingList) {
                                              _selectedSubmissionNames.remove(s.name);
                                            }
                                          } else {
                                            for (var s in eligiblePendingList) {
                                              _selectedSubmissionNames.add(s.name!);
                                            }
                                          }
                                        });
                                      }
                                    : null,
                                child: Icon(
                                  isAllEligibleSelected
                                      ? Icons.check_box_rounded
                                      : (hasSomeSelected ? Icons.indeterminate_check_box_rounded : Icons.check_box_outline_blank_rounded),
                                  size: 16,
                                  color: (isAllEligibleSelected || hasSomeSelected)
                                      ? const Color(0xFF60A5FA)
                                      : ((canApprove && eligiblePendingList.isNotEmpty) ? Colors.white70 : Colors.white24),
                                ),
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                flex: 5,
                                child: Text('HCP Full Name', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              const Expanded(
                                flex: 3,
                                child: Text('Status', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              const SizedBox(
                                width: 55,
                                child: Center(
                                  child: Text('Consent', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              const Expanded(
                                flex: 3,
                                child: Text('Profile Action', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              const Expanded(
                                flex: 3,
                                child: Text('Application Status', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              const Expanded(
                                flex: 4,
                                child: Text('Submission Date', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              const Expanded(
                                flex: 3,
                                child: Text('ID', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              Container(width: 1, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
                              SizedBox(
                                width: 84,
                                child: Builder(
                                  builder: (_) {
                                    final total = _getProgramTotalCount(apiService);
                                    final isFiltered = filteredList.length < total;
                                    return Text(
                                      isFiltered ? '${filteredList.length} of $total' : '$total',
                                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                                      textAlign: TextAlign.right,
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(width: 16),
                            ],
                          ),
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        color: const Color(0xFF0B192C),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('SUBMISSIONS', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                            Builder(
                              builder: (_) {
                                final total = _getProgramTotalCount(apiService);
                                final isFiltered = filteredList.length < total;
                                return Text(
                                  isFiltered
                                      ? 'Showing ${filteredList.length} of $total'
                                      : 'Total: $total Submissions',
                                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: _isLoading
                          ? const Center(child: CircularProgressIndicator(color: Color(0xFF0066FF)))
                          : filteredList.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.inbox_rounded, size: 64, color: const Color(0xFF0066FF).withOpacity(0.3)),
                                      const SizedBox(height: 16),
                                      const Text(
                                        'No matching HCP Profile Submissions found.',
                                        style: TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.bold),
                                      ),
                                    ],
                                  ),
                                )
                              : RefreshIndicator(
                                  onRefresh: _loadSubmissions,
                                  color: const Color(0xFF0066FF),
                                  child: ListView.separated(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    itemCount: filteredList.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 2),
                                    itemBuilder: (ctx, idx) {
                                      final item = filteredList[idx];
                                      final isPending = item.workflowState == 'Pending Approval' || item.status == 'Pending Approval';
                                      final canSelect = canApprove && isPending && item.name != null && item.name!.isNotEmpty;
                                      final isSelected = item.name != null && _selectedSubmissionNames.contains(item.name);

                                      if (isMobile) {
                                        return Container(
                                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
                                            boxShadow: const [
                                              BoxShadow(color: Color(0x04000000), blurRadius: 3, offset: Offset(0, 1)),
                                            ],
                                          ),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(10),
                                            onTap: () => _showSubmissionDetail(item),
                                            child: Padding(
                                              padding: const EdgeInsets.all(12),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      if (canSelect || isSelected) ...[
                                                        InkWell(
                                                          onTap: canSelect
                                                              ? () {
                                                                  setState(() {
                                                                    if (isSelected) {
                                                                      _selectedSubmissionNames.remove(item.name);
                                                                    } else {
                                                                      _selectedSubmissionNames.add(item.name!);
                                                                    }
                                                                  });
                                                                }
                                                              : null,
                                                          child: Padding(
                                                            padding: const EdgeInsets.only(right: 8),
                                                            child: Icon(
                                                              isSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                                              size: 20,
                                                              color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF94A3B8),
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                      Expanded(
                                                        child: Text(
                                                          item.hcpFullName ?? item.hcpName,
                                                          style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 13.5),
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      _buildStatusBadge(item),
                                                    ],
                                                  ),
                                                  if (item.isRejected && item.rejectionRemarks != null && item.rejectionRemarks!.trim().isNotEmpty) ...[
                                                    const SizedBox(height: 6),
                                                    Container(
                                                      width: double.infinity,
                                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                      decoration: BoxDecoration(
                                                        color: const Color(0xFFFEF2F2),
                                                        borderRadius: BorderRadius.circular(6),
                                                        border: Border.all(color: const Color(0xFFFECACA)),
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          const Icon(Icons.cancel_outlined, size: 13, color: Color(0xFFDC2626)),
                                                          const SizedBox(width: 4),
                                                          Expanded(
                                                            child: Text(
                                                              'Reason: ${item.rejectionRemarks}',
                                                              style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 11, fontWeight: FontWeight.w500),
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                  if (item.isOfflinePendingSync && item.syncError != null && item.syncError!.trim().isNotEmpty) ...[
                                                    const SizedBox(height: 6),
                                                    Container(
                                                      width: double.infinity,
                                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                      decoration: BoxDecoration(
                                                        color: const Color(0xFFFFFBEB),
                                                        borderRadius: BorderRadius.circular(6),
                                                        border: Border.all(color: const Color(0xFFFDE68A)),
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          const Icon(Icons.sync_problem_rounded, size: 13, color: Color(0xFFD97706)),
                                                          const SizedBox(width: 4),
                                                          Expanded(
                                                            child: Text(
                                                              item.syncError!,
                                                              style: const TextStyle(color: Color(0xFF92400E), fontSize: 11, fontWeight: FontWeight.w500),
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                  const SizedBox(height: 8),
                                                  Wrap(
                                                    spacing: 6,
                                                    runSpacing: 4,
                                                    crossAxisAlignment: WrapCrossAlignment.center,
                                                    children: [
                                                      _buildProfileActionBadge(item.profileAction),
                                                      _buildApplicationStatusBadge(item.applicationStatus),
                                                      Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          const Text('Consent: ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                                          _buildConsentBadge(item.consentPrivacyUnderstood),
                                                        ],
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Row(
                                                    children: [
                                                      const Icon(Icons.calendar_today_rounded, size: 12, color: Color(0xFF64748B)),
                                                      const SizedBox(width: 4),
                                                      Expanded(
                                                        child: Text(
                                                          _formatSubmissionDate12Hr(item.submissionDate),
                                                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
                                                          overflow: TextOverflow.ellipsis,
                                                        ),
                                                      ),
                                                      if (item.isSavedLocalDraft) ...[
                                                        const SizedBox(width: 6),
                                                        InkWell(
                                                          key: Key('submission_card_resume_draft_${item.name ?? idx}'),
                                                          borderRadius: BorderRadius.circular(6),
                                                          onTap: () => _openLocalDraft(item),
                                                          child: Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                            decoration: BoxDecoration(
                                                              color: const Color(0xFFF0FDFA),
                                                              borderRadius: BorderRadius.circular(6),
                                                              border: Border.all(color: const Color(0xFF0F766E)),
                                                            ),
                                                            child: const Row(
                                                              mainAxisSize: MainAxisSize.min,
                                                              children: [
                                                                Icon(Icons.edit_outlined, size: 12, color: Color(0xFF0F766E)),
                                                                SizedBox(width: 4),
                                                                Text(
                                                                  'Resume',
                                                                  style: TextStyle(
                                                                    color: Color(0xFF0F766E),
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.bold,
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(width: 4),
                                                        InkWell(
                                                          key: Key('submission_delete_draft_${item.name ?? idx}'),
                                                          borderRadius: BorderRadius.circular(6),
                                                          onTap: () => _confirmDeleteLocalDraft(item),
                                                          child: const Padding(
                                                            padding: EdgeInsets.all(4),
                                                            child: Icon(Icons.delete_outline_rounded, size: 16, color: Color(0xFFDC2626)),
                                                          ),
                                                        ),
                                                      ] else if (item.isOfflinePendingSync) ...[
                                                        const SizedBox(width: 6),
                                                        _buildPerRowOfflineSyncButton(
                                                          item: item,
                                                          apiService: apiService,
                                                          buttonKey: Key('submission_card_sync_offline_${item.localQueueId ?? item.name ?? idx}'),
                                                        ),
                                                      ] else ...[
                                                        Text(
                                                          item.name ?? '',
                                                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontFamily: 'monospace'),
                                                        ),
                                                        const SizedBox(width: 2),
                                                        const Icon(Icons.chevron_right_rounded, size: 16, color: Color(0xFF94A3B8)),
                                                      ],
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                      return Container(
                                        decoration: BoxDecoration(
                                          color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
                                          border: const Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                                        ),
                                        child: InkWell(
                                          onTap: () => _showSubmissionDetail(item),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                            child: Row(
                                              children: [
                                                InkWell(
                                                  onTap: canSelect
                                                      ? () {
                                                          setState(() {
                                                            if (isSelected) {
                                                              _selectedSubmissionNames.remove(item.name);
                                                            } else {
                                                              _selectedSubmissionNames.add(item.name!);
                                                            }
                                                          });
                                                        }
                                                      : null,
                                                  child: Padding(
                                                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                                    child: Icon(
                                                      isSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                                      size: 16,
                                                      color: isSelected
                                                          ? const Color(0xFF2563EB)
                                                          : (canSelect ? const Color(0xFF94A3B8) : const Color(0xFFCBD5E1)),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  flex: 5,
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        item.hcpFullName ?? item.hcpName,
                                                        style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 13),
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                      if (item.isRejected && item.rejectionRemarks != null && item.rejectionRemarks!.trim().isNotEmpty) ...[
                                                        const SizedBox(height: 2),
                                                        Row(
                                                          children: [
                                                            const Icon(Icons.cancel_outlined, size: 11, color: Color(0xFFDC2626)),
                                                            const SizedBox(width: 3),
                                                            Expanded(
                                                              child: Text(
                                                                'Reason: ${item.rejectionRemarks}',
                                                                style: const TextStyle(color: Color(0xFFDC2626), fontSize: 10.5, fontStyle: FontStyle.italic),
                                                                overflow: TextOverflow.ellipsis,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ],
                                                      if (item.isOfflinePendingSync && item.syncError != null && item.syncError!.trim().isNotEmpty) ...[
                                                        const SizedBox(height: 2),
                                                        Row(
                                                          children: [
                                                            const Icon(Icons.sync_problem_rounded, size: 11, color: Color(0xFFD97706)),
                                                            const SizedBox(width: 3),
                                                            Expanded(
                                                              child: Text(
                                                                item.syncError!,
                                                                style: const TextStyle(color: Color(0xFFB45309), fontSize: 10.5, fontStyle: FontStyle.italic),
                                                                overflow: TextOverflow.ellipsis,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 3,
                                                  child: Align(
                                                    alignment: Alignment.centerLeft,
                                                    child: _buildStatusBadge(item),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                SizedBox(
                                                  width: 55,
                                                  child: _buildConsentBadge(item.consentPrivacyUnderstood),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 3,
                                                  child: Align(
                                                    alignment: Alignment.centerLeft,
                                                    child: _buildProfileActionBadge(item.profileAction),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 3,
                                                  child: Align(
                                                    alignment: Alignment.centerLeft,
                                                    child: _buildApplicationStatusBadge(item.applicationStatus),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 4,
                                                  child: Text(
                                                    _formatSubmissionDate12Hr(item.submissionDate),
                                                    style: const TextStyle(color: Color(0xFF475569), fontSize: 12),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 3,
                                                  child: Text(
                                                    item.name ?? '',
                                                    style: const TextStyle(color: Color(0xFF64748B), fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                SizedBox(
                                                  width: 84,
                                                  child: item.isSavedLocalDraft
                                                      ? FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          alignment: Alignment.centerRight,
                                                          child: Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              InkWell(
                                                                key: Key('submission_row_resume_draft_${item.name ?? idx}'),
                                                                borderRadius: BorderRadius.circular(6),
                                                                onTap: () => _openLocalDraft(item),
                                                                child: Container(
                                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                                                  decoration: BoxDecoration(
                                                                    color: const Color(0xFFF0FDFA),
                                                                    borderRadius: BorderRadius.circular(6),
                                                                    border: Border.all(color: const Color(0xFF0F766E)),
                                                                  ),
                                                                  child: const Row(
                                                                    mainAxisSize: MainAxisSize.min,
                                                                    children: [
                                                                      Icon(Icons.edit_outlined, size: 11, color: Color(0xFF0F766E)),
                                                                      SizedBox(width: 3),
                                                                      Text(
                                                                        'Edit',
                                                                        style: TextStyle(
                                                                          color: Color(0xFF0F766E),
                                                                          fontSize: 10,
                                                                          fontWeight: FontWeight.bold,
                                                                        ),
                                                                      ),
                                                                    ],
                                                                  ),
                                                                ),
                                                              ),
                                                              const SizedBox(width: 4),
                                                              InkWell(
                                                                key: Key('submission_delete_draft_${item.name ?? idx}'),
                                                                borderRadius: BorderRadius.circular(6),
                                                                onTap: () => _confirmDeleteLocalDraft(item),
                                                                child: const Padding(
                                                                  padding: EdgeInsets.all(3),
                                                                  child: Icon(Icons.delete_outline_rounded, size: 15, color: Color(0xFFDC2626)),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        )
                                                      : item.isOfflinePendingSync
                                                          ? FittedBox(
                                                              fit: BoxFit.scaleDown,
                                                              alignment: Alignment.centerRight,
                                                              child: _buildPerRowOfflineSyncButton(
                                                                item: item,
                                                                apiService: apiService,
                                                                buttonKey: Key('submission_row_sync_offline_${item.localQueueId ?? item.name ?? idx}'),
                                                                compact: true,
                                                              ),
                                                            )
                                                          : const SizedBox.shrink(),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: (_selectedSubmissionNames.isNotEmpty && canApprove)
          ? _buildBulkActionBar(apiService)
          : null,
      floatingActionButton: _selectedSubmissionNames.isNotEmpty
          ? null
          : FloatingActionButton.extended(
              backgroundColor: const Color(0xFF0B192C),
              icon: const Icon(Icons.add, color: Colors.white),
              label: const Text('Add HCP Profile Submission', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              onPressed: _startNewSubmission,
            ),
    );
  }

  Widget _buildBulkActionBar(ApiService apiService) {
    final selectedCount = _selectedSubmissionNames.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF0B192C),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.25),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF2563EB),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$selectedCount',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$selectedCount selected for approval',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
            const Spacer(),
            TextButton(
              onPressed: _isBulkApproving
                  ? null
                  : () {
                      setState(() => _selectedSubmissionNames.clear());
                    },
              child: const Text('Deselect All', style: TextStyle(color: Colors.white70)),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                elevation: 2,
              ),
              icon: _isBulkApproving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_circle_outline, size: 18),
              label: Text(
                _isBulkApproving ? 'Approving...' : 'Approve Selected ($selectedCount)',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              onPressed: _isBulkApproving
                  ? null
                  : () {
                      final selectedList = _submissions
                          .where((s) => _selectedSubmissionNames.contains(s.name))
                          .toList();
                      _handleBulkApprove(selectedList);
                    },
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders legacy SVG `<path d="M ... L ...">` data URIs created by earlier app builds.
class _SvgSignaturePainter extends CustomPainter {
  final String svgSource;

  _SvgSignaturePainter(this.svgSource);

  @override
  void paint(Canvas canvas, Size size) {
    String rawSvg = svgSource;
    if (svgSource.startsWith('data:image/svg+xml')) {
      final commaIdx = svgSource.indexOf(',');
      if (commaIdx != -1 && commaIdx + 1 < svgSource.length) {
        final payload = svgSource.substring(commaIdx + 1).trim();
        if (svgSource.contains(';base64')) {
          try {
            rawSvg = utf8.decode(base64Decode(payload.replaceAll(RegExp(r'\s+'), '')));
          } catch (_) {
            return;
          }
        } else {
          rawSvg = Uri.decodeFull(payload);
        }
      }
    }

    final dMatch = RegExp(r'd="([^"]+)"').firstMatch(rawSvg);
    if (dMatch == null) return;
    final pathStr = dMatch.group(1) ?? '';

    final strokes = <List<Offset>>[];
    List<Offset> current = [];
    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;

    final tokenRegex = RegExp(r'([ML])\s*([-+]?\d*\.?\d+)\s+([-+]?\d*\.?\d+)');
    for (final m in tokenRegex.allMatches(pathStr)) {
      final cmd = m.group(1);
      final x = double.tryParse(m.group(2) ?? '');
      final y = double.tryParse(m.group(3) ?? '');
      if (x == null || y == null || !x.isFinite || !y.isFinite) continue;
      if (cmd == 'M') {
        if (current.isNotEmpty) strokes.add(current);
        current = [Offset(x, y)];
      } else {
        current.add(Offset(x, y));
      }
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    if (current.isNotEmpty) strokes.add(current);
    if (strokes.isEmpty) return;

    const pad = 16.0;
    final srcW = (maxX - minX) < 1 ? 1.0 : (maxX - minX);
    final srcH = (maxY - minY) < 1 ? 1.0 : (maxY - minY);
    final availW = (size.width - pad * 2).clamp(1.0, double.infinity);
    final availH = (size.height - pad * 2).clamp(1.0, double.infinity);
    final scaleX = availW / srcW;
    final scaleY = availH / srcH;
    final scale = (scaleX < scaleY ? scaleX : scaleY).clamp(0.1, 2.5);
    final offsetX = (size.width - srcW * scale) / 2 - minX * scale;
    final offsetY = (size.height - srcH * scale) / 2 - minY * scale;

    final paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.length == 1) {
        canvas.drawCircle(
          Offset(stroke.first.dx * scale + offsetX, stroke.first.dy * scale + offsetY),
          1.8,
          paint..style = PaintingStyle.fill,
        );
        paint.style = PaintingStyle.stroke;
      } else {
        final path = Path()
          ..moveTo(stroke.first.dx * scale + offsetX, stroke.first.dy * scale + offsetY);
        for (int i = 1; i < stroke.length; i++) {
          path.lineTo(stroke[i].dx * scale + offsetX, stroke[i].dy * scale + offsetY);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SvgSignaturePainter oldDelegate) => oldDelegate.svgSource != svgSource;
}
