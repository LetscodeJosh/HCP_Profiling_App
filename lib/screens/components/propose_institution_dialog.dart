import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../app_config.dart';
import '../../models/lookup_models.dart';
import '../../services/api_service.dart';

/// Automatically inserts missing spaces (`Dr.Juan` -> `Dr. Juan`, `joshdentalclinic` ->
/// `Josh Dental Clinic`), collapses repeated spaces, and capitalizes the initial letter of
/// each word as the user types, while preserving explicit ALL-CAPS input so the naming
/// validator can catch and reject ALL-CAPS submissions.
class TitleCaseTextInputFormatter extends TextInputFormatter {
  static String _capitalizeWordInitials(String text) {
    final StringBuffer sb = StringBuffer();
    bool capitalizeNext = true;

    for (int i = 0; i < text.length; i++) {
      final String char = text[i];
      if (RegExp(r'[\s\-_/.,&()]').hasMatch(char)) {
        capitalizeNext = true;
        sb.write(char);
      } else if (capitalizeNext) {
        sb.write(char.toUpperCase());
        capitalizeNext = false;
      } else {
        sb.write(char);
      }
    }
    return sb.toString();
  }

  static String formatInput(String text, {bool applySpacing = true}) {
    if (text.isEmpty) return text;
    final spaced = applySpacing
        ? InstitutionNameValidator.applyAutoSpacing(text, preserveTrailingSpace: true)
        : text;
    return _capitalizeWordInitials(spaced);
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    // Do not re-insert auto-spaces while the user is actively deleting/backspacing
    final bool isDeleting = newValue.text.length < oldValue.text.length;
    final String formatted = formatInput(newValue.text, applySpacing: !isDeleting);

    final int rawOffset = newValue.selection.end < 0
        ? newValue.text.length
        : newValue.selection.end.clamp(0, newValue.text.length);
    final String rawPrefix = newValue.text.substring(0, rawOffset);
    final String formattedPrefix = formatInput(rawPrefix, applySpacing: !isDeleting);
    final int newOffset = formattedPrefix.length.clamp(0, formatted.length);

    return newValue.copyWith(
      text: formatted,
      selection: TextSelection.collapsed(offset: newOffset),
      composing: TextRange.empty,
    );
  }
}

/// Interactive dialog for proposing a new Institution following the 3-tier
/// classification-first flow:
/// 1. Ownership (Government, Private)
/// 2. Institution Type (Hospital, Clinic)
/// 3. Service Capability (Hospital: 3 options, Clinic: 5 options)
/// 4. Workplace Name (Locked from submitting if duplicate matches exist in auto-fill dropdown)
/// 5. Location Details (Region, Province, City)
class ProposeInstitutionDialog extends StatefulWidget {
  final bool requiresDsmApproval;
  final String? linkedDoctorName;

  const ProposeInstitutionDialog({
    Key? key,
    this.requiresDsmApproval = false,
    this.linkedDoctorName,
  }) : super(key: key);

  static Future<Institution?> show(
    BuildContext context, {
    bool requiresDsmApproval = false,
    String? linkedDoctorName,
  }) {
    return showDialog<Institution>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => ProposeInstitutionDialog(
        requiresDsmApproval: requiresDsmApproval,
        linkedDoctorName: linkedDoctorName,
      ),
    );
  }

  @override
  State<ProposeInstitutionDialog> createState() => _ProposeInstitutionDialogState();
}

class _ProposeInstitutionDialogState extends State<ProposeInstitutionDialog> {
  final TextEditingController _workplaceCtrl = TextEditingController();
  final TextEditingController _addressCtrl = TextEditingController();
  final ScrollController _matchesScrollController = ScrollController();
  Timer? _debounceTimer;

  // Tier 1 & 2: Classification State
  String? _selectedOwnership = 'Private';
  String? _selectedType = 'Hospital';
  late String? _selectedCapability;

  // Location State
  String? _selectedRegion;
  String? _selectedProvince;
  String? _selectedCity;
  String? _selectedBarangay;
  bool _isLoadingBarangays = false;

  // Smart suggestions & auto-fill detection (Non-blocking)
  List<InstitutionSearchResult> _detectedMatches = [];
  List<Institution> _liveServerPool = [];
  int _searchGeneration = 0;
  bool _showDropdown = false;
  Institution? _selectedExistingInstitution;
  bool _isSearching = false;
  bool _isCertifiedNotInDirectory = false;
  bool _isSaving = false;
  String? _validationErr;

  bool get _isDentalLocked => AppConfig.isDentalApp;

  @override
  void initState() {
    super.initState();
    if (_isDentalLocked) {
      _selectedType = 'Clinic';
      _selectedCapability = 'Dental Clinic';
    } else {
      _selectedType = 'Hospital';
      _selectedCapability = InstitutionClassification.hospitalCapabilities.first;
    }
    _primePsgcHierarchy();
  }

