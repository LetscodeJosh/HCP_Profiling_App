import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/hcp_account.dart';
import '../models/lookup_models.dart';
import '../models/submission.dart';
import '../services/api_service.dart';
import '../services/app_logger.dart';
import 'components/app_drawer.dart';
import 'components/user_initials_avatar.dart';
import 'doctor_account_screen.dart';
import 'doctor_masterlist_screen.dart';
import 'hcp_wizard_screen.dart';
import 'institution_approvals_screen.dart';
import 'submission_history_screen.dart';

/// Immutable classification bucket counts for scoped HCP Profile Submissions.
class DashboardSubmissionStats {
  final int total;
  final int pendingApproval;
  final int processed;
  final int approved;
  final int rejected;
  final int draft;
  final int pendingSync;

  const DashboardSubmissionStats({
    this.total = 0,
    this.pendingApproval = 0,
    this.processed = 0,
    this.approved = 0,
    this.rejected = 0,
    this.draft = 0,
    this.pendingSync = 0,
  });

  /// Classifies a single submission into a mutually-exclusive status bucket matching ERPNext WF.
  static String classifyStatus(HcpProfileSubmission item) {
    if (item.isOfflinePendingSync) return 'Pending Sync';
    final wf = (item.workflowState ?? item.status ?? '').toLowerCase().trim();
    if (wf == 'rejected' || wf.contains('reject') || item.docstatus == 2) {
      return 'Rejected';
    }
    if (wf == 'processed' || wf.contains('proc')) {
      return 'Processed';
    }
    if ((wf.contains('pend') || wf.isEmpty) && item.docstatus == 0 && wf != 'draft') {
      return 'Pending Approval';
    }
    if ((wf == 'approved' && !wf.contains('pend')) || item.docstatus == 1) {
      return 'Approved';
    }
    return 'Draft';
  }

  /// Computes mutually-exclusive status metrics from already role/program/district-scoped submissions.
  static DashboardSubmissionStats fromScopedSubmissions(List<HcpProfileSubmission> scoped) {
    int pendingApproval = 0;
    int processed = 0;
    int approved = 0;
    int rejected = 0;
    int draft = 0;
    int pendingSync = 0;

    for (final s in scoped) {
      switch (classifyStatus(s)) {
        case 'Pending Sync':
          pendingSync++;
          break;
        case 'Rejected':
          rejected++;
          break;
        case 'Processed':
          processed++;
          break;
        case 'Pending Approval':
          pendingApproval++;
          break;
        case 'Approved':
          approved++;
          break;
        default:
          draft++;
          break;
      }
    }

    return DashboardSubmissionStats(
      total: scoped.length,
      pendingApproval: pendingApproval,
      processed: processed,
      approved: approved,
      rejected: rejected,
      draft: draft,
      pendingSync: pendingSync,
    );
  }
}

/// Chronological activity entry surfaced in the Dashboard's App Activities feed.
class _DashboardActivityItem {
  final String category; // 'doctor', 'institution', 'sync'
  final String title;
  final String subtitle;
  final String statusLabel;
  final Color statusColor;
  final IconData icon;
  final DateTime? timestamp;
  final String formattedTime;
  final VoidCallback? onTap;

  const _DashboardActivityItem({
    required this.category,
    required this.title,
    required this.subtitle,
    required this.statusLabel,
    required this.statusColor,
    required this.icon,
    required this.timestamp,
    required this.formattedTime,
    this.onTap,
  });
}

class HcpDashboardScreen extends StatefulWidget {
  final bool enableAutoRefresh;

  const HcpDashboardScreen({
    Key? key,
    this.enableAutoRefresh = true,
  }) : super(key: key);

  @override
  State<HcpDashboardScreen> createState() => _HcpDashboardScreenState();
}

class _HcpDashboardScreenState extends State<HcpDashboardScreen> with SingleTickerProviderStateMixin {
  bool _isLoading = true;
  bool _initialLoadCompleted = false;
  Timer? _autoRefreshTimer;
  ApiService? _listeningApiService;
  int _lastObservedSyncVersion = 0;
  String _activityFilter = 'All';

  late final AnimationController _welcomeAnimController;
  late final Animation<double> _welcomeFade;
  late final Animation<Offset> _welcomeSlide;
  late final Animation<double> _contentFade;

