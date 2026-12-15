import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import '../app_config.dart';
import '../models/hcp.dart';
import '../models/hcp_account.dart';
import '../models/lookup_models.dart';
import '../models/submission.dart';
import '../services/api_service.dart';
import '../services/app_logger.dart';
import '../services/hcp_dental_filter.dart';
import '../services/hcp_practice_resolver.dart';
import 'components/app_drawer.dart';
import 'components/paginated_footer_bar.dart';
import 'components/user_initials_avatar.dart';

class _DoctorSearchEntry {
  final String idLower;
  final String fullNameLower;
  final String searchNameLower;
  final String institutionLower;
  final String nameSortKey;
  final List<String> nameTokens;

  const _DoctorSearchEntry({
    required this.idLower,
    required this.fullNameLower,
    required this.searchNameLower,
    required this.institutionLower,
    required this.nameSortKey,
    required this.nameTokens,
  });
}

class DoctorMasterlistScreen extends StatefulWidget {
  const DoctorMasterlistScreen({Key? key}) : super(key: key);

  @override
  State<DoctorMasterlistScreen> createState() => _DoctorMasterlistScreenState();
}

class _DoctorMasterlistScreenState extends State<DoctorMasterlistScreen> {
  List<Hcp> _allDoctors = [];
  List<Hcp> _filteredDoctors = [];
  final Map<Hcp, _DoctorSearchEntry> _doctorSearchIndex =
      Map<Hcp, _DoctorSearchEntry>.identity();
  Map<String, String> _typeLabelById = const {};
  List<Institution> _institutions = [];
  List<Specialization> _specializations = [];
  List<HcpType> _hcpTypes = [];
  List<String> _hcpPracticeOptions =
      List<String>.from(HcpPracticeResolver.defaultFallbackOptions);
  List<HcpAccount> _hcpAccounts = [];
  List<HcpProfileSubmission> _submissions = [];
  String _programFilter = 'All';

  bool _isLoading = true;
  bool _isRefreshing = false;

  // ERPNext Matching Filters (Darkish Blue Theme)
  bool _showFilters = true;
  String _idQuery = '';
  String _nameQuery = '';
  String? _selectedSpecialtyGroupFilter;
  String? _selectedSpecialtyFilter;
  List<Hcp>? _specialtyFilteredDoctors;
  bool _isFilteringBySpecialty = false;
  int _specialtyFilterRequestSeq = 0;
  String? _selectedTypeFilter;
  String? _selectedPracticeFilter;
  bool _onlyIsActive = false;
  String _sortBy = 'Name of Doctor';
  bool _isAscending = true;

  List<Hcp> get _activeDoctors => _specialtyFilteredDoctors ?? _allDoctors;