  Future<void> _primePsgcHierarchy() async {
    await LocationResolver.initializePsgc();
    if (!mounted) return;
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.fetchPsgcLocations().catchError((_) => <PsgcLocation>[]);
    } catch (_) {}
  }

  Future<void> _prefetchBarangaysForSelectedCity(String city, {String? province}) async {
    if (city.trim().isEmpty) return;
    if (city.trim().toLowerCase() == 'no city') {
      if (mounted) {
        setState(() => _selectedBarangay = 'NO BARANGAY');
      }
      return;
    }
    if (mounted) setState(() => _isLoadingBarangays = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.fetchPsgcBarangaysForCity(city, provinceFilter: province);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingBarangays = false);
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _workplaceCtrl.dispose();
    _addressCtrl.dispose();
    _matchesScrollController.dispose();
    super.dispose();
  }

  bool get _isClassificationFulfilled =>
      _selectedOwnership != null &&
      _selectedType != null &&
      _selectedCapability != null &&
      _selectedCapability!.isNotEmpty;

  bool get _requireDentalClinic => _isDentalLocked || _selectedCapability == 'Dental Clinic';

  InstitutionNameValidationResult get _nameValidation => InstitutionNameValidator.validate(
        _workplaceCtrl.text,
        requireDentalClinic: _requireDentalClinic,
        selectedRegion: _selectedRegion,
        selectedProvince: _selectedProvince,
        selectedCity: _selectedCity,
        selectedBarangay: _selectedBarangay,
      );

  bool get _isWorkplaceNameValid => _nameValidation.isValid;

  /// The certification checkbox ONLY displays below the search field if:
  /// 1. Workplace name passes all naming hygiene rules (Title Case, not location-only,
  ///    includes "Dental Clinic" when proposing a Dental Clinic)
  /// 2. Not currently selected from directory
  /// 3. Search debounce is complete
  /// 4. ZERO duplicate or similarity matches exist in the directory
  bool get _isCertifiedCheckboxVisible =>
      _selectedExistingInstitution == null &&
      _isWorkplaceNameValid &&
      !_isSearching &&
      _detectedMatches.isEmpty;

  /// Location details are fillable ONLY when classification is selected, workplace name is fulfilled (>= 3 chars),
  /// NO matching suggestions exist in the dropdown, no existing institution is currently selected,
  /// AND the mandatory certification checkbox is ticked confirming the facility is not in directory.
  bool get _isLocationUnlocked =>
      _isClassificationFulfilled &&
      _isWorkplaceNameValid &&
      _isCertifiedCheckboxVisible &&
      _isCertifiedNotInDirectory;

  /// Submission policy:
  /// - If an existing institution is selected: ALLOW ("Use Selected Institution").
  /// - If active directory suggestions exist: BLOCK submission to prevent duplicate proposals.
  /// - Otherwise, genuine new proposal: requires classification, workplace name, mandatory certification, and location.
  bool get _canSubmit {
    if (_isSaving) return false;
    if (_selectedExistingInstitution != null) return true; // Can immediately use existing facility!
    if (_detectedMatches.isNotEmpty) return false; // Blocked while suggestions exist!
    if (!_isClassificationFulfilled) return false;
    if (!_isWorkplaceNameValid) return false;
    if (!_isCertifiedCheckboxVisible) return false; // Must be verified unique!
    if (!_isCertifiedNotInDirectory) return false; // Mandatory certification checkbox must be checked!
    if (_selectedProvince == null || _selectedProvince!.trim().isEmpty) return false;
    if (_selectedCity == null || _selectedCity!.trim().isEmpty) return false;
    return true;
  }

  void _onTypeChanged(String? newType) {
    if (_isDentalLocked) {
      setState(() {
        _selectedType = 'Clinic';
        _selectedCapability = 'Dental Clinic';
      });
      return;
    }
    if (newType == null) return;
    setState(() {
      _selectedType = newType;
      final caps = InstitutionClassification.getCapabilitiesForType(newType);
      _selectedCapability = caps.isNotEmpty ? caps.first : null;
    });
  }

  List<Institution> _mergeInstitutionPools(List<Institution> localDirectory, List<Institution> serverMatches) {
    final Map<String, Institution> merged = {};
    for (final inst in serverMatches) {
      final key = inst.name.isNotEmpty ? inst.name : inst.institutionName;
      if (key.isNotEmpty) merged[key] = inst;
    }
    for (final inst in localDirectory) {
      final key = inst.name.isNotEmpty ? inst.name : inst.institutionName;
      if (key.isNotEmpty) merged.putIfAbsent(key, () => inst);
    }
    return merged.values.toList();
  }

  List<InstitutionSearchResult> _buildSmartMatches(String query, List<Institution> pool) {
    final matches = LocationResolver.searchDirectoryWithDuplicateDetection(
      query,
      pool,
      limit: 50,
    );
    // Guarantee an exact normalized-name match (case/punctuation-insensitive) is NEVER pruned
    final exactDup = LocationResolver.findExactDuplicateInstitution(
      query,
      pool,
      includePending: true,
    );
    if (exactDup != null) {
      final alreadyIncluded = matches.any(
        (m) =>
            (exactDup.name.isNotEmpty && m.institution.name == exactDup.name) ||
            LocationResolver.normalizeInstitutionKey(m.institution.institutionName) ==
                LocationResolver.normalizeInstitutionKey(exactDup.institutionName),
      );
      if (!alreadyIncluded) {
        final locStr = LocationResolver.formatLocation(
          streetAddress: exactDup.streetAddress,
          cityMunicipality: exactDup.cityMunicipality,
          provinceName: exactDup.provinceName,
          regionName: exactDup.regionName,
        );
        matches.insert(
          0,
          InstitutionSearchResult(
            institution: exactDup,
            isExactOrHighConfidenceDuplicate: true,
            matchScore: 100.0,
            formattedLocation: locStr,
          ),
        );
      }
    }
    return matches;
  }

  void _onWorkplaceChanged(String val, List<Institution> directory) {
    _debounceTimer?.cancel();
    final int gen = ++_searchGeneration;

    final text = val.trim();
    if (_selectedExistingInstitution != null) {
      setState(() {
        _selectedExistingInstitution = null;
        _isCertifiedNotInDirectory = false;
      });
    }

    if (text.length < 3) {
      setState(() {
        _isSearching = false;
        _detectedMatches = [];
        _showDropdown = false;
        _isCertifiedNotInDirectory = false;
        _validationErr = null;
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _isCertifiedNotInDirectory = false;
    });

    // Debounce to eliminate keystroke lag while querying both local cache and unfiltered live ERPNext directory
    _debounceTimer = Timer(const Duration(milliseconds: 200), () async {
      if (!mounted || gen != _searchGeneration) return;
      final api = Provider.of<ApiService>(context, listen: false);
      final localPool = _mergeInstitutionPools(directory, _liveServerPool);
      final instantMatches = _buildSmartMatches(text, localPool);
      if (instantMatches.isNotEmpty && mounted && gen == _searchGeneration) {
        setState(() {
          _detectedMatches = instantMatches;
          _showDropdown = true;
        });
      }

      List<Institution> serverMatches = const [];
      try {
        serverMatches = await api.searchAllInstitutionsForDuplicateCheck(text);
      } catch (_) {}

      if (!mounted || gen != _searchGeneration) return;
      if (serverMatches.isNotEmpty) {
        _liveServerPool = _mergeInstitutionPools(_liveServerPool, serverMatches);
      }
      final combinedPool = _mergeInstitutionPools(directory, _liveServerPool);
      final matches = _buildSmartMatches(text, combinedPool);
      setState(() {
        _isSearching = false;
        _detectedMatches = matches;
        _showDropdown = matches.isNotEmpty;
        _isCertifiedNotInDirectory = false; // Require re-certification when name changes
        _validationErr = null;
      });
    });
  }

  void _applySuggestedName(String suggested, List<Institution> directory) {
    final clean = suggested.trim();
    if (clean.isEmpty) return;
    _workplaceCtrl.value = TextEditingValue(
      text: clean,
      selection: TextSelection.collapsed(offset: clean.length),
    );
    _onWorkplaceChanged(clean, directory);
  }

  void _selectFromDirectory(Institution inst, InstitutionSearchResult item) {
    final displayName = LocationResolver.resolveInstitutionDisplayName(inst);
    setState(() {
      _selectedExistingInstitution = inst;
      _isCertifiedNotInDirectory = true; // Pre-verified from directory
      _workplaceCtrl.text = displayName.isNotEmpty ? displayName : inst.name;
      if (inst.regionName != null && inst.regionName!.isNotEmpty) _selectedRegion = inst.regionName;
      if (inst.provinceName != null && inst.provinceName!.isNotEmpty) _selectedProvince = inst.provinceName;
      if (inst.cityMunicipality != null && inst.cityMunicipality!.isNotEmpty) _selectedCity = inst.cityMunicipality;
      if (inst.barangayName != null && inst.barangayName!.isNotEmpty) {
        _selectedBarangay = LocationResolver.resolveBarangayName(inst.barangayName);
      } else {
        _selectedBarangay = null;
      }
      if (inst.streetAddress != null && inst.streetAddress!.isNotEmpty) _addressCtrl.text = inst.streetAddress!;
      if (inst.ownership != null && inst.ownership!.isNotEmpty) _selectedOwnership = inst.ownership;
      if (_isDentalLocked) {
        _selectedType = 'Clinic';
        _selectedCapability = 'Dental Clinic';
      } else if (inst.institutionType != null && inst.institutionType!.isNotEmpty) {
        _selectedType = inst.institutionType;
        final caps = InstitutionClassification.getCapabilitiesForType(inst.institutionType!);
        if (inst.serviceCapability != null && caps.contains(inst.serviceCapability)) {
          _selectedCapability = inst.serviceCapability;
        } else if (caps.isNotEmpty) {
          _selectedCapability = caps.first;
        }
      }
      _showDropdown = false;
      _detectedMatches = [];
      _validationErr = null;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Selected "$displayName" from directory. Tap below to use.'),
        backgroundColor: const Color(0xFF0066FF),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _submit() async {
    if (_selectedExistingInstitution != null) {
      Navigator.pop(context, _selectedExistingInstitution);
      return;
    }

    final wp = _workplaceCtrl.text.trim();
    final prov = _selectedProvince?.trim() ?? '';
    final city = _selectedCity?.trim() ?? '';
    final brgy = _selectedBarangay?.trim() ?? '';
    final reg = _selectedRegion?.trim() ?? '';
    final street = _addressCtrl.text.trim();

    if (!_isClassificationFulfilled) {
      setState(() => _validationErr = 'Please select Ownership, Institution Type, and Service Capability');
      return;
    }
    if (wp.isEmpty) {
      setState(() => _validationErr = 'Workplace name is required');
      return;
    }
    final nameCheck = _nameValidation;
    if (!nameCheck.isValid) {
      setState(() => _validationErr = nameCheck.errorMessage ?? 'Please enter a valid complete facility name.');
      return;
    }
    if (_detectedMatches.isNotEmpty && _selectedExistingInstitution == null) {
      setState(() => _validationErr = 'Existing matching facilities detected in masterlist. Please select a facility from the suggestions above, or refine the name to propose a distinct facility.');
      return;
    }
    if (!_isCertifiedNotInDirectory) {
      setState(() => _validationErr = 'Please confirm the certification checkbox verifying that this institution is not in the directory and is valid and accurate.');
      return;
    }
    if (prov.isEmpty) {
      setState(() => _validationErr = 'Province is required');
      return;
    }
    if (city.isEmpty) {
      setState(() => _validationErr = 'City is required');
      return;
    }

    final api = Provider.of<ApiService>(context, listen: false);
    final combinedDirectory = _mergeInstitutionPools(api.cachedInstitutions, _liveServerPool);

    // 1. Check local + live cached pool for ANY non-rejected duplicate (Approved, Pending Approval, Draft)
    Institution? duplicateMatch = LocationResolver.findExactDuplicateInstitution(
      wp,
      combinedDirectory,
      includePending: true,
      city: city,
      province: prov,
    );

    setState(() {
      _isSaving = true;
      _validationErr = null;
    });

    // 2. Authoritative live server-wide duplicate verification across ALL institution_types & workflow states
    if (duplicateMatch == null) {
      try {
        duplicateMatch = await api.findServerDuplicateInstitution(
          wp,
          city: city,
          province: prov,
        );
      } catch (_) {}
    }

    if (duplicateMatch != null && _selectedExistingInstitution == null) {
      final matched = duplicateMatch;
      final matchedDisplay = LocationResolver.resolveInstitutionDisplayName(matched, combinedDirectory);
      final locStr = LocationResolver.formatLocation(
        streetAddress: matched.streetAddress,
        cityMunicipality: matched.cityMunicipality,
        provinceName: matched.provinceName,
        regionName: matched.regionName,
      );
      if (mounted) {
        setState(() {
          _isSaving = false;
          _isCertifiedNotInDirectory = false;
          _liveServerPool = _mergeInstitutionPools(_liveServerPool, [matched]);
          _detectedMatches = [
            InstitutionSearchResult(
              institution: matched,
              isExactOrHighConfidenceDuplicate: true,
              matchScore: 100.0,
              formattedLocation: locStr,
            ),
          ];
          _showDropdown = true;
          _validationErr =
              'Institution "$matchedDisplay" (${matched.name}, ${matched.status}) already exists in the Institution masterlist. Tap it from the suggestions above to select it instead of submitting a duplicate.';
        });
      }
      return;
    }

    try {
      final effectiveType = _isDentalLocked ? 'Clinic' : _selectedType;
      final effectiveCapability = _isDentalLocked ? 'Dental Clinic' : _selectedCapability;
      final res = await api.createInstitutionRequest(
        workplaceName: wp,
        region: reg.isNotEmpty ? reg : null,
        city: city,
        province: prov,
        barangay: brgy.isNotEmpty ? brgy : null,
        ownership: _selectedOwnership,
        institutionType: effectiveType,
        serviceCapability: effectiveCapability,
        requiresDsmApproval: widget.requiresDsmApproval,
        linkedDoctorName: widget.linkedDoctorName,
        streetAddress: street.isNotEmpty ? street : null,
        isCertified: _isCertifiedNotInDirectory,
        certificationNote: 'Certified by MedRep: Institution is accurate and active for coverage',
      );
      if (mounted) {
        if (res.name.startsWith('OFFLINE-INST-')) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF4F46E5),
              duration: const Duration(seconds: 3),
              content: Text(
                'Institution "${res.institutionName}" saved offline — will sync automatically before your doctor submission.',
              ),
            ),
          );
        }
        Navigator.pop(context, res);
      }
    } on DuplicateInstitutionException catch (dup) {
      if (mounted) {
        final existing = dup.existingInstitution;
        final locStr = LocationResolver.formatLocation(
          streetAddress: existing.streetAddress,
          cityMunicipality: existing.cityMunicipality,
          provinceName: existing.provinceName,
          regionName: existing.regionName,
        );
        setState(() {
          _isSaving = false;
          _isCertifiedNotInDirectory = false;
          _liveServerPool = _mergeInstitutionPools(_liveServerPool, [existing]);
          _detectedMatches = [
            InstitutionSearchResult(
              institution: existing,
              isExactOrHighConfidenceDuplicate: true,
              matchScore: 100.0,
              formattedLocation: locStr,
            ),
          ];
          _showDropdown = true;
          _validationErr = dup.message;
        });
      }
    } catch (err) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _validationErr = ApiService.formatUserFriendlyError(err, actionLabel: 'submit institution');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final allDirectory = apiService.cachedInstitutions;
    final capabilities = InstitutionClassification.getCapabilitiesForType(_selectedType ?? 'Hospital');

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: Color(0xFF0B192C),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.add_business_rounded, color: Colors.white, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Propose New Institution',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15.5),
                          ),
                          if (widget.linkedDoctorName != null && widget.linkedDoctorName!.isNotEmpty)
                            Text(
                              'Linked to Dr. ${widget.linkedDoctorName!} (Requires DSM Approval)',
                              style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 11, fontWeight: FontWeight.w500),
                            )
                          else
                            const Text(
                              'Step 1: Classification  •  Step 2: Facility Name  •  Step 3: Location',
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                      onPressed: _isSaving ? null : () => Navigator.pop(context),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),

              // Info note banner
              Container(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded, color: Color(0xFF1D4ED8), size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.requiresDsmApproval
                            ? 'This institution will undergo SFE Specialist review first, followed by DSM approval upon doctor profile submission.'
                            : 'All submitted institutions are reviewed by the SFE Specialist. You can use this facility immediately while awaiting approval.',
                        style: const TextStyle(color: Color(0xFF1E40AF), fontSize: 11.5, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),

              // Main Form Body
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_validationErr != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(_validationErr!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // --------------------------------------------------------
                    // TIER 1 & 2: CLASSIFICATION (Ownership, Type, Capability)
                    // --------------------------------------------------------
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: const [
                              Icon(Icons.category_outlined, size: 15, color: Color(0xFF0066FF)),
                              SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Step 1: Classification (Ownership & Type) *',
                                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          Row(
                            children: [
                              // Ownership Dropdown (Government, Private)
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Ownership *', style: TextStyle(color: Color(0xFF475569), fontSize: 11.5, fontWeight: FontWeight.w600)),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<String>(
                                      key: const Key('propose_inst_ownership_dropdown'),
                                      value: _selectedOwnership,
                                      isDense: true,
                                      decoration: InputDecoration(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                        filled: true,
                                        fillColor: Colors.white,
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                      ),
                                      items: InstitutionClassification.ownershipOptions.map((opt) {
                                        return DropdownMenuItem(value: opt, child: Text(opt, style: const TextStyle(fontSize: 12.5)));
                                      }).toList(),
                                      onChanged: (val) => setState(() => _selectedOwnership = val),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),

                              // Institution Type Dropdown (Hospital, Clinic — auto-locked to Clinic in Dental App)
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Flexible(
                                          child: Text(
                                            'Institution Type *',
                                            style: TextStyle(color: Color(0xFF475569), fontSize: 11.5, fontWeight: FontWeight.w600),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (_isDentalLocked) ...[
                                          const SizedBox(width: 4),
                                          const Icon(Icons.lock_outline_rounded, size: 12, color: Color(0xFF64748B)),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    DropdownButtonFormField<String>(
                                      key: const Key('propose_inst_type_dropdown'),
                                      value: _isDentalLocked ? 'Clinic' : _selectedType,
                                      isDense: true,
                                      decoration: InputDecoration(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                        filled: true,
                                        fillColor: _isDentalLocked ? const Color(0xFFF1F5F9) : Colors.white,
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                      ),
                                      items: InstitutionClassification.institutionTypeOptions.map((opt) {
                                        return DropdownMenuItem(value: opt, child: Text(opt, style: const TextStyle(fontSize: 12.5)));
                                      }).toList(),
                                      onChanged: _isDentalLocked ? null : _onTypeChanged,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // Service Capability Dropdown (Hospital: 3, Clinic: 5 — auto-locked to Dental Clinic in Dental App)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      _isDentalLocked
                                          ? 'Service Capability (Auto-set for Dental) *'
                                          : (_selectedType == 'Hospital'
                                              ? 'Service Capability (Hospital - 3 Levels) *'
                                              : 'Service Capability (Clinic - 5 Types) *'),
                                      style: const TextStyle(color: Color(0xFF475569), fontSize: 11.5, fontWeight: FontWeight.w600),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (_isDentalLocked) ...[
                                    const SizedBox(width: 4),
                                    const Icon(Icons.lock_outline_rounded, size: 12, color: Color(0xFF64748B)),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 4),
                              DropdownButtonFormField<String>(
                                key: const Key('propose_inst_capability_dropdown'),
                                value: _isDentalLocked
                                    ? 'Dental Clinic'
                                    : (capabilities.contains(_selectedCapability) ? _selectedCapability : (capabilities.isNotEmpty ? capabilities.first : null)),
                                isDense: true,
                                decoration: InputDecoration(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                  filled: true,
                                  fillColor: _isDentalLocked ? const Color(0xFFF1F5F9) : Colors.white,
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                ),
                                items: capabilities.map((opt) {
                                  return DropdownMenuItem(value: opt, child: Text(opt, style: const TextStyle(fontSize: 12.5)));
                                }).toList(),
                                onChanged: _isDentalLocked ? null : (val) => setState(() => _selectedCapability = val),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // --------------------------------------------------------
                    // STEP 2: WORKPLACE / INSTITUTION NAME
                    // --------------------------------------------------------
                    Row(
                      children: [
                        const Icon(Icons.local_hospital_outlined, size: 15, color: Color(0xFF0066FF)),
                        const SizedBox(width: 6),
                        const Flexible(
                          child: Text(
                            'Step 2: Workplace / Institution Name *',
                            style: TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!_isClassificationFulfilled)
                          const Flexible(
                            child: Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text(
                                '(Select classification above first)',
                                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (_requireDentalClinic) ...[
                      const SizedBox(height: 3),
                      const Text(
                        'Include "Dental Clinic" in Title Case (no ALL CAPS or location-only entries).',
                        style: TextStyle(color: Color(0xFF475569), fontSize: 10.5),
                      ),
                    ],
                    const SizedBox(height: 5),

                    TextFormField(
                      controller: _workplaceCtrl,
                      enabled: _isClassificationFulfilled,
                      textCapitalization: TextCapitalization.words,
                      inputFormatters: [
                        TitleCaseTextInputFormatter(),
                      ],
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13.5),
                      onChanged: (val) => _onWorkplaceChanged(val, allDirectory),
                      decoration: InputDecoration(
                        hintText: _isClassificationFulfilled
                            ? (_requireDentalClinic
                                ? 'e.g. Maravilla Dental Clinic'
                                : 'e.g. St. Luke\'s Medical Center - BGC')
                            : 'Select Ownership & Type first...',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF0B192C), size: 18),
                        suffixIcon: _isSearching
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0066FF)),
                                ),
                              )
                            : (_workplaceCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 16, color: Color(0xFF94A3B8)),
                                    onPressed: () {
                                      _workplaceCtrl.clear();
                                      setState(() {
                                        _isSearching = false;
                                        _detectedMatches = [];
                                        _showDropdown = false;
                                        _isCertifiedNotInDirectory = false;
                                        _selectedRegion = null;
                                        _selectedProvince = null;
                                        _selectedCity = null;
                                        _selectedBarangay = null;
                                        _addressCtrl.clear();
                                        _selectedExistingInstitution = null;
                                      });
                                    },
                                  )
                                : null),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        filled: true,
                        fillColor: _isClassificationFulfilled ? const Color(0xFFF8FAFC) : const Color(0xFFF1F5F9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                        ),
                      ),
                    ),

                    // INLINE NAMING HYGIENE VALIDATION CARD (blocks ALL CAPS, location-only, missing "Dental Clinic")
                    if (_workplaceCtrl.text.trim().isNotEmpty &&
                        _selectedExistingInstitution == null &&
                        !_nameValidation.isValid &&
                        _nameValidation.errorCode != 'too_short') ...[
                      const SizedBox(height: 8),
                      Container(
                        key: const Key('propose_inst_name_validation_card'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(Icons.rule_folder_outlined, color: Color(0xFFDC2626), size: 17),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _nameValidation.errorMessage ?? 'Please enter a valid complete facility name.',
                                    style: const TextStyle(
                                      color: Color(0xFF991B1B),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      height: 1.3,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_nameValidation.suggestedFix != null &&
                                _nameValidation.suggestedFix!.trim().isNotEmpty) ...[
                              const SizedBox(height: 7),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  key: const Key('propose_inst_quick_fix_button'),
                                  style: TextButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: const Color(0xFF0F172A),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                  ),
                                  icon: const Icon(Icons.auto_fix_high_rounded, size: 14, color: Color(0xFF0066FF)),
                                  label: Text(
                                    'Use "${_nameValidation.suggestedFix!}"',
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                                  ),
                                  onPressed: () => _applySuggestedName(_nameValidation.suggestedFix!, allDirectory),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    // SMART SIMILARITY SUGGESTION BANNER
                    if (_detectedMatches.isNotEmpty && _selectedExistingInstitution == null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF86EFAC)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.psychology_outlined, color: Color(0xFF16A34A), size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Smart Detector: Found ${_detectedMatches.length} Matching Facilit${_detectedMatches.length > 1 ? 'ies' : 'y'}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF166534), fontSize: 11.5),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Found ${_detectedMatches.length} existing facilit${_detectedMatches.length > 1 ? 'ies' : 'y'} in directory. Tap a facility from the dropdown below to use it directly. Submitting a new proposal is restricted while matching directory facilities exist.',
                                    style: const TextStyle(color: Color(0xFF15803D), fontSize: 11, height: 1.3),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // SELECTED EXISTING FACILITY BANNER
                    if (_selectedExistingInstitution != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF93C5FD)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.check_circle_rounded, color: Color(0xFF2563EB), size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Existing Facility Selected: "${LocationResolver.resolveInstitutionDisplayName(_selectedExistingInstitution!)}"',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E40AF), fontSize: 12),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Status: ${_selectedExistingInstitution!.status} • Location: ${_selectedProvince ?? ''}, ${_selectedCity ?? ''}',
                                    style: const TextStyle(color: Color(0xFF2563EB), fontSize: 11),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'This facility is already registered in the masterlist. Tap "Use Selected Institution" below to link this doctor without submitting duplicates.',
                                    style: TextStyle(color: Color(0xFF1E3A8A), fontSize: 11, fontStyle: FontStyle.italic),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // AUTO-FILL DIRECTORY DROPDOWN LIST
                    if (_showDropdown && _detectedMatches.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF93C5FD)),
                          boxShadow: const [
                            BoxShadow(color: Color(0x12000000), blurRadius: 8, offset: Offset(0, 3)),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: const BoxDecoration(
                                color: Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.vertical(top: Radius.circular(7)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.travel_explore_rounded, color: Color(0xFF2563EB), size: 14),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Directory Facilities (${_detectedMatches.length} Found - Tap to Select):',
                                      style: const TextStyle(color: Color(0xFF1E40AF), fontSize: 11, fontWeight: FontWeight.bold),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => setState(() => _showDropdown = false),
                                    child: const Icon(Icons.close_rounded, size: 14, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 240),
                              child: Scrollbar(
                                controller: _matchesScrollController,
                                thumbVisibility: true,
                                child: ListView.separated(
                                controller: _matchesScrollController,
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                itemCount: _detectedMatches.length,
                                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                                itemBuilder: (ctx, idx) {
                                  final item = _detectedMatches[idx];
                                  final inst = item.institution;
                                  final isApproved = inst.isApproved;

                                  return InkWell(
                                    onTap: () => _selectFromDirectory(inst, item),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.local_hospital_rounded, size: 16, color: Color(0xFF0066FF)),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  LocationResolver.resolveInstitutionDisplayName(inst),
                                                  style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12, fontWeight: FontWeight.w600),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                if (item.formattedLocation.isNotEmpty)
                                                  Text(
                                                    item.formattedLocation,
                                                    style: const TextStyle(color: Color(0xFF64748B), fontSize: 10.5),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isApproved ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: isApproved ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A)),
                                            ),
                                            child: Text(
                                              isApproved ? 'Approved' : 'Pending',
                                              style: TextStyle(
                                                color: isApproved ? const Color(0xFF059669) : const Color(0xFFD97706),
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    // MANDATORY CERTIFICATION CHECKBOX: ONLY pops up if the encoded institution
                    // has been verified to be completely UNIQUE with ZERO duplicates or similarities in directory!
                    if (_isCertifiedCheckboxVisible) ...[
                      const SizedBox(height: 8),
                      // 1. Unique Facility Verification Banner
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFBBF7D0)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.verified_outlined, size: 15, color: Color(0xFF16A34A)),
                            SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                '✓ Unique Facility Name Verified. No matching duplicates or similarities found in directory.',
                                style: TextStyle(color: Color(0xFF166534), fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),

                      // 2. Certification Checkbox Pop-Up
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: _isCertifiedNotInDirectory ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _isCertifiedNotInDirectory ? const Color(0xFF22C55E) : const Color(0xFFCBD5E1),
                            width: _isCertifiedNotInDirectory ? 1.5 : 1.0,
                          ),
                          boxShadow: _isCertifiedNotInDirectory
                              ? [
                                  BoxShadow(
                                    color: const Color(0xFF22C55E).withOpacity(0.12),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _isCertifiedNotInDirectory = !_isCertifiedNotInDirectory;
                            });
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: Checkbox(
                                    value: _isCertifiedNotInDirectory,
                                    activeColor: const Color(0xFF16A34A),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                    onChanged: (val) {
                                      setState(() {
                                        _isCertifiedNotInDirectory = val ?? false;
                                      });
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Certify Encoded Institution Accuracy',
                                      style: TextStyle(
                                        color: Color(0xFF0F172A),
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    const Text(
                                      'This certifies that this institution which is not in the directory is accurate and active for coverage.',
                                      style: TextStyle(
                                        color: Color(0xFF334155),
                                        fontSize: 11,
                                        height: 1.3,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _isCertifiedNotInDirectory
                                          ? '✓ Certified accurate & active for coverage. Location fields unlocked for encoding.'
                                          : 'Mandatory: Check this box to certify accuracy and unlock Region, Province, and City.',
                                      style: TextStyle(
                                        color: _isCertifiedNotInDirectory ? const Color(0xFF15803D) : const Color(0xFF64748B),
                                        fontSize: 10.5,
                                        fontWeight: _isCertifiedNotInDirectory ? FontWeight.w600 : FontWeight.normal,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    // --------------------------------------------------------
                    // STEP 3: LOCATION DETAILS
                    // --------------------------------------------------------
                    Row(
                      children: [
                        Icon(
                          Icons.place_outlined,
                          size: 15,
                          color: _isLocationUnlocked ? const Color(0xFF0B192C) : const Color(0xFF94A3B8),
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Step 3: Location Details *',
                          style: TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.bold),
                        ),
                        if (_selectedExistingInstitution != null) ...[
                          const SizedBox(width: 6),
                          const Expanded(
                            child: Text(
                              '(Selected facility location)',
                              style: TextStyle(color: Color(0xFF2563EB), fontSize: 11, fontWeight: FontWeight.w500),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!_isLocationUnlocked && _detectedMatches.isNotEmpty && _selectedExistingInstitution == null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 14, color: Color(0xFF64748B)),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Location details are disabled while matching facilities are detected. Tap a facility from the dropdown above to use it directly, or refine the name to propose a distinct facility.',
                                style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),

                    // Region Selector
                    InkWell(
                      key: const Key('propose_inst_region_picker'),
                      onTap: !_isLocationUnlocked
                          ? null
                          : () async {
                              final picked = await _showRegionPicker(context, _selectedRegion);
                              if (picked != null) {
                                final isNoRegion = picked.trim().toLowerCase() == 'no region' ||
                                    LocationResolver.resolveRegionId(picked) == '2000000000';
                                setState(() {
                                  _selectedRegion = picked;
                                  if (isNoRegion) {
                                    // Match ERPNext PSGC tree 1:1: NO REGION -> NO PROVINCE -> NO CITY -> NO BARANGAY
                                    _selectedProvince = 'NO PROVINCE';
                                    _selectedCity = 'NO CITY';
                                    _selectedBarangay = 'NO BARANGAY';
                                  } else if (_selectedProvince != null) {
                                    final allowed = LocationResolver.getProvincesForRegion(picked);
                                    if (!allowed.contains(_selectedProvince)) {
                                      _selectedProvince = null;
                                      _selectedCity = null;
                                      _selectedBarangay = null;
                                    }
                                  }
                                });
                              }
                            },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: !_isLocationUnlocked ? const Color(0xFFF8FAFC) : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.public_outlined,
                              color: !_isLocationUnlocked ? const Color(0xFF94A3B8) : const Color(0xFF0B192C),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (_selectedRegion != null && _selectedRegion!.isNotEmpty)
                                    ? _selectedRegion!
                                    : 'Select Region (or select Province below)',
                                style: TextStyle(
                                  color: (_selectedRegion != null && _selectedRegion!.isNotEmpty)
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF94A3B8),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              color: !_isLocationUnlocked ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Province Selector
                    InkWell(
                      key: const Key('propose_inst_province_picker'),
                      onTap: !_isLocationUnlocked
                          ? null
                          : () async {
                              final picked = await _showProvincePicker(context, _selectedProvince, regionFilter: _selectedRegion);
                              if (picked != null) {
                                final isNoProv = picked.trim().toLowerCase() == 'no province' ||
                                    LocationResolver.resolveProvinceId(picked) == '2000700000';
                                setState(() {
                                  _selectedProvince = picked;
                                  if (isNoProv) {
                                    _selectedRegion = 'NO REGION';
                                    _selectedCity = 'NO CITY';
                                    _selectedBarangay = 'NO BARANGAY';
                                  } else {
                                    _selectedCity = null;
                                    _selectedBarangay = null;
                                    final autoReg = LocationResolver.resolveRegionFromProvince(picked);
                                    if (autoReg.isNotEmpty) _selectedRegion = autoReg;
                                  }
                                });
                              }
                            },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: !_isLocationUnlocked ? const Color(0xFFF8FAFC) : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.map_outlined,
                              color: !_isLocationUnlocked ? const Color(0xFF94A3B8) : const Color(0xFF0B192C),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (_selectedProvince != null && _selectedProvince!.isNotEmpty)
                                    ? _selectedProvince!
                                    : 'Select Province *',
                                style: TextStyle(
                                  color: (_selectedProvince != null && _selectedProvince!.isNotEmpty)
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF94A3B8),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              color: !_isLocationUnlocked ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // City Selector
                    InkWell(
                      key: const Key('propose_inst_city_picker'),
                      onTap: !_isLocationUnlocked
                          ? null
                          : () async {
                              final picked = await _showCityPicker(context, _selectedCity, provinceFilter: _selectedProvince);
                              if (picked != null) {
                                final isNoCity = picked.trim().toLowerCase() == 'no city' ||
                                    LocationResolver.resolveCityId(picked, null, _selectedProvince) == '2090101000';
                                setState(() {
                                  _selectedCity = picked;
                                  if (isNoCity) {
                                    _selectedRegion = 'NO REGION';
                                    _selectedProvince = 'NO PROVINCE';
                                    _selectedBarangay = 'NO BARANGAY';
                                  } else {
                                    _selectedBarangay = null;
                                    if (_selectedProvince == null || _selectedProvince!.isEmpty) {
                                      final autoProv = LocationResolver.resolveProvinceFromCity(picked);
                                      if (autoProv != null) {
                                        _selectedProvince = autoProv;
                                        final autoReg = LocationResolver.resolveRegionFromProvince(autoProv);
                                        if (autoReg.isNotEmpty) _selectedRegion = autoReg;
                                      }
                                    }
                                  }
                                });
                                if (!isNoCity) {
                                  unawaited(_prefetchBarangaysForSelectedCity(picked, province: _selectedProvince));
                                }
                              }
                            },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: !_isLocationUnlocked ? const Color(0xFFF8FAFC) : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.location_city_outlined,
                              color: !_isLocationUnlocked ? const Color(0xFF94A3B8) : const Color(0xFF0B192C),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (_selectedCity != null && _selectedCity!.isNotEmpty)
                                    ? _selectedCity!
                                    : 'Select City / Municipality *',
                                style: TextStyle(
                                  color: (_selectedCity != null && _selectedCity!.isNotEmpty)
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF94A3B8),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              color: !_isLocationUnlocked ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Barangay Selector (1:1 with ERPNext PSGC Location tree / Institution.barangay_name)
                    InkWell(
                      key: const Key('propose_inst_barangay_picker'),
                      onTap: (!_isLocationUnlocked || _selectedCity == null || _selectedCity!.trim().isEmpty)
                          ? null
                          : () async {
                              final picked = await _showBarangayPicker(
                                context,
                                _selectedBarangay,
                                cityFilter: _selectedCity!,
                                provinceFilter: _selectedProvince,
                              );
                              if (picked != null) {
                                setState(() => _selectedBarangay = picked);
                              }
                            },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: (!_isLocationUnlocked || _selectedCity == null || _selectedCity!.trim().isEmpty)
                              ? const Color(0xFFF8FAFC)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.signpost_outlined,
                              color: (!_isLocationUnlocked || _selectedCity == null || _selectedCity!.trim().isEmpty)
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF0B192C),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (_selectedBarangay != null && _selectedBarangay!.isNotEmpty)
                                    ? _selectedBarangay!
                                    : (_isLoadingBarangays
                                        ? 'Loading Barangays...'
                                        : 'Select Barangay (Optional)'),
                                style: TextStyle(
                                  color: (_selectedBarangay != null && _selectedBarangay!.isNotEmpty)
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF94A3B8),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (_isLoadingBarangays)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0066FF)),
                              )
                            else
                              Icon(
                                Icons.arrow_drop_down,
                                color: (!_isLocationUnlocked || _selectedCity == null || _selectedCity!.trim().isEmpty)
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Street Address (Optional)
                    TextFormField(
                      controller: _addressCtrl,
                      enabled: _isLocationUnlocked,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Street Address / Building (Optional)',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                        prefixIcon: Icon(
                          Icons.home_work_outlined,
                          color: _isLocationUnlocked ? const Color(0xFF0B192C) : const Color(0xFF94A3B8),
                          size: 18,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        filled: true,
                        fillColor: !_isLocationUnlocked ? const Color(0xFFF8FAFC) : Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                    ),
                  ],
                ),
              ),

              // Bottom Actions
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _isSaving ? null : () => Navigator.pop(context),
                      child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: ElevatedButton(
                        key: const Key('propose_inst_submit_btn'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _canSubmit
                              ? (_selectedExistingInstitution != null ? const Color(0xFF1E3E62) : const Color(0xFF0B192C))
                              : const Color(0xFF94A3B8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                        onPressed: _canSubmit ? _submit : null,
                        child: _isSaving
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : Text(
                                _selectedExistingInstitution != null
                                    ? 'Use Selected Institution'
                                    : (_detectedMatches.isNotEmpty && _selectedExistingInstitution == null
                                        ? 'Select from Suggestions Above'
                                        : 'Submit for Approval'),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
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

  Future<String?> _showRegionPicker(BuildContext context, String? current) async {
    final searchCtrl = TextEditingController();
    final allRegions = LocationResolver.getRegions();
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDlgState) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filtered = q.isEmpty ? allRegions : allRegions.where((r) => r.toLowerCase().contains(q)).toList();
          return AlertDialog(
            title: const Text('Select Region', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            content: SizedBox(
              width: double.maxFinite,
              height: 380,
              child: Column(
                children: [
                  TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search region...',
                      prefixIcon: Icon(Icons.search, size: 20),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onChanged: (_) => setDlgState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final reg = filtered[i];
                        return ListTile(
                          dense: true,
                          title: Text(reg),
                          trailing: reg == current ? const Icon(Icons.check, color: Color(0xFF0066FF)) : null,
                          onTap: () => Navigator.pop(dialogCtx, reg),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<String?> _showProvincePicker(BuildContext context, String? current, {String? regionFilter}) async {
    final searchCtrl = TextEditingController();
    final allProvinces = LocationResolver.getProvincesForRegion(regionFilter);
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDlgState) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filtered = q.isEmpty ? allProvinces : allProvinces.where((p) => p.toLowerCase().contains(q)).toList();
          return AlertDialog(
            title: Text(
              regionFilter != null && regionFilter.isNotEmpty ? 'Select Province ($regionFilter)' : 'Select Province',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            content: SizedBox(
              width: double.maxFinite,
              height: 380,
              child: Column(
                children: [
                  TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search province...',
                      prefixIcon: Icon(Icons.search, size: 20),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onChanged: (_) => setDlgState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final prov = filtered[i];
                        return ListTile(
                          dense: true,
                          title: Text(prov),
                          trailing: prov == current ? const Icon(Icons.check, color: Color(0xFF0066FF)) : null,
                          onTap: () => Navigator.pop(dialogCtx, prov),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<String?> _showCityPicker(BuildContext context, String? current, {String? provinceFilter}) async {
    final searchCtrl = TextEditingController();
    final cities = LocationResolver.getCitiesForProvince(provinceFilter);
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDlgState) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filtered = q.isEmpty ? cities : cities.where((c) => c.toLowerCase().contains(q)).toList();
          return AlertDialog(
            title: Text(
              provinceFilter != null && provinceFilter.isNotEmpty ? 'Select City ($provinceFilter)' : 'Select City / Municipality',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            content: SizedBox(
              width: double.maxFinite,
              height: 380,
              child: Column(
                children: [
                  TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search city or municipality...',
                      prefixIcon: Icon(Icons.search, size: 20),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onChanged: (_) => setDlgState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('No matching PSGC city found in this province', style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                                const SizedBox(height: 12),
                                if (searchCtrl.text.trim().isNotEmpty)
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                                    onPressed: () => Navigator.pop(dialogCtx, searchCtrl.text.trim()),
                                    child: Text('Use "${searchCtrl.text.trim()}"', style: const TextStyle(color: Colors.white, fontSize: 12)),
                                  ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final city = filtered[i];
                              return ListTile(
                                dense: true,
                                title: Text(city),
                                trailing: city == current ? const Icon(Icons.check, color: Color(0xFF0066FF)) : null,
                                onTap: () => Navigator.pop(dialogCtx, city),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<String?> _showBarangayPicker(
    BuildContext context,
    String? current, {
    required String cityFilter,
    String? provinceFilter,
  }) async {
    final searchCtrl = TextEditingController();
    final api = Provider.of<ApiService>(context, listen: false);
    List<String> barangays = LocationResolver.getBarangaysForCity(cityFilter, provinceFilter: provinceFilter);
    if (barangays.isEmpty) {
      barangays = await api.fetchPsgcBarangaysForCity(cityFilter, provinceFilter: provinceFilter);
    }
    if (!context.mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDlgState) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filtered = q.isEmpty ? barangays : barangays.where((b) => b.toLowerCase().contains(q)).toList();
          return AlertDialog(
            title: Text(
              'Select Barangay ($cityFilter)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            content: SizedBox(
              width: double.maxFinite,
              height: 380,
              child: Column(
                children: [
                  TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search barangay...',
                      prefixIcon: Icon(Icons.search, size: 20),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onChanged: (_) => setDlgState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'No matching PSGC barangay found for this city',
                                  style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                                ),
                                const SizedBox(height: 12),
                                if (searchCtrl.text.trim().isNotEmpty)
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                                    onPressed: () => Navigator.pop(dialogCtx, searchCtrl.text.trim()),
                                    child: Text('Use "${searchCtrl.text.trim()}"', style: const TextStyle(color: Colors.white, fontSize: 12)),
                                  ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final brgy = filtered[i];
                              return ListTile(
                                dense: true,
                                title: Text(brgy),
                                trailing: brgy == current ? const Icon(Icons.check, color: Color(0xFF0066FF)) : null,
                                onTap: () => Navigator.pop(dialogCtx, brgy),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