  List<Institution> _institutions = [];
  List<HcpProfileSubmission> _submissions = [];
  List<HcpAccount> _hcpAccounts = [];
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _welcomeAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _welcomeFade = CurvedAnimation(
      parent: _welcomeAnimController,
      curve: const Interval(0.0, 0.72, curve: Curves.easeOut),
    );
    _welcomeSlide = Tween<Offset>(
      begin: const Offset(0, -0.10),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _welcomeAnimController,
        curve: const Interval(0.0, 0.75, curve: Curves.easeOutCubic),
      ),
    );
    _contentFade = CurvedAnimation(
      parent: _welcomeAnimController,
      curve: const Interval(0.25, 1.0, curve: Curves.easeOut),
    );
    _welcomeAnimController.forward();

    final apiService = Provider.of<ApiService>(context, listen: false);
    _listeningApiService = apiService;
    _lastObservedSyncVersion = apiService.offlineSyncCompletedVersion;
    apiService.addListener(_onApiServiceChanged);

    _loadDashboardData();
    if (widget.enableAutoRefresh) {
      _autoRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) _loadDashboardData(silent: true);
      });
    }
  }

  void _onApiServiceChanged() {
    final api = _listeningApiService;
    if (!mounted || api == null) return;
    if (api.offlineSyncCompletedVersion != _lastObservedSyncVersion) {
      _lastObservedSyncVersion = api.offlineSyncCompletedVersion;
      _loadDashboardData(silent: true);
    }
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    _listeningApiService?.removeListener(_onApiServiceChanged);
    _welcomeAnimController.dispose();
    super.dispose();
  }

  Future<void> _loadDashboardData({bool silent = false, bool forceRefresh = false}) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    if (forceRefresh) {
      apiService.invalidateResourceCaches(
        submissions: true,
        institutions: true,
        accounts: true,
      );
    }

    // Instant warm-cache hydration so switching back to Dashboard renders in <50ms
    if (!_initialLoadCompleted &&
        _submissions.isEmpty &&
        _institutions.isEmpty &&
        _hcpAccounts.isEmpty &&
        (apiService.cachedSubmissions.isNotEmpty ||
            apiService.cachedInstitutions.isNotEmpty ||
            apiService.cachedHcpAccounts.isNotEmpty)) {
      _submissions = List<HcpProfileSubmission>.from(apiService.cachedSubmissions);
      _institutions = List<Institution>.from(apiService.cachedInstitutions);
      _hcpAccounts = List<HcpAccount>.from(apiService.cachedHcpAccounts);
      _isLoading = false;
      _initialLoadCompleted = true;
    }

    if (!silent && mounted) {
      setState(() {
        if (!_initialLoadCompleted) {
          _isLoading = true;
        } else {
          _isRefreshing = true;
        }
      });
    }

    try {
      await apiService.refreshPendingOfflineQueueState().catchError((_) {});
      final results = await Future.wait([
        apiService.fetchSubmissions().catchError((_) => apiService.cachedSubmissions),
        apiService.fetchInstitutions().catchError((_) => apiService.cachedInstitutions),
        apiService.fetchHcpAccounts().catchError((_) => apiService.cachedHcpAccounts),
        apiService.fetchTerritoryInfos().catchError((_) => <TerritoryInfo>[]),
        apiService.fetchSalesPersons().catchError((_) => <Map<String, dynamic>>[]),
      ]);

      if (!mounted) return;
      final submissions = results[0] as List<HcpProfileSubmission>;
      final institutions = results[1] as List<Institution>;
      final hcpAccounts = results[2] as List<HcpAccount>;

      setState(() {
        _submissions = submissions;
        _institutions = institutions;
        _hcpAccounts = hcpAccounts;
        _isLoading = false;
        _isRefreshing = false;
        _initialLoadCompleted = true;
      });

      _maybeSchedulePendingApprovalPopup(apiService);
    } catch (e) {
      AppLogger.d('HcpDashboard', 'Error loading dashboard data: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isRefreshing = false;
        _initialLoadCompleted = true;
      });
    }
  }

  /// Strict role-, program-, and district-scoped submission filtering (1:1 parity with SubmissionHistoryScreen).
  List<HcpProfileSubmission> _getScopedSubmissions(ApiService apiService) {
    List<HcpProfileSubmission> list = List.from(_submissions);
    final bool isUnrestricted = apiService.isAdmin || apiService.isSfe;
    final userProg = apiService.selectedProgram.trim();

    // Only apply program filter for non-Admin/non-SFE roles (Admin/SFE oversee all programs)
    if (!isUnrestricted && userProg.isNotEmpty && userProg.toLowerCase() != 'all') {
      list = list.where((s) => LocationResolver.isSameProgram(s.accountOrProgram, userProg)).toList();
    }

    // Strict Territory / District Isolation for DSM (managed district subtree) & MedRep (assigned territory / own)
    if (!isUnrestricted) {
      list = list.where((s) => apiService.canCurrentUserAccessSubmission(s)).toList();
    }

    return list;
  }

  /// Strict role- and district-scoped Step 2 institution submissions (excludes 1,328 baseline masterlist).
  List<Institution> _getScopedSubmittedInstitutions(ApiService apiService) {
    return apiService.getSubmittedInstitutionsForCurrentUser(_institutions);
  }

  /// Computes pending approval counts that require attention/visibility for the logged-in user.
  ({int pendingDocs, int pendingInsts, bool isApprover}) _computePendingApprovalAlert(
    ApiService apiService,
    DashboardSubmissionStats subStats,
    List<Institution> submittedInsts,
  ) {
    final bool isApprover = apiService.isManager || apiService.isAdmin || apiService.isSfe;
    final int pendingDocs = subStats.pendingApproval;
    final int pendingInsts;
    if (apiService.isAdmin || apiService.isSfe) {
      pendingInsts = submittedInsts.where((i) => i.isPendingApproval).length;
    } else if (apiService.isManager) {
      // DSMs explicitly sign off on institutions in 'Pending DSM Approval' state
      pendingInsts = submittedInsts.where((i) => i.workflowState == 'Pending DSM Approval').length;
    } else {
      // MedRep: own submitted institutions awaiting DSM or SFE review
      pendingInsts = submittedInsts.where((i) => i.isPendingApproval).length;
    }
    return (pendingDocs: pendingDocs, pendingInsts: pendingInsts, isApprover: isApprover);
  }

  void _maybeSchedulePendingApprovalPopup(ApiService apiService) {
    if (!mounted || apiService.hasShownPendingApprovalPopup) return;
    final scopedSubs = _getScopedSubmissions(apiService);
    final stats = DashboardSubmissionStats.fromScopedSubmissions(scopedSubs);
    final submittedInsts = _getScopedSubmittedInstitutions(apiService);
    final alert = _computePendingApprovalAlert(apiService, stats, submittedInsts);
    final totalPending = alert.pendingDocs + alert.pendingInsts;
    if (totalPending <= 0) return;

    // Mark shown BEFORE post-frame dialog so periodic refresh never double-triggers
    apiService.markPendingApprovalPopupShown();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showPendingApprovalDialog(
        apiService: apiService,
        pendingDocs: alert.pendingDocs,
        pendingInsts: alert.pendingInsts,
        isApprover: alert.isApprover,
      );
    });
  }

  Future<void> _showPendingApprovalDialog({
    required ApiService apiService,
    required int pendingDocs,
    required int pendingInsts,
    required bool isApprover,
  }) async {
    final displayName = _resolveDisplayName(apiService);
    final total = pendingDocs + pendingInsts;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dlgCtx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Navy/Blue Header Matching App Theme
              Container(
                padding: const EdgeInsets.fromLTRB(20, 20, 16, 18),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF0B192C), Color(0xFF1E3E62)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withOpacity(0.18),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.5)),
                      ),
                      child: const Icon(
                        Icons.notifications_active_rounded,
                        color: Color(0xFFFCD34D),
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isApprover ? 'PENDING APPROVALS' : 'APPROVAL STATUS',
                            style: const TextStyle(
                              color: Color(0xFFFCD34D),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isApprover
                                ? 'Pending Approvals Need Your Review'
                                : 'Submissions Pending Approval',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                      onPressed: () => Navigator.of(dlgCtx).pop(),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isApprover
                          ? 'Hi $displayName, you currently have $total item${total == 1 ? '' : 's'} awaiting approval in your queue:'
                          : 'Hi $displayName, you have $total submission${total == 1 ? '' : 's'} currently pending approval:',
                      style: const TextStyle(
                        color: Color(0xFF334155),
                        fontSize: 13.5,
                        height: 1.4,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (pendingDocs > 0)
                      _buildPopupCountTile(
                        icon: Icons.assignment_late_rounded,
                        color: const Color(0xFFD97706),
                        title: '$pendingDocs Doctor Profile Submission${pendingDocs == 1 ? '' : 's'}',
                        subtitle: isApprover
                            ? 'New HCP profiles awaiting your approval'
                            : 'Awaiting Manager / SFE approval',
                      ),
                    if (pendingDocs > 0 && pendingInsts > 0) const SizedBox(height: 10),
                    if (pendingInsts > 0)
                      _buildPopupCountTile(
                        icon: Icons.domain_verification_rounded,
                        color: const Color(0xFF7C3AED),
                        title: '$pendingInsts Institution Submission${pendingInsts == 1 ? '' : 's'}',
                        subtitle: apiService.isManager && !apiService.isAdmin && !apiService.isSfe
                            ? 'Awaiting your DSM sign-off'
                            : (isApprover
                                ? 'Step 2 facility requests awaiting review'
                                : 'Awaiting DSM / SFE review'),
                      ),
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(dlgCtx).pop(),
                            child: const Text(
                              'Later',
                              style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (pendingDocs > 0 && pendingInsts > 0)
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF0B192C),
                                side: const BorderSide(color: Color(0xFFCBD5E1)),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: () {
                                Navigator.of(dlgCtx).pop();
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const InstitutionApprovalsScreen()),
                                ).then((_) => _loadDashboardData(silent: true));
                              },
                              child: const Text('Institutions', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                            ),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0066FF),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation: 0,
                            ),
                            icon: Icon(
                              isApprover ? Icons.fact_check_rounded : Icons.visibility_rounded,
                              size: 16,
                            ),
                            label: Text(
                              isApprover
                                  ? (pendingDocs > 0 ? 'Review Approvals' : 'Review Institutions')
                                  : 'View Pending',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () {
                              Navigator.of(dlgCtx).pop();
                              if (pendingDocs > 0) {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const SubmissionHistoryScreen(
                                      initialStatusFilter: 'Pending Approval',
                                    ),
                                  ),
                                ).then((_) => _loadDashboardData(silent: true));
                              } else {
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const InstitutionApprovalsScreen()),
                                ).then((_) => _loadDashboardData(silent: true));
                              }
                            },
                          ),
                        ],
                      ),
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

  Widget _buildPopupCountTile({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: color == const Color(0xFFD97706) ? const Color(0xFF92400E) : const Color(0xFF4C1D95),
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: Color(0xFF475569), fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _resolveDisplayName(ApiService apiService) {
    final full = (apiService.loggedInFullName ?? '').trim();
    if (full.isNotEmpty) return full;
    final email = (apiService.loggedInEmail ?? '').trim();
    if (email.isNotEmpty) {
      return email.split('@').first.replaceAll('.', ' ').trim();
    }
    return 'User';
  }

  String _timeOfDayGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  String _scopeDescriptor(ApiService apiService) {
    if (apiService.isAdmin || apiService.isSfe) {
      final branch = (apiService.employeeBranch ?? '').trim();
      return branch.isNotEmpty ? 'All Programs • $branch' : 'All Programs • National Overview';
    }
    final prog = apiService.selectedProgram.trim();
    final managed = apiService.getManagedTerritoryCodes();
    if (apiService.isManager && managed.isNotEmpty) {
      final district = managed.first;
      return prog.isNotEmpty ? '$prog • District $district' : 'District $district';
    }
    return prog.isNotEmpty ? prog : 'Assigned Territory';
  }

  DateTime? _parseTimestamp(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final cleaned = raw.trim();
    final direct = DateTime.tryParse(cleaned);
    if (direct != null) return direct;
    if (cleaned.contains(' ')) {
      final iso = cleaned.replaceFirst(' ', 'T');
      return DateTime.tryParse(iso);
    }
    return null;
  }

  String _format12HrDate(String? dateStr) {
    if (dateStr == null || dateStr.trim().isEmpty || dateStr == 'N/A' || dateStr == 'No date') {
      return 'Recently';
    }
    final raw = dateStr.trim();
    if (raw.toUpperCase().contains('AM') || raw.toUpperCase().contains('PM')) {
      return raw;
    }
    final dt = _parseTimestamp(raw);
    if (dt == null) return raw;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final mon = months[(dt.month - 1).clamp(0, 11)];
    final hour12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final min = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$mon ${dt.day}, ${dt.year} • $hour12:$min $ampm';
  }

  List<_DashboardActivityItem> _buildAppActivities(
    ApiService apiService,
    List<HcpProfileSubmission> scopedSubs,
    List<Institution> submittedInsts,
  ) {
    final List<_DashboardActivityItem> items = [];

    // 1. Scoped Doctor Profile Submissions
    for (final sub in scopedSubs) {
      final bucket = DashboardSubmissionStats.classifyStatus(sub);
      final Color badgeColor;
      final IconData icon;
      switch (bucket) {
        case 'Pending Sync':
          badgeColor = const Color(0xFF4F46E5);
          icon = Icons.cloud_upload_rounded;
          break;
        case 'Pending Approval':
          badgeColor = const Color(0xFFD97706);
          icon = Icons.hourglass_top_rounded;
          break;
        case 'Processed':
          badgeColor = const Color(0xFF2563EB);
          icon = Icons.task_alt_rounded;
          break;
        case 'Approved':
          badgeColor = const Color(0xFF059669);
          icon = Icons.verified_rounded;
          break;
        case 'Rejected':
          badgeColor = const Color(0xFFDC2626);
          icon = Icons.cancel_rounded;
          break;
        default:
          badgeColor = const Color(0xFF64748B);
          icon = Icons.edit_note_rounded;
      }

      final docFull = (sub.hcpFullName ?? '').trim().isNotEmpty
          ? sub.hcpFullName!.trim()
          : '${sub.firstName ?? ''} ${sub.lastName ?? ''}'.trim();
      final actionTag = (sub.profileAction ?? '').trim().isNotEmpty ? sub.profileAction!.trim() : 'HCP Profile';
      final progTag = (sub.accountOrProgram ?? '').trim();
      final tsStr = sub.submissionDate;

      items.add(_DashboardActivityItem(
        category: 'doctor',
        title: docFull.isNotEmpty ? 'Dr. $docFull' : (sub.name ?? 'Doctor Profile'),
        subtitle: progTag.isNotEmpty ? '$actionTag • $progTag' : actionTag,
        statusLabel: bucket,
        statusColor: badgeColor,
        icon: icon,
        timestamp: _parseTimestamp(tsStr),
        formattedTime: _format12HrDate(tsStr),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SubmissionHistoryScreen(
                initialStatusFilter: bucket == 'Draft' ? 'All' : bucket,
              ),
            ),
          ).then((_) => _loadDashboardData(silent: true));
        },
      ));
    }

    // 2. Scoped Step 2 Institution Submissions
    for (final inst in submittedInsts) {
      final rawWf = (inst.workflowState ?? inst.status).trim();
      final wf = rawWf.isNotEmpty ? rawWf : 'Pending Approval';
      final wfLow = wf.toLowerCase();
      final Color badgeColor;
      final IconData icon;
      if (inst.name.startsWith('OFFLINE-INST-')) {
        badgeColor = const Color(0xFF4F46E5);
        icon = Icons.cloud_upload_rounded;
      } else if (wfLow.contains('reject')) {
        badgeColor = const Color(0xFFDC2626);
        icon = Icons.domain_disabled_rounded;
      } else if (wfLow.contains('dsm')) {
        badgeColor = const Color(0xFF7C3AED);
        icon = Icons.admin_panel_settings_rounded;
      } else if (wfLow.contains('pend')) {
        badgeColor = const Color(0xFFD97706);
        icon = Icons.domain_add_rounded;
      } else {
        badgeColor = const Color(0xFF059669);
        icon = Icons.domain_verification_rounded;
      }

      final locParts = [
        if ((inst.cityMunicipality ?? '').trim().isNotEmpty) inst.cityMunicipality!.trim(),
        if ((inst.provinceName ?? '').trim().isNotEmpty) inst.provinceName!.trim(),
      ];
      final DateTime? ts = inst.lastSubmittedAt;

      items.add(_DashboardActivityItem(
        category: 'institution',
        title: inst.institutionName.isNotEmpty ? inst.institutionName : inst.name,
        subtitle: locParts.isNotEmpty ? 'Institution • ${locParts.join(', ')}' : 'Institution Submission',
        statusLabel: inst.name.startsWith('OFFLINE-INST-') ? 'Pending Sync' : wf,
        statusColor: badgeColor,
        icon: icon,
        timestamp: ts,
        formattedTime: _format12HrDate(ts?.toIso8601String()),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const InstitutionApprovalsScreen()),
          ).then((_) => _loadDashboardData(silent: true));
        },
      ));
    }

    // 3. Offline Sync Engine Events
    for (final ev in apiService.recentSyncEvents) {
      final type = (ev['type'] ?? 'sync').toString();
      final Color badgeColor;
      final IconData icon;
      final String label;
      if (type == 'synced') {
        badgeColor = const Color(0xFF059669);
        icon = Icons.cloud_done_rounded;
        label = 'Synced';
      } else if (type == 'error') {
        badgeColor = const Color(0xFFB45309);
        icon = Icons.sync_problem_rounded;
        label = 'Retry';
      } else {
        badgeColor = const Color(0xFF4F46E5);
        icon = Icons.cloud_queue_rounded;
        label = 'Offline Queue';
      }
      final tsStr = ev['timestamp']?.toString();
      items.add(_DashboardActivityItem(
        category: 'sync',
        title: (ev['title'] ?? 'Offline Sync').toString(),
        subtitle: (ev['subtitle'] ?? '').toString(),
        statusLabel: label,
        statusColor: badgeColor,
        icon: icon,
        timestamp: _parseTimestamp(tsStr),
        formattedTime: _format12HrDate(tsStr),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SubmissionHistoryScreen()),
          ).then((_) => _loadDashboardData(silent: true));
        },
      ));
    }

    // Sort newest-first (items with valid timestamps precede items without)
    items.sort((a, b) {
      if (a.timestamp == null && b.timestamp == null) return 0;
      if (a.timestamp == null) return 1;
      if (b.timestamp == null) return -1;
      return b.timestamp!.compareTo(a.timestamp!);
    });

    if (_activityFilter == 'Doctors') {
      return items.where((e) => e.category == 'doctor').take(10).toList();
    }
    if (_activityFilter == 'Institutions') {
      return items.where((e) => e.category == 'institution').take(10).toList();
    }
    if (_activityFilter == 'Sync') {
      return items.where((e) => e.category == 'sync').take(10).toList();
    }
    return items.take(10).toList();
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context);
    final scopedSubs = _getScopedSubmissions(apiService);
    final stats = DashboardSubmissionStats.fromScopedSubmissions(scopedSubs);
    final submittedInsts = _getScopedSubmittedInstitutions(apiService);
    final pendingAlert = _computePendingApprovalAlert(apiService, stats, submittedInsts);
    final activities = _buildAppActivities(apiService, scopedSubs, submittedInsts);
    final int scopedAccountsCount = _hcpAccounts.where((acc) {
      if (apiService.isAdmin || apiService.isSfe) return true;
      final prog = apiService.selectedProgram.trim();
      if (prog.isNotEmpty && prog.toLowerCase() != 'all' && !LocationResolver.isSameProgram(acc.accountOrProgram, prog)) {
        return false;
      }
      return apiService.canCurrentUserAccessAccount(acc);
    }).length;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        centerTitle: true,
        backgroundColor: const Color(0xFF0B192C),
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'HCP Dashboard',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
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
            tooltip: 'Refresh Dashboard',
            onPressed: () => _loadDashboardData(forceRefresh: true),
          ),
          const SizedBox(width: 6),
        ],
      ),
      drawer: const AppDrawer(currentItem: DrawerItem.dashboard),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF0B192C)),
            )
          : Column(
              children: [
                if (_isRefreshing)
                  const LinearProgressIndicator(
                    minHeight: 2.5,
                    color: Color(0xFF38BDF8),
                    backgroundColor: Color(0xFF0B192C),
                  ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => _loadDashboardData(forceRefresh: true),
                    color: const Color(0xFF0B192C),
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Animated "Welcome, <Name>" Hero Header (matches dark navy/blue theme)
                          FadeTransition(
                            opacity: _welcomeFade,
                            child: SlideTransition(
                              position: _welcomeSlide,
                              child: _buildAnimatedWelcomeHeader(apiService, scopedAccountsCount),
                            ),
                          ),

                    const SizedBox(height: 14),

                    FadeTransition(
                      opacity: _contentFade,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 2. Persistent Pending Approval Action Strip (visible whenever pending approvals > 0)
                          if ((pendingAlert.pendingDocs + pendingAlert.pendingInsts) > 0) ...[
                            _buildPendingApprovalBanner(
                              apiService: apiService,
                              pendingDocs: pendingAlert.pendingDocs,
                              pendingInsts: pendingAlert.pendingInsts,
                              isApprover: pendingAlert.isApprover,
                            ),
                            const SizedBox(height: 14),
                          ],

                          // 3. Accurate Submission Status Breakdown Grid
                          _buildSubmissionStatusOverview(apiService, stats),

                          const SizedBox(height: 16),

                          // 4. Scoped Step 2 Institution Submission Summary
                          _buildInstitutionSubmissionSummary(apiService, submittedInsts),

                          const SizedBox(height: 16),

                          // 5. Quick Action Hub
                          _buildQuickActionHub(apiService),

                          const SizedBox(height: 16),

                          // 6. Chronological App Activities Feed
                          _buildAppActivitiesCard(activities),

                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
                ),
              ],
            ),
    );
  }

  Widget _buildAnimatedWelcomeHeader(ApiService apiService, int scopedAccountsCount) {
    final displayName = _resolveDisplayName(apiService);
    final greeting = _timeOfDayGreeting();
    final roleTitle = apiService.userDesignationTitle.toUpperCase();
    final scopeText = _scopeDescriptor(apiService);
    final int queuedCount = apiService.pendingOfflineSyncCount;
    final bool isOffline = apiService.isOffline;
    final bool isSyncing = apiService.isSyncingOfflineQueue;

    final Color syncPillBg;
    final Color syncPillBorder;
    final Color syncPillFg;
    final IconData syncPillIcon;
    final String syncPillText;

    if (isSyncing) {
      syncPillBg = const Color(0xFF3730A3).withOpacity(0.5);
      syncPillBorder = const Color(0xFF818CF8);
      syncPillFg = const Color(0xFFE0E7FF);
      syncPillIcon = Icons.sync_rounded;
      syncPillText = 'Syncing $queuedCount...';
    } else if (isOffline) {
      syncPillBg = const Color(0xFF991B1B).withOpacity(0.35);
      syncPillBorder = const Color(0xFFFCA5A5);
      syncPillFg = const Color(0xFFFEE2E2);
      syncPillIcon = Icons.cloud_off_rounded;
      syncPillText = queuedCount > 0 ? 'Offline • $queuedCount Queued' : 'Offline Mode';
    } else if (queuedCount > 0) {
      syncPillBg = const Color(0xFF4F46E5).withOpacity(0.45);
      syncPillBorder = const Color(0xFFA5B4FC);
      syncPillFg = Colors.white;
      syncPillIcon = Icons.cloud_upload_rounded;
      syncPillText = '$queuedCount Pending Sync';
    } else {
      syncPillBg = const Color(0xFF065F46).withOpacity(0.35);
      syncPillBorder = const Color(0xFF34D399);
      syncPillFg = const Color(0xFFD1FAE5);
      syncPillIcon = Icons.cloud_done_rounded;
      syncPillText = 'Online • Synced';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0B192C), Color(0xFF153257), Color(0xFF1E3E62)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B192C).withOpacity(0.22),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Subtle geometric ambient accent circles matching dark navy/blue theme
          Positioned(
            right: -24,
            top: -24,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0066FF).withOpacity(0.14),
              ),
            ),
          ),
          Positioned(
            right: 40,
            bottom: -36,
            child: Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF38BDF8).withOpacity(0.10),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  UserInitialsAvatar(apiService: apiService, size: 46),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          greeting.toUpperCase(),
                          style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Welcome, $displayName',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.bold,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0066FF).withOpacity(0.25),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.6)),
                              ),
                              child: Text(
                                roleTitle,
                                style: const TextStyle(
                                  color: Color(0xFFBAE6FD),
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.business_center_rounded, color: Color(0xFFCBD5E1), size: 11),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      scopeText,
                                      style: const TextStyle(
                                        color: Color(0xFFE2E8F0),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFF091322).withOpacity(0.45),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: syncPillBg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: syncPillBorder.withOpacity(0.7)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(syncPillIcon, color: syncPillFg, size: 13),
                          const SizedBox(width: 5),
                          Text(
                            syncPillText,
                            style: TextStyle(
                              color: syncPillFg,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$scopedAccountsCount Active HCP Account${scopedAccountsCount == 1 ? '' : 's'}',
                        style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5, fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (queuedCount > 0 && !isSyncing && !isOffline)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () async {
                          final res = await apiService.syncOfflineQueue(manual: true);
                          if (!mounted) return;
                          await _loadDashboardData(silent: true);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: res.remainingCount == 0 && res.syncedCount > 0
                                  ? const Color(0xFF059669)
                                  : const Color(0xFF4F46E5),
                              content: Text(
                                res.syncedCount > 0 && res.remainingCount == 0
                                    ? 'Synced ${res.syncedCount} offline record(s) with zero leftover data!'
                                    : 'Synced ${res.syncedCount} record(s), ${res.remainingCount} remaining.',
                              ),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0066FF),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'Sync Now',
                            style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPendingApprovalBanner({
    required ApiService apiService,
    required int pendingDocs,
    required int pendingInsts,
    required bool isApprover,
  }) {
    final total = pendingDocs + pendingInsts;
    final parts = <String>[
      if (pendingDocs > 0) '$pendingDocs Doctor Profile${pendingDocs == 1 ? '' : 's'}',
      if (pendingInsts > 0) '$pendingInsts Institution${pendingInsts == 1 ? '' : 's'}',
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withOpacity(0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.notifications_active_rounded, color: Color(0xFFD97706), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isApprover
                      ? '$total Pending Approval${total == 1 ? '' : 's'} Require Action'
                      : '$total Submission${total == 1 ? '' : 's'} Pending Approval',
                  style: const TextStyle(
                    color: Color(0xFF92400E),
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  parts.join(' • '),
                  style: const TextStyle(color: Color(0xFFB45309), fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD97706),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(0, 34),
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              if (pendingDocs > 0) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const SubmissionHistoryScreen(initialStatusFilter: 'Pending Approval'),
                  ),
                ).then((_) => _loadDashboardData(silent: true));
              } else {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const InstitutionApprovalsScreen()),
                ).then((_) => _loadDashboardData(silent: true));
              }
            },
            child: Text(
              isApprover ? 'Review' : 'View',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubmissionStatusOverview(ApiService apiService, DashboardSubmissionStats stats) {
    final int offlineQueuedTotal = stats.pendingSync > apiService.pendingOfflineSyncCount
        ? stats.pendingSync
        : apiService.pendingOfflineSyncCount;
    final bool showPendingSyncCard = offlineQueuedTotal > 0 || apiService.isOffline;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.analytics_rounded, color: Color(0xFF0B192C), size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Submission Status Overview',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SubmissionHistoryScreen()),
                  ).then((_) => _loadDashboardData(silent: true));
                },
                child: const Text(
                  'View All',
                  style: TextStyle(color: Color(0xFF0066FF), fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            apiService.isAdmin || apiService.isSfe
                ? 'Live counts across all HCP Profile Submissions'
                : (apiService.isManager
                    ? 'Scoped to your managed district & program submissions'
                    : 'Scoped to your submitted HCP profiles'),
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final int cols = constraints.maxWidth > 720 ? 3 : 2;
              final double spacing = 10;
              final double cardWidth = (constraints.maxWidth - (spacing * (cols - 1))) / cols;

              final cards = <Widget>[
                _buildStatusMetricTile(
                  width: cardWidth,
                  label: 'TOTAL SUBMISSIONS',
                  value: stats.total,
                  subtitle: 'All statuses combined',
                  color: const Color(0xFF0B192C),
                  icon: Icons.assignment_rounded,
                  onTap: () => _openSubmissionsFiltered('All'),
                ),
                _buildStatusMetricTile(
                  width: cardWidth,
                  label: 'PENDING APPROVAL',
                  value: stats.pendingApproval,
                  subtitle: 'New HCPs awaiting review',
                  color: const Color(0xFFD97706),
                  icon: Icons.hourglass_top_rounded,
                  onTap: () => _openSubmissionsFiltered('Pending Approval'),
                ),
                _buildStatusMetricTile(
                  width: cardWidth,
                  label: 'PROCESSED',
                  value: stats.processed,
                  subtitle: 'Existing HCPs auto-merged',
                  color: const Color(0xFF2563EB),
                  icon: Icons.task_alt_rounded,
                  onTap: () => _openSubmissionsFiltered('Processed'),
                ),
                _buildStatusMetricTile(
                  width: cardWidth,
                  label: 'APPROVED',
                  value: stats.approved,
                  subtitle: 'Manager-approved New HCPs',
                  color: const Color(0xFF059669),
                  icon: Icons.verified_rounded,
                  onTap: () => _openSubmissionsFiltered('Approved'),
                ),
                _buildStatusMetricTile(
                  width: cardWidth,
                  label: 'REJECTED',
                  value: stats.rejected,
                  subtitle: 'Requires revision/resubmit',
                  color: const Color(0xFFDC2626),
                  icon: Icons.cancel_rounded,
                  onTap: () => _openSubmissionsFiltered('Rejected'),
                ),
                if (showPendingSyncCard)
                  _buildStatusMetricTile(
                    width: cardWidth,
                    label: 'PENDING OFFLINE SYNC',
                    value: offlineQueuedTotal,
                    subtitle: 'Auto-syncs once online',
                    color: const Color(0xFF4F46E5),
                    icon: Icons.cloud_upload_rounded,
                    onTap: () => _openSubmissionsFiltered('Pending Sync'),
                  )
                else
                  _buildStatusMetricTile(
                    width: cardWidth,
                    label: 'DRAFT',
                    value: stats.draft,
                    subtitle: 'Saved drafts not yet sent',
                    color: const Color(0xFF64748B),
                    icon: Icons.edit_note_rounded,
                    onTap: () => _openSubmissionsFiltered('Draft'),
                  ),
              ];

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: cards,
              );
            },
          ),
          if (stats.total > 0) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 8,
                child: Row(
                  children: [
                    if (stats.processed > 0)
                      Expanded(flex: stats.processed, child: Container(color: const Color(0xFF2563EB))),
                    if (stats.approved > 0)
                      Expanded(flex: stats.approved, child: Container(color: const Color(0xFF059669))),
                    if (stats.pendingApproval > 0)
                      Expanded(flex: stats.pendingApproval, child: Container(color: const Color(0xFFD97706))),
                    if (stats.pendingSync > 0)
                      Expanded(flex: stats.pendingSync, child: Container(color: const Color(0xFF4F46E5))),
                    if (stats.rejected > 0)
                      Expanded(flex: stats.rejected, child: Container(color: const Color(0xFFDC2626))),
                    if (stats.draft > 0)
                      Expanded(flex: stats.draft, child: Container(color: const Color(0xFF94A3B8))),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _openSubmissionsFiltered(String statusFilter) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SubmissionHistoryScreen(initialStatusFilter: statusFilter),
      ),
    ).then((_) => _loadDashboardData(silent: true));
  }

  Widget _buildStatusMetricTile({
    required double width,
    required String label,
    required int value,
    required String subtitle,
    required Color color,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: width,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.18)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: color,
                      letterSpacing: 0.3,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(icon, color: color, size: 15),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '$value',
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInstitutionSubmissionSummary(ApiService apiService, List<Institution> submittedInsts) {
    final int allCount = submittedInsts.length;
    final int pendingCount = submittedInsts.where((i) => i.isPendingApproval).length;
    final int approvedCount = submittedInsts.where((i) => i.isApproved).length;
    final int rejectedCount = submittedInsts.where((i) => i.isRejected).length;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const InstitutionApprovalsScreen()),
        ).then((_) => _loadDashboardData(silent: true));
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.domain_verification_rounded, color: Color(0xFF0B192C), size: 18),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Step 2 Institution Submissions',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8), size: 20),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _buildCompactChip('All', allCount, const Color(0xFF0B192C)),
                const SizedBox(width: 8),
                _buildCompactChip('Pending', pendingCount, const Color(0xFFD97706)),
                const SizedBox(width: 8),
                _buildCompactChip('Approved', approvedCount, const Color(0xFF059669)),
                const SizedBox(width: 8),
                _buildCompactChip('Rejected', rejectedCount, const Color(0xFFDC2626)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactChip(String label, int count, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: color.withOpacity(0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.16)),
        ),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color),
            ),
            const SizedBox(height: 1),
            Text(
              label,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionHub(ApiService apiService) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'QUICK ACTION HUB',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0B192C),
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 600;
              final buttons = [
                _buildActionButton(
                  icon: Icons.assignment_turned_in_rounded,
                  label: 'HCP Profiling',
                  subtitle: 'New / Update Doctor',
                  color: const Color(0xFF059669),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const HcpWizardScreen()),
                    ).then((_) => _loadDashboardData(silent: true));
                  },
                ),
                if (apiService.isAdmin || apiService.isSfe)
                  _buildActionButton(
                    icon: Icons.groups_rounded,
                    label: 'HCP Masterlist',
                    subtitle: 'Universal Directory',
                    color: const Color(0xFF0066FF),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const DoctorMasterlistScreen()),
                      );
                    },
                  ),
                _buildActionButton(
                  icon: Icons.account_box_rounded,
                  label: 'HCP Account',
                  subtitle: apiService.isMedRep ? 'My HCP Accounts' : 'Program Accounts',
                  color: const Color(0xFF7C3AED),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const DoctorAccountScreen()),
                    );
                  },
                ),
                _buildActionButton(
                  icon: Icons.domain_verification_rounded,
                  label: 'Institution Submissions',
                  subtitle: 'Track & Review',
                  color: const Color(0xFFD97706),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const InstitutionApprovalsScreen()),
                    ).then((_) => _loadDashboardData(silent: true));
                  },
                ),
              ];

              if (isNarrow) {
                return Column(
                  children: [
                    for (int i = 0; i < buttons.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      buttons[i],
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  for (int i = 0; i < buttons.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(child: buttons[i]),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
        decoration: BoxDecoration(
          color: color.withOpacity(0.07),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.2)),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: color.withOpacity(0.14),
              child: Icon(icon, color: color, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppActivitiesCard(List<_DashboardActivityItem> activities) {
    const filterOptions = ['All', 'Doctors', 'Institutions', 'Sync'];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.history_rounded, color: Color(0xFF0B192C), size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'App Activities',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: filterOptions.map((opt) {
                final selected = _activityFilter == opt;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(
                      opt,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: selected ? Colors.white : const Color(0xFF334155),
                      ),
                    ),
                    selected: selected,
                    selectedColor: const Color(0xFF0B192C),
                    backgroundColor: const Color(0xFFF1F5F9),
                    onSelected: (_) => setState(() => _activityFilter = opt),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          if (activities.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.inbox_rounded, color: Color(0xFFCBD5E1), size: 34),
                    SizedBox(height: 6),
                    Text(
                      'No recent app activities recorded yet',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: activities.length,
              separatorBuilder: (_, __) => const Divider(color: Color(0xFFF1F5F9), height: 16),
              itemBuilder: (ctx, idx) {
                final item = activities[idx];
                return InkWell(
                  onTap: item.onTap,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: item.statusColor.withOpacity(0.11),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(item.icon, color: item.statusColor, size: 17),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (item.subtitle.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  item.subtitle,
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  const Icon(Icons.access_time_rounded, size: 11, color: Color(0xFF94A3B8)),
                                  const SizedBox(width: 4),
                                  Text(
                                    item.formattedTime,
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: item.statusColor,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            item.statusLabel,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