  // Indexed pagination state (matching web app preview)
  int _currentPage = 1;
  int _pageSize = 20;
  final ScrollController _listScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _listScrollController.dispose();
    super.dispose();
  }

  void _rebuildDoctorIndex() {
    _doctorSearchIndex.clear();
    final wsRegex = RegExp(r'\s+');
    for (final doctor in _activeDoctors) {
      final fullLower = doctor.fullName.toLowerCase().trim();
      _doctorSearchIndex[doctor] = _DoctorSearchEntry(
        idLower: (doctor.name ?? '').toLowerCase(),
        fullNameLower: fullLower,
        searchNameLower:
            '${doctor.firstName} ${doctor.middleName ?? ''} ${doctor.lastName}'
                .toLowerCase(),
        institutionLower: (doctor.institution ?? '').toLowerCase(),
        nameSortKey: '${doctor.firstName} ${doctor.lastName}',
        nameTokens: fullLower.isEmpty
            ? const []
            : fullLower.split(wsRegex).where((t) => t.length > 1).toList(),
      );
    }
    _typeLabelById = {
      for (final t in _hcpTypes) t.name: t.typeName,
    };
  }

  void _scrollToTop() {
    if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    if (forceRefresh) {
      apiService.invalidateResourceCaches(
        doctors: true,
        institutions: true,
        accounts: true,
        submissions: true,
      );
    }

    // Instant stale-while-revalidate hydration from warm memory caches (<50ms navigation)
    if (_allDoctors.isEmpty && apiService.cachedDoctors.isNotEmpty) {
      _allDoctors = apiService.cachedDoctors;
      _institutions = apiService.cachedInstitutions.isNotEmpty
          ? apiService.cachedInstitutions
          : apiService.actualInstitutions;
      if (apiService.cachedSpecializations.isNotEmpty) {
        _specializations = List<Specialization>.from(apiService.cachedSpecializations)
          ..sort((a, b) => a.specialty.toLowerCase().compareTo(b.specialty.toLowerCase()));
      }
      if (apiService.cachedHcpTypes.isNotEmpty) {
        _hcpTypes = apiService.cachedHcpTypes;
      }
      if (apiService.cachedHcpAccounts.isNotEmpty) {
        _hcpAccounts = apiService.cachedHcpAccounts;
      }
      if (apiService.cachedSubmissions.isNotEmpty) {
        _submissions = apiService.cachedSubmissions;
      }
      _rebuildDoctorIndex();
      _applyFilters();
    }

    final bool hasVisibleData = _allDoctors.isNotEmpty;
    if (mounted) {
      setState(() {
        _isLoading = !hasVisibleData;
        _isRefreshing = hasVisibleData;
      });
    }
    try {
      final results = await Future.wait([
        apiService.fetchDoctors().catchError((e) {
          AppLogger.d('DoctorMasterlist', 'Fetch doctors caught error: $e');
          return apiService.cachedDoctors;
        }),
        apiService.fetchInstitutions().catchError((_) => apiService.cachedInstitutions),
        apiService.fetchSpecializations().catchError((_) => apiService.cachedSpecializations),
        apiService.fetchPsgcLocations().catchError((_) => apiService.cachedPsgcLocations),
        apiService.fetchHcpTypes().catchError((_) => apiService.cachedHcpTypes),
        apiService.fetchHcpAccounts().catchError((_) => apiService.cachedHcpAccounts),
        apiService.fetchSubmissions().catchError((_) => apiService.cachedSubmissions),
        apiService.fetchHcpPracticeOptions(doctype: 'HCP').catchError((_) => apiService.cachedHcpPracticeOptions),
      ]);
      final doctors = results[0] as List<Hcp>;
      final institutions = results[1] as List<Institution>;
      final specializations = results[2] as List<Specialization>;
      final types = results[4] as List<HcpType>;
      final accounts = results[5] as List<HcpAccount>;
      final subs = results[6] as List<HcpProfileSubmission>;
      final practiceOpts = results[7] as List<String>;

      if (mounted) {
        final Map<String, Specialization> uniqueSpecs = {};
        for (final s in specializations) {
          final key = s.name.trim().toLowerCase();
          if (key.isNotEmpty) {
            uniqueSpecs.putIfAbsent(key, () => s);
          }
        }
        final sortedSpecs = uniqueSpecs.values.toList()
          ..sort((a, b) => a.specialty.toLowerCase().compareTo(b.specialty.toLowerCase()));

        setState(() {
          _allDoctors = doctors;
          _specialtyFilteredDoctors = null;
          _isFilteringBySpecialty = false;
          _institutions = institutions.isNotEmpty ? institutions : apiService.actualInstitutions;
          // Preserve parent group specializations (is_group = 1) such as Dental Medicine
          // main specialties so resolution, registration, and specialty filters never drop them.
          _specializations = sortedSpecs;
          _hcpTypes = types;
          _hcpPracticeOptions = practiceOpts.isNotEmpty
              ? practiceOpts
              : apiService.cachedHcpPracticeOptions;
          _hcpAccounts = accounts;
          _submissions = subs;
          _rebuildDoctorIndex();
          _applyFilters();
          _isLoading = false;
          _isRefreshing = false;
        });

        if (_selectedSpecialtyFilter != null || _selectedSpecialtyGroupFilter != null) {
          _applySpecialtyFilterFromServer();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ApiService.formatUserFriendlyError(e, actionLabel: 'load doctor list'))),
        );
      }
    }
  }

  List<Specialization> _visibleSpecializationsForFilter() {
    if (AppConfig.isDentalApp) {
      return _specializations.where((s) {
        final grp = s.specialtyGroup.trim().toLowerCase();
        final id = s.name.trim().toUpperCase();
        return grp == HcpDentalFilter.dentalMedicineGroup.toLowerCase() ||
            id == HcpDentalFilter.noSpecialtyId;
      }).toList();
    }
    final activeGroup = _selectedSpecialtyGroupFilter?.trim().toLowerCase();
    if (activeGroup != null && activeGroup.isNotEmpty) {
      return _specializations
          .where((s) => s.specialtyGroup.trim().toLowerCase() == activeGroup)
          .toList();
    }
    return _specializations;
  }

  Future<void> _applySpecialtyFilterFromServer() async {
    final reqSeq = ++_specialtyFilterRequestSeq;
    final specId = _selectedSpecialtyFilter?.trim();
    final specGroup = _selectedSpecialtyGroupFilter?.trim();

    if ((specId == null || specId.isEmpty) &&
        (specGroup == null || specGroup.isEmpty)) {
      if (!mounted) return;
      setState(() {
        _specialtyFilteredDoctors = null;
        _isFilteringBySpecialty = false;
        _rebuildDoctorIndex();
      });
      _applyFilters();
      return;
    }

    final apiService = Provider.of<ApiService>(context, listen: false);
    setState(() {
      _isFilteringBySpecialty = true;
    });

    try {
      List<String> targetSpecIds;
      bool includeUnprofiledDental = false;

      if (specId != null && specId.isNotEmpty) {
        targetSpecIds = [specId];
      } else {
        targetSpecIds = HcpDentalFilter.extractSpecIdsForGroup(
          _specializations,
          specGroup!,
        );
        if (targetSpecIds.isEmpty && !apiService.isOffline) {
          targetSpecIds = await apiService.fetchSpecializationIdsForGroup(
            specialtyGroup: specGroup,
          );
        }
        includeUnprofiledDental =
            specGroup.toLowerCase() == HcpDentalFilter.dentalMedicineGroup.toLowerCase();
      }

      final matched = await apiService.fetchDoctorsBySpecialtyIds(
        targetSpecIds,
        includeUnprofiledDental: includeUnprofiledDental,
      );

      if (!mounted || reqSeq != _specialtyFilterRequestSeq) return;
      setState(() {
        _specialtyFilteredDoctors = matched;
        _isFilteringBySpecialty = false;
        _rebuildDoctorIndex();
      });
      _applyFilters();
    } catch (e) {
      AppLogger.w('DoctorMasterlist', 'Specialty filter query failed: $e');
      if (!mounted || reqSeq != _specialtyFilterRequestSeq) return;
      setState(() {
        _isFilteringBySpecialty = false;
      });
    }
  }

  void _applyFilters() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final userProg = (apiService.isAdmin || apiService.isSfe) ? _programFilter : apiService.selectedProgram;

    final Set<String> progDocIds = {};
    final Set<String> progDocNames = {};
    final bool filterByProg = HcpDentalFilter.shouldApplyProgramFilter(
      isDentalApp: AppConfig.isDentalApp,
      isAdminOrSfe: apiService.isAdmin || apiService.isSfe,
      selectedAdminProgram: _programFilter,
      userProgram: userProg,
    );

    if (filterByProg) {
      for (final acc in _hcpAccounts) {
        if (LocationResolver.isSameProgram(acc.accountOrProgram, userProg)) {
          if (acc.hcp != null && acc.hcp!.isNotEmpty) {
            progDocIds.add(acc.hcp!.toLowerCase().trim());
          }
          if (acc.name != null && acc.name!.isNotEmpty) {
            progDocIds.add(acc.name!.toLowerCase().trim());
          }
          if (acc.hcpName != null && acc.hcpName!.isNotEmpty) {
            progDocNames.add(acc.hcpName!.toLowerCase().trim());
          }
        }
      }

      for (final sub in _submissions) {
        if (LocationResolver.isSameProgram(sub.accountOrProgram, userProg)) {
          final state = (sub.workflowState ?? sub.status ?? '').toLowerCase();
          final isCommitted = state == 'approved' || state == 'processed' || sub.docstatus == 1 || sub.applicationStatus == 'Applied';
          if (isCommitted) {
            if (sub.hcpName.isNotEmpty) {
              progDocIds.add(sub.hcpName.toLowerCase().trim());
              progDocNames.add(sub.hcpName.toLowerCase().trim());
            }
            final sFull = '${sub.firstName ?? ''} ${sub.lastName ?? ''}'.trim().toLowerCase();
            if (sFull.isNotEmpty) {
              progDocNames.add(sFull);
            }
          }
        }
      }
    }

    final wsRegex = RegExp(r'\s+');
    final List<Set<String>> progNameTokenSets = filterByProg
        ? progDocNames.map((n) => n.split(wsRegex).where((t) => t.length > 1).toSet()).toList()
        : const [];
    final idQueryNorm = _idQuery.toLowerCase().trim();
    final nameQueryNorm = _nameQuery.toLowerCase().trim();

    setState(() {
      _currentPage = 1;
      _filteredDoctors = _activeDoctors.where((doctor) {
        final matchesType = _selectedTypeFilter == null || _selectedTypeFilter == 'All' || doctor.hcpType == _selectedTypeFilter;
        if (!matchesType) return false;
        final matchesPractice = _selectedPracticeFilter == null || _selectedPracticeFilter == 'All' || doctor.hcpPractice == _selectedPracticeFilter;
        if (!matchesPractice) return false;
        final matchesIsActive = !_onlyIsActive || doctor.isActive;
        if (!matchesIsActive) return false;

        final indexed = _doctorSearchIndex[doctor];
        final idStr = indexed?.idLower ?? (doctor.name ?? '').toLowerCase();
        if (idQueryNorm.isNotEmpty && !idStr.contains(idQueryNorm)) return false;

        final nameStr = indexed?.searchNameLower ??
            '${doctor.firstName} ${doctor.middleName ?? ''} ${doctor.lastName}'.toLowerCase();
        final instLower = indexed?.institutionLower ?? (doctor.institution ?? '').toLowerCase();
        if (nameQueryNorm.isNotEmpty &&
            !nameStr.contains(nameQueryNorm) &&
            !instLower.contains(nameQueryNorm)) {
          return false;
        }

        // 1. Program scoping
        if (filterByProg) {
          final dId = idStr.trim();
          final dFull = indexed?.fullNameLower ?? doctor.fullName.toLowerCase().trim();
          bool belongs = (dId.isNotEmpty && progDocIds.contains(dId)) ||
              (dFull.isNotEmpty && progDocNames.contains(dFull));
          if (!belongs && dFull.isNotEmpty) {
            final docTokens = indexed?.nameTokens ??
                dFull.split(wsRegex).where((t) => t.length > 1).toList();
            for (final pTokens in progNameTokenSets) {
              int matches = 0;
              for (final t in docTokens) {
                if (pTokens.contains(t)) matches++;
              }
              if (matches >= 2 || (docTokens.length == 1 && pTokens.contains(docTokens.first))) {
                belongs = true;
                break;
              }
            }
          }
          if (!belongs) return false;
        }

        return true;
      }).toList();

      _filteredDoctors.sort((a, b) {
        int cmp = 0;
        switch (_sortBy) {
          case 'ID':
            cmp = (a.name ?? '').compareTo(b.name ?? '');
            break;
          case 'Type':
            cmp = a.hcpType.compareTo(b.hcpType);
            break;
          case 'Practice':
            cmp = a.hcpPractice.compareTo(b.hcpPractice);
            break;
          case 'Name of Doctor':
          default:
            final aName = _doctorSearchIndex[a]?.nameSortKey ?? '${a.firstName} ${a.lastName}';
            final bName = _doctorSearchIndex[b]?.nameSortKey ?? '${b.firstName} ${b.lastName}';
            cmp = aName.compareTo(bName);
            break;
        }
        return _isAscending ? cmp : -cmp;
      });
    });
  }

  // --- DOCTOR'S INFORMATION SHEET (Complete Read-Only View) ---
  Future<void> _openDoctorProfile(Hcp doctor) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    Hcp fullDoctor = doctor;
    HcpAccount? progAccount;
    if (doctor.name != null) {
      try {
        fullDoctor = await apiService.fetchDoctorDetail(doctor.name!);
      } catch (e) {
        AppLogger.d('DoctorMasterlist', 'Error fetching doctor detail for masterlist view: $e');
      }
      try {
        progAccount = await apiService.getAccountForDoctorAndProgram(doctor.name!);
      } catch (e) {
        AppLogger.d('DoctorMasterlist', 'Error fetching account for masterlist view: $e');
      }
    }

    // Actively sync live Institution approval states when opening Doctor Detail
    apiService.fetchInstitutions().catchError((_) => <Institution>[]);

    if (!mounted) return;
    final doctorFullName = '${fullDoctor.firstName} ${fullDoctor.middleName != null && fullDoctor.middleName != '-' && fullDoctor.middleName!.isNotEmpty ? fullDoctor.middleName! + ' ' : ''}${fullDoctor.lastName}'.trim();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.90,
        decoration: const BoxDecoration(
          color: Color(0xFF0B192C),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle Bar
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: const Color(0xFF334155), borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title Header (Read-only Document View)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            "DOCTOR'S INFORMATION SHEET",
                            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white70),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Doctor Name Box & Active Status Badge
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Name of Doctor', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                              const SizedBox(height: 6),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E293B),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0xFF334155)),
                                ),
                                child: Text(
                                  doctorFullName.isNotEmpty ? doctorFullName : (fullDoctor.name ?? 'Edward Soriano'),
                                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: fullDoctor.isActive ? const Color(0xFF0066FF).withOpacity(0.2) : const Color(0xFF64748B).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: fullDoctor.isActive ? const Color(0xFF0066FF) : const Color(0xFF64748B)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                fullDoctor.isActive ? Icons.check_circle : Icons.cancel,
                                color: fullDoctor.isActive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                size: 16,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                fullDoctor.isActive ? 'Is Active' : 'Inactive',
                                style: TextStyle(
                                  color: fullDoctor.isActive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Doctor Portrait Image Preview Container (rendered only when an actual photo exists)
                    Builder(
                      builder: (context) {
                        final rawPhoto = (fullDoctor.hcpPhoto ?? '').trim();
                        final bool hasRealPhoto = rawPhoto.isNotEmpty &&
                            !rawPhoto.toLowerCase().contains('pngimg.com');
                        if (!hasRealPhoto) return const SizedBox.shrink();
                        final String resolvedPhotoUrl =
                            rawPhoto.startsWith('http')
                                ? rawPhoto
                                : '${apiService.baseUrl}$rawPhoto';
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 160,
                              height: 180,
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: const Color(0xFF334155),
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  resolvedPhotoUrl,
                                  headers: apiService.authHeaders,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Center(
                                    child: Icon(
                                      Icons.person,
                                      size: 70,
                                      color: Colors.white38,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                          ],
                        );
                      },
                    ),
                    const Divider(color: Color(0xFF334155)),
                    const SizedBox(height: 12),

                    // PERSONAL Section
                    const Text('PERSONAL', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(width: 170, child: _buildReadonlyField('First Name *', fullDoctor.firstName, isMandatory: true)),
                        SizedBox(width: 170, child: _buildReadonlyField('Middle Name *', fullDoctor.middleName ?? '', isMandatory: true)),
                        SizedBox(width: 170, child: _buildReadonlyField('Last Name *', fullDoctor.lastName, isMandatory: true)),
                        SizedBox(width: 170, child: _buildReadonlyField('Birth Date', fullDoctor.birthDate ?? '')),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const Divider(color: Color(0xFF334155)),
                    const SizedBox(height: 12),

                    // SPECIALIZATION / TYPE & PRACTICE (Responsive Layout)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final specWidget = Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                color: const Color(0xFF0F172A),
                                child: Row(
                                  children: const [
                                    Expanded(child: Text('Specialty', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                    Expanded(child: Text('Sub Specialty', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                  ],
                                ),
                              ),
                              if (fullDoctor.specialties.isNotEmpty)
                                ...fullDoctor.specialties.map((s) {
                                  final rawSpec = s.hcpSpecialty;
                                  final specName = LocationResolver.resolveSpecialtyName(rawSpec, _specializations);
                                  final rawSub = s.subSpecialty ?? '';
                                  final subName = LocationResolver.resolveSpecialtyName(rawSub, _specializations);
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    child: Row(
                                      children: [
                                        Expanded(child: Text(specName.isNotEmpty ? specName : rawSpec, style: const TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis)),
                                        Expanded(child: Text(subName.isNotEmpty ? subName : 'General Practice', style: const TextStyle(color: Colors.white70, fontSize: 12), overflow: TextOverflow.ellipsis)),
                                      ],
                                    ),
                                  );
                                })
                              else
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  child: Row(
                                    children: const [
                                      Expanded(child: Text('Family Medicine', style: TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis)),
                                      Expanded(child: Text('General Practice', style: TextStyle(color: Colors.white70, fontSize: 12), overflow: TextOverflow.ellipsis)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        );

                        final typePracticeWidget = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildReadonlyField('Type *', LocationResolver.resolveHcpTypeName(fullDoctor.hcpType, _hcpTypes), isMandatory: true),
                            const SizedBox(height: 12),
                            _buildReadonlyField('Practice *', fullDoctor.hcpPractice.isNotEmpty ? fullDoctor.hcpPractice : 'Prescribing', isMandatory: true),
                          ],
                        );

                        if (constraints.maxWidth < 600) {
                          return Column(
                            children: [
                              specWidget,
                              const SizedBox(height: 16),
                              typePracticeWidget,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 2, child: specWidget),
                            const SizedBox(width: 16),
                            Expanded(child: typePracticeWidget),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    const Divider(color: Color(0xFF334155)),
                    const SizedBox(height: 12),

                    // WORKPLACES / CONTACT INFO Section (Responsive Layout)
                    const Text('WORKPLACES / CONTACT INFO', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                    const SizedBox(height: 12),
                    Consumer<ApiService>(
                      builder: (context, liveApi, _) => LayoutBuilder(
                      builder: (context, constraints) {
                        final isMedRep = liveApi.isMedRep;
                        final liveInsts = liveApi.cachedInstitutions.isNotEmpty
                            ? liveApi.cachedInstitutions
                            : _institutions;

                        final List<HcpWorkplace> prefWorkplaces;
                        final acc = progAccount;
                        if (acc != null) {
                          prefWorkplaces = fullDoctor.workplaces.where((w) {
                            final wId = LocationResolver.resolveInstitutionId(w.workplace, liveInsts);
                            return (acc.workplaceId == w.workplace || acc.workplaceId == wId ||
                                acc.workplaces.any((aw) => (aw.preferred || aw.isPrimary) &&
                                    (aw.hcpWorkplace == w.workplace || aw.hcpWorkplace == wId || aw.workplace == w.workplace)));
                          }).toList();
                        } else {
                          prefWorkplaces = [];
                        }
                        final displayWorkplaces = (isMedRep && prefWorkplaces.isNotEmpty) ? prefWorkplaces : fullDoctor.workplaces;

                        final List<HcpContact> prefContacts;
                        if (acc != null) {
                          prefContacts = fullDoctor.contacts.where((c) {
                            return acc.contacts.any((ac) => (ac.preferred || ac.isPrimary) &&
                                ((ac.contactNumber != null && ac.contactNumber == c.contactNumber) ||
                                 (ac.emailAddress != null && ac.emailAddress == c.emailAddress)));
                          }).toList();
                        } else {
                          prefContacts = [];
                        }
                        final displayContacts = (isMedRep && prefContacts.isNotEmpty) ? prefContacts : fullDoctor.contacts;

                        final primaryWpKey = displayWorkplaces.isNotEmpty
                            ? displayWorkplaces.first.workplace
                            : (fullDoctor.institution ?? '');
                        final primaryApprovalDisplay = primaryWpKey.trim().isNotEmpty
                            ? LocationResolver.resolveInstitutionApprovalDisplay(
                                primaryWpKey,
                                liveInsts,
                                fallbackNote: fullDoctor.workplaceApprovalNote,
                                fallbackRejectionReason: fullDoctor.getRejectedInstitutionReason(liveInsts),
                              )
                            : null;
                        final hasRejectedWp = displayWorkplaces.any(
                              (w) => LocationResolver.resolveInstitutionApprovalDisplay(w.workplace, liveInsts).isRejected,
                            ) ||
                            (primaryApprovalDisplay?.isRejected ?? false);

                        final workplacesWidget = Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: hasRejectedWp ? const Color(0xFFEF4444).withOpacity(0.6) : const Color(0xFF334155),
                            ),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                color: const Color(0xFF0F172A),
                                child: Row(
                                  children: [
                                    const Expanded(flex: 2, child: Text('Workplace', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                    const Expanded(child: Text('City / Address', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                    if (isMedRep)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0066FF).withOpacity(0.2),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: const Text('Preferred', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 9, fontWeight: FontWeight.bold)),
                                      ),
                                  ],
                                ),
                              ),
                              if (displayWorkplaces.isNotEmpty)
                                ...displayWorkplaces.map((w) {
                                  final isPref = prefWorkplaces.contains(w);
                                  final wpDisplay = LocationResolver.resolveInstitutionApprovalDisplay(w.workplace, liveInsts);
                                  final isItemRejected = wpDisplay.isRejected;
                                  final isItemApproved = wpDisplay.isApproved;
                                  final wpStatusColor = isItemRejected
                                      ? const Color(0xFFEF4444)
                                      : (isItemApproved ? const Color(0xFF10B981) : const Color(0xFFF97316));
                                  final wpStatusTextColor = isItemRejected
                                      ? const Color(0xFFF87171)
                                      : (isItemApproved ? const Color(0xFF34D399) : const Color(0xFFFB923C));
                                  final wpName = LocationResolver.resolveInstitutionName(w.workplace, liveInsts);
                                  final locParts = LocationResolver.formatLocation(
                                    streetAddress: (w.address != null && w.address!.isNotEmpty && w.address != w.workplace && w.address != w.cityMunicipality && w.address != w.provinceName) ? w.address : null,
                                    cityMunicipality: w.cityMunicipality,
                                    provinceName: w.provinceName,
                                  );
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            if (isPref) ...[
                                              const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 14),
                                              const SizedBox(width: 4),
                                            ],
                                            Expanded(
                                              flex: 2,
                                              child: Text(
                                                wpName.isNotEmpty ? wpName : w.workplace,
                                                style: TextStyle(
                                                  color: isItemRejected
                                                      ? const Color(0xFFEF4444)
                                                      : (isPref ? const Color(0xFFFCD34D) : Colors.white),
                                                  fontWeight: (isItemRejected || isPref) ? FontWeight.bold : FontWeight.normal,
                                                  fontSize: 11,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (isItemRejected) ...[
                                              const SizedBox(width: 4),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFEF4444).withOpacity(0.2),
                                                  borderRadius: BorderRadius.circular(4),
                                                  border: Border.all(color: const Color(0xFFEF4444), width: 0.8),
                                                ),
                                                child: const Text('REJECTED', style: TextStyle(color: Color(0xFFF87171), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                              ),
                                              const SizedBox(width: 4),
                                            ],
                                            Expanded(child: Text(locParts.isNotEmpty ? locParts : (w.address ?? ''), style: TextStyle(color: isItemRejected ? const Color(0xFFF87171) : Colors.white70, fontSize: 11), overflow: TextOverflow.ellipsis)),
                                            if (isPref && !isMedRep) ...[
                                              const SizedBox(width: 4),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFF59E0B).withOpacity(0.2),
                                                  borderRadius: BorderRadius.circular(4),
                                                  border: Border.all(color: const Color(0xFFF59E0B), width: 0.5),
                                                ),
                                                child: const Text('Preferred', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (!isItemApproved && wpDisplay.message.trim().isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: wpStatusColor.withOpacity(0.12),
                                              borderRadius: BorderRadius.circular(5),
                                              border: Border.all(color: wpStatusColor.withOpacity(0.5), width: 0.7),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  isItemRejected
                                                      ? Icons.cancel_rounded
                                                      : Icons.hourglass_top_rounded,
                                                  size: 12,
                                                  color: wpStatusTextColor,
                                                ),
                                                const SizedBox(width: 5),
                                                Flexible(
                                                  child: Text(
                                                    wpDisplay.message,
                                                    style: TextStyle(
                                                      color: wpStatusTextColor,
                                                      fontSize: 10.5,
                                                      fontWeight: FontWeight.w600,
                                                      fontStyle: FontStyle.italic,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                })
                              else
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  child: Row(
                                    children: [
                                      Expanded(flex: 2, child: Text('No workplace assigned', style: TextStyle(color: Colors.white70, fontSize: 11), overflow: TextOverflow.ellipsis)),
                                      Expanded(child: Text('-', style: TextStyle(color: Colors.white70, fontSize: 11), overflow: TextOverflow.ellipsis)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        );

                        final contactWidget = Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                color: const Color(0xFF0F172A),
                                child: Row(
                                  children: [
                                    const Expanded(child: Text('Contact Number', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                    const Expanded(child: Text('Type', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                    if (isMedRep)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0066FF).withOpacity(0.2),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: const Text('Preferred', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 9, fontWeight: FontWeight.bold)),
                                      ),
                                  ],
                                ),
                              ),
                              if (displayContacts.isNotEmpty)
                                ...displayContacts.map((c) {
                                  final isPref = prefContacts.contains(c);
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    child: Row(
                                      children: [
                                        if (isPref) ...[
                                          const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 14),
                                          const SizedBox(width: 4),
                                        ],
                                        Expanded(
                                          child: Text(
                                            c.contactValue,
                                            style: TextStyle(
                                              color: isPref ? const Color(0xFFFCD34D) : Colors.white,
                                              fontWeight: isPref ? FontWeight.bold : FontWeight.normal,
                                              fontSize: 11,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        Expanded(child: Text(c.contactType, style: const TextStyle(color: Colors.white70, fontSize: 11), overflow: TextOverflow.ellipsis)),
                                        if (isPref && !isMedRep) ...[
                                          const SizedBox(width: 4),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF59E0B).withOpacity(0.2),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: const Color(0xFFF59E0B), width: 0.5),
                                            ),
                                            child: const Text('Preferred', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                })
                              else
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  child: Row(
                                    children: [
                                      Expanded(child: Text('-', style: TextStyle(color: Colors.white70, fontSize: 11), overflow: TextOverflow.ellipsis)),
                                      Expanded(child: Text('-', style: TextStyle(color: Colors.white70, fontSize: 11), overflow: TextOverflow.ellipsis)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        );

                        if (constraints.maxWidth < 600) {
                          return Column(
                            children: [
                              workplacesWidget,
                              const SizedBox(height: 16),
                              contactWidget,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: workplacesWidget),
                            const SizedBox(width: 16),
                            Expanded(child: contactWidget),
                          ],
                        );
                      },
                    ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1E293B),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          side: const BorderSide(color: Color(0xFF334155)),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Close Profile', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadonlyField(String label, String value, {bool isMandatory = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
            if (isMandatory)
              const Text(' *', style: TextStyle(color: Color(0xFFFF453A), fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: Text(
            value.isNotEmpty ? value : '-',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ],
    );
  }

  void _showAddDoctorDialog() {
    final formKey = GlobalKey<FormState>();
    String firstName = '';
    String middleName = '';
    String lastName = '';
    String? selectedType = _hcpTypes.isNotEmpty ? _hcpTypes.first.name : null;
    String selectedPractice = 'Both';
    String? selectedSpecialty = _specializations.isNotEmpty ? _specializations.first.name : null;
    String? selectedWorkplace = _institutions.isNotEmpty ? _institutions.first.name : null;
    Uint8List? docPhotoBytes;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Register New Doctor (HCP)', style: TextStyle(color: Color(0xFF1C1C1E), fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Photo Box
                  Center(
                    child: InkWell(
                      onTap: () async {
                        showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.white,
                          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
                          builder: (bCtx) => SafeArea(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.all(16.0),
                                  child: Text('Doctor Profile Photo', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
                                ),
                                if (!kIsWeb &&
                                    defaultTargetPlatform != TargetPlatform.windows &&
                                    defaultTargetPlatform != TargetPlatform.macOS &&
                                    defaultTargetPlatform != TargetPlatform.linux)
                                  ListTile(
                                    leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF0056B3)),
                                    title: const Text('Take Photo with Camera'),
                                    onTap: () async {
                                      Navigator.pop(bCtx);
                                      final picker = ImagePicker();
                                      try {
                                        final img = await picker.pickImage(source: ImageSource.camera, maxWidth: 800, maxHeight: 800, imageQuality: 85);
                                        if (img != null) {
                                          final bytes = await img.readAsBytes();
                                          setDialogState(() => docPhotoBytes = bytes);
                                        }
                                      } catch (_) {
                                        final img = await picker.pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 85);
                                        if (img != null) {
                                          final bytes = await img.readAsBytes();
                                          setDialogState(() => docPhotoBytes = bytes);
                                        }
                                      }
                                    },
                                  ),
                                ListTile(
                                  leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0056B3)),
                                  title: Text(
                                    (!kIsWeb &&
                                            (defaultTargetPlatform == TargetPlatform.windows ||
                                                defaultTargetPlatform == TargetPlatform.macOS ||
                                                defaultTargetPlatform == TargetPlatform.linux))
                                        ? 'Choose Photo from Computer'
                                        : 'Upload from Gallery',
                                  ),
                                  onTap: () async {
                                    Navigator.pop(bCtx);
                                    final picker = ImagePicker();
                                    final img = await picker.pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 85);
                                    if (img != null) {
                                      final bytes = await img.readAsBytes();
                                      setDialogState(() => docPhotoBytes = bytes);
                                    }
                                  },
                                ),
                                if (docPhotoBytes != null)
                                  ListTile(
                                    leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFDC2626)),
                                    title: const Text('Remove Photo', style: TextStyle(color: Color(0xFFDC2626))),
                                    onTap: () {
                                      Navigator.pop(bCtx);
                                      setDialogState(() => docPhotoBytes = null);
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: docPhotoBytes != null ? const Color(0xFF0056B3) : const Color(0xFFCBD5E1), width: docPhotoBytes != null ? 2 : 1),
                        ),
                        child: docPhotoBytes != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.memory(docPhotoBytes!, width: 76, height: 76, fit: BoxFit.cover),
                              )
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: const [
                                  Icon(Icons.add_a_photo_rounded, color: Color(0xFF0056B3), size: 22),
                                  SizedBox(height: 4),
                                  Text('Add Photo', style: TextStyle(color: Color(0xFF0056B3), fontSize: 10, fontWeight: FontWeight.bold)),
                                ],
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    style: const TextStyle(color: Color(0xFF1C1C1E)),
                    decoration: const InputDecoration(
                      labelText: 'First Name *',
                      labelStyle: TextStyle(color: Color(0xFF636366)),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFD1D1D6))),
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF0056B3), width: 2)),
                    ),
                    validator: (val) => val == null || val.isEmpty ? 'Required' : null,
                    onSaved: (val) => firstName = val!,
                  ),
                  TextFormField(
                    style: const TextStyle(color: Color(0xFF1C1C1E)),
                    decoration: const InputDecoration(
                      labelText: 'Middle Name *',
                      labelStyle: TextStyle(color: Color(0xFF636366)),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFD1D1D6))),
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF0056B3), width: 2)),
                    ),
                    onSaved: (val) => middleName = val ?? '',
                  ),
                  TextFormField(
                    style: const TextStyle(color: Color(0xFF1C1C1E)),
                    decoration: const InputDecoration(
                      labelText: 'Last Name *',
                      labelStyle: TextStyle(color: Color(0xFF636366)),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFD1D1D6))),
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF0056B3), width: 2)),
                    ),
                    validator: (val) => val == null || val.isEmpty ? 'Required' : null,
                    onSaved: (val) => lastName = val!,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedType,
                    decoration: const InputDecoration(labelText: 'Type *'),
                    items: _hcpTypes.map((t) => DropdownMenuItem(value: t.name, child: Text(t.typeName))).toList(),
                    onChanged: (val) => selectedType = val,
                  ),
                  const SizedBox(height: 12),
                  Builder(
                    builder: (_) {
                      final dialogPracticeItems = HcpPracticeResolver.ensureOptionPresent(
                        _hcpPracticeOptions,
                        selectedPractice,
                      );
                      final safeSelected = HcpPracticeResolver.matchDropdownValue(
                            dialogPracticeItems,
                            selectedPractice,
                          ) ??
                          dialogPracticeItems.first;
                      return DropdownButtonFormField<String>(
                        value: safeSelected,
                        decoration: const InputDecoration(labelText: 'Practice *'),
                        items: dialogPracticeItems
                            .map((p) => DropdownMenuItem<String>(value: p, child: Text(p)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) selectedPractice = val;
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedSpecialty,
                    decoration: const InputDecoration(labelText: 'Specialty'),
                    items: _specializations.map((s) => DropdownMenuItem(value: s.name, child: Text(s.specialty))).toList(),
                    onChanged: (val) => selectedSpecialty = val,
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () {
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.white,
                        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
                        builder: (bCtx) => SearchableInstitutionPicker(
                          institutions: _institutions.where((i) => i.isApprovedForProfiling).toList(),
                          onSelected: (inst) {
                            setDialogState(() => selectedWorkplace = inst.name);
                          },
                        ),
                      );
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Workplace / Hospital',
                        suffixIcon: const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      child: Text(
                        selectedWorkplace != null
                            ? LocationResolver.resolveInstitutionDisplayName(
                                _institutions.firstWhere(
                                  (i) => i.name.toLowerCase() == selectedWorkplace!.toLowerCase() || i.institutionName.toLowerCase() == selectedWorkplace!.toLowerCase(),
                                  orElse: () => Institution(
                                    name: selectedWorkplace!,
                                    institutionName: LocationResolver.resolveInstitutionName(selectedWorkplace, _institutions),
                                  ),
                                ),
                                _institutions,
                              )
                            : 'Tap to search workplace...',
                        style: TextStyle(
                          color: selectedWorkplace != null ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: Color(0xFF636366))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0056B3)),
              onPressed: () async {
                if (formKey.currentState!.validate()) {
                  final apiService = Provider.of<ApiService>(context, listen: false);
                  final reqWork = selectedWorkplace ?? (_institutions.isNotEmpty ? _institutions.first.name : '');
                  final workObj = _institutions.firstWhere(
                    (i) => i.name.toLowerCase() == reqWork.toLowerCase() || i.institutionName.toLowerCase() == reqWork.toLowerCase(),
                    orElse: () => Institution(name: reqWork, institutionName: reqWork),
                  );
                  if (workObj.isRejected) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Selected workplace was rejected by SFE. Please choose an active or pending institution.'),
                        backgroundColor: Color(0xFFDC2626),
                      ),
                    );
                    return;
                  }
                  formKey.currentState!.save();
                  Navigator.pop(ctx);

                  try {
                    setState(() => _isLoading = true);
                    final reqMiddleName = middleName.trim().isNotEmpty ? middleName.trim() : '-';
                    final reqSpec = selectedSpecialty ?? (_specializations.isNotEmpty ? _specializations.first.name : '');
                    final reqWork = selectedWorkplace ?? (_institutions.isNotEmpty ? _institutions.first.name : '');
                    final computedFullName = [
                      firstName.trim(),
                      if (reqMiddleName.isNotEmpty && reqMiddleName != '-') reqMiddleName,
                      lastName.trim(),
                    ].join(' ');

                    String? uploadedPhotoUrl;
                    if (docPhotoBytes != null) {
                      try {
                        uploadedPhotoUrl = await apiService.uploadFile(
                          bytes: docPhotoBytes!,
                          filename: 'hcp_${DateTime.now().millisecondsSinceEpoch}.jpg',
                          doctype: 'HCP',
                        );
                      } catch (e) {
                        AppLogger.d('DoctorMasterlist', 'Photo upload error: $e');
                      }
                    }

                    final resolvedTerritory = await apiService.resolveUserTerritory(program: apiService.selectedProgram);

                    if (apiService.isMedRep) {
                      final submission = HcpProfileSubmission(
                        hcpName: '',
                        hcpFullName: computedFullName,
                        firstName: firstName.trim(),
                        middleName: reqMiddleName,
                        lastName: lastName.trim(),
                        hcpPhoto: uploadedPhotoUrl,
                        hcpType: selectedType!,
                        hcpPractice: selectedPractice,
                        specialties: reqSpec.isNotEmpty ? [SubmissionSpecialty(hcpSpecialty: reqSpec, preferred: true)] : [],
                        workplaces: reqWork.isNotEmpty ? [SubmissionWorkplace(hcpWorkplace: reqWork, preferred: true)] : [],
                        accountOrProgram: LocationResolver.resolveProgramBranch(apiService.selectedProgram),
                        territory: resolvedTerritory.territoryCode,
                        salesPerson: resolvedTerritory.territoryManager,
                        userId: apiService.loggedInEmail,
                        medrepEmail: apiService.loggedInEmail,
                        submissionDate: DateTime.now().toIso8601String().split('.').first,
                        workflowState: 'Pending Approval',
                        applicationStatus: 'Not Applied',
                        docstatus: 0,
                      );
                      await apiService.createSubmission(submission);

                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Doctor registration submitted to HCP Profile Submission (Pending Managerial Approval)!'),
                            backgroundColor: Color(0xFF0066FF),
                          ),
                        );
                      }
                    } else {
                      final newDoctor = Hcp(
                        firstName: firstName.trim(),
                        middleName: reqMiddleName,
                        lastName: lastName.trim(),
                        hcpFullName: computedFullName,
                        hcpPhoto: uploadedPhotoUrl,
                        hcpType: selectedType!,
                        hcpPractice: selectedPractice,
                        specialties: reqSpec.isNotEmpty ? [HcpSpecialty(hcpSpecialty: reqSpec)] : [],
                        workplaces: reqWork.isNotEmpty ? [HcpWorkplace(workplace: reqWork)] : [],
                      );
                      final savedDoctor = await apiService.createDoctor(newDoctor);

                      await apiService.syncHcpAccount(
                        hcpId: savedDoctor.name ?? 'NEW-HCP',
                        hcpFullName: computedFullName,
                        program: apiService.selectedProgram,
                        territory: resolvedTerritory.territoryCode,
                        salesPerson: resolvedTerritory.territoryManager,
                        userId: apiService.loggedInEmail,
                      );

                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Doctor registered and linked to active program successfully!')),
                        );
                      }
                    }
                    _loadData();
                  } catch (e) {
                    setState(() => _isLoading = false);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ApiService.formatUserFriendlyError(e, actionLabel: 'save doctor profile'))),
                      );
                    }
                  }
                }
              },
              child: const Text('Register', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  // --- ERPNext Filter Bar (Darkish Blue #0B192C Theme) ---
  Widget _buildFilterAndSortBar() {
    final apiService = Provider.of<ApiService>(context);
    return Container(
      color: const Color(0xFF0B192C),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Filter Toggle Button
              InkWell(
                onTap: () => setState(() => _showFilters = !_showFilters),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.filter_list, color: Colors.white70, size: 16),
                      const SizedBox(width: 6),
                      Text(
                        _showFilters ? 'Filter ✕' : 'Filter',
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),

              // Sort Direction Button
              InkWell(
                onTap: () {
                  setState(() {
                    _isAscending = !_isAscending;
                    _applyFilters();
                  });
                },
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Icon(
                    _isAscending ? Icons.arrow_downward : Icons.arrow_upward,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Sort Dropdown
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _sortBy,
                    dropdownColor: const Color(0xFF1E293B),
                    icon: const Icon(Icons.arrow_drop_down, color: Colors.white70),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    items: const [
                      DropdownMenuItem(value: 'Name of Doctor', child: Text('Name of Doctor')),
                      DropdownMenuItem(value: 'ID', child: Text('ID')),
                      DropdownMenuItem(value: 'Type', child: Text('Type')),
                      DropdownMenuItem(value: 'Practice', child: Text('Practice')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _sortBy = val;
                          _applyFilters();
                        });
                      }
                    },
                  ),
                ),
              ),
            ],
          ),

          if (_showFilters) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // ID Filter Box
                SizedBox(
                  width: 120,
                  child: TextField(
                    onChanged: (val) {
                      _idQuery = val;
                      _applyFilters();
                    },
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'ID',
                      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                    ),
                  ),
                ),

                // Name of Doctor Filter Box
                SizedBox(
                  width: 160,
                  child: TextField(
                    onChanged: (val) {
                      _nameQuery = val;
                      _applyFilters();
                    },
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Name of Doctor',
                      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                    ),
                  ),
                ),

                // Is Active Checkbox Filter
                InkWell(
                  onTap: () {
                    setState(() {
                      _onlyIsActive = !_onlyIsActive;
                      _applyFilters();
                    });
                  },
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _onlyIsActive ? const Color(0xFF38BDF8) : const Color(0xFF334155)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _onlyIsActive ? Icons.check_box : Icons.check_box_outline_blank,
                          color: _onlyIsActive ? const Color(0xFF38BDF8) : Colors.white54,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        const Text('Is Active', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),

                // Program Filter Dropdown (Admin / SFE)
                if (apiService.isAdmin || apiService.isSfe) ...[
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _programFilter,
                        dropdownColor: const Color(0xFF1E293B),
                        hint: const Text('Program', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                        icon: const Icon(Icons.arrow_drop_down, color: Colors.white70, size: 18),
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _programFilter = val;
                              _applyFilters();
                            });
                          }
                        },
                        items: [
                          const DropdownMenuItem<String>(value: 'All', child: Text('Program: All')),
                          ...apiService.availablePrograms.map((p) => DropdownMenuItem(value: p, child: Text(p))),
                        ],
                      ),
                    ),
                  ),
                ],

                // Specialty Group Filter (General App dropdown / Dental App active scope badge)
                if (AppConfig.isDentalApp) ...[
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E7490).withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF38BDF8)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.medical_services_outlined, color: Color(0xFF38BDF8), size: 15),
                        SizedBox(width: 6),
                        Text(
                          'Dental Medicine',
                          style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  Builder(
                    builder: (_) {
                      final groups = HcpDentalFilter.extractAvailableSpecialtyGroups(
                        _specializations,
                        ensureDentalMedicine: true,
                      );
                      final safeGroup = groups.contains(_selectedSpecialtyGroupFilter)
                          ? _selectedSpecialtyGroupFilter
                          : null;
                      return Container(
                        height: 36,
                        constraints: const BoxConstraints(maxWidth: 195),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: safeGroup != null ? const Color(0xFF38BDF8) : const Color(0xFF334155),
                          ),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            key: const Key('hcp_specialty_group_filter_dropdown'),
                            value: safeGroup,
                            isExpanded: true,
                            dropdownColor: const Color(0xFF1E293B),
                            hint: const Text('Specialty Group', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                            icon: const Icon(Icons.arrow_drop_down, color: Colors.white70, size: 18),
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                            onChanged: (val) {
                              setState(() {
                                _selectedSpecialtyGroupFilter = val;
                                _selectedSpecialtyFilter = null;
                              });
                              _applySpecialtyFilterFromServer();
                            },
                            items: [
                              const DropdownMenuItem<String>(
                                value: null,
                                child: Text('All Specialty Groups', overflow: TextOverflow.ellipsis),
                              ),
                              ...groups.map(
                                (g) => DropdownMenuItem<String>(
                                  value: g,
                                  child: Text(g, overflow: TextOverflow.ellipsis),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],

                // Specific Specialty Filter Dropdown (server-backed via HCP Specialties child table)
                Builder(
                  builder: (_) {
                    final visibleSpecs = _visibleSpecializationsForFilter();
                    final validIds = visibleSpecs.map((s) => s.name).toSet();
                    final safeSpecId = validIds.contains(_selectedSpecialtyFilter)
                        ? _selectedSpecialtyFilter
                        : null;
                    return Container(
                      height: 36,
                      constraints: const BoxConstraints(maxWidth: 215),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: safeSpecId != null ? const Color(0xFF38BDF8) : const Color(0xFF334155),
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const Key('hcp_specialty_filter_dropdown'),
                          value: safeSpecId,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF1E293B),
                          hint: const Text('Specialty', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                          icon: _isFilteringBySpecialty
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                                  ),
                                )
                              : const Icon(Icons.arrow_drop_down, color: Colors.white70, size: 18),
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          onChanged: (val) {
                            setState(() {
                              _selectedSpecialtyFilter = val;
                            });
                            _applySpecialtyFilterFromServer();
                          },
                          items: [
                            const DropdownMenuItem<String>(
                              value: null,
                              child: Text('All Specialties', overflow: TextOverflow.ellipsis),
                            ),
                            ...visibleSpecs.map(
                              (s) => DropdownMenuItem<String>(
                                value: s.name,
                                child: Text(
                                  s.specialty.isNotEmpty ? s.specialty : s.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

                // Type Filter Dropdown
                Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedTypeFilter,
                      dropdownColor: const Color(0xFF1E293B),
                      hint: const Text('Type', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      icon: const Icon(Icons.arrow_drop_down, color: Colors.white70, size: 18),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      onChanged: (val) {
                        setState(() {
                          _selectedTypeFilter = val;
                          _applyFilters();
                        });
                      },
                      items: [
                        const DropdownMenuItem<String>(value: null, child: Text('All Types')),
                        ..._hcpTypes.map((t) => DropdownMenuItem(value: t.name, child: Text(t.typeName))),
                      ],
                    ),
                  ),
                ),

                // Practice Filter Dropdown (dynamic from ERPNext metadata)
                Builder(
                  builder: (_) {
                    final filterPracticeItems = HcpPracticeResolver.ensureOptionPresent(
                      _hcpPracticeOptions,
                      _selectedPracticeFilter,
                    );
                    final safePracticeFilter = _selectedPracticeFilter == null
                        ? null
                        : HcpPracticeResolver.matchDropdownValue(
                            filterPracticeItems,
                            _selectedPracticeFilter,
                          );
                    return Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: safePracticeFilter,
                          dropdownColor: const Color(0xFF1E293B),
                          hint: const Text('Practice', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                          icon: const Icon(Icons.arrow_drop_down, color: Colors.white70, size: 18),
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          onChanged: (val) {
                            setState(() {
                              _selectedPracticeFilter = val;
                              _applyFilters();
                            });
                          },
                          items: [
                            const DropdownMenuItem<String>(value: null, child: Text('All Practices')),
                            ...filterPracticeItems.map(
                              (p) => DropdownMenuItem<String>(value: p, child: Text(p)),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context);
    final totalFiltered = _filteredDoctors.length;
    final totalPages =
        totalFiltered <= 0 ? 1 : ((totalFiltered + _pageSize - 1) ~/ _pageSize);
    final safePage = _currentPage.clamp(1, totalPages);
    final startIdx = totalFiltered == 0 ? 0 : (safePage - 1) * _pageSize;
    final endIdx =
        totalFiltered == 0 ? 0 : (startIdx + _pageSize).clamp(0, totalFiltered);
    final visibleDoctors =
        totalFiltered == 0 ? const <Hcp>[] : _filteredDoctors.sublist(startIdx, endIdx);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9), // Soft Light Background for Darkish Blue & White combination
      appBar: AppBar(
        centerTitle: true,
        title: const Text('HCP', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: const Color(0xFF0B192C),
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(
            color: Colors.white.withOpacity(0.3),
            height: 1.0,
          ),
        ),
        actions: [
          // Role Badge
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Center(
              child: UserInitialsAvatar(apiService: apiService, size: 32),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: () => _loadData(forceRefresh: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      drawer: const AppDrawer(currentItem: DrawerItem.doctorManagement),
      body: RefreshIndicator(
        onRefresh: () => _loadData(forceRefresh: true),
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF0066FF)),
                ),
              )
            : Column(
                children: [
                  if (_isRefreshing)
                    const LinearProgressIndicator(
                      minHeight: 2.5,
                      color: Color(0xFF38BDF8),
                      backgroundColor: Color(0xFF0B192C),
                    ),
                  _buildFilterAndSortBar(),

                  if (apiService.isMedRep)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      color: const Color(0xFF1E293B),
                      child: Row(
                        children: const [
                          Icon(Icons.lock_outline_rounded, color: Color(0xFF38BDF8), size: 14),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'View-Only Mode (MedRep): To add or update HCP records, submit an HCP Profile Submission.',
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Responsive Layout: Multi-column Table on Wide Screens, Beautiful Cards on Mobile
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isMobile = constraints.maxWidth < 650;

                        return Column(
                          children: [
                            if (!isMobile)
                              // Darkish Blue Table Header Strip with Top Border & Vertical Column Separators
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
                                      const Expanded(
                                        flex: 4,
                                        child: Text('Name of Doctor', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                      Container(width: 1, color: Colors.white38, margin: const EdgeInsets.symmetric(horizontal: 6)),
                                      const SizedBox(
                                        width: 75,
                                        child: Text('Is Active', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                      Container(width: 1, color: Colors.white38, margin: const EdgeInsets.symmetric(horizontal: 6)),
                                      const Expanded(
                                        flex: 3,
                                        child: Text('Institution', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                      Container(width: 1, color: Colors.white38, margin: const EdgeInsets.symmetric(horizontal: 6)),
                                      const Expanded(
                                        flex: 3,
                                        child: Text('Practice', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                      Container(width: 1, color: Colors.white38, margin: const EdgeInsets.symmetric(horizontal: 6)),
                                      const Expanded(
                                        flex: 2,
                                        child: Text('Type', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                      Container(width: 1, color: Colors.white38, margin: const EdgeInsets.symmetric(horizontal: 6)),
                                      const Expanded(
                                        flex: 2,
                                        child: Text('ID', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                      Container(width: 1, color: Colors.white38, margin: const EdgeInsets.symmetric(horizontal: 6)),
                                      SizedBox(
                                        width: 110,
                                        child: Text(
                                          totalFiltered == 0
                                              ? '0 of ${_allDoctors.length}'
                                              : '${startIdx + 1}-$endIdx of $totalFiltered',
                                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                                          textAlign: TextAlign.right,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                    ],
                                  ),
                                ),
                              )
                            else
                              // Compact Count Bar for Mobile
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                color: const Color(0xFF0B192C),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('DOCTORS LIST', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                    Text(
                                      totalFiltered == 0
                                          ? 'Showing 0 of ${_allDoctors.length}'
                                          : 'Showing ${startIdx + 1}-$endIdx of $totalFiltered',
                                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),

                            Expanded(
                              child: _filteredDoctors.isEmpty
                                  ? const Center(
                                      child: Text('No doctors match your criteria.', style: TextStyle(color: Color(0xFF64748B))),
                                    )
                                  : ListView.separated(
                                      controller: _listScrollController,
                                      padding: const EdgeInsets.only(top: 4, bottom: 72),
                                      itemCount: visibleDoctors.length,
                                      separatorBuilder: (_, __) => const SizedBox(height: 2),
                                      itemBuilder: (ctx, index) {
                                        final doctor = visibleDoctors[index];
                                        final computedParts = [
                                          if (doctor.firstName.trim().isNotEmpty) doctor.firstName.trim(),
                                          if (doctor.middleName != null && doctor.middleName!.trim().isNotEmpty && doctor.middleName!.trim() != '-') doctor.middleName!.trim(),
                                          if (doctor.lastName.trim().isNotEmpty) doctor.lastName.trim(),
                                        ].join(' ');
                                        final fullName = (doctor.hcpFullName != null && doctor.hcpFullName!.trim().isNotEmpty && !doctor.hcpFullName!.startsWith('HCP-'))
                                            ? doctor.hcpFullName!.trim()
                                            : (computedParts.isNotEmpty ? computedParts : (doctor.name ?? 'Unknown Doctor'));
                                        final typeLabel = _typeLabelById[doctor.hcpType] ?? doctor.hcpType;

                                        final prefDocWorkplaces = doctor.workplaces.where((w) => w.isPrimary).toList();
                                        final String instDisplay = prefDocWorkplaces.isNotEmpty
                                            ? prefDocWorkplaces.map((w) => (w.address != null && w.address!.isNotEmpty) ? w.address! : w.workplace).join(', ')
                                            : (doctor.workplaces.isNotEmpty
                                                ? ((doctor.workplaces.first.address != null && doctor.workplaces.first.address!.isNotEmpty)
                                                    ? doctor.workplaces.first.address!
                                                    : doctor.workplaces.first.workplace)
                                                : ((doctor.institution != null && doctor.institution!.isNotEmpty) ? doctor.institution! : '-'));

                                        if (isMobile) {
                                          return Container(
                                            margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(color: const Color(0xFFE2E8F0)),
                                              boxShadow: const [
                                                BoxShadow(color: Color(0x04000000), blurRadius: 3, offset: Offset(0, 1)),
                                              ],
                                            ),
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(10),
                                              onTap: () => _openDoctorProfile(doctor),
                                              child: Padding(
                                                padding: const EdgeInsets.all(12),
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            fullName,
                                                            style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 13.5),
                                                          ),
                                                        ),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: doctor.isActive ? const Color(0xFF10B981).withOpacity(0.1) : const Color(0xFF64748B).withOpacity(0.1),
                                                            borderRadius: BorderRadius.circular(4),
                                                            border: Border.all(
                                                              color: doctor.isActive ? const Color(0xFF10B981).withOpacity(0.3) : const Color(0xFFCBD5E1),
                                                              width: 0.6,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            doctor.isActive ? 'Active' : 'Inactive',
                                                            style: TextStyle(
                                                              color: doctor.isActive ? const Color(0xFF059669) : const Color(0xFF64748B),
                                                              fontSize: 10,
                                                              fontWeight: FontWeight.bold,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 6),
                                                    Row(
                                                      children: [
                                                        const Icon(Icons.domain_rounded, size: 13, color: Color(0xFF64748B)),
                                                        const SizedBox(width: 4),
                                                        Expanded(
                                                          child: Text(
                                                            instDisplay,
                                                            style: const TextStyle(color: Color(0xFF475569), fontSize: 12),
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 8),
                                                    Row(
                                                      children: [
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: const Color(0xFFF1F5F9),
                                                            borderRadius: BorderRadius.circular(6),
                                                          ),
                                                          child: Text(
                                                            typeLabel,
                                                            style: const TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w500),
                                                          ),
                                                        ),
                                                        const SizedBox(width: 6),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: const Color(0xFF0066FF).withOpacity(0.08),
                                                            borderRadius: BorderRadius.circular(6),
                                                          ),
                                                          child: Text(
                                                            doctor.hcpPractice,
                                                            style: const TextStyle(color: Color(0xFF0066FF), fontSize: 11, fontWeight: FontWeight.w600),
                                                          ),
                                                        ),
                                                        const Spacer(),
                                                        Text(
                                                          doctor.name ?? '',
                                                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontFamily: 'monospace'),
                                                        ),
                                                        const SizedBox(width: 2),
                                                        const Icon(Icons.chevron_right_rounded, size: 16, color: Color(0xFF94A3B8)),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          );
                                        }

                                        return Container(
                                          decoration: const BoxDecoration(
                                            color: Colors.white,
                                            border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                                          ),
                                          child: InkWell(
                                            onTap: () => _openDoctorProfile(doctor),
                                            child: Padding(
                                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                              child: Row(
                                                children: [
                                                  // Name of Doctor
                                                  Expanded(
                                                    flex: 4,
                                                    child: Text(
                                                      fullName,
                                                      style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 13),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  // Is Active Check Icon
                                                  SizedBox(
                                                    width: 75,
                                                    child: Align(
                                                      alignment: Alignment.centerLeft,
                                                      child: Icon(
                                                        doctor.isActive ? Icons.check_box_rounded : Icons.check_box_outline_blank,
                                                        color: doctor.isActive ? const Color(0xFF0066FF) : const Color(0xFFCBD5E1),
                                                        size: 18,
                                                      ),
                                                    ),
                                                  ),
                                                  // Institution
                                                  Expanded(
                                                    flex: 3,
                                                    child: Text(
                                                      instDisplay,
                                                      style: const TextStyle(color: Color(0xFF475569), fontSize: 12),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  // Practice Tag Capsule
                                                  Expanded(
                                                    flex: 3,
                                                    child: Align(
                                                      alignment: Alignment.centerLeft,
                                                      child: Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                        decoration: BoxDecoration(
                                                          color: const Color(0xFFF1F5F9),
                                                          borderRadius: BorderRadius.circular(12),
                                                          border: Border.all(color: const Color(0xFFCBD5E1)),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            const CircleAvatar(radius: 3, backgroundColor: Color(0xFF0B192C)),
                                                            const SizedBox(width: 4),
                                                            Flexible(
                                                              child: Text(
                                                                doctor.hcpPractice,
                                                                style: const TextStyle(color: Color(0xFF0B192C), fontSize: 11, fontWeight: FontWeight.w600),
                                                                overflow: TextOverflow.ellipsis,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  // Type
                                                  Expanded(
                                                    flex: 2,
                                                    child: Text(
                                                      typeLabel,
                                                      style: const TextStyle(color: Color(0xFF475569), fontSize: 12),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  // ID
                                                  Expanded(
                                                    flex: 2,
                                                    child: Text(
                                                      doctor.name ?? '',
                                                      style: const TextStyle(color: Color(0xFF64748B), fontFamily: 'monospace', fontSize: 11),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 45),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
      bottomNavigationBar: _isLoading
          ? null
          : PaginatedFooterBar(
              currentPage: safePage,
              pageSize: _pageSize,
              totalItems: totalFiltered,
              entityLabel: 'HCPs',
              onPageChanged: (page) {
                setState(() => _currentPage = page);
                _scrollToTop();
              },
              onPageSizeChanged: (size) {
                setState(() {
                  _pageSize = size;
                  _currentPage = 1;
                });
                _scrollToTop();
              },
            ),
      floatingActionButton: apiService.canCreateOrEditDoctor
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF0B192C),
              icon: const Icon(Icons.add, color: Colors.white),
              label: const Text('Add HCP', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              onPressed: _showAddDoctorDialog,
            )
          : null,
    );
  }
}


class SearchableInstitutionPicker extends StatefulWidget {
  final List<Institution> institutions;
  final Function(Institution) onSelected;

  const SearchableInstitutionPicker({
    Key? key,
    required this.institutions,
    required this.onSelected,
  }) : super(key: key);

  @override
  State<SearchableInstitutionPicker> createState() => _SearchableInstitutionPickerState();
}

class _SearchableInstitutionPickerState extends State<SearchableInstitutionPicker> {
  List<Institution> _filteredList = [];

  @override
  void initState() {
    super.initState();
    _filteredList = widget.institutions;
  }

  void _filter(String query) {
    setState(() {
      _filteredList = LocationResolver.fuzzySearchInstitutions(query, widget.institutions);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(color: const Color(0xFFE5E5EA), borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 16),
          const Text(
            'Select Company / Institution',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1C1C1E)),
          ),
          const SizedBox(height: 16),
          TextField(
            onChanged: _filter,
            style: const TextStyle(color: Color(0xFF1C1C1E)),
            decoration: InputDecoration(
              hintText: 'Search by ID or Name...',
              hintStyle: const TextStyle(color: Color(0xFF8E8E93)),
              prefixIcon: const Icon(Icons.search, color: Color(0xFF8E8E93)),
              filled: true,
              fillColor: const Color(0xFFF4F6F9),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _filteredList.isEmpty
                ? const Center(child: Text('No matching institutions found.', style: TextStyle(color: Color(0xFF8E8E93))))
                : ListView.builder(
                    itemCount: _filteredList.length,
                    itemBuilder: (context, idx) {
                      final item = _filteredList[idx];
                      final displayName = LocationResolver.resolveInstitutionDisplayName(item, widget.institutions);
                      return ListTile(
                        title: Text(displayName, style: const TextStyle(color: Color(0xFF1C1C1E), fontWeight: FontWeight.w600)),
                        subtitle: Text(item.name, style: const TextStyle(color: Color(0xFF8E8E93), fontFamily: 'monospace')),
                        onTap: () {
                          widget.onSelected(item);
                          Navigator.pop(context);
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
