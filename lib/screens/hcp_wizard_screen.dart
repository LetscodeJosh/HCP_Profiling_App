import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import '../app_config.dart';
import '../constants/dental_privacy_consent.dart';
import '../models/hcp.dart';
import '../models/hcp_account.dart';
import '../models/local_submission_draft.dart';
import '../models/submission.dart';
import '../models/lookup_models.dart';
import '../services/api_service.dart';
import '../services/app_logger.dart';
import '../services/data_sanitizer.dart';
import '../services/geotag_service.dart';
import '../services/hcp_practice_resolver.dart';
import 'doctor_account_screen.dart';
import 'components/propose_institution_dialog.dart';
import 'components/remap_institution_dialog.dart';
import '../services/doctor_match_engine.dart';

class HcpWizardScreen extends StatefulWidget {
  final Hcp? doctor;
  final bool isNewDoctor;
  final HcpProfileSubmission? existingSubmission;
  final bool isResubmission;
  final LocalSubmissionDraft? localDraft;

  const HcpWizardScreen({
    Key? key,
    this.doctor,
    this.isNewDoctor = false,
    this.existingSubmission,
    this.isResubmission = false,
    this.localDraft,
  }) : super(key: key);

  @override
  State<HcpWizardScreen> createState() => _HcpWizardScreenState();
}

class _HcpWizardScreenState extends State<HcpWizardScreen> {
  int _currentStep = 0;
  bool _isLoading = false;

  // Local-First Draft State (saved strictly on-device until submitted for approval or processing)
  String? _activeLocalDraftId;
  String? _savedLocalConsentSignature;
  String? _lastDraftSavedAt;
  bool _isSavingDraft = false;
  static const String _incompleteDraftWarningMessage =
      'This form is incomplete and you will not be able to submit. Complete it first.';

  bool _hasBeenSubmitted = false;
  bool _consentPhotoExplicitlyRemoved = false;
  DuplicateDraftSubmissionMatch? _alreadySubmittedDuplicate;
  bool _hasShownDuplicateDraftDialog = false;
  bool _hasShownIncompleteDraftNotification = false;
  bool _incompleteDraftBannerExpanded = true;

  bool get _canShowSaveDraftButton => !widget.isResubmission && !_hasBeenSubmitted;
  bool get _isLocalDraftSession => widget.localDraft != null || _activeLocalDraftId != null;

  // Step 1: Consent State
  bool _consentGiven = false;
  // Dental App Exclusive Step 1 Consent State (Betadine URT Dental HCP Profiling & Engagement Program)
  bool? _dentalConsentChoice;
  final Set<String> _dentalPromoChannels = {};
  bool _dentalOptOutPromo = false;
  late String _dentalConsentDate;
  final ValueNotifier<List<Offset>> _signaturePoints = ValueNotifier<List<Offset>>([]);
  final ValueNotifier<bool> _isSigningNotifier = ValueNotifier<bool>(false);
  final ScrollController _step1ScrollController = ScrollController();
  bool _isDisposed = false;
  XFile? _consentPhotoFile;
  Uint8List? _consentPhotoBytes;
  String? _existingConsentPhotoUrl;
  Future<void>? _draftMediaLoadFuture;

  bool get _hasConsentPhoto =>
      (_consentPhotoBytes != null && _consentPhotoBytes!.isNotEmpty) ||
      (!_consentPhotoExplicitlyRemoved &&
          _existingConsentPhotoUrl != null &&
          _existingConsentPhotoUrl!.trim().isNotEmpty);
  // Silent background geotagging captured automatically when Step 1 confirmation checkbox is ticked
  SubmissionGeotag? _capturedGeotag;
  Future<SubmissionGeotag?>? _pendingGeotagFuture;
  int _geotagGeneration = 0;

  // Step 2: Doctor Info State
  Hcp? _selectedDoctor;
  bool _isCreatingNewDoctor = false;
  String? _doctorPhotoUrl;
  Uint8List? _doctorPhotoBytes;
  late TextEditingController _hcpFullNameController;
  late TextEditingController _firstNameController;
  late TextEditingController _middleNameController;
  late TextEditingController _lastNameController;
  late TextEditingController _birthDateController;
  late TextEditingController _prcNumberController;
  String _initialPrcNumber = '';
  String? _selectedHcpType;
  String _selectedPractice = 'Dispensing';
  List<String> _hcpPracticeOptions =
      List<String>.from(HcpPracticeResolver.defaultFallbackOptions);
  final List<SubmissionSpecialty> _selectedSpecialties = [];
  final List<SubmissionWorkplace> _selectedWorkplaces = [];
  final List<SubmissionContact> _contacts = [];
  String? _liveRejectionRemarks;
  String? _liveRejectedBy;

  // Smart Doctor Recognizer & Suggestion Engine State
  List<HcpDoctorMatchResult> _detectedDoctorMatches = [];
  bool _showDoctorSuggestions = false;
  Timer? _doctorSearchDebounce;

  // Step 3: Survey State
  final Map<String, String> _surveyAnswers = {};
  final Map<String, String> _surveyQuestionTextMap = {};
  String _selectedProgram = '';
  List<String> _programs = [];
  bool _surveyValidationAttempted = false;

  // Others Tab State
  late TextEditingController _territoryManagerController;
  String _selectedTerritory = '';
  String _applicationStatus = 'Not Applied';

  // Lookups
  List<Hcp> _allDoctors = [];
  List<Institution> _institutions = [];
  List<Specialization> _specializations = [];
  List<HcpType> _hcpTypes = [];
  List<HcpSurveyTemplate> _allSurveyTemplates = [];
  List<HcpSurveyTemplate> _matchingSurveyTemplates = [];
  HcpSurveyTemplate? _activeSurvey;

  @override
  void initState() {
    super.initState();
    if (widget.localDraft != null) {
      final draft = widget.localDraft!;
      final sub = draft.submission;
      _activeLocalDraftId = draft.draftId;
      _lastDraftSavedAt = draft.updatedAt;
      _savedLocalConsentSignature = sub.consentSignature;
      _isCreatingNewDoctor = draft.isNewDoctor;
      _consentGiven = sub.consentPrivacyUnderstood;
      _capturedGeotag = sub.geotag;
      _selectedHcpType = sub.hcpType ?? 'HCP-TYPE-01';
      _selectedPractice = sub.hcpPractice ?? 'Dispensing';
      if (sub.accountOrProgram != null && sub.accountOrProgram!.isNotEmpty) {
        _selectedProgram = sub.accountOrProgram!;
      } else if (draft.program.isNotEmpty) {
        _selectedProgram = draft.program;
      }
      if (sub.territory != null && sub.territory!.isNotEmpty) {
        _selectedTerritory = sub.territory!;
      }
      _territoryManagerController = TextEditingController(text: sub.salesPerson ?? '');
      final rawFull = (sub.hcpFullName ?? '').trim();
      final computedName = '${sub.firstName ?? ''} ${sub.lastName ?? ''}'.trim();
      _hcpFullNameController = TextEditingController(
        text: (rawFull.isNotEmpty && !rawFull.startsWith('Untitled Draft')) ? rawFull : computedName,
      );
      _firstNameController = TextEditingController(text: sub.firstName ?? '');
      _middleNameController = TextEditingController(
        text: (sub.middleName != null && sub.middleName != '-') ? sub.middleName! : '',
      );
      _lastNameController = TextEditingController(text: sub.lastName ?? '');
      _birthDateController = TextEditingController(text: sub.birthDate ?? '');
      _prcNumberController = TextEditingController(text: sub.prcNumber ?? '');
      _initialPrcNumber = (sub.prcNumber ?? '').trim();
      _existingConsentPhotoUrl = sub.consentPhoto;
      _doctorPhotoUrl = sub.hcpPhoto;

      _selectedSpecialties.addAll(sub.specialties);
      _selectedWorkplaces.addAll(sub.workplaces);
      _contacts.addAll(sub.contacts);

      for (final ans in sub.answers) {
        final qId = ans.surveyQuestion.trim().isNotEmpty ? ans.surveyQuestion.trim() : ans.questionText.trim();
        if (qId.isNotEmpty && SubmissionAnswer.isAnswerPopulated(ans.answer)) {
          _surveyAnswers[qId] = ans.answer;
          if (ans.questionText.trim().isNotEmpty) {
            _surveyQuestionTextMap[qId] = ans.questionText.trim();
          }
        }
      }

      final restoredOffsets = draft.decodeSignatureOffsets();
      if (restoredOffsets.isNotEmpty) {
        _signaturePoints.value = restoredOffsets;
      }

      if (!draft.isNewDoctor && sub.hcpName.isNotEmpty) {
        _selectedDoctor = Hcp(
          name: sub.hcpName,
          firstName: sub.firstName ?? '',
          middleName: sub.middleName,
          lastName: sub.lastName ?? '',
          prcNumber: sub.prcNumber,
          hcpType: sub.hcpType ?? '',
          hcpPractice: sub.hcpPractice ?? 'Dispensing',
        );
      } else if (!draft.isNewDoctor && sub.hcpName.isEmpty) {
        // Heal drafts saved before picking an existing doctor ID so Review submit is never deadlocked.
        _isCreatingNewDoctor = true;
      }

      _currentStep = draft.lastStep.clamp(0, 3);

      // Hydrate locally saved consent/doctor photos asynchronously from local storage,
      // exposing a Completer so _submitForm / _saveDraftLocally never race ahead of media reads.
      final mediaCompleter = Completer<void>();
      _draftMediaLoadFuture = mediaCompleter.future;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          if (!mounted) return;
          final api = Provider.of<ApiService>(context, listen: false);
          final media = await api.readLocalDraftMedia(draft);
          if (!mounted) return;
          if (media.consentPhotoBytes != null || media.doctorPhotoBytes != null) {
            setState(() {
              if (media.consentPhotoBytes != null && _consentPhotoBytes == null && !_consentPhotoExplicitlyRemoved) {
                _consentPhotoBytes = media.consentPhotoBytes;
              }
              if (media.doctorPhotoBytes != null && _doctorPhotoBytes == null) {
                _doctorPhotoBytes = media.doctorPhotoBytes;
              }
            });
          }
        } catch (e) {
          AppLogger.d('HcpWizard', 'Local draft media hydrate notice: $e');
        } finally {
          if (!mediaCompleter.isCompleted) {
            mediaCompleter.complete();
          }
        }
      });
    } else if (widget.isResubmission && widget.existingSubmission != null) {
      final sub = widget.existingSubmission!;
      _liveRejectionRemarks = sub.rejectionRemarks;
      _liveRejectedBy = sub.rejectedBy;

      // Ensure comments are fetched dynamically if not already populated on the submission object
      if ((_liveRejectionRemarks == null || _liveRejectionRemarks!.trim().isEmpty) &&
          sub.name != null &&
          sub.name!.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final api = Provider.of<ApiService>(context, listen: false);
          api.fetchSubmissionComments(sub.name!).then((comments) {
            if (comments.isNotEmpty && mounted) {
              final latest = comments.first;
              setState(() {
                _liveRejectionRemarks = latest['content']?.toString() ?? '';
                _liveRejectedBy = latest['comment_by']?.toString() ?? latest['owner']?.toString();
              });
            }
          }).catchError((_) {});
        });
      }

      final bool isNew = sub.profileAction == 'New HCP' || sub.hcpName.isEmpty;
      _isCreatingNewDoctor = isNew;
      _consentGiven = true;
      _capturedGeotag = sub.geotag;
      _selectedHcpType = sub.hcpType ?? 'HCP-TYPE-01';
      _selectedPractice = sub.hcpPractice ?? 'Dispensing';
      if (sub.accountOrProgram != null && sub.accountOrProgram!.isNotEmpty) {
        _selectedProgram = sub.accountOrProgram!;
      }
      if (sub.territory != null && sub.territory!.isNotEmpty) {
        _selectedTerritory = sub.territory!;
      }
      _territoryManagerController = TextEditingController(text: sub.salesPerson ?? '');
      _hcpFullNameController = TextEditingController(
        text: (sub.hcpFullName != null && sub.hcpFullName!.isNotEmpty)
            ? sub.hcpFullName!
            : '${sub.firstName ?? ''} ${sub.lastName ?? ''}'.trim(),
      );
      _firstNameController = TextEditingController(text: sub.firstName ?? '');
      _middleNameController = TextEditingController(
        text: (sub.middleName != null && sub.middleName != '-') ? sub.middleName! : '',
      );
      _lastNameController = TextEditingController(text: sub.lastName ?? '');
      _birthDateController = TextEditingController(text: sub.birthDate ?? '');
      _prcNumberController = TextEditingController(text: sub.prcNumber ?? '');
      _initialPrcNumber = (sub.prcNumber ?? '').trim();
      _existingConsentPhotoUrl = sub.consentPhoto;
      _doctorPhotoUrl = sub.hcpPhoto;

      _selectedSpecialties.addAll(sub.specialties);
      _selectedWorkplaces.addAll(sub.workplaces);
      _contacts.addAll(sub.contacts);

      for (final ans in sub.answers) {
        final qId = ans.surveyQuestion.trim().isNotEmpty ? ans.surveyQuestion.trim() : ans.questionText.trim();
        if (qId.isNotEmpty && SubmissionAnswer.isAnswerPopulated(ans.answer)) {
          _surveyAnswers[qId] = ans.answer;
          if (ans.questionText.trim().isNotEmpty) {
            _surveyQuestionTextMap[qId] = ans.questionText.trim();
          }
        }
      }

      if (!isNew && sub.hcpName.isNotEmpty) {
        _selectedDoctor = Hcp(
          name: sub.hcpName,
          firstName: sub.firstName ?? '',
          middleName: sub.middleName,
          lastName: sub.lastName ?? '',
          prcNumber: sub.prcNumber,
          hcpType: sub.hcpType ?? '',
          hcpPractice: sub.hcpPractice ?? 'Dispensing',
        );
      }

      _currentStep = 1;
    } else if (widget.isNewDoctor) {
      _selectedDoctor = null;
      _isCreatingNewDoctor = true;
      _selectedHcpType = 'HCP-TYPE-01';
      _selectedPractice = 'Dispensing';
      _territoryManagerController = TextEditingController();
      _hcpFullNameController = TextEditingController();
      _firstNameController = TextEditingController();
      _middleNameController = TextEditingController();
      _lastNameController = TextEditingController();
      _birthDateController = TextEditingController();
      _prcNumberController = TextEditingController();
      _initialPrcNumber = '';
    } else {
      _selectedDoctor = widget.doctor;
      _isCreatingNewDoctor = false;
      _selectedHcpType = widget.doctor?.hcpType;
      _selectedPractice = widget.doctor?.hcpPractice ?? 'Both';
      _territoryManagerController = TextEditingController();
      _hcpFullNameController = TextEditingController(
        text: widget.doctor != null ? '${widget.doctor!.firstName} ${widget.doctor!.middleName != null && widget.doctor!.middleName != '-' ? widget.doctor!.middleName! + ' ' : ''}${widget.doctor!.lastName}' : '',
      );
      _firstNameController = TextEditingController(text: widget.doctor?.firstName ?? '');
      _middleNameController = TextEditingController(text: widget.doctor?.middleName ?? '');
      _lastNameController = TextEditingController(text: widget.doctor?.lastName ?? '');
      _birthDateController = TextEditingController(text: widget.doctor?.birthDate ?? '');
      _prcNumberController = TextEditingController(text: widget.doctor?.prcNumber ?? '');
      _initialPrcNumber = (widget.doctor?.prcNumber ?? '').trim();

      if (widget.doctor != null) {
        _prepopulateDoctorData(widget.doctor!);
      }
    }

    _initDentalConsentControllers();
    _loadLookups();
  }

  static String _formatConsentDate(DateTime dt) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  void _initDentalConsentControllers() {
    final existingDental = DentalConsentData.tryParseFromChangesJson(
      widget.localDraft?.submission.changesJson ?? widget.existingSubmission?.changesJson,
    );
    if (existingDental != null &&
        existingDental.prcNumber.trim().isNotEmpty &&
        _prcNumberController.text.trim().isEmpty) {
      _prcNumberController.text = existingDental.prcNumber.trim();
      _initialPrcNumber = existingDental.prcNumber.trim();
    }
    _dentalConsentDate = (existingDental?.consentDate.isNotEmpty ?? false)
        ? existingDental!.consentDate
        : _formatConsentDate(DateTime.now());

    final existingSub = widget.localDraft?.submission ?? widget.existingSubmission;
    if (existingDental != null) {
      _dentalConsentChoice = existingDental.consentGiven;
      _dentalOptOutPromo = existingDental.optOutPromotional;
      _dentalPromoChannels
        ..clear()
        ..addAll(existingDental.promotionalChannels);
    } else if ((widget.isResubmission || widget.localDraft != null) && _consentGiven) {
      _dentalConsentChoice = true;
    }

    // Prefer authoritative top-level ERPNext Check fields when present on the submission
    if (existingSub != null && existingSub.hasAnyPromotionalOptField) {
      _dentalOptOutPromo = existingSub.optNoThanks;
      _dentalPromoChannels
        ..clear()
        ..addAll(
          DentalConsentData.channelsFromOptFlags(
            optInPerson: existingSub.optInPerson,
            optEmail: existingSub.optEmail,
            optTelephone: existingSub.optTelephone,
            optSms: existingSub.optSms,
            optNoThanks: existingSub.optNoThanks,
          ),
        );
    }
  }

  void _triggerSilentGeotagCapture() {
    final int gen = ++_geotagGeneration;
    final apiService = Provider.of<ApiService>(context, listen: false);
    final bool isOffline = apiService.isOffline;

    // 1. Instant (<50ms) last-known GPS capture so fast offline/indoor submissions never miss coordinates
    unawaited(
      GeotagService.captureLastKnownGeotag(isOffline: isOffline).then((lastKnown) {
        if (!mounted || !_consentGiven || gen != _geotagGeneration) return;
        if (_capturedGeotag == null && lastKnown != null) {
          _capturedGeotag = lastKnown;
        }
      }).catchError((_) {}),
    );

    // 2. Live GPS fix (and online address resolution) upgrades the provisional tag when available
    final fut = GeotagService.captureCurrentGeotag(isOffline: isOffline);
    _pendingGeotagFuture = fut;
    unawaited(
      fut.then((tag) {
        if (!mounted || !_consentGiven || gen != _geotagGeneration) return;
        if (tag != null) {
          _capturedGeotag = tag;
        }
      }).catchError((_) {}),
    );
  }

  @override
  void dispose() {
    _isDisposed = true;
    _geotagGeneration++;
    _doctorSearchDebounce?.cancel();
    _prcNumberController.dispose();
    _signaturePoints.dispose();
    _isSigningNotifier.dispose();
    _step1ScrollController.dispose();
    super.dispose();
  }

  void _syncFullName() {
    final fn = DataSanitizer.cleanTrimProper(_firstNameController.text);
    final mn = DataSanitizer.cleanTrimProper(_middleNameController.text);
    final ln = DataSanitizer.cleanTrimProper(_lastNameController.text);
    final parts = [
      if (fn.isNotEmpty) fn,
      if (mn.isNotEmpty && mn != '-') mn,
      if (ln.isNotEmpty) ln,
    ];
    _hcpFullNameController.text = parts.join(' ');
    if (_isLocalDraftSession && mounted) {
      setState(() {});
    }
  }

  void _onDoctorNameChanged() {
    _doctorSearchDebounce?.cancel();
    _doctorSearchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      final fn = _firstNameController.text.trim();
      final mn = _middleNameController.text.trim();
      final ln = _lastNameController.text.trim();

      final combined = '$fn $mn $ln'.trim();
      if (combined.length < 2) {
        if (_detectedDoctorMatches.isNotEmpty || _showDoctorSuggestions) {
          setState(() {
            _detectedDoctorMatches = [];
            _showDoctorSuggestions = false;
          });
        }
        return;
      }

      final matches = HcpDoctorMatchEngine.searchDoctorMatches(
        firstName: fn,
        middleName: mn,
        lastName: ln,
        allDoctors: _allDoctors,
        specializations: _specializations,
        institutions: _institutions,
        limit: 8,
      );

      setState(() {
        _detectedDoctorMatches = matches;
        _showDoctorSuggestions = matches.isNotEmpty;
      });
    });
  }

  void _selectSuggestedDoctor(Hcp doc) {
    setState(() {
      _selectedDoctor = doc;
      _isCreatingNewDoctor = false;
      _showDoctorSuggestions = false;
      _detectedDoctorMatches = [];
      _prepopulateDoctorData(doc);
    });

    if (mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.verified_user_rounded, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Auto-populated details for Dr. ${doc.fullName} from HCP Masterlist!',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF16A34A),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
    }
  }

  void _setupForNewDoctor() {
    setState(() {
      _selectedDoctor = null;
      _isCreatingNewDoctor = true;
      _doctorPhotoUrl = null;
      _doctorPhotoBytes = null;

      _hcpFullNameController.text = '';
      _firstNameController.text = '';
      _middleNameController.text = '';
      _lastNameController.text = '';
      _birthDateController.text = '';
      _prcNumberController.text = '';
      _initialPrcNumber = '';
      _selectedHcpType = _hcpTypes.isNotEmpty ? _hcpTypes.first.name : 'HCP-TYPE-01';
      _selectedPractice = 'Dispensing';

      _selectedSpecialties.clear();
      _selectedWorkplaces.clear();
      _contacts.clear();
      _detectedDoctorMatches = [];
      _showDoctorSuggestions = false;
    });
  }

  void _resetToSearch() {
    setState(() {
      _selectedDoctor = null;
      _isCreatingNewDoctor = false;
      _doctorPhotoUrl = null;
      _doctorPhotoBytes = null;

      _hcpFullNameController.text = '';
      _firstNameController.text = '';
      _middleNameController.text = '';
      _lastNameController.text = '';
      _birthDateController.text = '';
      _prcNumberController.text = '';
      _initialPrcNumber = '';
      _selectedSpecialties.clear();
      _selectedWorkplaces.clear();
      _contacts.clear();
      _detectedDoctorMatches = [];
      _showDoctorSuggestions = false;
    });
  }

  Future<void> _prepopulateDoctorData(Hcp doctor) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    Hcp fullDoctor = doctor;
    if (doctor.name != null) {
      try {
        fullDoctor = await apiService.fetchDoctorDetail(doctor.name!);
      } catch (e) {
        AppLogger.d('HcpWizard', 'Error fetching doctor detail: $e');
      }
    }

    // Program-scoped preferred isolation:
    // Look up if this doctor already has an HCP Account under the active program
    final effectiveProg = (_selectedProgram.isNotEmpty && _selectedProgram != 'All')
        ? _selectedProgram
        : apiService.selectedProgram;
    HcpAccount? progAccount;
    if (doctor.name != null) {
      try {
        progAccount = await apiService.getAccountForDoctorAndProgram(doctor.name!, program: effectiveProg);
      } catch (_) {}
    }

    final Map<String, String> specLookup = {};
    for (var s in _specializations) {
      specLookup[s.name] = s.specialty;
    }

    final Map<String, String> instLookup = {};
    for (var inst in _institutions) {
      instLookup[inst.name] = inst.institutionName;
    }

    setState(() {
      _selectedSpecialties.clear();
      _selectedWorkplaces.clear();
      _contacts.clear();

      _doctorPhotoUrl = fullDoctor.hcpPhoto;
      _doctorPhotoBytes = null;

      _hcpFullNameController.text = '${fullDoctor.firstName} ${fullDoctor.middleName != null && fullDoctor.middleName != '-' ? fullDoctor.middleName! + ' ' : ''}${fullDoctor.lastName}'.trim();
      _firstNameController.text = fullDoctor.firstName;
      _middleNameController.text = (fullDoctor.middleName != null && fullDoctor.middleName != '-') ? fullDoctor.middleName! : '';
      _lastNameController.text = fullDoctor.lastName;
      _birthDateController.text = fullDoctor.birthDate ?? '';
      final resolvedPrc = (progAccount?.prcNumber != null && progAccount!.prcNumber!.trim().isNotEmpty)
          ? progAccount.prcNumber!.trim()
          : (fullDoctor.prcNumber?.trim() ?? '');
      _prcNumberController.text = resolvedPrc;
      _initialPrcNumber = resolvedPrc;
      _selectedHcpType = fullDoctor.hcpType.isNotEmpty
          ? LocationResolver.resolveHcpTypeId(fullDoctor.hcpType, _hcpTypes)
          : (_hcpTypes.isNotEmpty ? _hcpTypes.first.name : 'HCP-TYPE-01');
      _selectedPractice = fullDoctor.hcpPractice.isNotEmpty ? fullDoctor.hcpPractice : 'Dispensing';

      final acc = progAccount;
      if (fullDoctor.specialties.isNotEmpty) {
        final bool anyAccountPref = acc != null && fullDoctor.specialties.any((spec) {
          final sId = LocationResolver.resolveSpecialtyId(spec.hcpSpecialty, _specializations);
          return (acc.specialty == sId || acc.specialty == spec.hcpSpecialty ||
              acc.specialties.any((as) => (as.preferred || as.isPrimary) &&
                  (as.hcpSpecialty == spec.hcpSpecialty || as.hcpSpecialty == sId || as.specialty == spec.hcpSpecialty)));
        });

        for (int i = 0; i < fullDoctor.specialties.length; i++) {
          final spec = fullDoctor.specialties[i];
          final specTitle = LocationResolver.resolveSpecialtyName(spec.hcpSpecialty, _specializations);
          final subSpecTitle = spec.subSpecialty != null ? LocationResolver.resolveSpecialtyName(spec.subSpecialty!, _specializations) : null;
          
          bool isPref = false;
          if (acc != null) {
            final sId = LocationResolver.resolveSpecialtyId(spec.hcpSpecialty, _specializations);
            final isAccPref = (acc.specialty == sId || acc.specialty == spec.hcpSpecialty ||
                acc.specialties.any((as) => (as.preferred || as.isPrimary) &&
                    (as.hcpSpecialty == spec.hcpSpecialty || as.hcpSpecialty == sId || as.specialty == spec.hcpSpecialty)));
            isPref = anyAccountPref ? isAccPref : (i == 0);
          } else {
            isPref = (i == 0);
          }

          _selectedSpecialties.add(SubmissionSpecialty(
            preferred: isPref,
            hcpSpecialty: specTitle.isNotEmpty ? specTitle : spec.hcpSpecialty,
            specialtyName: specTitle.isNotEmpty ? specTitle : 'Family Medicine',
            subSpecialty: subSpecTitle ?? spec.subSpecialty,
            subSpecialtyName: subSpecTitle,
          ));
        }
      } else {
        _selectedSpecialties.add(SubmissionSpecialty(
          preferred: true,
          hcpSpecialty: 'Family Medicine',
          specialtyName: 'Family Medicine',
          subSpecialty: 'Sports Medicine',
          subSpecialtyName: 'Sports Medicine',
        ));
      }

      if (fullDoctor.workplaces.isNotEmpty) {
        final bool anyAccountPref = acc != null && fullDoctor.workplaces.any((work) {
          final wId = LocationResolver.resolveInstitutionId(work.workplace, _institutions);
          return (acc.workplaceId == wId || acc.workplaceId == work.workplace ||
              acc.workplaces.any((aw) => (aw.preferred || aw.isPrimary) &&
                  (aw.hcpWorkplace == work.workplace || aw.hcpWorkplace == wId || aw.workplace == work.workplace)));
        });

        for (int i = 0; i < fullDoctor.workplaces.length; i++) {
          final work = fullDoctor.workplaces[i];
          final loc = LocationResolver.resolveCompleteWorkplaceLocation(
            institutionIdOrName: work.workplace,
            rawCity: work.cityMunicipality ?? fullDoctor.cityMunicipality,
            rawProvince: work.provinceName ?? fullDoctor.provinceName,
            rawRegion: fullDoctor.regionName,
            institutions: _institutions,
          );
          final instMatch = _institutions.firstWhere(
            (inst) => inst.name == work.workplace || inst.institutionName == loc.workplaceName || inst.name.toLowerCase() == work.workplace.toLowerCase(),
            orElse: () => Institution(name: work.workplace, institutionName: loc.workplaceName),
          );

          bool isPref = false;
          if (acc != null) {
            final wId = loc.workplaceId;
            final isAccPref = (acc.workplaceId == wId || acc.workplaceId == work.workplace ||
                acc.workplaces.any((aw) => (aw.preferred || aw.isPrimary) &&
                    (aw.hcpWorkplace == work.workplace || aw.hcpWorkplace == wId || aw.workplace == work.workplace)));
            isPref = anyAccountPref ? isAccPref : (i == 0);
          } else {
            isPref = (i == 0);
          }

          _selectedWorkplaces.add(SubmissionWorkplace(
            preferred: isPref,
            hcpWorkplace: loc.workplaceId,
            workplaceName: loc.workplaceName,
            cityTitle: loc.cityName,
            cityMunicipality: loc.cityId,
            provinceTitle: loc.provinceName,
            provinceName: loc.provinceId,
            regionTitle: loc.regionName,
            regionName: loc.regionId,
            workflowState: instMatch.workflowState,
            rejectionReason: instMatch.rejectionReason,
            isCustom: instMatch.isCustom,
          ));
        }
      } else {
        final firstInst = _institutions.isNotEmpty ? _institutions.first : null;
        final loc = LocationResolver.resolveCompleteWorkplaceLocation(
          institutionIdOrName: firstInst?.name ?? 'Philippine General Hospital',
          institutionName: firstInst?.institutionName,
          institutions: _institutions,
        );
        _selectedWorkplaces.add(SubmissionWorkplace(
          preferred: true,
          hcpWorkplace: loc.workplaceId,
          workplaceName: loc.workplaceName,
          cityTitle: loc.cityName,
          cityMunicipality: loc.cityId,
          provinceTitle: loc.provinceName,
          provinceName: loc.provinceId,
          regionTitle: loc.regionName,
          regionName: loc.regionId,
        ));
      }

      if (fullDoctor.contacts.isNotEmpty) {
        final bool anyAccountPref = acc != null && fullDoctor.contacts.any((c) {
          return acc.contacts.any((ac) => (ac.preferred || ac.isPrimary) &&
              ((ac.contactNumber != null && ac.contactNumber == c.contactNumber) ||
               (ac.emailAddress != null && ac.emailAddress == c.emailAddress)));
        });

        for (int i = 0; i < fullDoctor.contacts.length; i++) {
          final contact = fullDoctor.contacts[i];
          bool isPref = false;
          if (acc != null) {
            final isAccPref = acc.contacts.any((ac) => (ac.preferred || ac.isPrimary) &&
                ((ac.contactNumber != null && ac.contactNumber == contact.contactNumber) ||
                 (ac.emailAddress != null && ac.emailAddress == contact.emailAddress)));
            isPref = anyAccountPref ? isAccPref : (i == 0);
          } else {
            isPref = (i == 0);
          }

          final rawPhone = (contact.contactNumber ?? '').trim();
          final rawEmail = (contact.emailAddress ?? '').trim();
          if (rawPhone.isEmpty && rawEmail.isEmpty) continue;

          _contacts.add(SubmissionContact(
            preferred: isPref,
            contactNumber: rawPhone.isNotEmpty ? rawPhone : null,
            emailAddress: rawEmail.isNotEmpty ? rawEmail : null,
          ));
        }
      }
    });
  }

  bool get _hasAvailableSurvey =>
      _activeSurvey != null && _activeSurvey!.questions.isNotEmpty;

  bool _isSurveyQuestionAnswered(HcpSurveyQuestion q) {
    final val = _surveyAnswers[q.questionId] ?? _surveyAnswers[q.surveyQuestion];
    return SubmissionAnswer.isAnswerPopulated(val);
  }

  List<HcpSurveyQuestion> _missingRequiredSurveyQuestions() {
    if (!_hasAvailableSurvey) return const [];
    return _activeSurvey!.questions
        .where((q) => q.required && !_isSurveyQuestionAnswered(q))
        .toList();
  }

  bool _isStep3Accomplished() =>
      !_hasAvailableSurvey || _missingRequiredSurveyQuestions().isEmpty;

  int get _answeredSurveyCount {
    if (_hasAvailableSurvey) {
      return _activeSurvey!.questions.where(_isSurveyQuestionAnswered).length;
    }
    return _surveyAnswers.values
        .where((v) => SubmissionAnswer.isAnswerPopulated(v))
        .length;
  }

  String _resolveSurveyQuestionText(String questionKey) {
    if (_activeSurvey != null) {
      for (final q in _activeSurvey!.questions) {
        if (q.questionId == questionKey || q.surveyQuestion == questionKey) {
          return q.surveyQuestion;
        }
      }
    }
    return _surveyQuestionTextMap[questionKey] ?? questionKey;
  }

  /// Builds canonical `HCP Profile Submission Answer` rows matching ERPNext schema:
  /// - `survey_question`: `HCP Survey Question.name` (e.g. `HCP-SVY-QST-00001`)
  /// - `question_text`: `HCP Survey Question.survey_question`
  /// - `answer`: trimmed string, or JSON array string for `Multiple choice`
  /// Unanswered optional questions are omitted so Frappe REQD validation never fails.
  List<SubmissionAnswer> _buildSubmissionAnswers() {
    final List<SubmissionAnswer> answersList = [];
    if (_activeSurvey != null && _activeSurvey!.questions.isNotEmpty) {
      for (final q in _activeSurvey!.questions) {
        final raw = (_surveyAnswers[q.questionId] ?? _surveyAnswers[q.surveyQuestion] ?? '').trim();
        if (!SubmissionAnswer.isAnswerPopulated(raw)) continue;
        final String normalizedAns = q.isMultipleChoice
            ? SubmissionAnswer.encodeMultipleChoice(
                SubmissionAnswer.decodeMultipleChoice(raw, knownChoices: q.choices),
              )
            : raw;
        if (!SubmissionAnswer.isAnswerPopulated(normalizedAns)) continue;
        answersList.add(SubmissionAnswer(
          surveyQuestion: q.questionId,
          questionText: q.surveyQuestion,
          answer: normalizedAns,
        ));
      }
    } else if (_surveyAnswers.isNotEmpty) {
      _surveyAnswers.forEach((qKey, ansText) {
        final cleanKey = qKey.trim();
        final cleanAns = ansText.trim();
        if (cleanKey.isNotEmpty && SubmissionAnswer.isAnswerPopulated(cleanAns)) {
          answersList.add(SubmissionAnswer(
            surveyQuestion: cleanKey,
            questionText: _resolveSurveyQuestionText(cleanKey),
            answer: cleanAns,
          ));
        }
      });
    }
    return answersList;
  }

  void _applySelectedSurveyTemplate(HcpSurveyTemplate? selected, {bool preserveExisting = false}) {
    _activeSurvey = selected;
    if (!preserveExisting) {
      _surveyAnswers.clear();
      _surveyValidationAttempted = false;
    }
    if (selected != null) {
      for (final q in selected.questions) {
        _surveyQuestionTextMap[q.questionId] = q.surveyQuestion;
        // Migrate legacy text-keyed draft/resubmission answers to canonical Question ID (HCP-SVY-QST-...)
        if (!_surveyAnswers.containsKey(q.questionId) &&
            q.questionId != q.surveyQuestion &&
            _surveyAnswers.containsKey(q.surveyQuestion)) {
          final migrated = _surveyAnswers.remove(q.surveyQuestion);
          if (migrated != null && SubmissionAnswer.isAnswerPopulated(migrated)) {
            _surveyAnswers[q.questionId] = q.isMultipleChoice
                ? SubmissionAnswer.encodeMultipleChoice(
                    SubmissionAnswer.decodeMultipleChoice(migrated, knownChoices: q.choices),
                  )
                : migrated;
          }
        } else if (q.isMultipleChoice && _surveyAnswers.containsKey(q.questionId)) {
          final existing = _surveyAnswers[q.questionId]!;
          if (SubmissionAnswer.isAnswerPopulated(existing) && !existing.trim().startsWith('[')) {
            _surveyAnswers[q.questionId] = SubmissionAnswer.encodeMultipleChoice(
              SubmissionAnswer.decodeMultipleChoice(existing, knownChoices: q.choices),
            );
          }
        }
      }
    }
  }

  void _updateActiveSurveyForProgram(
    String program, {
    bool preserveExisting = false,
    String? preferredTemplateId,
  }) {
    if (_allSurveyTemplates.isNotEmpty) {
      final pNorm = program.trim().toLowerCase();
      final resolvedBranchNorm =
          LocationResolver.resolveProgramBranch(program).trim().toLowerCase();
      String acronymFor(String text) {
        final words = text
            .trim()
            .split(RegExp(r'[\s\-_]+'))
            .where((w) => w.isNotEmpty)
            .toList();
        return words.map((w) => w[0].toLowerCase()).join();
      }
      final pAcronym = acronymFor(program);

      final List<HcpSurveyTemplate> exactMatches = [];
      final List<HcpSurveyTemplate> fuzzyMatches = [];
      final activeTemplates =
          _allSurveyTemplates.where((t) => t.isActive && t.docstatus != 2).toList()
            ..sort((a, b) => b.docstatus.compareTo(a.docstatus));

      for (final t in activeTemplates) {
        final ap = (t.accountOrProgram ?? '').trim().toLowerCase();
        final tn = t.templateName.trim().toLowerCase();
        final nm = t.name.trim().toLowerCase();
        final bool isExact = (pNorm.isNotEmpty && (ap == pNorm || tn == pNorm || nm == pNorm)) ||
            (resolvedBranchNorm.isNotEmpty &&
                (ap == resolvedBranchNorm || tn == resolvedBranchNorm || nm == resolvedBranchNorm));
        if (isExact) {
          exactMatches.add(t);
          continue;
        }
        if (pNorm.isNotEmpty) {
          final bool isFuzzy = (ap.isNotEmpty &&
                  (ap.contains(pNorm) ||
                      pNorm.contains(ap) ||
                      LocationResolver.isSameProgram(ap, pNorm))) ||
              (ap.isNotEmpty &&
                  resolvedBranchNorm.isNotEmpty &&
                  (ap.contains(resolvedBranchNorm) ||
                      resolvedBranchNorm.contains(ap) ||
                      LocationResolver.isSameProgram(ap, resolvedBranchNorm))) ||
              tn.contains(pNorm) ||
              nm.contains(pNorm) ||
              (pAcronym.length >= 2 && (tn.contains(pAcronym) || ap == pAcronym));
          if (isFuzzy) {
            fuzzyMatches.add(t);
          }
        }
      }

      final List<HcpSurveyTemplate> matches =
          exactMatches.isNotEmpty ? exactMatches : fuzzyMatches;

      HcpSurveyTemplate? matched;
      final prefId = (preferredTemplateId ?? '').trim();
      if (preserveExisting && prefId.isNotEmpty) {
        for (final t in activeTemplates) {
          if (t.name == prefId) {
            matched = t;
            break;
          }
        }
      }
      matched ??= matches.isNotEmpty ? matches.first : null;
      if (matched != null && !matches.any((t) => t.name == matched!.name)) {
        matches.insert(0, matched);
      }

      setState(() {
        _matchingSurveyTemplates = matches;
        _applySelectedSurveyTemplate(matched, preserveExisting: preserveExisting);
      });
    } else {
      setState(() {
        _matchingSurveyTemplates = [];
        _activeSurvey = null;
        if (!preserveExisting) {
          _surveyAnswers.clear();
          _surveyValidationAttempted = false;
        }
      });
    }
  }

  void _applyLookupState({
    required ApiService apiService,
    required List<Hcp> doctors,
    required List<Institution> insts,
    required List<Specialization> specs,
    required List<HcpType> types,
    required List<String> practiceOptions,
    required List<HcpSurveyTemplate> templates,
    required List<String> programs,
    required ResolvedTerritory resolvedTerritory,
    bool preserveCurrentSelections = false,
  }) {
    final empBranch = (apiService.employeeBranch ?? '').trim();
    final userProg = (apiService.selectedProgram.trim().isNotEmpty && apiService.selectedProgram.trim() != 'All')
        ? apiService.selectedProgram.trim()
        : (empBranch.isNotEmpty
            ? empBranch
            : (programs.isNotEmpty ? programs.first : ''));

    _allDoctors = doctors;
    _institutions = insts.isNotEmpty ? insts : apiService.actualInstitutions;
    _specializations = specs;
    _hcpTypes = types;
    _hcpPracticeOptions = practiceOptions.isNotEmpty
        ? practiceOptions
        : apiService.cachedHcpPracticeOptions;
    final matchedPractice = HcpPracticeResolver.matchDropdownValue(
      _hcpPracticeOptions,
      _selectedPractice,
    );
    if (matchedPractice != null) {
      _selectedPractice = matchedPractice;
    } else if (_selectedPractice.trim().isEmpty && _hcpPracticeOptions.isNotEmpty) {
      _selectedPractice = _hcpPracticeOptions.first;
    }
    _allSurveyTemplates = templates;
    final mergedPrograms = List<String>.from(programs);
    if (empBranch.isNotEmpty && !mergedPrograms.contains(empBranch)) {
      mergedPrograms.insert(0, empBranch);
    }
    if (userProg.isNotEmpty && !mergedPrograms.contains(userProg)) {
      mergedPrograms.insert(0, userProg);
    }
    _programs = mergedPrograms;

    final sub = widget.localDraft?.submission ?? widget.existingSubmission;
    if (!preserveCurrentSelections) {
      if ((widget.isResubmission || widget.localDraft != null) && sub != null) {
        String restoredProg = '';
        if (sub.accountOrProgram != null && sub.accountOrProgram!.trim().isNotEmpty) {
          restoredProg = sub.accountOrProgram!.trim();
        } else if (widget.localDraft != null && widget.localDraft!.program.trim().isNotEmpty) {
          restoredProg = widget.localDraft!.program.trim();
        }
        // Heal reopened local drafts that captured a stale fallback program (e.g. COREnergy or
        // Abbott Diabetes Care from an older build/empty state) to the user's authoritative Employee.branch.
        final lowerRestored = restoredProg.toLowerCase();
        final bool isStaleFallbackDraftProg = widget.localDraft != null &&
            empBranch.isNotEmpty &&
            (restoredProg.isEmpty ||
                ((lowerRestored == 'corenergy' || lowerRestored == 'abbott diabetes care') &&
                    !LocationResolver.isSameProgram(restoredProg, empBranch)));
        if (isStaleFallbackDraftProg) {
          _selectedProgram = empBranch;
        } else if (restoredProg.isNotEmpty) {
          _selectedProgram = restoredProg;
        } else {
          _selectedProgram = userProg;
        }

        if (sub.territory != null && sub.territory!.isNotEmpty) {
          _selectedTerritory = sub.territory!;
        } else {
          _selectedTerritory = resolvedTerritory.territoryCode;
        }

        if (sub.salesPerson != null && sub.salesPerson!.isNotEmpty) {
          _territoryManagerController.text = sub.salesPerson!;
        } else {
          _territoryManagerController.text = resolvedTerritory.territoryManager;
        }

        if (sub.hcpName.isNotEmpty && !_isCreatingNewDoctor) {
          try {
            _selectedDoctor = doctors.firstWhere((d) => d.name == sub.hcpName);
          } catch (_) {}
        }
      } else {
        _selectedProgram = userProg;
        _selectedTerritory = resolvedTerritory.territoryCode;
        _territoryManagerController.text = resolvedTerritory.territoryManager;
      }
    } else {
      if (_selectedProgram.isEmpty && userProg.isNotEmpty) {
        _selectedProgram = userProg;
      }
      if (_selectedTerritory.isEmpty && resolvedTerritory.territoryCode.isNotEmpty) {
        _selectedTerritory = resolvedTerritory.territoryCode;
      }
      if (_territoryManagerController.text.trim().isEmpty && resolvedTerritory.territoryManager.isNotEmpty) {
        _territoryManagerController.text = resolvedTerritory.territoryManager;
      }
      if (_selectedDoctor == null && sub != null && sub.hcpName.isNotEmpty && !_isCreatingNewDoctor) {
        try {
          _selectedDoctor = doctors.firstWhere((d) => d.name == sub.hcpName);
        } catch (_) {}
      }
    }

    if (_selectedProgram.isNotEmpty && !_programs.contains(_selectedProgram)) {
      _programs = [_selectedProgram, ..._programs];
    }

    if (_hcpTypes.isNotEmpty && (_selectedHcpType == null || _selectedHcpType!.isEmpty)) {
      _selectedHcpType = _hcpTypes.first.name;
    }

    _updateActiveSurveyForProgram(
      _selectedProgram,
      preserveExisting: preserveCurrentSelections || widget.isResubmission || widget.localDraft != null,
      preferredTemplateId: sub?.surveyTemplate,
    );
  }

  Future<void> _loadLookups() async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final empBranch = (apiService.employeeBranch ?? '').trim();
    final initialUserProg = (apiService.selectedProgram.trim().isNotEmpty && apiService.selectedProgram.trim() != 'All')
        ? apiService.selectedProgram.trim()
        : (empBranch.isNotEmpty
            ? empBranch
            : (apiService.availablePrograms.isNotEmpty ? apiService.availablePrograms.first : ''));

    // Instant warm-cache hydration: when navigating from Dashboard/Masterlist, open wizard in <50ms
    final bool hasWarmCoreCaches = apiService.cachedDoctors.isNotEmpty &&
        apiService.cachedInstitutions.isNotEmpty &&
        apiService.cachedSpecializations.isNotEmpty &&
        apiService.cachedHcpTypes.isNotEmpty;

    if (hasWarmCoreCaches) {
      final quickTerr = ResolvedTerritory(
        territoryCode: apiService.territoryInfos.isNotEmpty
            ? apiService.getAssignedTerritoryCodesForCurrentUser().firstOrNull ?? ''
            : '',
        territoryName: '',
        territoryManager: apiService.loggedInFullName ?? '',
      );
      setState(() {
        _applyLookupState(
          apiService: apiService,
          doctors: apiService.cachedDoctors,
          insts: apiService.cachedInstitutions,
          specs: apiService.cachedSpecializations,
          types: apiService.cachedHcpTypes,
          practiceOptions: apiService.cachedHcpPracticeOptions,
          templates: apiService.cachedSurveyTemplates,
          programs: apiService.availablePrograms,
          resolvedTerritory: quickTerr,
        );
        _isLoading = false;
      });
    } else {
      setState(() => _isLoading = true);
    }

    try {
      // Fetch all 7 lookup collections + territory resolution IN PARALLEL (replaces 8 sequential awaits)
      final results = await Future.wait<dynamic>([
        apiService.fetchDoctors().catchError((_) => apiService.cachedDoctors),
        apiService.fetchInstitutions().catchError((_) => apiService.cachedInstitutions),
        apiService.fetchSpecializations().catchError((_) => apiService.cachedSpecializations),
        apiService.fetchHcpTypes().catchError((_) => apiService.cachedHcpTypes),
        apiService
            .fetchHcpPracticeOptions(doctype: 'HCP Profile Submission')
            .catchError((_) => apiService.cachedHcpPracticeOptions),
        apiService.fetchSurveyTemplates().catchError((_) => apiService.cachedSurveyTemplates),
        apiService.fetchPrograms().catchError((_) => apiService.availablePrograms),
        apiService
            .resolveUserTerritory(program: initialUserProg)
            .catchError((_) => ResolvedTerritory(territoryCode: '', territoryName: '', territoryManager: '')),
      ]);

      final doctors = results[0] as List<Hcp>;
      final insts = results[1] as List<Institution>;
      final specs = results[2] as List<Specialization>;
      final types = results[3] as List<HcpType>;
      final practiceOptions = results[4] as List<String>;
      final templates = results[5] as List<HcpSurveyTemplate>;
      final programs = results[6] as List<String>;
      var resolvedTerritory = results[7] as ResolvedTerritory;

      final resolvedUserProg = (apiService.selectedProgram.trim().isNotEmpty && apiService.selectedProgram.trim() != 'All')
          ? apiService.selectedProgram.trim()
          : (empBranch.isNotEmpty ? empBranch : (programs.isNotEmpty ? programs.first : ''));

      if (resolvedUserProg != initialUserProg && resolvedUserProg.isNotEmpty) {
        resolvedTerritory = await apiService
            .resolveUserTerritory(program: resolvedUserProg)
            .catchError((_) => resolvedTerritory);
      }

      if (!mounted) return;
      setState(() {
        _applyLookupState(
          apiService: apiService,
          doctors: doctors,
          insts: insts,
          specs: specs,
          types: types,
          practiceOptions: practiceOptions,
          templates: templates,
          programs: programs,
          resolvedTerritory: resolvedTerritory,
          preserveCurrentSelections: hasWarmCoreCaches,
        );
        _isLoading = false;
      });
      if (_isLocalDraftSession && !widget.isResubmission) {
        unawaited(_runPostLoadLocalDraftChecks());
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  Future<void> _runPostLoadLocalDraftChecks() async {
    if (_draftMediaLoadFuture != null) {
      await _draftMediaLoadFuture;
    }
    if (!mounted) return;
    final duplicate = await _checkLocalDraftAlreadySubmitted(showPopupIfFound: true);
    if (!mounted) return;
    if (duplicate == null && !_hasShownIncompleteDraftNotification) {
      final missing = _getMissingSubmitRequirements();
      if (missing.isNotEmpty) {
        _hasShownIncompleteDraftNotification = true;
        _showIncompleteDraftWarningSnackBar(missing);
      }
    }
  }

  void _showIncompleteDraftWarningSnackBar(
    List<({int stepIndex, String fieldLabel, String message})> missingItems, {
    String? leadPrefix,
  }) {
    if (!mounted || missingItems.isEmpty) return;
    final firstStep = missingItems.first.stepIndex;
    final previewFields = missingItems.take(3).map((m) => m.fieldLabel).join(', ');
    final overflowCount = missingItems.length > 3 ? ' +${missingItems.length - 3} more' : '';
    final summaryLine = 'Missing: $previewFields$overflowCount';

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        key: const Key('incomplete_draft_floating_notification'),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: const Color(0xFFB45309),
        duration: const Duration(seconds: 5),
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (leadPrefix != null && leadPrefix.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        leadPrefix,
                        style: const TextStyle(
                          color: Color(0xFFFEF3C7),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const Text(
                    _incompleteDraftWarningMessage,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    summaryLine,
                    style: const TextStyle(
                      color: Color(0xFFFEF3C7),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Fix Now',
          textColor: const Color(0xFFFEF08A),
          onPressed: () {
            if (!mounted) return;
            setState(() {
              if (firstStep == 2) {
                _surveyValidationAttempted = true;
              }
              _currentStep = firstStep;
            });
          },
        ),
      ),
    );
  }

  Widget _buildIncompleteDraftNotificationBanner() {
    if (!_isLocalDraftSession ||
        _hasBeenSubmitted ||
        _alreadySubmittedDuplicate != null ||
        _currentStep == 3) {
      return const SizedBox.shrink();
    }
    final missingItems = _getMissingSubmitRequirements();
    if (missingItems.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      key: const Key('wizard_incomplete_draft_notification'),
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Color(0xFFFFFBEB),
        border: Border(
          bottom: BorderSide(color: Color(0xFFF59E0B), width: 1.2),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('wizard_incomplete_draft_toggle'),
            onTap: () => setState(() => _incompleteDraftBannerExpanded = !_incompleteDraftBannerExpanded),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFD97706)),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    _incompleteDraftWarningMessage,
                    style: TextStyle(
                      color: Color(0xFF92400E),
                      fontSize: 12.2,
                      fontWeight: FontWeight.bold,
                      height: 1.3,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFDE68A),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${missingItems.length} missing',
                    style: const TextStyle(
                      color: Color(0xFF92400E),
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  _incompleteDraftBannerExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: const Color(0xFFB45309),
                ),
              ],
            ),
          ),
          if (_incompleteDraftBannerExpanded) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: missingItems.map((item) {
                final stepTag = 'Step ${item.stepIndex + 1}';
                return InkWell(
                  key: Key('draft_missing_field_chip_${item.fieldLabel}'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    setState(() {
                      if (item.stepIndex == 2) {
                        _surveyValidationAttempted = true;
                      }
                      _currentStep = item.stepIndex;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFF59E0B), width: 0.9),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$stepTag • ${item.fieldLabel}',
                          style: const TextStyle(
                            color: Color(0xFF78350F),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 3),
                        const Icon(Icons.arrow_forward_ios_rounded, size: 9, color: Color(0xFFD97706)),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Future<DuplicateDraftSubmissionMatch?> _checkLocalDraftAlreadySubmitted({
    bool showPopupIfFound = false,
  }) async {
    if (!_isLocalDraftSession || widget.isResubmission || _hasBeenSubmitted) {
      return null;
    }
    if (!mounted) return null;
    final apiService = Provider.of<ApiService>(context, listen: false);
    final fn = _firstNameController.text.trim();
    final mn = _middleNameController.text.trim();
    final ln = _lastNameController.text.trim();
    final full = _hcpFullNameController.text.trim().isNotEmpty
        ? _hcpFullNameController.text.trim()
        : [if (fn.isNotEmpty) fn, if (mn.isNotEmpty && mn != '-') mn, if (ln.isNotEmpty) ln].join(' ');
    final effectiveHcpId = !_isCreatingNewDoctor
        ? (_selectedDoctor?.name ?? widget.localDraft?.submission.hcpName ?? '')
        : '';

    final match = await apiService.findDuplicateSubmittedRecordForDraft(
      draftHcpId: effectiveHcpId,
      draftFirstName: fn,
      draftMiddleName: mn,
      draftLastName: ln,
      draftFullName: full,
      draftPrcNumber: _prcNumberController.text.trim(),
      draftProgram: _selectedProgram,
      draftHcpType: _selectedHcpType,
      draftHcpPractice: _selectedPractice,
      draftOwner: apiService.loggedInEmail ?? widget.localDraft?.ownerUser,
      isNewDoctor: _isCreatingNewDoctor,
      refreshFromServer: true,
    );
    if (!mounted) return match;

    if (match?.submissionId != _alreadySubmittedDuplicate?.submissionId ||
        match?.statusLabel != _alreadySubmittedDuplicate?.statusLabel) {
      setState(() {
        _alreadySubmittedDuplicate = match;
      });
    }

    if (match != null && showPopupIfFound && !_hasShownDuplicateDraftDialog) {
      _hasShownDuplicateDraftDialog = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showAlreadySubmittedDuplicateDialog(match);
      });
    }
    return match;
  }

  Future<void> _showAlreadySubmittedDuplicateDialog(DuplicateDraftSubmissionMatch match) async {
    if (!mounted) return;
    final docName = match.doctorDisplayName.isNotEmpty
        ? match.doctorDisplayName
        : '${_firstNameController.text.trim()} ${_lastNameController.text.trim()}'.trim();
    final hasLocalDraftToRemove =
        _activeLocalDraftId != null && _activeLocalDraftId!.trim().isNotEmpty;

    final action = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (dlgCtx) => AlertDialog(
        key: const Key('duplicate_draft_submission_dialog'),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 22),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Already Submitted in ERPNext',
                style: TextStyle(
                  color: Color(0xFF0F172A),
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This draft has already been submitted in ERPNext and cannot be resubmitted to avoid duplicate records.',
              style: TextStyle(color: Color(0xFF334155), fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (docName.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          const Text(
                            'Doctor: ',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          Expanded(
                            child: Text(
                              docName,
                              style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (match.submissionId.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          const Text(
                            'Submission ID: ',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          Expanded(
                            child: Text(
                              match.submissionId,
                              style: const TextStyle(
                                color: Color(0xFF0F172A),
                                fontSize: 12,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      const Text(
                        'Status: ',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDBEAFE),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          match.statusLabel,
                          style: const TextStyle(
                            color: Color(0xFF1D4ED8),
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (match.program.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          const Text(
                            'Program: ',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          Expanded(
                            child: Text(
                              match.program,
                              style: const TextStyle(color: Color(0xFF334155), fontSize: 12, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (match.submittedDate.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          const Text(
                            'Submitted On: ',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          Expanded(
                            child: Text(
                              match.submittedDate,
                              style: const TextStyle(color: Color(0xFF334155), fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (hasLocalDraftToRemove)
            TextButton.icon(
              key: const Key('duplicate_draft_remove_button'),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
              label: const Text('Remove Local Draft', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => Navigator.pop(dlgCtx, 'remove'),
            ),
          ElevatedButton(
            key: const Key('duplicate_draft_close_button'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0B192C),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(dlgCtx, 'close'),
            child: const Text('Got It', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (action == 'remove' && mounted && hasLocalDraftToRemove) {
      final apiService = Provider.of<ApiService>(context, listen: false);
      final draftIdToDelete = _activeLocalDraftId!;
      await apiService.deleteLocalSubmissionDraft(draftIdToDelete);
      if (!mounted) return;
      _activeLocalDraftId = null;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF0F766E),
          content: Text('Duplicate local draft removed. The submitted ERPNext record remains intact.'),
        ),
      );
      Navigator.of(context).pop(true);
    }
  }

  bool get _isDesktopPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  Future<void> _capturePhoto() async {
    final picker = ImagePicker();
    final ImageSource? source = _isDesktopPlatform
        ? ImageSource.gallery
        : await showModalBottomSheet<ImageSource>(
            context: context,
            backgroundColor: Colors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('Capture Consent Photo', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF0066FF)),
                    title: const Text('Take Photo with Camera', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w500)),
                    onTap: () => Navigator.pop(ctx, ImageSource.camera),
                  ),
                  ListTile(
                    leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0066FF)),
                    title: const Text('Choose from Photo Gallery', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w500)),
                    onTap: () => Navigator.pop(ctx, ImageSource.gallery),
                  ),
                ],
              ),
            ),
          );

    if (source != null) {
      try {
        XFile? file;
        try {
          file = await picker.pickImage(source: source, imageQuality: 70);
        } catch (cameraErr) {
          if (source == ImageSource.camera) {
            AppLogger.d('HcpWizard', 'Camera unavailable ($cameraErr); falling back to gallery picker.');
            file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 70);
          } else {
            rethrow;
          }
        }
        if (file != null) {
          final bytes = await file.readAsBytes();
          if (!mounted) return;
          setState(() {
            _consentPhotoFile = file;
            _consentPhotoBytes = bytes;
            _consentPhotoExplicitlyRemoved = false;
          });
        }
      } catch (e) {
        AppLogger.d('HcpWizard', 'Error picking image: $e');
      }
    }
  }

  Widget _buildConsentPhotoImage(ApiService apiService, {required BoxFit fit}) {
    if (_consentPhotoBytes != null && _consentPhotoBytes!.isNotEmpty) {
      return Image.memory(
        _consentPhotoBytes!,
        fit: fit,
        width: double.infinity,
      );
    }
    final existingUrl = (_existingConsentPhotoUrl ?? '').trim();
    if (!_consentPhotoExplicitlyRemoved && existingUrl.isNotEmpty) {
      final resolved = apiService.formatFileUrl(existingUrl);
      return Image.network(
        resolved,
        headers: apiService.mediaAuthHeaders,
        fit: fit,
        width: double.infinity,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          return const Center(child: CircularProgressIndicator(strokeWidth: 2));
        },
        errorBuilder: (_, __, ___) => const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.broken_image_outlined, color: Color(0xFF94A3B8), size: 28),
              SizedBox(height: 6),
              Text('Unable to preview consent photo', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
            ],
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  void _showPhotoPreviewDialog() {
    if (!_hasConsentPhoto) return;
    final apiService = Provider.of<ApiService>(context, listen: false);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [
              BoxShadow(color: Color(0x33000000), blurRadius: 20, offset: Offset(0, 8)),
            ],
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
                        Text('Consent Photo Preview', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.65,
                  ),
                  color: const Color(0xFF0F172A),
                  child: InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 3.0,
                    child: _buildConsentPhotoImage(apiService, fit: BoxFit.contain),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFDC2626), size: 16),
                      label: const Text('Remove Photo', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold, fontSize: 12)),
                      onPressed: () {
                        setState(() {
                          _consentPhotoFile = null;
                          _consentPhotoBytes = null;
                          _existingConsentPhotoUrl = null;
                          _consentPhotoExplicitlyRemoved = true;
                        });
                        Navigator.pop(ctx);
                      },
                    ),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF0066FF)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.camera_alt_outlined, color: Color(0xFF0066FF), size: 16),
                          label: const Text('Retake', style: TextStyle(color: Color(0xFF0066FF), fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _capturePhoto();
                          },
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0B192C),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Done', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ],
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

  void _onDoctorRejectsProfiling() {
    final doctorLabel = _selectedDoctor != null
        ? 'Dr. ${_selectedDoctor!.firstName} ${_selectedDoctor!.lastName}'.trim()
        : '';

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: const Icon(Icons.person_off_rounded, color: Color(0xFFDC2626), size: 22),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Exit Doctor Profiling?',
                    style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Doctor declined to undergo profiling',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (doctorLabel.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.medical_information_outlined, size: 16, color: Color(0xFF475569)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        doctorLabel,
                        style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const Text(
              'Confirming will safely close this profiling form without saving or submitting any data, and return you to the previous screen.',
              style: TextStyle(color: Color(0xFF475569), fontSize: 13, height: 1.45),
            ),
          ],
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF475569),
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Continue', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  icon: const Icon(Icons.exit_to_app_rounded, size: 17),
                  label: const Text('Confirm & Exit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop(false);
                    } else {
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const DoctorAccountScreen()),
                        (route) => false,
                      );
                    }
                    messenger?.hideCurrentSnackBar();
                    messenger?.showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFF0B192C),
                        behavior: SnackBarBehavior.floating,
                        content: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, color: Colors.white, size: 18),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Profiling exited — doctor declined to undergo profiling.',
                                style: TextStyle(color: Colors.white, fontSize: 12.5),
                              ),
                            ),
                          ],
                        ),
                        duration: Duration(seconds: 3),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<String> _pointsToPngDataUri(List<Offset> points) =>
      renderSignaturePointsToPngDataUri(points);

  bool _hasUnapprovedWorkplaces() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final allCached = apiService.cachedInstitutions;

    return _selectedWorkplaces.any((w) {
      if (w.isRejected || w.workflowState == 'Rejected') {
        return true;
      }
      final rawWp = (w.workplaceName != null && w.workplaceName!.isNotEmpty) ? w.workplaceName! : (w.hcpWorkplace ?? '');
      if (rawWp.isEmpty) return false;

      // 1. Check all cached institutions
      final cachedMatch = allCached.firstWhere(
        (i) => (w.hcpWorkplace != null && i.name.toLowerCase() == w.hcpWorkplace!.toLowerCase()) ||
               i.name.toLowerCase() == rawWp.toLowerCase() ||
               i.institutionName.toLowerCase() == rawWp.toLowerCase(),
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (cachedMatch.name.isNotEmpty && cachedMatch.isRejected) {
        return true;
      }

      // 2. Check if verified in _institutions
      final approvedMatch = _institutions.firstWhere(
        (i) => (w.hcpWorkplace != null && i.name.toLowerCase() == w.hcpWorkplace!.toLowerCase()) ||
               i.name.toLowerCase() == rawWp.toLowerCase() ||
               i.institutionName.toLowerCase() == rawWp.toLowerCase(),
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (approvedMatch.name.isNotEmpty && approvedMatch.isRejected) {
        return true;
      }

      return false;
    });
  }

  String _unapprovedWorkplaceNames() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final allCached = apiService.cachedInstitutions;

    final unapproved = <String>[];
    for (final w in _selectedWorkplaces) {
      final rawWp = (w.workplaceName != null && w.workplaceName!.isNotEmpty) ? w.workplaceName! : (w.hcpWorkplace ?? 'Workplace');
      String? reason = w.rejectionReason;

      bool isRej = w.isRejected || w.workflowState == 'Rejected';

      if (!isRej && rawWp.isNotEmpty) {
        final cachedMatch = allCached.firstWhere(
          (i) => (w.hcpWorkplace != null && i.name.toLowerCase() == w.hcpWorkplace!.toLowerCase()) ||
                 i.name.toLowerCase() == rawWp.toLowerCase() ||
                 i.institutionName.toLowerCase() == rawWp.toLowerCase(),
          orElse: () => Institution(name: '', institutionName: ''),
        );
        if (cachedMatch.name.isNotEmpty && cachedMatch.isRejected) {
          isRej = true;
          reason ??= cachedMatch.rejectionReason;
        }
      }

      if (!isRej && rawWp.isNotEmpty) {
        final approvedMatch = _institutions.firstWhere(
          (i) => (w.hcpWorkplace != null && i.name.toLowerCase() == w.hcpWorkplace!.toLowerCase()) ||
                 i.name.toLowerCase() == rawWp.toLowerCase() ||
                 i.institutionName.toLowerCase() == rawWp.toLowerCase(),
          orElse: () => Institution(name: '', institutionName: ''),
        );
        if (approvedMatch.name.isNotEmpty && approvedMatch.isRejected) {
          isRej = true;
          reason ??= approvedMatch.rejectionReason;
        }
      }

      if (isRej) {
        if (reason != null && reason.trim().isNotEmpty) {
          unapproved.add('$rawWp (Reason: $reason)');
        } else {
          unapproved.add(rawWp);
        }
      }
    }
    return unapproved.join(', ');
  }

  Future<void> _submitForm({String workflowAction = 'Submit for Approval'}) async {
    // Hard duplicate-submission guard for intact/recovered local drafts:
    // prevent resubmitting the same data once it has already been submitted in ERPNext.
    if (_isLocalDraftSession && !widget.isResubmission) {
      final duplicateMatch = await _checkLocalDraftAlreadySubmitted(showPopupIfFound: false);
      if (!mounted) return;
      if (duplicateMatch != null) {
        await _showAlreadySubmittedDuplicateDialog(duplicateMatch);
        return;
      }
    }

    if (_firstNameController.text.trim().isEmpty || _lastNameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFFDC2626),
          content: Text('First Name and Last Name are required.'),
        ),
      );
      return;
    }

    if (_hasUnapprovedWorkplaces()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text('Cannot submit: ${_unapprovedWorkplaceNames()} was rejected by SFE and cannot be used for profiling. Please remove or have SFE remap this institution.'),
          duration: const Duration(seconds: 5),
        ),
      );
      return;
    }

    if (_isCreatingNewDoctor) {
      if (_selectedSpecialties.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFDC2626),
            content: Text('Please add at least one Specialization for the new doctor.'),
          ),
        );
        return;
      }
      if (_selectedWorkplaces.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFDC2626),
            content: Text('Please add at least one Workplace for the new doctor.'),
          ),
        );
        return;
      }
      // Ensure at least one specialty is marked preferred
      if (!_selectedSpecialties.any((s) => s.preferred)) {
        final first = _selectedSpecialties.removeAt(0);
        _selectedSpecialties.insert(0, SubmissionSpecialty(
          preferred: true,
          hcpSpecialty: first.hcpSpecialty,
          specialtyName: first.specialtyName,
          subSpecialty: first.subSpecialty,
          subSpecialtyName: first.subSpecialtyName,
        ));
      }
      // Ensure at least one workplace is marked preferred
      if (!_selectedWorkplaces.any((w) => w.preferred)) {
        final first = _selectedWorkplaces.removeAt(0);
        _selectedWorkplaces.insert(0, first.copyWith(preferred: true));
      }
      // If contacts exist, ensure at least one contact is marked preferred
      if (_contacts.isNotEmpty && !_contacts.any((c) => c.preferred)) {
        final first = _contacts.removeAt(0);
        _contacts.insert(0, SubmissionContact(
          preferred: true,
          contactNumber: first.contactNumber,
          emailAddress: first.emailAddress,
        ));
      }
    }

    // Enforce Step 3 required survey questions for both New HCP and Existing HCP
    final missingSurveyQs = _missingRequiredSurveyQuestions();
    if (missingSurveyQs.isNotEmpty) {
      setState(() {
        _surveyValidationAttempted = true;
        _currentStep = 2;
      });
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            '$_incompleteDraftWarningMessage Please answer ${missingSurveyQs.length} required survey question(s) in Step 3 before submitting.',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    final apiService = Provider.of<ApiService>(context, listen: false);

    // Ensure any pending local draft media hydration finishes before reading bytes for upload
    if (_draftMediaLoadFuture != null) {
      await _draftMediaLoadFuture;
    }

    final sigUri = await _pointsToPngDataUri(_signaturePoints.value);
    Uint8List? pendingConsentBytes;
    if (_consentPhotoBytes != null && _consentPhotoBytes!.isNotEmpty) {
      pendingConsentBytes = _consentPhotoBytes;
    } else if (_consentPhotoFile != null) {
      try {
        pendingConsentBytes = await _consentPhotoFile!.readAsBytes();
      } catch (e) {
        AppLogger.d('HcpWizard', 'Read consent photo bytes error: $e');
      }
    }
    Uint8List? pendingDoctorBytes =
        (_doctorPhotoBytes != null && _doctorPhotoBytes!.isNotEmpty) ? _doctorPhotoBytes : null;

    // Fallback directly to local draft storage on disk if bytes were not yet hydrated in state
    if (!_consentPhotoExplicitlyRemoved &&
        (pendingConsentBytes == null || pendingConsentBytes.isEmpty) &&
        widget.localDraft != null) {
      try {
        final draftMedia = await apiService.readLocalDraftMedia(widget.localDraft!);
        if (draftMedia.consentPhotoBytes != null && draftMedia.consentPhotoBytes!.isNotEmpty) {
          pendingConsentBytes = draftMedia.consentPhotoBytes;
        }
        if ((pendingDoctorBytes == null || pendingDoctorBytes.isEmpty) &&
            draftMedia.doctorPhotoBytes != null &&
            draftMedia.doctorPhotoBytes!.isNotEmpty) {
          pendingDoctorBytes = draftMedia.doctorPhotoBytes;
        }
      } catch (e) {
        AppLogger.d('HcpWizard', 'Fallback local draft media read error: $e');
      }
    }
    final String? uploadedConsentPhotoUrl = _consentPhotoExplicitlyRemoved
        ? null
        : (_existingConsentPhotoUrl ?? widget.existingSubmission?.consentPhoto ?? widget.localDraft?.submission.consentPhoto);
    final String? uploadedDoctorPhotoUrl = _doctorPhotoUrl;

    final List<SubmissionAnswer> answersList = _buildSubmissionAnswers();

    // Compute complete doctor full name preserving middle name
    final fn = _firstNameController.text.trim();
    final mn = _middleNameController.text.trim();
    final ln = _lastNameController.text.trim();
    final parts = [
      if (fn.isNotEmpty) fn,
      if (mn.isNotEmpty && mn != '-') mn,
      if (ln.isNotEmpty) ln,
    ];
    final fullDoctorName = parts.where((p) => p.isNotEmpty).join(' ');

    // Compute structured ERPNext v15 changes JSON and HTML summary
    final List<Map<String, dynamic>> basicInfoChanges = [];
    if (_selectedDoctor != null) {
      if (fn != _selectedDoctor!.firstName) {
        basicInfoChanges.add({
          'field': 'first_name',
          'label': 'First Name',
          'operation': 'modified',
          'old': _selectedDoctor!.firstName,
          'new': fn,
        });
      }
      if (mn != (_selectedDoctor!.middleName ?? '')) {
        basicInfoChanges.add({
          'field': 'middle_name',
          'label': 'Middle Name',
          'operation': 'modified',
          'old': _selectedDoctor!.middleName ?? '',
          'new': mn,
        });
      }
      if (ln != _selectedDoctor!.lastName) {
        basicInfoChanges.add({
          'field': 'last_name',
          'label': 'Last Name',
          'operation': 'modified',
          'old': _selectedDoctor!.lastName,
          'new': ln,
        });
      }
      if (_birthDateController.text.trim().isNotEmpty &&
          _birthDateController.text.trim() != (_selectedDoctor!.birthDate ?? '')) {
        basicInfoChanges.add({
          'field': 'birth_date',
          'label': 'Birth Date',
          'operation': 'modified',
          'old': _selectedDoctor!.birthDate ?? '',
          'new': _birthDateController.text.trim(),
        });
      }
      final prcNum = _prcNumberController.text.trim();
      final oldPrcNum = _initialPrcNumber.isNotEmpty
          ? _initialPrcNumber
          : (_selectedDoctor!.prcNumber ?? '').trim();
      if (prcNum.isNotEmpty && prcNum != oldPrcNum) {
        basicInfoChanges.add({
          'field': 'prc_number',
          'label': 'PRC Number',
          'operation': 'modified',
          'old': oldPrcNum,
          'new': prcNum,
        });
      }
      if (_selectedHcpType != null && _selectedHcpType != _selectedDoctor!.hcpType) {
        basicInfoChanges.add({
          'field': 'hcp_type',
          'label': 'HCP Type',
          'operation': 'modified',
          'old': _selectedDoctor!.hcpType,
          'new': _selectedHcpType,
        });
      }
      if (_selectedPractice != _selectedDoctor!.hcpPractice) {
        basicInfoChanges.add({
          'field': 'hcp_practice',
          'label': 'Practice',
          'operation': 'modified',
          'old': _selectedDoctor!.hcpPractice,
          'new': _selectedPractice,
        });
      }
    }

    final List<Map<String, dynamic>> specAdded = [];
    final List<Map<String, dynamic>> specRemoved = [];
    if (_selectedDoctor != null) {
      final oldSpecs = _selectedDoctor!.specialties.map((s) => s.hcpSpecialty).toSet();
      final newSpecs = _selectedSpecialties.where((s) => s.hcpSpecialty != null).map((s) => s.hcpSpecialty!).toSet();
      for (var s in _selectedSpecialties) {
        if (s.hcpSpecialty != null && !oldSpecs.contains(s.hcpSpecialty)) {
          specAdded.add({
            'hcp_specialty': s.hcpSpecialty,
            if (s.subSpecialty != null) 'sub_specialty': s.subSpecialty,
            if (s.specialtyName != null) 'specialty_name': s.specialtyName,
          });
        }
      }
      for (var s in _selectedDoctor!.specialties) {
        if (!newSpecs.contains(s.hcpSpecialty)) {
          specRemoved.add({
            'hcp_specialty': s.hcpSpecialty,
            if (s.subSpecialty != null) 'sub_specialty': s.subSpecialty,
          });
        }
      }
    } else {
      for (var s in _selectedSpecialties) {
        if (s.hcpSpecialty != null) {
          specAdded.add({
            'hcp_specialty': s.hcpSpecialty,
            if (s.subSpecialty != null) 'sub_specialty': s.subSpecialty,
            if (s.specialtyName != null) 'specialty_name': s.specialtyName,
          });
        }
      }
    }

    final List<Map<String, dynamic>> wpAdded = [];
    final List<Map<String, dynamic>> wpRemoved = [];
    if (_selectedDoctor != null) {
      final oldWps = _selectedDoctor!.workplaces.map((w) => w.workplace).toSet();
      final newWps = _selectedWorkplaces.where((w) => w.hcpWorkplace != null).map((w) => w.hcpWorkplace!).toSet();
      for (var w in _selectedWorkplaces) {
        if (w.hcpWorkplace != null && !oldWps.contains(w.hcpWorkplace)) {
          wpAdded.add({
            'hcp_workplace': w.hcpWorkplace,
            if (w.workplaceName != null) 'workplace_name': w.workplaceName,
          });
        }
      }
      for (var w in _selectedDoctor!.workplaces) {
        if (!newWps.contains(w.workplace)) {
          wpRemoved.add({
            'hcp_workplace': w.workplace,
          });
        }
      }
    } else {
      for (var w in _selectedWorkplaces) {
        if (w.hcpWorkplace != null) {
          wpAdded.add({
            'hcp_workplace': w.hcpWorkplace,
            if (w.workplaceName != null) 'workplace_name': w.workplaceName,
          });
        }
      }
    }

    final List<Map<String, dynamic>> contactAdded = [];
    final List<Map<String, dynamic>> contactRemoved = [];
    if (_selectedDoctor != null) {
      final oldNums = _selectedDoctor!.contacts.map((c) => (c.contactNumber ?? '').trim()).where((n) => n.isNotEmpty).toSet();
      final oldEmails = _selectedDoctor!.contacts.map((c) => (c.emailAddress ?? '').trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();

      for (var c in _contacts) {
        final cNum = (c.contactNumber ?? '').trim();
        final cEmail = (c.emailAddress ?? '').trim().toLowerCase();
        final isNumNew = cNum.isNotEmpty && !oldNums.contains(cNum);
        final isEmailNew = cEmail.isNotEmpty && !oldEmails.contains(cEmail);
        if (isNumNew || isEmailNew) {
          contactAdded.add({
            if (c.contactNumber != null && c.contactNumber!.isNotEmpty) 'contact_number': c.contactNumber,
            if (c.emailAddress != null && c.emailAddress!.isNotEmpty) 'email_address': c.emailAddress,
          });
        }
      }
      for (var oc in _selectedDoctor!.contacts) {
        final ocNum = (oc.contactNumber ?? '').trim();
        final ocEmail = (oc.emailAddress ?? '').trim().toLowerCase();
        final match = _contacts.any((c) =>
            (ocNum.isNotEmpty && (c.contactNumber ?? '').trim() == ocNum) ||
            (ocEmail.isNotEmpty && (c.emailAddress ?? '').trim().toLowerCase() == ocEmail));
        if (!match && (ocNum.isNotEmpty || ocEmail.isNotEmpty)) {
          contactRemoved.add({
            if (oc.contactNumber != null) 'contact_number': oc.contactNumber,
            if (oc.emailAddress != null) 'email_address': oc.emailAddress,
          });
        }
      }
    } else {
      for (var c in _contacts) {
        if ((c.contactNumber != null && c.contactNumber!.isNotEmpty) || (c.emailAddress != null && c.emailAddress!.isNotEmpty)) {
          contactAdded.add({
            if (c.contactNumber != null) 'contact_number': c.contactNumber,
            if (c.emailAddress != null) 'email_address': c.emailAddress,
          });
        }
      }
    }

    // Detect existing doctor accurately from selection or masterlist lookup
    Hcp? matchedDoctor = _isCreatingNewDoctor ? null : _selectedDoctor;
    if (!_isCreatingNewDoctor && matchedDoctor == null) {
      for (var d in _allDoctors) {
        final dFn = d.firstName.trim().toLowerCase();
        final dLn = d.lastName.trim().toLowerCase();
        if (dFn.isNotEmpty && dLn.isNotEmpty && dFn == fn.toLowerCase() && dLn == ln.toLowerCase()) {
          matchedDoctor = d;
          break;
        }
        if (d.hcpFullName != null && d.hcpFullName!.trim().isNotEmpty && d.hcpFullName!.trim().toLowerCase() == fullDoctorName.toLowerCase()) {
          matchedDoctor = d;
          break;
        }
      }
    }

    final bool isExistingDoctor = !_isCreatingNewDoctor && matchedDoctor != null && (matchedDoctor.name?.isNotEmpty ?? false);
    final bool isNewDoctor = !isExistingDoctor;
    final String effectiveProfileAction = isExistingDoctor ? 'Existing HCP' : 'New HCP';
    final String effectiveHcpId = isExistingDoctor ? (matchedDoctor.name ?? '') : '';

    // Wait briefly (max 1.2s) if live GPS capture/refinement is still completing in background
    SubmissionGeotag? effectiveGeotag = _capturedGeotag ?? widget.existingSubmission?.geotag;
    final bool needsLiveRefinement = effectiveGeotag == null ||
        effectiveGeotag.source == 'gps_last_known' ||
        (effectiveGeotag.isOfflineUnresolved && !apiService.isOffline);
    if (needsLiveRefinement && _pendingGeotagFuture != null) {
      try {
        final liveTag = await _pendingGeotagFuture!.timeout(
          const Duration(milliseconds: 1200),
          onTimeout: () => null,
        );
        if (liveTag != null) {
          effectiveGeotag = liveTag;
          _capturedGeotag = liveTag;
        }
      } catch (_) {}
    }
    if (effectiveGeotag == null) {
      try {
        final fallbackTag = await GeotagService.captureLastKnownGeotag(isOffline: apiService.isOffline);
        if (fallbackTag != null) {
          effectiveGeotag = fallbackTag;
          _capturedGeotag = fallbackTag;
        }
      } catch (_) {}
    }

    final DentalConsentData? dentalConsentPayload = AppConfig.isDentalApp
        ? DentalConsentData(
            consentGiven: _consentGiven,
            promotionalChannels: _dentalOptOutPromo
                ? const []
                : DentalPrivacyConsentContent.promotionalChannels
                    .where(_dentalPromoChannels.contains)
                    .toList(),
            optOutPromotional: _dentalOptOutPromo,
            hcpName: fullDoctorName,
            prcNumber: _prcNumberController.text.trim(),
            specialty: _selectedSpecialties.isNotEmpty
                ? LocationResolver.resolveSpecialtyName(
                    _selectedSpecialties.first.hcpSpecialty,
                    _specializations,
                  )
                : '',
            clinicPractice: _selectedWorkplaces.isNotEmpty
                ? LocationResolver.resolveInstitutionName(
                    _selectedWorkplaces.first.workplaceName ??
                        _selectedWorkplaces.first.hcpWorkplace,
                    _institutions,
                  )
                : '',
            consentDate: _dentalConsentDate,
          )
        : null;

    final structuredChanges = {
      'submission': '',
      'hcp': effectiveHcpId,
      'is_new_doctor': isNewDoctor,
      'generated_on': DateTime.now().toIso8601String(),
      'generated_by': apiService.loggedInEmail ?? 'jptan@profinsights.biz',
      'version': 1,
      if (effectiveGeotag != null) 'geotag': effectiveGeotag.toJson(),
      if (dentalConsentPayload != null) 'dental_consent': dentalConsentPayload.toJson(),
      'changes': isNewDoctor
          ? <String, dynamic>{}
          : {
              'basic_information': basicInfoChanges,
              'specializations': {
                'added': specAdded,
                'removed': specRemoved,
              },
              'workplaces': {
                'added': wpAdded,
                'removed': wpRemoved,
              },
              'contact_information': {
                'added': contactAdded,
                'removed': contactRemoved,
              },
            }
    };
    final changesJsonStr = jsonEncode(structuredChanges);

    // Build HTML Summary matching ERPNext v15
    final sb = StringBuffer();
    final bool hasAnyChanges = basicInfoChanges.isNotEmpty ||
        specAdded.isNotEmpty ||
        specRemoved.isNotEmpty ||
        wpAdded.isNotEmpty ||
        wpRemoved.isNotEmpty ||
        contactAdded.isNotEmpty ||
        contactRemoved.isNotEmpty;

    if (isNewDoctor) {
      sb.write('<h3>New Doctor Information</h3><br><hr><br>');
      sb.write('<b>Doctor Name:</b> $fullDoctorName<br>');
      if (_selectedHcpType != null) sb.write('<b>Classification:</b> $_selectedHcpType<br>');
      if (_selectedPractice.isNotEmpty) sb.write('<b>Practice:</b> $_selectedPractice<br>');
      if (_birthDateController.text.trim().isNotEmpty) sb.write('<b>Birth Date:</b> ${_birthDateController.text.trim()}<br>');
      if (_prcNumberController.text.trim().isNotEmpty) sb.write('<b>PRC Number:</b> ${_prcNumberController.text.trim()}<br>');
      if (_selectedSpecialties.isNotEmpty) {
        sb.write('<br><h4>Specializations</h4>');
        for (var s in _selectedSpecialties) {
          final specName = LocationResolver.resolveSpecialtyName(s.hcpSpecialty, _specializations);
          final subName = LocationResolver.resolveSpecialtyName(s.subSpecialty, _specializations);
          sb.write('• $specName${subName.isNotEmpty ? " (Sub: $subName)" : ""}${s.preferred ? " [Preferred]" : ""}<br>');
        }
      }
      if (_selectedWorkplaces.isNotEmpty) {
        sb.write('<br><h4>Workplaces</h4>');
        for (var w in _selectedWorkplaces) {
          final wpName = LocationResolver.resolveInstitutionName(w.workplaceName ?? w.hcpWorkplace, _institutions);
          final provName = LocationResolver.resolveProvinceName(w.provinceName ?? w.provinceTitle);
          final cityName = LocationResolver.resolveCityName(w.cityMunicipality ?? w.cityTitle);
          final loc = [cityName, provName].where((x) => x.isNotEmpty).join(', ');
          sb.write('• $wpName${loc.isNotEmpty ? " ($loc)" : ""}${w.preferred ? " [Preferred]" : ""}<br>');
        }
      }
      if (_contacts.isNotEmpty) {
        sb.write('<br><h4>Contact Information</h4>');
        for (var c in _contacts) {
          sb.write('• Phone: ${c.contactNumber ?? "N/A"}, Email: ${c.emailAddress ?? "None"}${c.preferred ? " [Preferred]" : ""}<br>');
        }
      }
    } else if (hasAnyChanges) {
      sb.write('<h3>Summary of Changes</h3><br><hr><br>');
      if (basicInfoChanges.isNotEmpty) {
        sb.write('<h4>Basic Information</h4>');
        for (var b in basicInfoChanges) {
          sb.write('<b>${b['label']}</b>: From "${b['old']}" → To "${b['new']}"<br>');
        }
        sb.write('<br>');
      }
      if (specAdded.isNotEmpty) {
        sb.write('<h4>Specializations</h4><b>✓ Added</b><div style="margin-left:20px; margin-bottom:10px;">');
        for (var s in specAdded) {
          final specName = LocationResolver.resolveSpecialtyName(s['specialty_name'] ?? s['hcp_specialty'], _specializations);
          final subName = LocationResolver.resolveSpecialtyName(s['sub_specialty_name'] ?? s['sub_specialty'], _specializations);
          sb.write('$specName${subName.isNotEmpty ? " (Sub: $subName)" : ""}<br>');
        }
        sb.write('</div>');
      }
      if (specRemoved.isNotEmpty) {
        sb.write('<h4>Specializations</h4><b>✗ Removed</b><div style="margin-left:20px; margin-bottom:10px; color:#EF4444;">');
        for (var s in specRemoved) {
          final specName = LocationResolver.resolveSpecialtyName(s['specialty_name'] ?? s['hcp_specialty'], _specializations);
          sb.write('$specName<br>');
        }
        sb.write('</div>');
      }
      if (wpAdded.isNotEmpty) {
        sb.write('<h4>Workplaces</h4><b>✓ Added</b><div style="margin-left:20px; margin-bottom:10px;">');
        for (var w in wpAdded) {
          final wpName = LocationResolver.resolveInstitutionName(w['workplace_name'] ?? w['hcp_workplace'], _institutions);
          final provName = LocationResolver.resolveProvinceName(w['province_name'] ?? w['province_title']);
          sb.write('$wpName${provName.isNotEmpty ? " ($provName)" : ""}<br>');
        }
        sb.write('</div>');
      }
      if (wpRemoved.isNotEmpty) {
        sb.write('<h4>Workplaces</h4><b>✗ Removed</b><div style="margin-left:20px; margin-bottom:10px; color:#EF4444;">');
        for (var w in wpRemoved) {
          final wpName = LocationResolver.resolveInstitutionName(w['workplace_name'] ?? w['hcp_workplace'], _institutions);
          sb.write('$wpName<br>');
        }
        sb.write('</div>');
      }
      if (contactAdded.isNotEmpty) {
        sb.write('<h4>Contact Information</h4><b>✓ Added</b><div style="margin-left:20px; margin-bottom:10px;">');
        for (var c in contactAdded) {
          sb.write('Contact No.: ${c['contact_number'] ?? 'N/A'}, Email: ${c['email_address'] ?? 'None'}<br>');
        }
        sb.write('</div>');
      }
      if (contactRemoved.isNotEmpty) {
        sb.write('<h4>Contact Information</h4><b>✗ Removed</b><div style="margin-left:20px; margin-bottom:10px; color:#EF4444;">');
        for (var c in contactRemoved) {
          sb.write('Contact No.: ${c['contact_number'] ?? 'N/A'}, Email: ${c['email_address'] ?? 'None'}<br>');
        }
        sb.write('</div>');
      }
    }
    if (dentalConsentPayload != null) {
      sb.write(dentalConsentPayload.toErpNextHtmlBlock());
    }
    if (effectiveGeotag != null) {
      sb.write(effectiveGeotag.toErpNextHtmlBlock());
    }
    final changeSummaryHtmlStr = sb.toString();

    // Determine approval requirement and target workflow state:
    // Strictly aligned with ERPNext HCP Profile Submission standard 12-row workflow:
    // - Existing Doctor (doc.profile_action=="Existing HCP"):
    //   Transitions from Draft -> Processed via action 'Submit for Processing' (Rows 1 & 2).
    //   NO approval required; merges automatically to HCP masterlist and syncs HCP Account.
    // - New Doctor (doc.profile_action=="New HCP"):
    //   Transitions from Draft -> Pending Approval via action 'Submit for Approval' (Rows 3, 4, 5).
    //   REQUIRES Managerial Approval; held until Manager approves it.
    final bool isProcessing = workflowAction == 'Submit for Processing' || isExistingDoctor;
    final String targetWorkflow = isProcessing ? 'Processed' : 'Pending Approval';
    final String targetAppStatus = isExistingDoctor ? 'Applied' : 'Not Applied';
    final int targetDocstatus = 0;

    try {
      final actualSubmissionTime = DateTime.now();

      // Automatically ensure accurate territory and territory manager are detected and strictly inside user's district/territory
      final allowedTerrs = (!apiService.isAdmin && !apiService.isSfe)
          ? apiService.getAssignedTerritoryCodesForCurrentUser()
          : const <String>{};
      final bool terrOutsideScope = !widget.isResubmission &&
          allowedTerrs.isNotEmpty &&
          _selectedTerritory.trim().isNotEmpty &&
          !allowedTerrs.contains(_selectedTerritory.trim().toUpperCase());

      if (_selectedTerritory.isEmpty || _territoryManagerController.text.trim().isEmpty || terrOutsideScope) {
        try {
          final resTerr = await apiService.resolveUserTerritory(program: _selectedProgram);
          if (_selectedTerritory.isEmpty || terrOutsideScope) {
            _selectedTerritory = resTerr.territoryCode;
          }
          if (_territoryManagerController.text.trim().isEmpty || terrOutsideScope) {
            _territoryManagerController.text = resTerr.territoryManager;
          }
        } catch (_) {}
      }

      // Guarantee all workplaces have complete, non-empty locations (workplace, city, province, region)
      final List<SubmissionWorkplace> verifiedWorkplaces = _selectedWorkplaces.map((w) {
        final loc = LocationResolver.resolveCompleteWorkplaceLocation(
          institutionIdOrName: w.hcpWorkplace,
          institutionName: w.workplaceName,
          cityIdOrName: w.cityMunicipality ?? w.cityTitle,
          provinceIdOrName: w.provinceName ?? w.provinceTitle,
          regionIdOrName: w.regionName ?? w.regionTitle,
          institutions: _institutions,
        );
        return SubmissionWorkplace(
          preferred: w.preferred,
          hcpWorkplace: loc.workplaceId,
          workplaceName: loc.workplaceName,
          cityMunicipality: loc.cityId,
          cityTitle: loc.cityName,
          provinceName: loc.provinceId,
          provinceTitle: loc.provinceName,
          regionName: loc.regionId,
          regionTitle: loc.regionName,
          workflowState: w.workflowState,
          rejectionReason: w.rejectionReason,
          isCustom: w.isCustom,
        );
      }).toList();

      final primaryWp = verifiedWorkplaces.where((w) => w.preferred).firstOrNull ??
          (verifiedWorkplaces.isNotEmpty ? verifiedWorkplaces.first : null);
      final primaryLoc = LocationResolver.resolveCompleteWorkplaceLocation(
        institutionIdOrName: primaryWp?.hcpWorkplace,
        institutionName: primaryWp?.workplaceName,
        cityIdOrName: primaryWp?.cityMunicipality,
        provinceIdOrName: primaryWp?.provinceName,
        regionIdOrName: primaryWp?.regionName,
        institutions: _institutions,
      );

      // Build Existing Doctor master update snapshot (dispatched online or queued offline atomically)
      Hcp? existingDoctorUpdate;
      if (isExistingDoctor && effectiveHcpId.isNotEmpty) {
        existingDoctorUpdate = Hcp(
          name: effectiveHcpId,
          hcpFullName: fullDoctorName,
          firstName: fn,
          middleName: mn.isNotEmpty ? mn : '-',
          lastName: ln,
          birthDate: _birthDateController.text.trim(),
          prcNumber: _prcNumberController.text.trim(),
          hcpPhoto: uploadedDoctorPhotoUrl,
          hcpType: _selectedHcpType ?? 'HCP-TYPE-01',
          hcpPractice: _selectedPractice,
          specialties: _selectedSpecialties
              .where((e) => e.hcpSpecialty != null)
              .map((e) => HcpSpecialty(hcpSpecialty: e.hcpSpecialty!, subSpecialty: e.subSpecialty, isPrimary: e.preferred))
              .toList(),
          workplaces: verifiedWorkplaces.where((e) => e.hcpWorkplace != null).map((e) {
            return HcpWorkplace(
              workplace: e.hcpWorkplace!,
              provinceName: e.provinceName,
              cityMunicipality: e.cityMunicipality,
              address: e.workplaceName ?? e.hcpWorkplace,
              isPrimary: e.preferred,
            );
          }).toList(),
          contacts: _contacts
              .where((e) => (e.contactNumber != null && e.contactNumber!.isNotEmpty) || (e.emailAddress != null && e.emailAddress!.isNotEmpty))
              .map((e) => HcpContact(contactNumber: e.contactNumber, emailAddress: e.emailAddress, isPrimary: e.preferred))
              .toList(),
          profileLastUpdated: actualSubmissionTime.toIso8601String().split('.').first,
          regionName: primaryLoc.regionId,
          provinceName: primaryLoc.provinceId,
          cityMunicipality: primaryLoc.cityId,
          institution: primaryLoc.workplaceId,
        );
      }

      final submission = HcpProfileSubmission(
        name: widget.isResubmission ? widget.existingSubmission?.name : null,
        hcpName: effectiveHcpId,
        hcpFullName: fullDoctorName,
        firstName: fn,
        middleName: mn.isNotEmpty ? mn : '-',
        lastName: ln,
        birthDate: _birthDateController.text.trim(),
        prcNumber: _prcNumberController.text.trim(),
        profileAction: effectiveProfileAction,
        hcpType: _selectedHcpType,
        hcpPractice: _selectedPractice,
        consentPrivacyUnderstood: _consentGiven,
        optInPerson: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelInPerson),
        optEmail: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelEmail),
        optTelephone: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelTelephone),
        optSms: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelSms),
        optNoThanks: AppConfig.isDentalApp && _dentalOptOutPromo,
        consentSignature: sigUri.isNotEmpty
            ? sigUri
            : (_savedLocalConsentSignature ?? widget.existingSubmission?.consentSignature),
        consentPhoto: uploadedConsentPhotoUrl,
        hcpPhoto: uploadedDoctorPhotoUrl ?? widget.existingSubmission?.hcpPhoto,
        specialties: _selectedSpecialties,
        workplaces: verifiedWorkplaces,
        contacts: _contacts,
        regionName: primaryLoc.regionId,
        provinceName: primaryLoc.provinceId,
        cityMunicipality: primaryLoc.cityId,
        institution: primaryLoc.workplaceId,
        accountOrProgram: LocationResolver.resolveProgramBranch(_selectedProgram),
        territory: _selectedTerritory,
        salesPerson: _territoryManagerController.text.trim().isNotEmpty
            ? _territoryManagerController.text.trim()
            : apiService.getTerritoryManagerForTerritory(_selectedTerritory),
        userId: apiService.loggedInEmail ?? 'jptan@profinsights.biz',
        surveyTemplate: _activeSurvey?.name ?? widget.existingSubmission?.surveyTemplate,
        surveyTemplateTitle: _activeSurvey?.templateName ?? widget.existingSubmission?.surveyTemplateTitle,
        surveyResponse: widget.existingSubmission?.surveyResponse,
        answers: answersList.isNotEmpty ? answersList : (widget.existingSubmission?.answers ?? []),
        medrepEmail: apiService.loggedInEmail ?? 'jptan@profinsights.biz',
        submissionDate: actualSubmissionTime.toIso8601String().split('.').first,
        validFrom: HcpAccount.calculateMonthValidFrom(actualSubmissionTime),
        validTo: HcpAccount.calculateMonthValidTo(actualSubmissionTime),
        validityPeriod: HcpAccount.calculateMonthLabel(actualSubmissionTime),
        workflowState: widget.isResubmission
            ? (widget.existingSubmission?.workflowState ?? 'Draft')
            : targetWorkflow,
        status: widget.isResubmission
            ? (widget.existingSubmission?.status ?? 'Draft')
            : targetWorkflow,
        applicationStatus: targetAppStatus,
        changeSummaryHtml: changeSummaryHtmlStr,
        changesJson: changesJsonStr,
        docstatus: widget.isResubmission ? 0 : targetDocstatus,
        geotag: effectiveGeotag,
      );

      final bool isResub = widget.isResubmission && widget.existingSubmission?.name != null;
      final String? resubAction = isResub
          ? (_isCreatingNewDoctor ? 'Submit for Approval' : 'Submit for Processing')
          : null;

      // Offline-resilient atomic submission:
      // - Online: uploads photos, updates Existing HCP/HCP Account, submits to ERPNext with exact workflow.
      // - Offline / dropped network: persists 100% of fields + raw photo bytes to SQLite for zero-leftover auto-sync.
      final result = await apiService.submitProfileOfflineAware(
        submission: submission,
        isExistingDoctor: isExistingDoctor,
        isResubmission: isResub,
        existingSubmissionName: widget.existingSubmission?.name,
        resubAction: resubAction,
        existingDoctorUpdate: existingDoctorUpdate,
        consentPhotoBytes: pendingConsentBytes,
        doctorPhotoBytes: pendingDoctorBytes,
      );

      if (!mounted) return;
      _hasBeenSubmitted = true;
      final submittedDraftId = _activeLocalDraftId;
      if (submittedDraftId != null && submittedDraftId.isNotEmpty) {
        await apiService.deleteLocalSubmissionDraft(submittedDraftId);
        _activeLocalDraftId = null;
      }
      if (!mounted) return;
      setState(() => _isLoading = false);

      if (result.queuedOffline) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF4F46E5),
            duration: Duration(seconds: 4),
            content: Row(
              children: [
                Icon(Icons.cloud_upload_rounded, color: Colors.white, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Saved offline! All profile details & photos are safely queued and will sync automatically once internet returns.',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
        Navigator.of(context).pop(true);
        return;
      }

      if (isResub) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _isCreatingNewDoctor ? const Color(0xFFD97706) : const Color(0xFF10B981),
            content: Text(
              _isCreatingNewDoctor
                  ? 'Doctor profile resubmitted for approval (Status: Pending Approval)!'
                  : 'Doctor profile updated and processed (Status: Processed)!',
            ),
          ),
        );
        Navigator.of(context).pop(true);
        return;
      }

      final String successMsg = isProcessing
          ? 'Doctor profile updated in Masterlist & processed (Status: Processed)!'
          : 'New Doctor profile submitted for managerial approval (Status: Pending Approval)!';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: isProcessing ? const Color(0xFF2563EB) : const Color(0xFFD97706),
          content: Text(successMsg),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
            content: Text(ApiService.formatUserFriendlyError(e, actionLabel: 'submit doctor profile')),
          ),
        );
      }
    }
  }

  /// Saves all entered form information strictly locally on this device in `Draft` state.
  /// Accessible at any step (Step 1 through Review) until the form is submitted for
  /// approval or processing, without sending any request to ERPNext.
  Future<void> _saveDraftLocally() async {
    if (_isSavingDraft || _isLoading || _hasBeenSubmitted || widget.isResubmission) return;
    setState(() => _isSavingDraft = true);

    try {
      final apiService = Provider.of<ApiService>(context, listen: false);

      if (_draftMediaLoadFuture != null) {
        await _draftMediaLoadFuture;
      }

      final sigUri = _signaturePoints.value.isNotEmpty
          ? await _pointsToPngDataUri(_signaturePoints.value)
          : (_savedLocalConsentSignature ?? '');

      Uint8List? pendingConsentBytes;
      if (_consentPhotoBytes != null && _consentPhotoBytes!.isNotEmpty) {
        pendingConsentBytes = _consentPhotoBytes;
      } else if (_consentPhotoFile != null) {
        try {
          pendingConsentBytes = await _consentPhotoFile!.readAsBytes();
        } catch (_) {}
      }
      if (!_consentPhotoExplicitlyRemoved &&
          (pendingConsentBytes == null || pendingConsentBytes.isEmpty) &&
          widget.localDraft != null) {
        try {
          final draftMedia = await apiService.readLocalDraftMedia(widget.localDraft!);
          if (draftMedia.consentPhotoBytes != null && draftMedia.consentPhotoBytes!.isNotEmpty) {
            pendingConsentBytes = draftMedia.consentPhotoBytes;
          }
        } catch (_) {}
      }
      final Uint8List? pendingDoctorBytes =
          (_doctorPhotoBytes != null && _doctorPhotoBytes!.isNotEmpty) ? _doctorPhotoBytes : null;

      final List<SubmissionAnswer> answersList = _buildSubmissionAnswers();

      final fn = _firstNameController.text.trim();
      final mn = _middleNameController.text.trim();
      final ln = _lastNameController.text.trim();
      final nameParts = [
        if (fn.isNotEmpty) fn,
        if (mn.isNotEmpty && mn != '-') mn,
        if (ln.isNotEmpty) ln,
      ];
      final fullDoctorName = nameParts.join(' ');
      final bool isExistingDoc = !_isCreatingNewDoctor &&
          _selectedDoctor != null &&
          (_selectedDoctor!.name?.isNotEmpty ?? false);

      final primaryWp = _selectedWorkplaces.where((w) => w.preferred).firstOrNull ??
          (_selectedWorkplaces.isNotEmpty ? _selectedWorkplaces.first : null);
      final primaryLoc = primaryWp != null
          ? LocationResolver.resolveCompleteWorkplaceLocation(
              institutionIdOrName: primaryWp.hcpWorkplace,
              institutionName: primaryWp.workplaceName,
              cityIdOrName: primaryWp.cityMunicipality ?? primaryWp.cityTitle,
              provinceIdOrName: primaryWp.provinceName ?? primaryWp.provinceTitle,
              regionIdOrName: primaryWp.regionName ?? primaryWp.regionTitle,
              institutions: _institutions,
            )
          : null;

      final DentalConsentData? dentalConsentPayload = AppConfig.isDentalApp
          ? DentalConsentData(
              consentGiven: _consentGiven,
              promotionalChannels: _dentalOptOutPromo
                  ? const []
                  : DentalPrivacyConsentContent.promotionalChannels
                      .where(_dentalPromoChannels.contains)
                      .toList(),
              optOutPromotional: _dentalOptOutPromo,
              hcpName: fullDoctorName,
              prcNumber: _prcNumberController.text.trim(),
              specialty: _selectedSpecialties.isNotEmpty
                  ? LocationResolver.resolveSpecialtyName(
                      _selectedSpecialties.first.hcpSpecialty,
                      _specializations,
                    )
                  : '',
              clinicPractice: _selectedWorkplaces.isNotEmpty
                  ? LocationResolver.resolveInstitutionName(
                      _selectedWorkplaces.first.workplaceName ??
                          _selectedWorkplaces.first.hcpWorkplace,
                      _institutions,
                    )
                  : '',
              consentDate: _dentalConsentDate,
            )
          : null;

      final String? draftChangesJson = dentalConsentPayload != null
          ? jsonEncode({'dental_consent': dentalConsentPayload.toJson()})
          : widget.localDraft?.submission.changesJson;

      final rawDraftProgram = _selectedProgram.trim().isNotEmpty
          ? _selectedProgram.trim()
          : ((apiService.employeeBranch ?? '').trim().isNotEmpty
              ? apiService.employeeBranch!.trim()
              : (apiService.selectedProgram.trim().isNotEmpty &&
                      apiService.selectedProgram.trim().toLowerCase() != 'all'
                  ? apiService.selectedProgram.trim()
                  : ''));
      final resolvedDraftProgram = rawDraftProgram.isNotEmpty
          ? LocationResolver.resolveProgramBranch(rawDraftProgram)
          : '';

      final draftSubmission = HcpProfileSubmission(
        name: _activeLocalDraftId,
        hcpName: isExistingDoc ? (_selectedDoctor!.name ?? '') : '',
        hcpFullName: fullDoctorName.isNotEmpty ? fullDoctorName : null,
        firstName: fn,
        middleName: mn.isNotEmpty ? mn : '-',
        lastName: ln,
        birthDate: _birthDateController.text.trim(),
        prcNumber: _prcNumberController.text.trim(),
        profileAction: isExistingDoc ? 'Existing HCP' : 'New HCP',
        hcpType: _selectedHcpType,
        hcpPractice: _selectedPractice,
        consentPrivacyUnderstood: _consentGiven,
        optInPerson: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelInPerson),
        optEmail: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelEmail),
        optTelephone: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelTelephone),
        optSms: AppConfig.isDentalApp &&
            !_dentalOptOutPromo &&
            _dentalPromoChannels.contains(DentalPrivacyConsentContent.channelSms),
        optNoThanks: AppConfig.isDentalApp && _dentalOptOutPromo,
        consentSignature: sigUri.isNotEmpty ? sigUri : null,
        consentPhoto: _consentPhotoExplicitlyRemoved ? null : _existingConsentPhotoUrl,
        hcpPhoto: _doctorPhotoUrl,
        specialties: List<SubmissionSpecialty>.from(_selectedSpecialties),
        workplaces: List<SubmissionWorkplace>.from(_selectedWorkplaces),
        contacts: List<SubmissionContact>.from(_contacts),
        regionName: primaryLoc?.regionId,
        provinceName: primaryLoc?.provinceId,
        cityMunicipality: primaryLoc?.cityId,
        institution: primaryLoc?.workplaceId,
        accountOrProgram: resolvedDraftProgram.isNotEmpty ? resolvedDraftProgram : null,
        territory: _selectedTerritory,
        salesPerson: _territoryManagerController.text.trim().isNotEmpty
            ? _territoryManagerController.text.trim()
            : apiService.getTerritoryManagerForTerritory(_selectedTerritory),
        userId: apiService.loggedInEmail,
        medrepEmail: apiService.loggedInEmail,
        surveyTemplate: _activeSurvey?.name ?? widget.localDraft?.submission.surveyTemplate,
        surveyTemplateTitle: _activeSurvey?.templateName ?? widget.localDraft?.submission.surveyTemplateTitle,
        answers: answersList,
        workflowState: 'Draft',
        status: 'Draft',
        applicationStatus: 'Not Applied',
        changesJson: draftChangesJson,
        docstatus: 0,
        isLocalDraft: true,
        localDraftId: _activeLocalDraftId,
        geotag: _capturedGeotag,
      );

      final saved = await apiService.saveLocalSubmissionDraft(
        existingDraftId: _activeLocalDraftId,
        submission: draftSubmission,
        lastStep: _currentStep,
        isNewDoctor: !isExistingDoc,
        program: resolvedDraftProgram,
        signaturePoints: LocalSubmissionDraft.encodeSignatureOffsets(_signaturePoints.value),
        consentPhotoBytes: pendingConsentBytes,
        doctorPhotoBytes: pendingDoctorBytes,
        clearConsentPhoto: _consentPhotoExplicitlyRemoved && pendingConsentBytes == null,
      );

      if (!mounted) return;
      setState(() {
        _activeLocalDraftId = saved.draftId;
        _lastDraftSavedAt = saved.updatedAt;
        _savedLocalConsentSignature = saved.submission.consentSignature;
        _consentPhotoExplicitlyRemoved = false;
        _isSavingDraft = false;
      });

      final remainingMissing = _getMissingSubmitRequirements();
      if (remainingMissing.isNotEmpty) {
        _showIncompleteDraftWarningSnackBar(
          remainingMissing,
          leadPrefix: 'Draft saved locally (${saved.draftId})',
        );
      } else {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            backgroundColor: const Color(0xFF0F766E),
            duration: const Duration(seconds: 3),
            content: Row(
              children: [
                const Icon(Icons.save_rounded, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Draft saved locally (${saved.draftId}) — Stored on this device until submitted.',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingDraft = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text('Could not save local draft: $e'),
        ),
      );
    }
  }

  Future<Specialization?> _showSpecializationSearchDialog({
    required BuildContext context,
    String? currentSelectedName,
    List<Specialization>? customList,
    String title = 'Select Specialization',
    String emptyMessage = 'No specializations found',
  }) async {
    final list = customList ?? LocationResolver.filterMainSpecialties(_specializations);
    final searchCtrl = TextEditingController();
    List<Specialization> filtered = List.from(list);

    return showDialog<Specialization>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          return Dialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.75,
                maxWidth: 480,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: const BoxDecoration(
                      color: Color(0xFF0B192C),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.medical_services_outlined, color: Colors.white, size: 18),
                            const SizedBox(width: 8),
                            Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text('${filtered.length}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Search specialty name or group...',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF0066FF), size: 20),
                        suffixIcon: searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18, color: Color(0xFF94A3B8)),
                                onPressed: () {
                                  searchCtrl.clear();
                                  setDlgState(() {
                                    filtered = List.from(list);
                                  });
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5)),
                      ),
                      onChanged: (val) {
                        final q = val.trim().toLowerCase();
                        setDlgState(() {
                          if (q.isEmpty) {
                            filtered = List.from(list);
                          } else {
                            filtered = list.where((s) =>
                              s.specialty.toLowerCase().contains(q) ||
                              s.specialtyGroup.toLowerCase().contains(q) ||
                              s.name.toLowerCase().contains(q)
                            ).toList();
                          }
                        });
                      },
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.search_off_rounded, size: 40, color: Color(0xFF94A3B8)),
                                const SizedBox(height: 8),
                                Text(emptyMessage, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                            itemBuilder: (ctx, idx) {
                              final item = filtered[idx];
                              final isSelected = item.name == currentSelectedName || item.specialty == currentSelectedName;
                              return ListTile(
                                dense: true,
                                tileColor: isSelected ? const Color(0xFFEFF6FF) : null,
                                title: Text(
                                  item.specialty,
                                  style: TextStyle(
                                    color: isSelected ? const Color(0xFF0066FF) : const Color(0xFF0F172A),
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: item.specialtyGroup.isNotEmpty
                                    ? Text(item.specialtyGroup, style: const TextStyle(color: Color(0xFF64748B), fontSize: 11))
                                    : null,
                                trailing: isSelected
                                    ? const Icon(Icons.check_circle_rounded, color: Color(0xFF0066FF), size: 18)
                                    : null,
                                onTap: () => Navigator.pop(dialogCtx, item),
                              );
                            },
                          ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx),
                          child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
                        ),
                      ],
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

  // Note: Proposing new facilities has been moved to InstitutionApprovalsScreen (drawer menu)


  Future<Institution?> _showInstitutionSearchDialog({
    required BuildContext context,
    String? currentSelectedName,
    String title = 'Select Workplace / Hospital',
  }) async {
    final list = _institutions.where((i) => i.isApprovedForProfiling && !i.isRejected).toList();
    final searchCtrl = TextEditingController();
    List<Institution> filtered = List.from(list);
    Timer? searchDebounce;

    return showDialog<Institution>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          return Dialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.75,
                maxWidth: 480,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: const BoxDecoration(
                      color: Color(0xFF0B192C),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.business_rounded, color: Colors.white, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                          onPressed: () {
                            searchDebounce?.cancel();
                            Navigator.pop(dialogCtx);
                          },
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                    child: TextField(
                      controller: searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search by workplace name, city, province...',
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF0066FF), size: 20),
                        suffixIcon: searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  searchDebounce?.cancel();
                                  searchCtrl.clear();
                                  setDlgState(() => filtered = List.from(list));
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5)),
                      ),
                      onChanged: (val) {
                        searchDebounce?.cancel();
                        searchDebounce = Timer(const Duration(milliseconds: 100), () {
                          setDlgState(() {
                            filtered = LocationResolver.fuzzySearchInstitutions(val, list);
                          });
                        });
                      },
                    ),
                  ),
                  if (searchCtrl.text.trim().isNotEmpty && filtered.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF86EFAC)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.auto_awesome_rounded, color: Color(0xFF16A34A), size: 14),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(
                                    text: 'Smart Match: ',
                                    style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF166534), fontSize: 11),
                                  ),
                                  TextSpan(
                                    text: '"${filtered.first.institutionName}"',
                                    style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF15803D), fontSize: 11),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${filtered.length} ${filtered.length == 1 ? 'facility' : 'facilities'}',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF15803D)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0B192C),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.add_business_rounded, size: 16, color: Colors.white),
                        label: const Text('Propose New Institution', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                        onPressed: () async {
                          final doctorFullName = '${_firstNameController.text} ${_lastNameController.text}'.trim();
                          final newInst = await ProposeInstitutionDialog.show(
                            context,
                            requiresDsmApproval: true,
                            linkedDoctorName: doctorFullName.isNotEmpty ? doctorFullName : null,
                          );
                          if (newInst != null) {
                            if (!_institutions.any((i) => i.name == newInst.name)) {
                              setState(() {
                                _institutions.insert(0, newInst);
                              });
                            }
                            Navigator.pop(dialogCtx, newInst);
                          }
                        },
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.search_off_rounded, size: 40, color: Color(0xFF94A3B8)),
                                const SizedBox(height: 8),
                                const Text('No matching institutions found', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF334155))),
                                const SizedBox(height: 6),
                                const Text(
                                  'Cannot find the workplace? Propose it right now with ownership & service capability classification:',
                                  style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0B192C),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                  ),
                                  icon: const Icon(Icons.add_business_rounded, size: 16, color: Colors.white),
                                  label: const Text('Propose New Institution', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5)),
                                  onPressed: () async {
                                    final doctorFullName = '${_firstNameController.text} ${_lastNameController.text}'.trim();
                                    final newInst = await ProposeInstitutionDialog.show(
                                      context,
                                      requiresDsmApproval: true,
                                      linkedDoctorName: doctorFullName.isNotEmpty ? doctorFullName : null,
                                    );
                                    if (newInst != null) {
                                      if (!_institutions.any((i) => i.name == newInst.name)) {
                                        setState(() {
                                          _institutions.insert(0, newInst);
                                        });
                                      }
                                      Navigator.pop(dialogCtx, newInst);
                                    }
                                  },
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                            itemBuilder: (ctx, idx) {
                              final item = filtered[idx];
                              final isSelected = item.name == currentSelectedName || item.institutionName == currentSelectedName;
                              final locStr = LocationResolver.formatLocation(
                                streetAddress: item.streetAddress,
                                cityMunicipality: item.cityMunicipality,
                                provinceName: item.provinceName,
                                regionName: item.regionName,
                              );
                              final isApproved = item.isApproved;
                              final statusNote = item.approvalStatusNote;

                              return ListTile(
                                dense: true,
                                tileColor: isSelected ? const Color(0xFFEFF6FF) : null,
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.institutionName,
                                        style: TextStyle(
                                          color: isSelected ? const Color(0xFF0066FF) : const Color(0xFF0F172A),
                                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                          fontSize: 13,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: isApproved ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: isApproved ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A)),
                                      ),
                                      child: Text(
                                        isApproved ? 'Approved' : 'Pending Approval',
                                        style: TextStyle(
                                          color: isApproved ? const Color(0xFF059669) : const Color(0xFFD97706),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (locStr.isNotEmpty)
                                      Text(locStr, style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                    if (!isApproved && statusNote.trim().isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        statusNote,
                                        style: const TextStyle(
                                          color: Color(0xFFD97706),
                                          fontSize: 10,
                                          fontStyle: FontStyle.italic,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                trailing: isSelected
                                    ? const Icon(Icons.check_circle_rounded, color: Color(0xFF0066FF), size: 18)
                                    : null,
                                onTap: () {
                                  Navigator.pop(dialogCtx, item);
                                },
                              );
                            },
                          ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                      border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx),
                          child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
                        ),
                      ],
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

  void _showAddSpecialtySelector() {
    final mainSpecialties = LocationResolver.filterMainSpecialties(_specializations);
    String? selectedSpec = mainSpecialties.isNotEmpty ? mainSpecialties.first.name : null;
    String? selectedSubSpec;
    bool isPreferred = _selectedSpecialties.isEmpty;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final currentSpecObj = LocationResolver.findSpecializationByIdOrTitle(mainSpecialties, selectedSpec) ??
              LocationResolver.findSpecializationByIdOrTitle(_specializations, selectedSpec) ??
              (mainSpecialties.isNotEmpty ? mainSpecialties.first : Specialization(name: '', specialty: '', specialtyGroup: ''));
          final subSpecs = LocationResolver.filterSubSpecialties(_specializations, currentSpecObj);
          final currentSubSpecObj = selectedSubSpec != null
              ? (LocationResolver.findSpecializationByIdOrTitle(subSpecs, selectedSubSpec) ??
                  LocationResolver.findSpecializationByIdOrTitle(_specializations, selectedSubSpec))
              : null;

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Add Specialty', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Specialty Name *', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final picked = await _showSpecializationSearchDialog(
                        context: context,
                        currentSelectedName: selectedSpec,
                        customList: mainSpecialties,
                        title: 'Select Main Specialty',
                      );
                      if (picked != null) {
                        setDlgState(() {
                          selectedSpec = picked.name;
                          selectedSubSpec = null;
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.medical_services_outlined, color: Color(0xFF0066FF), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentSpecObj.specialty.isNotEmpty ? currentSpecObj.specialty : 'Tap to search specialty...',
                              style: TextStyle(
                                color: currentSpecObj.specialty.isNotEmpty ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Sub-Specialty Name (Optional)', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final picked = await _showSpecializationSearchDialog(
                        context: context,
                        currentSelectedName: selectedSubSpec,
                        customList: subSpecs,
                        title: 'Select Sub-Specialty',
                        emptyMessage: currentSpecObj.specialty.isNotEmpty
                            ? 'No sub-specialties for ${currentSpecObj.specialty}'
                            : 'No sub-specialties available',
                      );
                      if (picked != null) {
                        setDlgState(() {
                          selectedSubSpec = picked.name;
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.subdirectory_arrow_right_rounded, color: Color(0xFF0066FF), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentSubSpecObj?.specialty ??
                                  (subSpecs.isEmpty ? 'No sub-specialties available' : 'None (Tap to search sub-specialty)'),
                              style: TextStyle(
                                color: currentSubSpecObj != null ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Set as Preferred Specialization', style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Designates primary specialty for this doctor', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                    activeColor: const Color(0xFF0066FF),
                    checkColor: Colors.white,
                    value: isPreferred,
                    onChanged: (val) => setDlgState(() => isPreferred = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                onPressed: () {
                  if (selectedSpec != null) {
                    final specTitle = currentSpecObj.specialty.isNotEmpty ? currentSpecObj.specialty : LocationResolver.resolveSpecialtyName(selectedSpec, _specializations);
                    final subSpecTitle = currentSubSpecObj?.specialty ?? (selectedSubSpec != null ? LocationResolver.resolveSpecialtyName(selectedSubSpec!, _specializations) : null);
                    setState(() {
                      final shouldBePref = isPreferred || _selectedSpecialties.isEmpty;
                      if (shouldBePref) {
                        for (int i = 0; i < _selectedSpecialties.length; i++) {
                          final old = _selectedSpecialties[i];
                          _selectedSpecialties[i] = SubmissionSpecialty(
                            preferred: false,
                            hcpSpecialty: old.hcpSpecialty,
                            specialtyName: old.specialtyName,
                            subSpecialty: old.subSpecialty,
                            subSpecialtyName: old.subSpecialtyName,
                          );
                        }
                      }
                      _selectedSpecialties.add(SubmissionSpecialty(
                        preferred: shouldBePref,
                        hcpSpecialty: specTitle.isNotEmpty ? specTitle : selectedSpec!,
                        specialtyName: specTitle.isNotEmpty ? specTitle : selectedSpec!,
                        subSpecialty: subSpecTitle ?? selectedSubSpec,
                        subSpecialtyName: subSpecTitle ?? selectedSubSpec,
                      ));
                    });
                    Navigator.pop(ctx);
                  }
                },
                child: const Text('Add Specialization', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAddWorkplaceSelector() {
    final initialApproved = _institutions.where((i) => i.isApprovedForProfiling).toList();
    String? selectedInst = initialApproved.isNotEmpty ? initialApproved.first.name : null;
    bool isPreferred = _selectedWorkplaces.isEmpty;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final currentInstObj = selectedInst != null
              ? _institutions.firstWhere(
                  (i) => i.name == selectedInst,
                  orElse: () => Institution(name: selectedInst!, institutionName: selectedInst!),
                )
              : null;

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Add Workplace', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Workplace / Hospital *', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final picked = await _showInstitutionSearchDialog(
                        context: context,
                        currentSelectedName: selectedInst,
                      );
                      if (picked != null) {
                        setDlgState(() => selectedInst = picked.name);
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.local_hospital_outlined, color: Color(0xFF0066FF), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentInstObj?.institutionName ?? 'Tap to search hospital / clinic...',
                              style: TextStyle(
                                color: currentInstObj != null ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline_rounded, size: 15, color: Color(0xFF1D4ED8)),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            "Facility not listed?",
                            style: TextStyle(color: Color(0xFF1E40AF), fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.add_business_rounded, size: 14, color: Color(0xFF0066FF)),
                          label: const Text('Propose New', style: TextStyle(color: Color(0xFF0066FF), fontSize: 11.5, fontWeight: FontWeight.bold)),
                          onPressed: () async {
                            final doctorFullName = '${_firstNameController.text} ${_lastNameController.text}'.trim();
                            final newInst = await ProposeInstitutionDialog.show(
                              context,
                              requiresDsmApproval: true,
                              linkedDoctorName: doctorFullName.isNotEmpty ? doctorFullName : null,
                            );
                            if (newInst != null) {
                              if (!_institutions.any((i) => i.name == newInst.name)) {
                                setState(() {
                                  _institutions.insert(0, newInst);
                                });
                              }
                              setDlgState(() {
                                selectedInst = newInst.name;
                              });
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Set as Preferred Workplace', style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Designates primary clinic or hospital for this program', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                    activeColor: const Color(0xFF0066FF),
                    checkColor: Colors.white,
                    value: isPreferred,
                    onChanged: (val) => setDlgState(() => isPreferred = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                onPressed: () {
                  if (selectedInst != null) {
                    final apiService = Provider.of<ApiService>(context, listen: false);
                    final allCached = apiService.cachedInstitutions;
                    final match = allCached.firstWhere(
                      (i) => i.name.toLowerCase() == selectedInst!.toLowerCase() || i.institutionName.toLowerCase() == selectedInst!.toLowerCase(),
                      orElse: () => _institutions.firstWhere(
                        (i) => i.name.toLowerCase() == selectedInst!.toLowerCase() || i.institutionName.toLowerCase() == selectedInst!.toLowerCase(),
                        orElse: () => Institution(name: selectedInst!, institutionName: selectedInst!),
                      ),
                    );
                    if (match.isRejected) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Row(
                            children: [
                              const Icon(Icons.info_outline, color: Colors.white, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '"${match.institutionName}" was rejected by SFE and cannot be linked to this doctor. Please use "Institution Submission" in the menu to modify and resubmit.',
                                ),
                              ),
                            ],
                          ),
                          backgroundColor: const Color(0xFFDC2626),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                      return;
                    }
                    final loc = LocationResolver.resolveCompleteWorkplaceLocation(
                      institutionIdOrName: match.name.isNotEmpty ? match.name : selectedInst,
                      institutionName: match.institutionName,
                      rawCity: match.rawCityMunicipality ?? match.cityMunicipality,
                      rawProvince: match.rawProvinceName ?? match.provinceName,
                      rawRegion: match.rawRegionName ?? match.regionName,
                      streetAddress: match.streetAddress,
                      institutions: _institutions,
                    );
                    setState(() {
                      final shouldBePref = isPreferred || _selectedWorkplaces.isEmpty;
                      if (shouldBePref) {
                        for (int i = 0; i < _selectedWorkplaces.length; i++) {
                          final old = _selectedWorkplaces[i];
                          _selectedWorkplaces[i] = old.copyWith(preferred: false);
                        }
                      }
                      _selectedWorkplaces.add(SubmissionWorkplace(
                        preferred: shouldBePref,
                        hcpWorkplace: loc.workplaceId,
                        workplaceName: loc.workplaceName,
                        cityMunicipality: loc.cityId,
                        cityTitle: loc.cityName,
                        provinceName: loc.provinceId,
                        provinceTitle: loc.provinceName,
                        regionName: loc.regionId,
                        regionTitle: loc.regionName,
                        workflowState: match.workflowState,
                        rejectionReason: match.rejectionReason,
                        isCustom: match.isCustom,
                      ));
                    });
                    Navigator.pop(ctx);
                  }
                },
                child: const Text('Add Institution', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAddContactSelector() {
    String phone = '';
    String email = '';
    String? emailError;
    bool isPreferred = _contacts.isEmpty;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Add Contact Info', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Color(0xFF0F172A)),
                  decoration: const InputDecoration(
                    labelText: 'Mobile/Phone Number',
                    labelStyle: TextStyle(color: Color(0xFF64748B)),
                    enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFCBD5E1))),
                  ),
                  onChanged: (val) => phone = val,
                ),
                TextFormField(
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(color: Color(0xFF0F172A)),
                  decoration: InputDecoration(
                    labelText: 'Email Address',
                    hintText: 'e.g. doctor@clinic.com',
                    hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    labelStyle: const TextStyle(color: Color(0xFF64748B)),
                    errorText: emailError,
                    enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFCBD5E1))),
                  ),
                  onChanged: (val) {
                    email = val;
                    if (emailError != null) {
                      setDlgState(() => emailError = null);
                    }
                  },
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Set as Preferred Contact Info', style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: const Text('Designates primary contact number or email', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                  activeColor: const Color(0xFF0066FF),
                  checkColor: Colors.white,
                  value: isPreferred,
                  onChanged: (val) => setDlgState(() => isPreferred = val ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
              onPressed: () {
                final trimmedPhone = phone.trim();
                final trimmedEmail = email.trim();
                if (trimmedEmail.isNotEmpty && !ApiService.isValidEmailAddress(trimmedEmail)) {
                  setDlgState(() => emailError = 'Please enter a valid email address');
                  return;
                }
                if (trimmedPhone.isNotEmpty || trimmedEmail.isNotEmpty) {
                  setState(() {
                    final shouldBePref = isPreferred || _contacts.isEmpty;
                    if (shouldBePref) {
                      for (int i = 0; i < _contacts.length; i++) {
                        final old = _contacts[i];
                        _contacts[i] = SubmissionContact(
                          preferred: false,
                          contactNumber: old.contactNumber,
                          emailAddress: old.emailAddress,
                        );
                      }
                    }
                    _contacts.add(SubmissionContact(
                      preferred: shouldBePref,
                      contactNumber: trimmedPhone.isNotEmpty ? trimmedPhone : null,
                      emailAddress: trimmedEmail.isNotEmpty ? trimmedEmail : null,
                    ));
                  });
                  Navigator.pop(ctx);
                }
              },
              child: const Text('Add Contact/Email', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditSpecialtyDialog(int index) {
    final s = _selectedSpecialties[index];
    final mainSpecialties = LocationResolver.filterMainSpecialties(_specializations);
    final initialSpec = LocationResolver.findSpecializationByIdOrTitle(mainSpecialties, s.hcpSpecialty) ??
        LocationResolver.findSpecializationByIdOrTitle(_specializations, s.hcpSpecialty);
    final initialSub = LocationResolver.findSpecializationByIdOrTitle(_specializations, s.subSpecialty);
    String? selSpec = initialSpec?.name ?? s.hcpSpecialty;
    String? selSub = initialSub?.name ?? ((s.subSpecialty != null && s.subSpecialty!.trim().isNotEmpty) ? s.subSpecialty : null);
    bool isPreferred = s.preferred;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final currentSpecObj = LocationResolver.findSpecializationByIdOrTitle(mainSpecialties, selSpec) ??
              LocationResolver.findSpecializationByIdOrTitle(_specializations, selSpec) ??
              (mainSpecialties.isNotEmpty ? mainSpecialties.first : Specialization(name: '', specialty: '', specialtyGroup: ''));
          final subSpecs = LocationResolver.filterSubSpecialties(_specializations, currentSpecObj);
          final currentSubSpecObj = selSub != null
              ? (LocationResolver.findSpecializationByIdOrTitle(subSpecs, selSub) ??
                  LocationResolver.findSpecializationByIdOrTitle(_specializations, selSub))
              : null;

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Edit Specialization', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Specialty Name *', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final picked = await _showSpecializationSearchDialog(
                        context: context,
                        currentSelectedName: selSpec,
                        customList: mainSpecialties,
                        title: 'Select Main Specialty',
                      );
                      if (picked != null) {
                        setDlgState(() {
                          selSpec = picked.name;
                          selSub = null;
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.medical_services_outlined, color: Color(0xFF0066FF), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentSpecObj.specialty.isNotEmpty ? currentSpecObj.specialty : 'Tap to search specialty...',
                              style: TextStyle(
                                color: currentSpecObj.specialty.isNotEmpty ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Sub Specialty Name (Optional)', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final picked = await _showSpecializationSearchDialog(
                        context: context,
                        currentSelectedName: selSub,
                        customList: subSpecs,
                        title: 'Select Sub-Specialty',
                        emptyMessage: currentSpecObj.specialty.isNotEmpty
                            ? 'No sub-specialties for ${currentSpecObj.specialty}'
                            : 'No sub-specialties available',
                      );
                      if (picked != null) {
                        setDlgState(() {
                          selSub = picked.name;
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.subdirectory_arrow_right_rounded, color: Color(0xFF0066FF), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentSubSpecObj?.specialty ??
                                  (subSpecs.isEmpty ? 'No sub-specialties available' : 'None (Tap to search sub-specialty)'),
                              style: TextStyle(
                                color: currentSubSpecObj != null ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Set as Preferred Specialization', style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Designates primary specialty for this doctor', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                    activeColor: const Color(0xFF0066FF),
                    checkColor: Colors.white,
                    value: isPreferred,
                    onChanged: (val) => setDlgState(() => isPreferred = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                onPressed: () {
                  if (selSpec != null) {
                    final specLookup = {for (var sp in _specializations) sp.name: sp.specialty};
                    final specName = specLookup[selSpec] ?? LocationResolver.resolveSpecialtyName(selSpec, _specializations);
                    final subSpecName = selSub != null ? (specLookup[selSub] ?? LocationResolver.resolveSpecialtyName(selSub, _specializations)) : null;
                    setState(() {
                      if (isPreferred) {
                        for (int i = 0; i < _selectedSpecialties.length; i++) {
                          if (i != index) {
                            final old = _selectedSpecialties[i];
                            _selectedSpecialties[i] = SubmissionSpecialty(
                              preferred: false,
                              hcpSpecialty: old.hcpSpecialty,
                              specialtyName: old.specialtyName,
                              subSpecialty: old.subSpecialty,
                              subSpecialtyName: old.subSpecialtyName,
                            );
                          }
                        }
                      }
                      _selectedSpecialties[index] = SubmissionSpecialty(
                        preferred: isPreferred,
                        hcpSpecialty: specName.isNotEmpty ? specName : selSpec,
                        specialtyName: specName.isNotEmpty ? specName : selSpec,
                        subSpecialty: subSpecName ?? selSub,
                        subSpecialtyName: subSpecName ?? selSub,
                      );
                    });
                  }
                  Navigator.pop(ctx);
                },
                child: const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showEditWorkplaceDialog(int index) {
    final w = _selectedWorkplaces[index];
    String? selectedInst = w.hcpWorkplace;
    final addrCtrl = TextEditingController(text: w.workplaceName ?? '');
    bool isPreferred = w.preferred;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final currentInstObj = selectedInst != null
              ? _institutions.firstWhere(
                  (i) => i.name == selectedInst,
                  orElse: () => Institution(name: selectedInst ?? '', institutionName: selectedInst ?? ''),
                )
              : (_institutions.isNotEmpty ? _institutions.first : null);

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Edit Workplace', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (currentInstObj != null &&
                      (currentInstObj.workflowState == 'Rejected' ||
                          (currentInstObj.rejectionReason != null && currentInstObj.rejectionReason!.isNotEmpty))) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        border: Border.all(color: const Color(0xFFFCA5A5)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: const [
                              Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 16),
                              SizedBox(width: 6),
                              Text('SFE Rejection Reason:', style: TextStyle(color: Color(0xFF991B1B), fontWeight: FontWeight.bold, fontSize: 11.5)),
                            ],
                          ),
                          if (currentInstObj.rejectionReason != null && currentInstObj.rejectionReason!.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(currentInstObj.rejectionReason!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 11.5)),
                          ],
                          const SizedBox(height: 6),
                          const Text(
                            'Please visit "Institution Submission" in the drawer to edit and resubmit this facility.',
                            style: TextStyle(color: Color(0xFF991B1B), fontSize: 11, fontStyle: FontStyle.italic),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Text('Workplace Institution *', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final picked = await _showInstitutionSearchDialog(
                        context: context,
                        currentSelectedName: selectedInst,
                      );
                      if (picked != null) {
                        setDlgState(() {
                          selectedInst = picked.name;
                          addrCtrl.text = picked.institutionName;
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.local_hospital_outlined, color: Color(0xFF0066FF), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentInstObj?.institutionName ?? 'Tap to search hospital / clinic...',
                              style: TextStyle(
                                color: currentInstObj != null ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const Icon(Icons.search_rounded, color: Color(0xFF0066FF), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: addrCtrl,
                    style: const TextStyle(color: Color(0xFF0F172A)),
                    decoration: const InputDecoration(
                      labelText: 'Address / Workplace Name',
                      labelStyle: TextStyle(color: Color(0xFF64748B)),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFCBD5E1))),
                    ),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Set as Preferred Workplace', style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Designates primary clinic or hospital for this program', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                    activeColor: const Color(0xFF0066FF),
                    checkColor: Colors.white,
                    value: isPreferred,
                    onChanged: (val) => setDlgState(() => isPreferred = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                onPressed: () {
                  if (selectedInst != null) {
                    final apiService = Provider.of<ApiService>(context, listen: false);
                    final allCached = apiService.cachedInstitutions;
                    final typedName = addrCtrl.text.trim();

                    // Check both selectedInst and typed address against cached institutions
                    final instObj = allCached.firstWhere(
                      (i) => i.name.toLowerCase() == selectedInst!.toLowerCase() ||
                             (typedName.isNotEmpty && (i.institutionName.toLowerCase() == typedName.toLowerCase() || i.name.toLowerCase() == typedName.toLowerCase())),
                      orElse: () => _institutions.firstWhere(
                        (i) => i.name.toLowerCase() == selectedInst!.toLowerCase() ||
                               (typedName.isNotEmpty && (i.institutionName.toLowerCase() == typedName.toLowerCase() || i.name.toLowerCase() == typedName.toLowerCase())),
                        orElse: () => Institution(name: selectedInst!, institutionName: typedName.isNotEmpty ? typedName : selectedInst!),
                      ),
                    );
                    if (instObj.isRejected) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Row(
                            children: [
                              const Icon(Icons.info_outline, color: Colors.white, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '"${instObj.institutionName}" was rejected by SFE and cannot be linked to this doctor. Please use "Institution Submission" in the menu to modify and resubmit.',
                                ),
                              ),
                            ],
                          ),
                          backgroundColor: const Color(0xFFDC2626),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                      return;
                    }
                    final loc = LocationResolver.resolveCompleteWorkplaceLocation(
                      institutionIdOrName: instObj.name.isNotEmpty ? instObj.name : selectedInst,
                      institutionName: addrCtrl.text.isNotEmpty ? addrCtrl.text : instObj.institutionName,
                      rawCity: instObj.rawCityMunicipality ?? instObj.cityMunicipality,
                      rawProvince: instObj.rawProvinceName ?? instObj.provinceName,
                      rawRegion: instObj.rawRegionName ?? instObj.regionName,
                      streetAddress: instObj.streetAddress,
                      institutions: _institutions,
                    );
                    setState(() {
                      if (isPreferred) {
                        for (int i = 0; i < _selectedWorkplaces.length; i++) {
                          if (i != index) {
                            final old = _selectedWorkplaces[i];
                            _selectedWorkplaces[i] = old.copyWith(preferred: false);
                          }
                        }
                      }
                      _selectedWorkplaces[index] = SubmissionWorkplace(
                        preferred: isPreferred,
                        hcpWorkplace: loc.workplaceId,
                        workplaceName: loc.workplaceName,
                        cityMunicipality: loc.cityId,
                        cityTitle: loc.cityName,
                        provinceName: loc.provinceId,
                        provinceTitle: loc.provinceName,
                        regionName: loc.regionId,
                        regionTitle: loc.regionName,
                        workflowState: instObj.workflowState ?? w.workflowState,
                        rejectionReason: instObj.rejectionReason ?? w.rejectionReason,
                        isCustom: instObj.isCustom || w.isCustom,
                      );
                    });
                  }
                  Navigator.pop(ctx);
                },
                child: const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showEditContactDialog(int index) {
    final c = _contacts[index];
    final numCtrl = TextEditingController(text: c.contactNumber ?? '');
    final rawInitialEmail = (c.emailAddress ?? '').trim();
    const legacyTypes = {'mobile', 'phone', 'email'};
    final emailCtrl = TextEditingController(
      text: legacyTypes.contains(rawInitialEmail.toLowerCase()) ? '' : rawInitialEmail,
    );
    String? emailError;
    bool isPreferred = c.preferred;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Edit Contact Info', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: numCtrl,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(color: Color(0xFF0F172A)),
                    decoration: const InputDecoration(
                      labelText: 'Mobile/Phone Number',
                      labelStyle: TextStyle(color: Color(0xFF64748B)),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFCBD5E1))),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    style: const TextStyle(color: Color(0xFF0F172A)),
                    decoration: InputDecoration(
                      labelText: 'Email Address',
                      hintText: 'e.g. doctor@clinic.com',
                      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                      labelStyle: const TextStyle(color: Color(0xFF64748B)),
                      errorText: emailError,
                      enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFCBD5E1))),
                      focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF0066FF), width: 1.5)),
                    ),
                    onChanged: (_) {
                      if (emailError != null) {
                        setDlgState(() => emailError = null);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Set as Preferred Contact Info', style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Designates primary contact number or email', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                    activeColor: const Color(0xFF0066FF),
                    checkColor: Colors.white,
                    value: isPreferred,
                    onChanged: (val) => setDlgState(() => isPreferred = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0066FF)),
                onPressed: () {
                  final trimmedPhone = numCtrl.text.trim();
                  final trimmedEmail = emailCtrl.text.trim();
                  if (trimmedEmail.isNotEmpty && !ApiService.isValidEmailAddress(trimmedEmail)) {
                    setDlgState(() => emailError = 'Please enter a valid email address');
                    return;
                  }
                  if (trimmedPhone.isNotEmpty || trimmedEmail.isNotEmpty) {
                    setState(() {
                      if (isPreferred) {
                        for (int i = 0; i < _contacts.length; i++) {
                          if (i != index) {
                            final old = _contacts[i];
                            _contacts[i] = SubmissionContact(
                              preferred: false,
                              contactNumber: old.contactNumber,
                              emailAddress: old.emailAddress,
                            );
                          }
                        }
                      }
                      _contacts[index] = SubmissionContact(
                        preferred: isPreferred,
                        contactNumber: trimmedPhone.isNotEmpty ? trimmedPhone : null,
                        emailAddress: trimmedEmail.isNotEmpty ? trimmedEmail : null,
                      );
                    });
                    Navigator.pop(ctx);
                  }
                },
                child: const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  bool _isStep1Accomplished() {
    return _consentGiven &&
        (_signaturePoints.value.isNotEmpty ||
            (_savedLocalConsentSignature?.isNotEmpty ?? false) ||
            _hasConsentPhoto ||
            _consentPhotoFile != null ||
            (!_consentPhotoExplicitlyRemoved && (widget.localDraft?.consentPhotoPath?.isNotEmpty ?? false)) ||
            widget.isResubmission ||
            (widget.existingSubmission?.consentSignature?.isNotEmpty ?? false) ||
            (!_consentPhotoExplicitlyRemoved && (widget.existingSubmission?.consentPhoto?.isNotEmpty ?? false)));
  }

  bool _isStep2Accomplished() {
    final bool hasDoc = _selectedDoctor != null || _isCreatingNewDoctor;
    final bool hasName = _firstNameController.text.trim().isNotEmpty && _lastNameController.text.trim().isNotEmpty;
    final bool hasSpec = _selectedSpecialties.isNotEmpty;
    final bool hasWp = _selectedWorkplaces.isNotEmpty;
    final bool hasType = _selectedHcpType != null && _selectedHcpType!.isNotEmpty;
    final bool hasPractice = _selectedPractice.isNotEmpty;
    final bool hasNoRejected = !_hasUnapprovedWorkplaces();
    return hasDoc && hasName && hasSpec && hasWp && hasType && hasPractice && hasNoRejected;
  }

  List<({int stepIndex, String fieldLabel, String message})> _getMissingSubmitRequirements() {
    final missing = <({int stepIndex, String fieldLabel, String message})>[];
    if (!_consentGiven) {
      missing.add((
        stepIndex: 0,
        fieldLabel: 'Privacy Consent',
        message: 'Step 1: Confirm privacy consent checkbox',
      ));
    }
    final bool hasSignatureOrPhoto = _signaturePoints.value.isNotEmpty ||
        (_savedLocalConsentSignature?.isNotEmpty ?? false) ||
        _hasConsentPhoto ||
        _consentPhotoFile != null ||
        (!_consentPhotoExplicitlyRemoved && (widget.localDraft?.consentPhotoPath?.isNotEmpty ?? false)) ||
        widget.isResubmission ||
        (widget.existingSubmission?.consentSignature?.isNotEmpty ?? false) ||
        (!_consentPhotoExplicitlyRemoved && (widget.existingSubmission?.consentPhoto?.isNotEmpty ?? false));
    if (!hasSignatureOrPhoto) {
      missing.add((
        stepIndex: 0,
        fieldLabel: 'Signature / Photo',
        message: 'Step 1: Capture doctor signature or consent photo',
      ));
    }
    if (_selectedDoctor == null && !_isCreatingNewDoctor) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'Doctor Selection',
        message: 'Step 2: Select an existing doctor or choose Add New Doctor',
      ));
    }
    if (_firstNameController.text.trim().isEmpty) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'First Name',
        message: 'Step 2: Enter First Name',
      ));
    }
    if (_lastNameController.text.trim().isEmpty) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'Last Name',
        message: 'Step 2: Enter Last Name',
      ));
    }
    if (_selectedSpecialties.isEmpty) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'Specialization',
        message: 'Step 2: Add at least one Specialization',
      ));
    }
    if (_selectedWorkplaces.isEmpty) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'Workplace',
        message: 'Step 2: Add at least one Workplace / Institution',
      ));
    }
    if (_selectedHcpType == null || _selectedHcpType!.isEmpty) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'HCP Type',
        message: 'Step 2: Select HCP Type',
      ));
    }
    if (_selectedPractice.isEmpty) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'HCP Practice',
        message: 'Step 2: Select HCP Practice',
      ));
    }
    if (_hasUnapprovedWorkplaces()) {
      missing.add((
        stepIndex: 1,
        fieldLabel: 'Rejected Workplace',
        message: 'Step 2: Replace rejected workplace (${_unapprovedWorkplaceNames()})',
      ));
    }
    final missingSurveyQs = _missingRequiredSurveyQuestions();
    if (missingSurveyQs.isNotEmpty) {
      missing.add((
        stepIndex: 2,
        fieldLabel: 'Survey (${missingSurveyQs.length})',
        message: 'Step 3: Answer ${missingSurveyQs.length} required survey question(s)',
      ));
    }
    return missing;
  }

  bool _isStep2Complete() => _isStep2Accomplished();

  bool _isStepActive(int idx) {
    if (_isLocalDraftSession) return true;
    if (idx == 0) return true;
    if (idx == 1) return _isStep1Accomplished();
    if (idx == 2) return _isStep1Accomplished() && _isStep2Accomplished();
    if (idx == 3) return _isStep1Accomplished() && _isStep2Accomplished();
    return false;
  }

  Map<String, String> _getConsentCompanyDetails() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final prog = (_selectedProgram.isNotEmpty && _selectedProgram != 'All')
        ? _selectedProgram
        : (apiService.selectedProgram.isNotEmpty && apiService.selectedProgram != 'All'
            ? apiService.selectedProgram
            : '');

    return LocationResolver.resolveConsentCompanyDetails(
      activeProgram: prog,
      employeeCompany: apiService.employeeCompany,
      employeeBranch: apiService.employeeBranch,
      employeeDepartment: apiService.employeeDepartment,
    );
  }

  void _confirmResetDoctor() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 24),
            SizedBox(width: 8),
            Text('Cancel Doctor Selection?', style: TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 16)),
          ],
        ),
        content: Text(
          _isCreatingNewDoctor
              ? 'Are you sure you want to cancel registering this new doctor and return to search? All entered details will be cleared.'
              : 'Are you sure you want to cancel the selected doctor (${_selectedDoctor?.firstName ?? ""} ${_selectedDoctor?.lastName ?? ""})? All edits will be cleared.',
          style: const TextStyle(color: Color(0xFF475569), fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep Current Doctor', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _resetToSearch();
            },
            child: const Text('Yes, Cancel Doctor', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  List<String> _getTabTitles() {
    return [
      'Step 1',
      'Step 2',
      'Step 3',
      'Review',
    ];
  }

  Widget _buildStepHeader() {
    final titles = _getTabTitles();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: List.generate(titles.length, (idx) {
            final isSelected = _currentStep == idx;
            final isActive = _isStepActive(idx);
            final isCompleted = (idx == 0 && _isStep1Accomplished()) ||
                (idx == 1 && _isStep2Accomplished()) ||
                (idx == 2 && _hasAvailableSurvey && _answeredSurveyCount > 0 && _isStep3Accomplished());

            return GestureDetector(
              onTap: () {
                if (isActive) {
                  if (idx == 2 && !_hasAvailableSurvey) {
                    setState(() {
                      _currentStep = 3;
                    });
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF0284C7),
                        content: Text(
                          'No questionnaire configured for "$_selectedProgram" — redirected to Review.',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                    return;
                  }
                  setState(() {
                    _currentStep = idx;
                  });
                } else {
                  String reason;
                  if (idx >= 1 && !_isStep1Accomplished()) {
                    reason = AppConfig.isDentalApp
                        ? 'Step 1 is incomplete. Please select "Yes" to consent and provide doctor signature or photo.'
                        : 'Step 1 is incomplete. Please check the consent box and provide doctor signature or photo.';
                  } else if (idx >= 2 && !_isStep2Accomplished()) {
                    reason = 'Step 2 is incomplete. Please complete all mandatory doctor information first.';
                  } else {
                    reason = 'Please complete prior profiling steps before accessing this section.';
                  }
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: const Color(0xFFDC2626),
                      content: Row(
                        children: [
                          const Icon(Icons.lock_rounded, color: Colors.white, size: 18),
                          const SizedBox(width: 8),
                          Expanded(child: Text(reason, style: const TextStyle(fontSize: 12.5))),
                        ],
                      ),
                      duration: const Duration(seconds: 3),
                    ),
                  );
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.only(right: 12),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF0B192C)
                      : (isActive ? const Color(0xFFF1F5F9) : const Color(0xFFF8FAFC)),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF0B192C)
                        : (isActive ? const Color(0xFFCBD5E1) : const Color(0xFFE2E8F0)),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isActive) ...[
                      const Icon(Icons.lock_outline_rounded, size: 13, color: Color(0xFF94A3B8)),
                      const SizedBox(width: 5),
                    ] else if (isCompleted && !isSelected) ...[
                      const Icon(Icons.check_circle_rounded, size: 13, color: Color(0xFF16A34A)),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      titles[idx],
                      style: TextStyle(
                        color: isSelected
                            ? Colors.white
                            : (isActive ? const Color(0xFF475569) : const Color(0xFF94A3B8)),
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          widget.isResubmission
              ? 'Edit HCP Profile Submission (${widget.existingSubmission?.name ?? ''})'
              : (_isLocalDraftSession
                  ? 'Draft HCP Profile Submission'
                  : (_selectedDoctor != null
                      ? 'New HCP Profile Submission (Dr. ${_selectedDoctor!.firstName} ${_selectedDoctor!.lastName})'
                      : 'New HCP Profile Submission')),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        ),
        backgroundColor: const Color(0xFF0B192C),
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (_canShowSaveDraftButton)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              child: TextButton.icon(
                key: const Key('wizard_appbar_save_draft_button'),
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: _isSavingDraft
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.save_outlined, size: 16, color: Colors.white),
                label: const Text(
                  'Save',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Colors.white),
                ),
                onPressed: (_isSavingDraft || _isLoading) ? null : _saveDraftLocally,
              ),
            ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF0B192C))),
            )
          : Column(
              children: [
                _buildStepHeader(),
                if (_activeLocalDraftId != null && !_hasBeenSubmitted)
                  Container(
                    key: const Key('wizard_local_draft_banner'),
                    width: double.infinity,
                    color: const Color(0xFFF0FDFA),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.save_as_rounded, size: 16, color: Color(0xFF0F766E)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Draft saved locally${_lastDraftSavedAt != null ? ' • Updated $_lastDraftSavedAt' : ''} — Stored on this device until submitted.',
                            style: const TextStyle(
                              color: Color(0xFF0F766E),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_alreadySubmittedDuplicate != null && !_hasBeenSubmitted)
                  Container(
                    key: const Key('wizard_duplicate_draft_banner'),
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFEF2F2),
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFFCA5A5), width: 1),
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.block_rounded, size: 16, color: Color(0xFFDC2626)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Already submitted in ERPNext (${_alreadySubmittedDuplicate!.submissionId.isNotEmpty ? '${_alreadySubmittedDuplicate!.submissionId} • ' : ''}${_alreadySubmittedDuplicate!.statusLabel}). Resubmission is blocked to prevent duplicates.',
                            style: const TextStyle(
                              color: Color(0xFF991B1B),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFDC2626),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _showAlreadySubmittedDuplicateDialog(_alreadySubmittedDuplicate!),
                          child: const Text('Details', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                _buildIncompleteDraftNotificationBanner(),
                Expanded(child: _buildStepBody()),
              ],
            ),
      bottomNavigationBar: _buildBottomBar(),
    );
  }

  Widget _buildStepBody() {
    switch (_currentStep) {
      case 0:
        return _buildStep1Consent();
      case 1:
        return (_isLocalDraftSession || _isStep1Accomplished()) ? _buildStep2DoctorInfo() : _buildStep1Consent();
      case 2:
        return (_isLocalDraftSession || (_isStep1Accomplished() && _isStep2Accomplished())) ? _buildStep3Survey() : _buildStep2DoctorInfo();
      case 3:
        return (_isLocalDraftSession || (_isStep1Accomplished() && _isStep2Accomplished())) ? _buildChangesStep() : _buildStep2DoctorInfo();
      default:
        return const SizedBox();
    }
  }

  // --- STEP 1: PRIVACY NOTICE AND CONSENT ---
  Widget _buildStep1Consent() {
    if (AppConfig.isDentalApp) {
      return _buildDentalStep1Consent();
    }

    final company = _getConsentCompanyDetails();
    final fullName = company['fullName']!;
    final shortName = company['shortName']!;
    final privacyUrl = company['privacyUrl']!;

    return ValueListenableBuilder<bool>(
      valueListenable: _isSigningNotifier,
      builder: (context, isSigning, child) {
        return SingleChildScrollView(
          key: const Key('step1_consent_scroll_view'),
          controller: _step1ScrollController,
          physics: isSigning ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.all(16),
          child: child,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('PRIVACY NOTICE AND CONSENT', style: TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
            'Please read the agreement carefully and then sign or take a group photo as proof of consent.',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
          ),
          const SizedBox(height: 14),

          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: const [
                BoxShadow(color: Color(0x08000000), blurRadius: 6, offset: Offset(0, 2)),
              ],
            ),
            child: Text(
              'I agree that $fullName, including its contracted third parties to contact me through the Contact Details that I provided to $shortName and/or its authorized representative(s) and to collect, store, process and share with $shortName contracted third parties, my Contact Details and my Professional Details for any of the following purposes, for as long as reasonably necessary for the fulfillment of the said purposes:\n\n'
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
              style: const TextStyle(color: Color(0xFF334155), fontSize: 12, height: 1.5),
            ),
          ),
          const SizedBox(height: 16),

          // CONFIRMATION CHECKBOX
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: _consentGiven,
                activeColor: const Color(0xFF0066FF),
                checkColor: Colors.white,
                onChanged: (val) {
                  final checked = val ?? false;
                  setState(() {
                    _consentGiven = checked;
                  });
                  if (checked) {
                    _triggerSilentGeotagCapture();
                  } else {
                    _geotagGeneration++;
                    _capturedGeotag = null;
                    _pendingGeotagFuture = null;
                  }
                },
              ),
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: 10.0),
                  child: Text(
                    '(Please check the box on the left as confirmation) *',
                    style: TextStyle(color: Color(0xFFDC2626), fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 12.0, top: 4.0),
            child: Text(
              'I have read and understood the Privacy Policy and this Privacy Notice and Consent Form, and I consent to the processing of my personal data to receive personalized commercial and medical communications from $shortName, as described in the Privacy Policy.',
              style: const TextStyle(color: Color(0xFF475569), fontSize: 12, height: 1.4),
            ),
          ),
          const SizedBox(height: 20),

          // DYNAMIC VISIBILITY: Legal Notice, Signature, & Photo appear ONLY when confirmation box is CHECKED!
          if (_consentGiven) ...[
            const Text('LEGAL NOTICE', style: TextStyle(color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(
              'By signing or taking a photo, you accept and agree to Company\'s Terms of Use and Privacy Policy. Specifically, you provide your clear consent to: (i) Company\'s collection, use, transfer, and/or processing of any of your personal information provided hereunder, for the purposes of this and/or future engagement(s) with the Professional Healthcare Specialist Representative of $shortName; (ii) Company\'s recording of coverage, including its perpetual right to store, transmit and use such recordings for any internal or external purpose(s). You agree to be contacted, including via phone, email messages and text messages, by Company, its affiliates, contractors/sub-contractors in relation to the marketing of Company\'s products and/or services.',
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 20),
            _buildSignatureAndPhotoCapture(),
          ],
          const SizedBox(height: 24),
          _buildDoctorDeclinedCard(),
        ],
      ),
    );
  }

  /// Dental-Exclusive Step 1 Consent Form
  /// (Betadine URT Dental HCP Profiling and Engagement Program — iNova / Pharmline Medforce, Inc.)
  Widget _buildDentalStep1Consent() {
    Widget buildBullet(String text) {
      return Padding(
        padding: const EdgeInsets.only(left: 8, bottom: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  ', style: TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.bold, height: 1.45)),
            Expanded(
              child: Text(text, style: const TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.45)),
            ),
          ],
        ),
      );
    }

    Widget buildNumbered(int num, String text) {
      return Padding(
        padding: const EdgeInsets.only(left: 8, bottom: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              child: Text('$num.', style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.45)),
            ),
            Expanded(
              child: Text(text, style: const TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.45)),
            ),
          ],
        ),
      );
    }

    return ValueListenableBuilder<bool>(
      valueListenable: _isSigningNotifier,
      builder: (context, isSigning, child) {
        return SingleChildScrollView(
          key: const Key('step1_consent_scroll_view'),
          controller: _step1ScrollController,
          physics: isSigning ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.all(16),
          child: child,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            DentalPrivacyConsentContent.title,
            style: TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            DentalPrivacyConsentContent.programSubtitle,
            style: TextStyle(color: Color(0xFF0B192C), fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Please read the Privacy Notice carefully, indicate consent below, and affix signature or capture a photo as proof of consent.',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
          ),
          const SizedBox(height: 14),

          // Full Privacy Notice Document Card (Pages 1 & 2 verbatim)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: const [
                BoxShadow(color: Color(0x08000000), blurRadius: 6, offset: Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Section 1
                const Text(
                  DentalPrivacyConsentContent.section1Heading,
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                for (final p in DentalPrivacyConsentContent.section1Paragraphs) ...[
                  Text(p, style: const TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5)),
                  const SizedBox(height: 8),
                ],

                // Section 2
                const SizedBox(height: 4),
                const Text(
                  DentalPrivacyConsentContent.section2Heading,
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  DentalPrivacyConsentContent.section2Intro,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 8),
                for (final b in DentalPrivacyConsentContent.section2Bullets) buildBullet(b),
                const SizedBox(height: 6),
                const Text(
                  DentalPrivacyConsentContent.section2Closing,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 12),

                // Section 3
                const Text(
                  DentalPrivacyConsentContent.section3Heading,
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  DentalPrivacyConsentContent.section3Intro,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 8),
                for (int i = 0; i < DentalPrivacyConsentContent.section3NumberedItems.length; i++)
                  buildNumbered(i + 1, DentalPrivacyConsentContent.section3NumberedItems[i]),
                const SizedBox(height: 6),
                const Text(
                  DentalPrivacyConsentContent.section3Closing,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 12),

                // Section 4
                const Text(
                  DentalPrivacyConsentContent.section4Heading,
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                for (final p in DentalPrivacyConsentContent.section4Paragraphs) ...[
                  Text(p, style: const TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5)),
                  const SizedBox(height: 8),
                ],

                // Section 5
                const SizedBox(height: 4),
                const Text(
                  DentalPrivacyConsentContent.section5Heading,
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  DentalPrivacyConsentContent.section5Intro,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 8),
                for (final b in DentalPrivacyConsentContent.section5Bullets) buildBullet(b),
                const SizedBox(height: 6),
                const Text(
                  DentalPrivacyConsentContent.section5WithdrawalNote,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 10),
                const Text(
                  DentalPrivacyConsentContent.dpoIntro,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        DentalPrivacyConsentContent.dpoCompany,
                        style: TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.bold),
                      ),
                      SizedBox(height: 2),
                      Text(
                        DentalPrivacyConsentContent.dpoTitle,
                        style: TextStyle(color: Color(0xFF334155), fontSize: 12),
                      ),
                      SizedBox(height: 2),
                      Text(
                        DentalPrivacyConsentContent.dpoEmailLine,
                        style: TextStyle(color: Color(0xFF334155), fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // CONSENT Confirmation & Yes / No Choice Card (Page 2)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _dentalConsentChoice == true
                    ? const Color(0xFF0066FF)
                    : (_dentalConsentChoice == false ? const Color(0xFFDC2626) : const Color(0xFFCBD5E1)),
                width: _dentalConsentChoice != null ? 1.5 : 1,
              ),
              boxShadow: const [
                BoxShadow(color: Color(0x08000000), blurRadius: 6, offset: Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  DentalPrivacyConsentContent.consentHeading,
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 14.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  DentalPrivacyConsentContent.consentConfirmIntro,
                  style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                for (final b in DentalPrivacyConsentContent.consentConfirmBullets) buildBullet(b),
                const Divider(height: 22, color: Color(0xFFE2E8F0)),
                const Text(
                  '${DentalPrivacyConsentContent.consentQuestion} *',
                  style: TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: () {
                    setState(() {
                      _dentalConsentChoice = true;
                      _consentGiven = true;
                    });
                    _triggerSilentGeotagCapture();
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    children: [
                      Checkbox(
                        key: const Key('dental_consent_yes_checkbox'),
                        value: _dentalConsentChoice == true,
                        activeColor: const Color(0xFF0066FF),
                        checkColor: Colors.white,
                        onChanged: (val) {
                          final selectedYes = val ?? false;
                          setState(() {
                            _dentalConsentChoice = selectedYes ? true : null;
                            _consentGiven = selectedYes;
                          });
                          if (selectedYes) {
                            _triggerSilentGeotagCapture();
                          } else {
                            _geotagGeneration++;
                            _capturedGeotag = null;
                            _pendingGeotagFuture = null;
                          }
                        },
                      ),
                      const Text(
                        'Yes',
                        style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () {
                    setState(() {
                      _dentalConsentChoice = false;
                      _consentGiven = false;
                      _geotagGeneration++;
                      _capturedGeotag = null;
                      _pendingGeotagFuture = null;
                    });
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    children: [
                      Checkbox(
                        key: const Key('dental_consent_no_checkbox'),
                        value: _dentalConsentChoice == false,
                        activeColor: const Color(0xFFDC2626),
                        checkColor: Colors.white,
                        onChanged: (val) {
                          final selectedNo = val ?? false;
                          setState(() {
                            _dentalConsentChoice = selectedNo ? false : null;
                            _consentGiven = false;
                            _geotagGeneration++;
                            _capturedGeotag = null;
                            _pendingGeotagFuture = null;
                          });
                        },
                      ),
                      const Text(
                        'No',
                        style: TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                if (_dentalConsentChoice == false) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: const Text(
                      'Consent is required to continue profiling. Please use "Doctor Declines — Exit Profiling" below to exit safely without saving.',
                      style: TextStyle(color: Color(0xFF991B1B), fontSize: 12, height: 1.4),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // PAGE 3 SECTIONS: Shown ONLY when "Yes" is selected!
          if (_consentGiven) ...[
            const SizedBox(height: 16),

            // Optional Promotional Communications Card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                boxShadow: const [
                  BoxShadow(color: Color(0x08000000), blurRadius: 6, offset: Offset(0, 2)),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      DentalPrivacyConsentContent.promoHeading,
                      style: TextStyle(color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      DentalPrivacyConsentContent.promoIntro,
                      style: TextStyle(color: Color(0xFF475569), fontSize: 12.5, height: 1.45),
                    ),
                    const SizedBox(height: 10),
                    for (final channel in DentalPrivacyConsentContent.promotionalChannels)
                      CheckboxListTile(
                        key: Key('dental_promo_${channel.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: const Color(0xFF0066FF),
                        checkColor: Colors.white,
                        title: Text(
                          channel,
                          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                        ),
                        value: _dentalPromoChannels.contains(channel),
                        onChanged: (val) {
                          setState(() {
                            if (val == true) {
                              _dentalOptOutPromo = false;
                              _dentalPromoChannels.add(channel);
                            } else {
                              _dentalPromoChannels.remove(channel);
                            }
                          });
                        },
                      ),
                    const Divider(height: 14, color: Color(0xFFE2E8F0)),
                    CheckboxListTile(
                      key: const Key('dental_promo_opt_out'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: const Color(0xFF475569),
                      checkColor: Colors.white,
                      title: const Text(
                        DentalPrivacyConsentContent.channelOptOut,
                        style: TextStyle(color: Color(0xFF334155), fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      value: _dentalOptOutPromo,
                      onChanged: (val) {
                        setState(() {
                          _dentalOptOutPromo = val ?? false;
                          if (_dentalOptOutPromo) {
                            _dentalPromoChannels.clear();
                          }
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _buildSignatureAndPhotoCapture(),
          ],
          const SizedBox(height: 24),
          _buildDoctorDeclinedCard(),
        ],
      ),
    );
  }

  Widget _buildSignatureAndPhotoCapture() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Affix signature and/or take a group photo', style: TextStyle(color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        Builder(
          builder: (context) {
            final isMobile = MediaQuery.of(context).size.width < 700;
            final sigBox = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Signature', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                    ValueListenableBuilder<List<Offset>>(
                      valueListenable: _signaturePoints,
                      builder: (context, points, _) {
                        if (points.isEmpty) return const SizedBox.shrink();
                        return InkWell(
                          onTap: () => setState(() => _signaturePoints.value = []),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                            child: Text('Clear', style: TextStyle(color: Color(0xFFDC2626), fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  height: isMobile ? 180 : 150,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    boxShadow: const [
                      BoxShadow(color: Color(0x04000000), blurRadius: 4, offset: Offset(0, 1)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SignatureCanvas(
                      key: const Key('step1_signature_canvas'),
                      pointsNotifier: _signaturePoints,
                      onSigningStateChanged: (isSigning) {
                        if (!_isDisposed && mounted && _isSigningNotifier.value != isSigning) {
                          _isSigningNotifier.value = isSigning;
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Sign inside the box', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                    InkWell(
                      onTap: () => setState(() => _signaturePoints.value = []),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.clear_rounded, size: 14, color: Color(0xFFDC2626)),
                          SizedBox(width: 2),
                          Text('Clear', style: TextStyle(color: Color(0xFFDC2626), fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            );

            final apiServiceForPhoto = Provider.of<ApiService>(context, listen: false);
            final photoBox = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Photo', style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
                    if (_hasConsentPhoto)
                      InkWell(
                        onTap: _showPhotoPreviewDialog,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Text('View Full', style: TextStyle(color: Color(0xFF0066FF), fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  height: isMobile ? 180 : 150,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    boxShadow: const [
                      BoxShadow(color: Color(0x04000000), blurRadius: 4, offset: Offset(0, 1)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _hasConsentPhoto
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              _buildConsentPhotoImage(apiServiceForPhoto, fit: BoxFit.cover),
                              Positioned.fill(
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: _showPhotoPreviewDialog,
                                  ),
                                ),
                              ),
                              Positioned(
                                bottom: 8,
                                right: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.65),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(Icons.zoom_in_rounded, size: 14, color: Colors.white),
                                      SizedBox(width: 4),
                                      Text('Tap to preview', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w500)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        : InkWell(
                            onTap: _capturePhoto,
                            child: Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: const [
                                  Icon(Icons.camera_alt_rounded, color: Color(0xFF0066FF), size: 28),
                                  SizedBox(height: 6),
                                  Text('Take Photo', style: TextStyle(color: Color(0xFF0066FF), fontSize: 13, fontWeight: FontWeight.w600)),
                                  SizedBox(height: 2),
                                  Text('Tap to capture group / consent photo', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _hasConsentPhoto ? 'Photo captured' : 'No photo captured',
                      style: TextStyle(
                        color: _hasConsentPhoto ? const Color(0xFF16A34A) : const Color(0xFF94A3B8),
                        fontSize: 11,
                        fontWeight: _hasConsentPhoto ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    if (_hasConsentPhoto)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: _capturePhoto,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(Icons.camera_alt_outlined, size: 13, color: Color(0xFF0066FF)),
                                SizedBox(width: 2),
                                Text('Retake', style: TextStyle(color: Color(0xFF0066FF), fontSize: 11, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () {
                              setState(() {
                                _consentPhotoFile = null;
                                _consentPhotoBytes = null;
                                _existingConsentPhotoUrl = null;
                                _consentPhotoExplicitlyRemoved = true;
                              });
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(Icons.delete_outline_rounded, size: 13, color: Color(0xFFDC2626)),
                                SizedBox(width: 2),
                                Text('Remove', style: TextStyle(color: Color(0xFFDC2626), fontSize: 11, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ],
                      )
                    else
                      InkWell(
                        onTap: _capturePhoto,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(Icons.camera_alt_rounded, size: 13, color: Color(0xFF0066FF)),
                            SizedBox(width: 2),
                            Text('Capture', style: TextStyle(color: Color(0xFF0066FF), fontSize: 11, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            );

            if (isMobile) {
              return Column(
                children: [
                  sigBox,
                  const SizedBox(height: 16),
                  photoBox,
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: sigBox),
                const SizedBox(width: 14),
                Expanded(child: photoBox),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildDoctorDeclinedCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.person_off_outlined, color: Color(0xFFDC2626), size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Doctor Declined Profiling?',
                  style: TextStyle(
                    color: Color(0xFF991B1B),
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'If the doctor does not wish to undergo profiling, press below to exit safely without saving.',
            style: TextStyle(color: Color(0xFF7F1D1D), fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('wizard_step1_decline_exit_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.exit_to_app_rounded, size: 18),
              label: const Text(
                'Doctor Declines — Exit Profiling',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              onPressed: _onDoctorRejectsProfiling,
            ),
          ),
        ],
      ),
    );
  }

  void _showHcpSelectorModal() {
    String searchQuery = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final q = searchQuery.trim();
          List<Hcp> filtered;
          if (q.isEmpty) {
            filtered = _allDoctors.toList();
          } else {
            final matches = HcpDoctorMatchEngine.searchDoctorMatches(
              firstName: q,
              middleName: '',
              lastName: '',
              allDoctors: _allDoctors,
              specializations: _specializations,
              institutions: _institutions,
              limit: 50,
            );
            filtered = matches.map((m) => m.doctor).toList();
          }

          return Container(
            height: MediaQuery.of(context).size.height * 0.8,
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
                ),
                Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: TextField(
                    onChanged: (val) => setModalState(() => searchQuery = val),
                    style: const TextStyle(color: Color(0xFF0F172A)),
                    decoration: InputDecoration(
                      hintText: 'Search doctor by surname, firstname, or HCP ID...',
                      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                      prefixIcon: const Icon(Icons.search, color: Color(0xFF64748B)),
                      filled: true,
                      fillColor: const Color(0xFFF1F5F9),
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFF1F5F9),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.person_search_outlined, size: 36, color: Color(0xFF64748B)),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  searchQuery.trim().isNotEmpty
                                      ? 'No doctor found for "${searchQuery.trim()}"'
                                      : 'No doctors found in masterlist',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'This doctor does not exist in the HCP masterlist yet. To register a new doctor, close this search modal and tap "Add New Doctor" in Step 2.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Color(0xFF64748B), fontSize: 12, height: 1.4),
                                ),
                                const SizedBox(height: 14),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF0F172A),
                                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  icon: const Icon(Icons.close_rounded, size: 16),
                                  label: const Text('Close Search', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  onPressed: () => Navigator.pop(ctx),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (ctx, idx) {
                      final doc = filtered[idx];
                      final computedParts = [
                        if (doc.firstName.trim().isNotEmpty) doc.firstName.trim(),
                        if (doc.middleName != null && doc.middleName!.trim().isNotEmpty && doc.middleName!.trim() != '-') doc.middleName!.trim(),
                        if (doc.lastName.trim().isNotEmpty) doc.lastName.trim(),
                      ].join(' ');

                      final docFullName = (doc.hcpFullName != null && doc.hcpFullName!.trim().isNotEmpty && !doc.hcpFullName!.startsWith('HCP-'))
                          ? doc.hcpFullName!.trim()
                          : (computedParts.isNotEmpty ? computedParts : (doc.name ?? 'Unknown Doctor'));
                      final isSelected = _selectedDoctor?.name == doc.name;

                      return InkWell(
                        onTap: () {
                          Navigator.pop(ctx);
                          setState(() {
                            _selectedDoctor = doc;
                            _isCreatingNewDoctor = false;
                            _prepopulateDoctorData(doc);
                          });
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isSelected ? const Color(0xFF0066FF) : const Color(0xFFE2E8F0)),
                            boxShadow: const [
                              BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 1)),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                docFullName,
                                style: const TextStyle(color: Color(0xFF0B192C), fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: const Color(0xFFCBD5E1), width: 0.5),
                                    ),
                                    child: Text(
                                      doc.name ?? 'HCP-0000000',
                                      style: const TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w600, fontFamily: 'monospace'),
                                    ),
                                  ),
                                  if (doc.hcpType.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Text('• ${LocationResolver.resolveHcpTypeName(doc.hcpType, _hcpTypes)}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                                  ],
                                  if (doc.hcpPractice.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Text('• ${doc.hcpPractice}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.filter_alt_outlined, color: Color(0xFF64748B), size: 14),
                      SizedBox(width: 4),
                      Text('Filters applied for Is Active = Yes', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildDoctorPhotoAvatar({required double size}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: (_doctorPhotoBytes != null || (_doctorPhotoUrl != null && _doctorPhotoUrl!.isNotEmpty))
              ? const Color(0xFF0066FF).withOpacity(0.5)
              : const Color(0xFFCBD5E1),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: _doctorPhotoBytes != null
            ? Image.memory(_doctorPhotoBytes!, fit: BoxFit.cover)
            : (_doctorPhotoUrl != null && _doctorPhotoUrl!.isNotEmpty
                ? Image.network(
                    Provider.of<ApiService>(context, listen: false).formatFileUrl(_doctorPhotoUrl),
                    headers: Provider.of<ApiService>(context, listen: false).authHeaders,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(Icons.person, color: Color(0xFF64748B), size: 36),
                  )
                : const Center(
                    child: Icon(Icons.block_flipped, color: Color(0xFF94A3B8), size: 36),
                  )),
      ),
    );
  }

  Widget? _buildNameFieldRecognizerSuffix(TextEditingController controller) {
    final hasText = controller.text.trim().isNotEmpty;
    final hasMatches = _detectedDoctorMatches.isNotEmpty;
    return Tooltip(
      message: hasMatches
          ? '${_detectedDoctorMatches.length} matching HCP record(s) found. Tap to view suggestions.'
          : 'Smart HCP Recognizer Active (Type name to detect existing doctor)',
      child: InkWell(
        onTap: () {
          if (hasMatches) {
            setState(() {
              _showDoctorSuggestions = true;
            });
          } else {
            _onDoctorNameChanged();
          }
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 16,
                color: hasMatches
                    ? const Color(0xFF2563EB)
                    : (hasText ? const Color(0xFF64748B) : const Color(0xFFCBD5E1)),
              ),
              if (hasMatches) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Text(
                    '${_detectedDoctorMatches.length}',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF1E40AF),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDoctorSuggestionPopup() {
    if (!_showDoctorSuggestions || _detectedDoctorMatches.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF3B82F6), width: 1.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x180066FF),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header Bar with "Person available in HCP"
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFEFF6FF),
              borderRadius: BorderRadius.vertical(top: Radius.circular(10.5)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.psychology_rounded,
                    color: Color(0xFF1D4ED8),
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text(
                            'Person available in HCP',
                            style: TextStyle(
                              color: Color(0xFF1E40AF),
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${_detectedDoctorMatches.length} Found',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Doctor exists in universal HCP masterlist. Tap to select and auto-populate profile.',
                        style: TextStyle(
                          color: Color(0xFF3B82F6),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                  onPressed: () {
                    setState(() {
                      _showDoctorSuggestions = false;
                    });
                  },
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: 'Dismiss suggestions',
                ),
              ],
            ),
          ),

          // Scrollable List of matching doctors
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 230),
            child: Scrollbar(
              thumbVisibility: true,
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: _detectedDoctorMatches.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                itemBuilder: (ctx, idx) {
                  final match = _detectedDoctorMatches[idx];
                  final doc = match.doctor;
                  final isSelected = _selectedDoctor?.name == doc.name;

                  return InkWell(
                    onTap: () => _selectSuggestedDoctor(doc),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          // Doctor avatar / badge
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: isSelected ? const Color(0xFF0066FF) : const Color(0xFFF1F5F9),
                            backgroundImage: (doc.hcpPhoto != null && doc.hcpPhoto!.isNotEmpty)
                                ? NetworkImage(doc.hcpPhoto!)
                                : null,
                            child: (doc.hcpPhoto == null || doc.hcpPhoto!.isEmpty)
                                ? Text(
                                    doc.firstName.isNotEmpty ? doc.firstName[0].toUpperCase() : 'D',
                                    style: TextStyle(
                                      color: isSelected ? Colors.white : const Color(0xFF0066FF),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 12),
                          // Doctor info
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        'Dr. ${doc.fullName}',
                                        style: const TextStyle(
                                          color: Color(0xFF0F172A),
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (doc.name != null && doc.name!.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          doc.name!,
                                          style: const TextStyle(
                                            color: Color(0xFF64748B),
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${match.formattedSpecialty}${match.formattedWorkplace.isNotEmpty ? ' • ${match.formattedWorkplace}' : ''}',
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 11,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: match.isExact ? const Color(0xFFDCFCE7) : const Color(0xFFEFF6FF),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: match.isExact ? const Color(0xFF86EFAC) : const Color(0xFFBFDBFE),
                                        ),
                                      ),
                                      child: Text(
                                        match.matchReason,
                                        style: TextStyle(
                                          color: match.isExact ? const Color(0xFF15803D) : const Color(0xFF1D4ED8),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Select & Auto-populate Action Pill
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFF10B981) : const Color(0xFF0066FF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(isSelected ? Icons.check_circle_rounded : Icons.touch_app_rounded, size: 14, color: Colors.white),
                                const SizedBox(width: 4),
                                Text(
                                  isSelected ? 'Active Profile' : 'Auto-fill',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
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
    );
  }

  Widget _buildDoctorSearchField() {
    final hasDoctor = _selectedDoctor != null;
    final doctorTitle = hasDoctor
        ? ((_selectedDoctor!.hcpFullName != null && _selectedDoctor!.hcpFullName!.isNotEmpty && !_selectedDoctor!.hcpFullName!.startsWith('HCP-'))
            ? _selectedDoctor!.hcpFullName!
            : '${_selectedDoctor!.firstName} ${_selectedDoctor!.lastName}')
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'HCP',
          style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: _showHcpSelectorModal,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: hasDoctor ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: hasDoctor ? const Color(0xFF0066FF) : const Color(0xFFCBD5E1),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  hasDoctor ? Icons.person : Icons.search,
                  color: hasDoctor ? const Color(0xFF0066FF) : const Color(0xFF94A3B8),
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    hasDoctor ? '$doctorTitle (${_selectedDoctor!.name ?? ''})' : 'Search HCP...',
                    style: TextStyle(
                      color: hasDoctor ? const Color(0xFF0B192C) : const Color(0xFF94A3B8),
                      fontWeight: hasDoctor ? FontWeight.bold : FontWeight.normal,
                      fontSize: 13,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.arrow_drop_down, color: Color(0xFF64748B)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'To begin, search for your doctor by typing the surname, the firstname, or both in the box provided.',
          style: TextStyle(color: Color(0xFF64748B), fontSize: 11, height: 1.3),
        ),
      ],
    );
  }

  Widget _buildActionOrNewDoctorSection() {
    if (_isCreatingNewDoctor) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Profile Action',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              children: const [
                Icon(Icons.person_add_alt_1_rounded, size: 16, color: Color(0xFFB45309)),
                SizedBox(width: 8),
                Text(
                  'New HCP',
                  style: TextStyle(color: Color(0xFF92400E), fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              children: const [
                Icon(Icons.info_outline_rounded, color: Color(0xFFD97706), size: 16),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Doctor not in masterlist. Registering new doctor (Requires Managerial Approval).',
                    style: TextStyle(color: Color(0xFFB45309), fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          if (_isStep2Complete()) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0066FF),
                  side: const BorderSide(color: Color(0xFF0066FF), width: 1.2),
                  backgroundColor: const Color(0xFFEFF6FF),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.swap_horiz_rounded, size: 16, color: Color(0xFF0066FF)),
                label: const Text(
                  'Cancel & Search Existing Doctor',
                  style: TextStyle(color: Color(0xFF0066FF), fontWeight: FontWeight.bold, fontSize: 12),
                ),
                onPressed: _confirmResetDoctor,
              ),
            ),
          ],
        ],
      );
    } else if (_selectedDoctor != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Profile Action',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Row(
              children: [
                const Icon(Icons.verified_user_rounded, size: 16, color: Color(0xFF1D4ED8)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Existing HCP (${_selectedDoctor!.name ?? ''})',
                    style: const TextStyle(color: Color(0xFF1E40AF), fontWeight: FontWeight.bold, fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Row(
              children: const [
                Icon(Icons.check_circle_outline_rounded, color: Color(0xFF16A34A), size: 16),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Doctor verified in universal masterlist. Updating profile (Processed automatically).',
                    style: TextStyle(color: Color(0xFF15803D), fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          if (_isStep2Complete()) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFDC2626),
                  side: const BorderSide(color: Color(0xFFDC2626), width: 1.2),
                  backgroundColor: const Color(0xFFFEF2F2),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.cancel_outlined, size: 16, color: Color(0xFFDC2626)),
                label: const Text(
                  'Cancel / Select Another Doctor',
                  style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold, fontSize: 12),
                ),
                onPressed: _confirmResetDoctor,
              ),
            ),
          ],
        ],
      );
    } else {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Could not find your doctor?',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B192C),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                elevation: 0,
              ),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
              label: const Text('Add New Doctor', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              onPressed: _setupForNewDoctor,
            ),
          ),
        ],
      );
    }
  }

  Widget _buildStep2DoctorInfo() {
    final isMobile = MediaQuery.of(context).size.width < 700;
    final bool showDetails = _selectedDoctor != null || _isCreatingNewDoctor;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('DOCTOR\'S INFORMATION', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
              if (_selectedDoctor != null || _isCreatingNewDoctor)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _isCreatingNewDoctor ? const Color(0xFFFEF3C7) : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _isCreatingNewDoctor ? const Color(0xFFF59E0B) : const Color(0xFF3B82F6)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isCreatingNewDoctor ? Icons.person_add_alt_1_rounded : Icons.verified_user_rounded,
                        size: 13,
                        color: _isCreatingNewDoctor ? const Color(0xFFD97706) : const Color(0xFF2563EB),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _isCreatingNewDoctor ? 'New Doctor' : 'Existing Doctor',
                        style: TextStyle(
                          color: _isCreatingNewDoctor ? const Color(0xFFD97706) : const Color(0xFF2563EB),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _buildRejectionReasonBanner(),
          
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: const [
                BoxShadow(color: Color(0x06000000), blurRadius: 6, offset: Offset(0, 2)),
              ],
            ),
            child: isMobile
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildDoctorPhotoAvatar(size: 76),
                          const SizedBox(width: 14),
                          Expanded(child: _buildDoctorSearchField()),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _buildActionOrNewDoctorSection(),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildDoctorPhotoAvatar(size: 88),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 6,
                        child: _buildDoctorSearchField(),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        flex: 4,
                        child: _buildActionOrNewDoctorSection(),
                      ),
                    ],
                  ),
          ),

          if (!showDetails) ...[
            const SizedBox(height: 24),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF1F5F9),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.person_search_rounded, size: 40, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Ready to Profile Doctor',
                    style: TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Search for an existing HCP in the database or tap "Add New Doctor" to open the registration form.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13, height: 1.4),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 20),
            const Text(
              'BASIC INFO',
              style: TextStyle(
                color: Color(0xFF0F172A),
                fontSize: 14,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              '* indicates information that are mandatory',
              style: TextStyle(
                color: Color(0xFFDC2626),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),

            if (isMobile) ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _firstNameController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      onChanged: (_) {
                        _syncFullName();
                        _onDoctorNameChanged();
                      },
                      decoration: InputDecoration(
                        label: const Text.rich(
                          TextSpan(
                            text: 'First Name ',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                            children: [
                              TextSpan(text: '*', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        suffixIcon: _buildNameFieldRecognizerSuffix(_firstNameController),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _middleNameController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      onChanged: (_) {
                        _syncFullName();
                        _onDoctorNameChanged();
                      },
                      decoration: InputDecoration(
                        labelText: 'Middle Name',
                        labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        suffixIcon: _buildNameFieldRecognizerSuffix(_middleNameController),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _lastNameController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      onChanged: (_) {
                        _syncFullName();
                        _onDoctorNameChanged();
                      },
                      decoration: InputDecoration(
                        label: const Text.rich(
                          TextSpan(
                            text: 'Last Name ',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                            children: [
                              TextSpan(text: '*', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        suffixIcon: _buildNameFieldRecognizerSuffix(_lastNameController),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      key: const Key('wizard_step2_prc_number'),
                      controller: _prcNumberController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.characters,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'PRC Number',
                        hintText: 'e.g. 0123456',
                        labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                        suffixIcon: const Padding(
                          padding: EdgeInsets.only(right: 10),
                          child: Icon(
                            Icons.badge_outlined,
                            color: Color(0xFF0066FF),
                            size: 18,
                          ),
                        ),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _birthDateController,
                readOnly: true,
                style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                onTap: () async {
                  DateTime initial = DateTime(1985, 1, 1);
                  if (_birthDateController.text.isNotEmpty) {
                    try {
                      initial = DateTime.parse(_birthDateController.text);
                    } catch (_) {}
                  }
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: initial,
                    firstDate: DateTime(1920),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) {
                    final formatted = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                    setState(() {
                      _birthDateController.text = formatted;
                    });
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Birth Date',
                  labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  suffixIcon: const Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: Icon(
                      Icons.calendar_month_rounded,
                      color: Color(0xFF0066FF),
                      size: 18,
                    ),
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFFCBD5E1)), borderRadius: BorderRadius.circular(8)),
                  focusedBorder: OutlineInputBorder(
                    borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _firstNameController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Color(0xFF0F172A)),
                      onChanged: (_) {
                        _syncFullName();
                        _onDoctorNameChanged();
                      },
                      decoration: InputDecoration(
                        label: const Text.rich(
                          TextSpan(
                            text: 'First Name ',
                            style: TextStyle(color: Color(0xFF64748B)),
                            children: [
                              TextSpan(text: '*', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        suffixIcon: _buildNameFieldRecognizerSuffix(_firstNameController),
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _middleNameController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Color(0xFF0F172A)),
                      onChanged: (_) {
                        _syncFullName();
                        _onDoctorNameChanged();
                      },
                      decoration: InputDecoration(
                        labelText: 'Middle Name',
                        labelStyle: const TextStyle(color: Color(0xFF64748B)),
                        suffixIcon: _buildNameFieldRecognizerSuffix(_middleNameController),
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _lastNameController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Color(0xFF0F172A)),
                      onChanged: (_) {
                        _syncFullName();
                        _onDoctorNameChanged();
                      },
                      decoration: InputDecoration(
                        label: const Text.rich(
                          TextSpan(
                            text: 'Last Name ',
                            style: TextStyle(color: Color(0xFF64748B)),
                            children: [
                              TextSpan(text: '*', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        suffixIcon: _buildNameFieldRecognizerSuffix(_lastNameController),
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      key: const Key('wizard_step2_prc_number'),
                      controller: _prcNumberController,
                      readOnly: false,
                      textCapitalization: TextCapitalization.characters,
                      style: const TextStyle(color: Color(0xFF0F172A)),
                      decoration: InputDecoration(
                        labelText: 'PRC Number',
                        hintText: 'e.g. 0123456',
                        labelStyle: const TextStyle(color: Color(0xFF64748B)),
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8)),
                        suffixIcon: const Padding(
                          padding: EdgeInsets.only(right: 12),
                          child: Icon(
                            Icons.badge_outlined,
                            color: Color(0xFF0066FF),
                            size: 20,
                          ),
                        ),
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _birthDateController,
                      readOnly: true,
                      style: const TextStyle(color: Color(0xFF0F172A)),
                      onTap: () async {
                        DateTime initial = DateTime(1985, 1, 1);
                        if (_birthDateController.text.isNotEmpty) {
                          try {
                            initial = DateTime.parse(_birthDateController.text);
                          } catch (_) {}
                        }
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: initial,
                          firstDate: DateTime(1920),
                          lastDate: DateTime.now(),
                        );
                        if (picked != null) {
                          final formatted = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                          setState(() {
                            _birthDateController.text = formatted;
                          });
                        }
                      },
                      decoration: InputDecoration(
                        labelText: 'Birth Date',
                        labelStyle: const TextStyle(color: Color(0xFF64748B)),
                        suffixIcon: const Padding(
                          padding: EdgeInsets.only(right: 12),
                          child: Icon(
                            Icons.calendar_month_rounded,
                            color: Color(0xFF0066FF),
                            size: 20,
                          ),
                        ),
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFFCBD5E1)), borderRadius: BorderRadius.circular(8)),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(child: SizedBox.shrink()),
                ],
              ),
            ],
            _buildDoctorSuggestionPopup(),
            const SizedBox(height: 20),

            const Text('SPECIALIZATION / TYPE / PRACTICE', style: TextStyle(color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),

            Builder(
              builder: (context) {
                final specialtyCard = Column(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: const [
                          BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 1)),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            color: const Color(0xFFF1F5F9),
                            child: Row(
                              children: const [
                                SizedBox(width: 24, child: Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 14)),
                                Expanded(child: Text('Specialty Name *', style: TextStyle(color: Color(0xFF475569), fontSize: 12, fontWeight: FontWeight.bold))),
                                Text('Sub Specialty Name', style: TextStyle(color: Color(0xFF475569), fontSize: 12, fontWeight: FontWeight.bold)),
                                SizedBox(width: 24),
                              ],
                            ),
                          ),
                          ..._selectedSpecialties.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final s = entry.value;

                            final rawSpec = (s.specialtyName != null && s.specialtyName!.isNotEmpty) ? s.specialtyName! : (s.hcpSpecialty ?? '');
                            final specName = LocationResolver.resolveSpecialtyName(rawSpec, _specializations);
                            final rawSub = (s.subSpecialtyName != null && s.subSpecialtyName!.isNotEmpty && s.subSpecialtyName != '-') ? s.subSpecialtyName! : (s.subSpecialty ?? '-');
                            final subName = (rawSub != '-' && rawSub.isNotEmpty) ? LocationResolver.resolveSpecialtyName(rawSub, _specializations) : '-';

                            return InkWell(
                              onTap: () => _showEditSpecialtyDialog(idx),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                child: Row(
                                  children: [
                                    InkWell(
                                      onTap: () {
                                        setState(() {
                                          for (int i = 0; i < _selectedSpecialties.length; i++) {
                                            final item = _selectedSpecialties[i];
                                            _selectedSpecialties[i] = SubmissionSpecialty(
                                              preferred: (i == idx),
                                              hcpSpecialty: item.hcpSpecialty,
                                              specialtyName: item.specialtyName,
                                              subSpecialty: item.subSpecialty,
                                              subSpecialtyName: item.subSpecialtyName,
                                            );
                                          }
                                        });
                                      },
                                      child: SizedBox(
                                        width: 24,
                                        child: Icon(
                                          s.preferred ? Icons.star_rounded : Icons.star_border_rounded,
                                          color: s.preferred ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1),
                                          size: 18,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        specName.isNotEmpty ? specName : 'Select Specialty',
                                        style: TextStyle(
                                          color: specName.isNotEmpty ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                          fontWeight: s.preferred ? FontWeight.bold : FontWeight.normal,
                                          fontSize: 12.5,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      subName,
                                      style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                    ),
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      onTap: () => _showEditSpecialtyDialog(idx),
                                      child: const Padding(
                                        padding: EdgeInsets.only(left: 4),
                                        child: Icon(Icons.edit_outlined, size: 14, color: Color(0xFF0066FF)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0B192C),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.add, size: 15, color: Colors.white),
                        label: const Text('Add Specialization', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        onPressed: _showAddSpecialtySelector,
                      ),
                    ),
                  ],
                );

                final typePracticeCard = Column(
                  children: [
                    DropdownButtonFormField<String>(
                      value: _selectedHcpType != null && _hcpTypes.any((t) => t.name == _selectedHcpType)
                          ? _selectedHcpType
                          : (_hcpTypes.isNotEmpty ? _hcpTypes.first.name : null),
                      dropdownColor: Colors.white,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'HCP Type *',
                        labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: isMobile,
                        enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFFCBD5E1)), borderRadius: BorderRadius.circular(8)),
                        focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2), borderRadius: BorderRadius.circular(8)),
                      ),
                      items: _hcpTypes.map((t) => DropdownMenuItem<String>(
                        value: t.name,
                        child: Text(
                          t.typeName.isNotEmpty ? t.typeName : LocationResolver.resolveHcpTypeName(t.name, _hcpTypes),
                          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                        ),
                      )).toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedHcpType = val);
                      },
                    ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (_) {
                        final practiceItems = HcpPracticeResolver.ensureOptionPresent(
                          _hcpPracticeOptions,
                          _selectedPractice,
                        );
                        final safePractice = HcpPracticeResolver.matchDropdownValue(
                              practiceItems,
                              _selectedPractice,
                            ) ??
                            (practiceItems.isNotEmpty ? practiceItems.first : null);
                        return DropdownButtonFormField<String>(
                          key: const Key('wizard_step2_hcp_practice'),
                          value: safePractice,
                          dropdownColor: Colors.white,
                          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                          decoration: InputDecoration(
                            labelText: 'HCP Practice *',
                            labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                            filled: true,
                            fillColor: Colors.white,
                            isDense: isMobile,
                            enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFFCBD5E1)), borderRadius: BorderRadius.circular(8)),
                            focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2), borderRadius: BorderRadius.circular(8)),
                          ),
                          items: practiceItems
                              .map((p) => DropdownMenuItem<String>(value: p, child: Text(p)))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _selectedPractice = val);
                          },
                        );
                      },
                    ),
                  ],
                );

                if (isMobile) {
                  return Column(
                    children: [
                      specialtyCard,
                      const SizedBox(height: 16),
                      typePracticeCard,
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: specialtyCard),
                    const SizedBox(width: 14),
                    Expanded(flex: 2, child: typePracticeCard),
                  ],
                );
              },
            ),
            const SizedBox(height: 20),

            const Text('WORKPLACES & CONTACT INFO', style: TextStyle(color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),

            Builder(
              builder: (context) {
                final hasRejectedWorkplace = _selectedWorkplaces.any((w) {
                  final rawWp = (w.workplaceName != null && w.workplaceName!.isNotEmpty) ? w.workplaceName! : (w.hcpWorkplace ?? '');
                  final matched = _institutions.firstWhere(
                    (i) => i.name.toLowerCase() == rawWp.toLowerCase() || i.institutionName.toLowerCase() == rawWp.toLowerCase(),
                    orElse: () => Institution(name: rawWp, institutionName: rawWp),
                  );
                  return matched.isRejected || w.workflowState == 'Rejected';
                });

                final workplaceCard = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasRejectedWorkplace)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Row(
                          children: const [
                            Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 20),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'One or more linked institutions were REJECTED by SFE. Please remove them or submit an updated proposal before finalizing doctor profiling.',
                                style: TextStyle(color: Color(0xFFB91C1C), fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: const [
                          BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 1)),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            color: const Color(0xFFF1F5F9),
                            child: Row(
                              children: const [
                                SizedBox(width: 24, child: Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 14)),
                                Expanded(child: Text('Workplace Name *', style: TextStyle(color: Color(0xFF475569), fontSize: 12, fontWeight: FontWeight.bold))),
                                Text('City / Province', style: TextStyle(color: Color(0xFF475569), fontSize: 12, fontWeight: FontWeight.bold)),
                                SizedBox(width: 24),
                              ],
                            ),
                          ),
                          ..._selectedWorkplaces.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final w = entry.value;

                            final rawWp = (w.workplaceName != null && w.workplaceName!.isNotEmpty) ? w.workplaceName! : (w.hcpWorkplace ?? '');
                            final wpName = LocationResolver.resolveInstitutionName(rawWp, _institutions);
                            final rawProv = (w.provinceName != null && w.provinceName!.isNotEmpty) ? w.provinceName! : (w.provinceTitle ?? '');
                            final rawCity = (w.cityMunicipality != null && w.cityMunicipality!.isNotEmpty) ? w.cityMunicipality! : (w.cityTitle ?? '');
                            final resolvedProv = LocationResolver.resolveProvinceName(rawProv);
                            final resolvedCity = LocationResolver.resolveCityName(rawCity);
                            final locStr = LocationResolver.formatLocation(cityMunicipality: resolvedCity, provinceName: resolvedProv);

                            final statusNote = LocationResolver.getInstitutionApprovalStatusNote(w.hcpWorkplace ?? rawWp, _institutions);
                            final isApprovedInst = LocationResolver.isApprovedInstitution(w.hcpWorkplace ?? rawWp, _institutions);

                            final matchedInst = _institutions.firstWhere(
                              (i) => i.name.toLowerCase() == (w.hcpWorkplace ?? rawWp).toLowerCase() || i.institutionName.toLowerCase() == (w.hcpWorkplace ?? rawWp).toLowerCase(),
                              orElse: () => Institution(name: w.hcpWorkplace ?? rawWp, institutionName: wpName),
                            );
                            final isRejectedInst = matchedInst.isRejected || w.workflowState == 'Rejected' || statusNote.contains('REJECTED');

                            return InkWell(
                              onTap: () => _showEditWorkplaceDialog(idx),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        InkWell(
                                          onTap: () {
                                            setState(() {
                                              for (int i = 0; i < _selectedWorkplaces.length; i++) {
                                                final item = _selectedWorkplaces[i];
                                                _selectedWorkplaces[i] = item.copyWith(preferred: (i == idx));
                                              }
                                            });
                                          },
                                          child: SizedBox(
                                            width: 24,
                                            child: Icon(
                                              w.preferred ? Icons.star_rounded : Icons.star_border_rounded,
                                              color: w.preferred ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1),
                                              size: 18,
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  wpName.isNotEmpty ? wpName : 'Select Workplace',
                                                  style: TextStyle(
                                                    color: isRejectedInst
                                                        ? const Color(0xFFDC2626)
                                                        : (wpName.isNotEmpty ? const Color(0xFF0F172A) : const Color(0xFF94A3B8)),
                                                    fontWeight: (isRejectedInst || w.preferred) ? FontWeight.bold : FontWeight.normal,
                                                    fontSize: 12.5,
                                                  ),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (isRejectedInst) ...[
                                                GestureDetector(
                                                  onTap: () {
                                                    ScaffoldMessenger.of(context).showSnackBar(
                                                      SnackBar(
                                                        content: Text('REJECTED: ${matchedInst.rejectionReason ?? "Invalid institution details"}. Tap "Remap" to select an approved facility.'),
                                                        behavior: SnackBarBehavior.floating,
                                                        backgroundColor: const Color(0xFFDC2626),
                                                      ),
                                                    );
                                                  },
                                                  child: Container(
                                                    margin: const EdgeInsets.only(left: 6),
                                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFFEF2F2),
                                                      border: Border.all(color: const Color(0xFFFCA5A5)),
                                                      borderRadius: BorderRadius.circular(4),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        const Icon(Icons.cancel_rounded, size: 10, color: Color(0xFFDC2626)),
                                                        const SizedBox(width: 2),
                                                        Text(
                                                          matchedInst.rejectionDisplayLabel,
                                                          style: const TextStyle(color: Color(0xFFDC2626), fontSize: 9.5, fontWeight: FontWeight.bold),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: () async {
                                                    final changed = await RemapInstitutionDialog.show(context, matchedInst);
                                                    if (changed == true) {
                                                      final api = Provider.of<ApiService>(context, listen: false);
                                                      setState(() {
                                                        _institutions = api.cachedInstitutions;
                                                        for (int i = 0; i < _selectedWorkplaces.length; i++) {
                                                          final cur = _selectedWorkplaces[i];
                                                          if (cur.hcpWorkplace == matchedInst.name || cur.workplaceName == matchedInst.institutionName) {
                                                            final latestInst = _institutions.firstWhere(
                                                              (inst) => inst.name == matchedInst.name,
                                                              orElse: () => matchedInst,
                                                            );
                                                            _selectedWorkplaces[i] = cur.copyWith(
                                                              workflowState: latestInst.workflowState,
                                                            );
                                                          }
                                                        }
                                                      });
                                                      if (mounted) {
                                                        ScaffoldMessenger.of(context).showSnackBar(
                                                          const SnackBar(
                                                            content: Text('Facility remapped successfully! Existing doctor signature and consent preserved.'),
                                                            backgroundColor: Color(0xFF16A34A),
                                                            behavior: SnackBarBehavior.floating,
                                                          ),
                                                        );
                                                      }
                                                    }
                                                  },
                                                  child: Container(
                                                    margin: const EdgeInsets.only(left: 5),
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFF0066FF),
                                                      borderRadius: BorderRadius.circular(4),
                                                    ),
                                                    child: const Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        Icon(Icons.swap_horiz_rounded, size: 10, color: Colors.white),
                                                        SizedBox(width: 2),
                                                        Text(
                                                          'Remap',
                                                          style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ]
                                              else if (w.workflowState == 'Pending Approval' || w.workflowState == 'Pending SFE Approval' || w.isCustom)
                                                Container(
                                                  margin: const EdgeInsets.only(left: 6),
                                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFFFFBEB),
                                                    border: Border.all(color: const Color(0xFFFDE68A)),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: const Text('Pending Approval', style: TextStyle(color: Color(0xFFD97706), fontSize: 9.5, fontWeight: FontWeight.bold)),
                                                ),
                                            ],
                                          ),
                                        ),
                                        Text(
                                          locStr.isNotEmpty ? locStr : '-',
                                          style: TextStyle(
                                            color: isRejectedInst ? const Color(0xFFDC2626) : const Color(0xFF64748B),
                                            fontSize: 11,
                                            fontWeight: isRejectedInst ? FontWeight.bold : FontWeight.normal,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(width: 6),
                                        GestureDetector(
                                          onTap: () => _showEditWorkplaceDialog(idx),
                                          child: const Padding(
                                            padding: EdgeInsets.only(left: 4),
                                            child: Icon(Icons.edit_outlined, size: 14, color: Color(0xFF0066FF)),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (isRejectedInst || (!isApprovedInst && statusNote.trim().isNotEmpty))
                                      Padding(
                                        padding: const EdgeInsets.only(left: 24, top: 4),
                                        child: Row(
                                          children: [
                                            Icon(
                                              isRejectedInst
                                                  ? Icons.cancel_rounded
                                                  : Icons.hourglass_top_rounded,
                                              size: 11,
                                              color: isRejectedInst
                                                  ? const Color(0xFFDC2626)
                                                  : const Color(0xFFD97706),
                                            ),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                isRejectedInst ? matchedInst.rejectionDisplayLabel : statusNote,
                                                style: TextStyle(
                                                  color: isRejectedInst
                                                      ? const Color(0xFFDC2626)
                                                      : const Color(0xFFD97706),
                                                  fontSize: 10.5,
                                                  fontStyle: FontStyle.italic,
                                                  fontWeight: isRejectedInst ? FontWeight.bold : FontWeight.w500,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0B192C),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.add, size: 15, color: Colors.white),
                          label: const Text('Add Institution', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: _showAddWorkplaceSelector,
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0B192C),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.add_business_rounded, size: 15, color: Colors.white),
                          label: const Text('Propose New Institution', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: () async {
                            final doctorFullName = '${_firstNameController.text} ${_lastNameController.text}'.trim();
                            final newInst = await ProposeInstitutionDialog.show(
                              context,
                              requiresDsmApproval: true,
                              linkedDoctorName: doctorFullName.isNotEmpty ? doctorFullName : null,
                            );
                            if (newInst != null) {
                              if (!_institutions.any((i) => i.name == newInst.name)) {
                                setState(() {
                                  _institutions.insert(0, newInst);
                                });
                              }
                              final loc = LocationResolver.resolveCompleteWorkplaceLocation(
                                institutionIdOrName: newInst.name,
                                institutionName: newInst.institutionName,
                                rawCity: newInst.rawCityMunicipality ?? newInst.cityMunicipality,
                                rawProvince: newInst.rawProvinceName ?? newInst.provinceName,
                                rawRegion: newInst.rawRegionName ?? newInst.regionName,
                                streetAddress: newInst.streetAddress,
                                institutions: _institutions,
                              );
                              setState(() {
                                final shouldBePref = _selectedWorkplaces.isEmpty;
                                _selectedWorkplaces.add(SubmissionWorkplace(
                                  preferred: shouldBePref,
                                  hcpWorkplace: loc.workplaceId,
                                  workplaceName: loc.workplaceName,
                                  cityMunicipality: loc.cityId,
                                  cityTitle: loc.cityName,
                                  provinceName: loc.provinceId,
                                  provinceTitle: loc.provinceName,
                                  regionName: loc.regionId,
                                  regionTitle: loc.regionName,
                                  workflowState: newInst.workflowState,
                                  rejectionReason: newInst.rejectionReason,
                                  isCustom: true,
                                ));
                              });
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                );

                final contactCard = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: const [
                          BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 1)),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            color: const Color(0xFFF1F5F9),
                            child: Row(
                              children: const [
                                SizedBox(width: 24, child: Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 14)),
                                Expanded(child: Text('Mobile/Phone Number', style: TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.bold))),
                                Text('Email Address', style: TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.bold)),
                                SizedBox(width: 24),
                              ],
                            ),
                          ),
                          ..._contacts.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final c = entry.value;
                            return InkWell(
                              onTap: () => _showEditContactDialog(idx),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                child: Row(
                                  children: [
                                    InkWell(
                                      onTap: () {
                                        setState(() {
                                          for (int i = 0; i < _contacts.length; i++) {
                                            final item = _contacts[i];
                                            _contacts[i] = SubmissionContact(
                                              preferred: (i == idx),
                                              contactNumber: item.contactNumber,
                                              emailAddress: item.emailAddress,
                                            );
                                          }
                                        });
                                      },
                                      child: SizedBox(
                                        width: 24,
                                        child: Icon(
                                          c.preferred ? Icons.star_rounded : Icons.star_border_rounded,
                                          size: 18,
                                          color: c.preferred ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              c.contactNumber ?? 'N/A',
                                              style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (c.preferred) ...[
                                            const SizedBox(width: 4),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFEF3C7),
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: const Color(0xFFF59E0B), width: 0.5),
                                              ),
                                              child: const Text('Preferred', style: TextStyle(color: Color(0xFFB45309), fontSize: 9, fontWeight: FontWeight.bold)),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        c.emailAddress ?? '',
                                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      onTap: () => _showEditContactDialog(idx),
                                      child: const Padding(
                                        padding: EdgeInsets.only(left: 4),
                                        child: Icon(Icons.edit_outlined, size: 14, color: Color(0xFF0066FF)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0B192C),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.add, size: 15, color: Colors.white),
                        label: const Text('Add Contact/Email', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        onPressed: _showAddContactSelector,
                      ),
                    ),
                  ],
                );

                if (isMobile) {
                  return Column(
                    children: [
                      workplaceCard,
                      const SizedBox(height: 16),
                      contactCard,
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: workplaceCard),
                    const SizedBox(width: 14),
                    Expanded(child: contactCard),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // --- STEP 3: SURVEY QUESTIONNAIRE ---
  Widget _buildStep3Survey() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final baseProgList = _programs.isNotEmpty ? _programs : apiService.availablePrograms;
    final progList = List<String>.from(baseProgList);
    if (_selectedProgram.isNotEmpty && !progList.contains(_selectedProgram)) {
      progList.insert(0, _selectedProgram);
    }
    final currentVal = progList.contains(_selectedProgram)
        ? _selectedProgram
        : (progList.isNotEmpty ? progList.first : null);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('SURVEY QUESTIONNAIRE', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: currentVal,
            dropdownColor: Colors.white,
            style: const TextStyle(color: Color(0xFF0F172A)),
            decoration: InputDecoration(
              labelText: 'Account/Program',
              labelStyle: const TextStyle(color: Color(0xFF64748B)),
              filled: true,
              fillColor: Colors.white,
              enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFFCBD5E1)), borderRadius: BorderRadius.circular(8)),
              focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2), borderRadius: BorderRadius.circular(8)),
            ),
            items: progList.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
            onChanged: (val) async {
              if (val != null) {
                setState(() {
                  _selectedProgram = val;
                });
                apiService.setProgram(val);
                _updateActiveSurveyForProgram(val);
                final resolved = await apiService.resolveUserTerritory(program: val);
                if (mounted) {
                  setState(() {
                    _selectedTerritory = resolved.territoryCode;
                    _territoryManagerController.text = resolved.territoryManager;
                  });
                }
                if (_selectedDoctor != null && !_isCreatingNewDoctor) {
                  _prepopulateDoctorData(_selectedDoctor!);
                }
              }
            },
          ),
          const SizedBox(height: 20),
          if (_activeSurvey == null || _activeSurvey!.questions.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F9FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBAE6FD)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded, color: Color(0xFF0284C7), size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'No survey questionnaire is currently configured for "$currentVal". You can proceed directly to the next step.',
                      style: const TextStyle(color: Color(0xFF0369A1), fontSize: 13, height: 1.4),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            // Active HCP Survey Template Summary & Selector
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.assignment_outlined, color: Color(0xFF1D4ED8), size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _activeSurvey!.templateName,
                          style: const TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (_activeSurvey!.name.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDBEAFE),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            _activeSurvey!.name,
                            style: const TextStyle(
                              color: Color(0xFF1D4ED8),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_activeSurvey!.description != null && _activeSurvey!.description!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      _activeSurvey!.description!.trim(),
                      style: const TextStyle(color: Color(0xFF475569), fontSize: 12.5, height: 1.35),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Text(
                        '${_activeSurvey!.questions.length} question(s)',
                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      if (_activeSurvey!.questions.any((q) => q.required))
                        Text(
                          '• ${_activeSurvey!.questions.where((q) => q.required).length} required',
                          style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      Text(
                        '• $_answeredSurveyCount answered',
                        style: const TextStyle(color: Color(0xFF0F766E), fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  if (_matchingSurveyTemplates.length > 1) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: const Key('survey_template_selector'),
                      value: _activeSurvey!.name,
                      dropdownColor: Colors.white,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Survey Template',
                        labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      items: _matchingSurveyTemplates
                          .map((t) => DropdownMenuItem(
                                value: t.name,
                                child: Text('${t.templateName} (${t.name})'),
                              ))
                          .toList(),
                      onChanged: (templateId) {
                        if (templateId == null || templateId == _activeSurvey?.name) return;
                        final chosen = _matchingSurveyTemplates.firstWhere(
                          (t) => t.name == templateId,
                          orElse: () => _activeSurvey!,
                        );
                        setState(() {
                          _applySelectedSurveyTemplate(chosen, preserveExisting: false);
                        });
                      },
                    ),
                  ],
                ],
              ),
            ),

            // Dynamic HCP Survey Question Cards (Single choice, Multiple choice, Text or number/s)
            ...List.generate(_activeSurvey!.questions.length, (qIndex) {
              final q = _activeSurvey!.questions[qIndex];
              final qKey = q.questionId;
              final parsedOptions = q.choices;
              final currentAns = (_surveyAnswers[qKey] ?? '').trim();
              final bool isMissingRequired =
                  _surveyValidationAttempted && q.required && !_isSurveyQuestionAnswered(q);
              final fieldKey = ValueKey('${_activeSurvey!.name}_$qKey');

              Widget buildQuestionHeader() {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isMissingRequired ? const Color(0xFFFEE2E2) : const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${qIndex + 1}',
                        style: TextStyle(
                          color: isMissingRequired ? const Color(0xFFDC2626) : const Color(0xFF1D4ED8),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          style: const TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                          ),
                          children: [
                            TextSpan(text: q.surveyQuestion),
                            if (q.required)
                              const TextSpan(
                                text: ' *',
                                style: TextStyle(
                                  color: Color(0xFFDC2626),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }

              Widget buildInputControl() {
                if (q.isSingleChoice && parsedOptions.isNotEmpty) {
                  if (parsedOptions.length > 8) {
                    final String? validSelection =
                        parsedOptions.contains(currentAns) ? currentAns : null;
                    return DropdownButtonFormField<String>(
                      key: Key('survey_q_${qKey}_dropdown'),
                      value: validSelection,
                      dropdownColor: Colors.white,
                      hint: const Text('Select an option...', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13.5),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      items: parsedOptions
                          .map((opt) => DropdownMenuItem(value: opt, child: Text(opt)))
                          .toList(),
                      onChanged: (val) => setState(() {
                        if (val == null || val.trim().isEmpty) {
                          _surveyAnswers.remove(qKey);
                        } else {
                          _surveyAnswers[qKey] = val.trim();
                        }
                      }),
                    );
                  }

                  return Column(
                    children: List.generate(parsedOptions.length, (optIdx) {
                      final opt = parsedOptions[optIdx];
                      final isSelected = currentAns == opt;
                      return Padding(
                        padding: EdgeInsets.only(bottom: optIdx == parsedOptions.length - 1 ? 0 : 8),
                        child: InkWell(
                          key: Key('survey_q_${qKey}_opt_$optIdx'),
                          borderRadius: BorderRadius.circular(8),
                          onTap: () {
                            setState(() {
                              if (isSelected && !q.required) {
                                _surveyAnswers.remove(qKey);
                              } else {
                                _surveyAnswers[qKey] = opt;
                              }
                            });
                          },
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                                width: isSelected ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                                  size: 19,
                                  color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF94A3B8),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    opt,
                                    style: TextStyle(
                                      color: isSelected ? const Color(0xFF1D4ED8) : const Color(0xFF334155),
                                      fontSize: 13.5,
                                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  );
                }

                if (q.isMultipleChoice && parsedOptions.isNotEmpty) {
                  final selectedSet = SubmissionAnswer.decodeMultipleChoice(
                    currentAns,
                    knownChoices: parsedOptions,
                  ).toSet();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Select all that apply',
                          style: TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
                        ),
                      ),
                      ...List.generate(parsedOptions.length, (optIdx) {
                        final opt = parsedOptions[optIdx];
                        final isSelected = selectedSet.contains(opt);
                        return Padding(
                          padding: EdgeInsets.only(bottom: optIdx == parsedOptions.length - 1 ? 0 : 8),
                          child: InkWell(
                            key: Key('survey_q_${qKey}_chk_$optIdx'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              setState(() {
                                final updated = Set<String>.from(selectedSet);
                                if (isSelected) {
                                  updated.remove(opt);
                                } else {
                                  updated.add(opt);
                                }
                                final ordered = parsedOptions.where(updated.contains).toList();
                                final encoded = SubmissionAnswer.encodeMultipleChoice(ordered);
                                if (encoded.isEmpty) {
                                  _surveyAnswers.remove(qKey);
                                } else {
                                  _surveyAnswers[qKey] = encoded;
                                }
                              });
                            },
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                                  width: isSelected ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    isSelected ? Icons.check_box : Icons.check_box_outline_blank,
                                    size: 19,
                                    color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF94A3B8),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      opt,
                                      style: TextStyle(
                                        color: isSelected ? const Color(0xFF1D4ED8) : const Color(0xFF334155),
                                        fontSize: 13.5,
                                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                }

                return TextFormField(
                  key: fieldKey,
                  initialValue: currentAns,
                  style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'Enter your answer...',
                    hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    filled: true,
                    fillColor: Colors.white,
                    enabledBorder: OutlineInputBorder(
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onChanged: (val) {
                    setState(() {
                      if (val.trim().isEmpty) {
                        _surveyAnswers.remove(qKey);
                      } else {
                        _surveyAnswers[qKey] = val;
                      }
                    });
                  },
                );
              }

              return Container(
                key: Key('survey_question_card_$qKey'),
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isMissingRequired ? const Color(0xFFDC2626) : const Color(0xFFE2E8F0),
                    width: isMissingRequired ? 1.5 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    buildQuestionHeader(),
                    const SizedBox(height: 10),
                    buildInputControl(),
                    if (isMissingRequired) ...[
                      const SizedBox(height: 8),
                      const Row(
                        children: [
                          Icon(Icons.error_outline_rounded, size: 14, color: Color(0xFFDC2626)),
                          SizedBox(width: 4),
                          Text(
                            'This question is required.',
                            style: TextStyle(color: Color(0xFFDC2626), fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }



  Widget _buildRejectionReasonBanner() {
    if (!widget.isResubmission) return const SizedBox.shrink();
    final remarks = (_liveRejectionRemarks ?? widget.existingSubmission?.rejectionRemarks ?? '').trim();
    if (remarks.isEmpty) return const SizedBox.shrink();
    final rejectedBy = _liveRejectedBy ?? widget.existingSubmission?.rejectedBy;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.5),
        boxShadow: const [
          BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cancel_outlined, color: Color(0xFFDC2626), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rejectedBy != null && rejectedBy.isNotEmpty
                      ? 'Rejection Note from $rejectedBy'
                      : 'DSM Rejection Note & Reason',
                  style: const TextStyle(
                    color: Color(0xFF991B1B),
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFEF4444)),
                ),
                child: const Text(
                  'Needs Correction',
                  style: TextStyle(
                    color: Color(0xFFDC2626),
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: SelectableText(
              remarks,
              style: const TextStyle(
                color: Color(0xFF1E293B),
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Please update the doctor details according to the manager\'s note above, then proceed to the Review tab to resubmit.',
            style: TextStyle(color: Color(0xFF7F1D1D), fontSize: 11.5, fontStyle: FontStyle.italic),
          ),
        ],
      ),
    );
  }

  // --- CHANGES STEP ---
  Widget _buildChangesStep() {
    final apiService = Provider.of<ApiService>(context, listen: false);

    final currentDoctor = _isCreatingNewDoctor ? null : (_selectedDoctor ?? widget.doctor);
    final bool isExistingDoctor = !_isCreatingNewDoctor && currentDoctor != null && (currentDoctor.name?.isNotEmpty ?? false);

    final fn = _firstNameController.text.trim();
    final mn = _middleNameController.text.trim();
    final ln = _lastNameController.text.trim();
    final parts = [
      if (fn.isNotEmpty) fn,
      if (mn.isNotEmpty && mn != '-') mn,
      if (ln.isNotEmpty) ln,
    ];
    final fullDoctorName = parts.where((p) => p.isNotEmpty).join(' ');

    final List<Map<String, String>> basicChanges = [];
    final List<Map<String, dynamic>> specAdded = [];
    final List<Map<String, dynamic>> specRemoved = [];
    final List<Map<String, dynamic>> wpAdded = [];
    final List<Map<String, dynamic>> wpRemoved = [];
    final List<Map<String, dynamic>> contactAdded = [];
    final List<Map<String, dynamic>> contactRemoved = [];

    if (isExistingDoctor) {
      if (ln != currentDoctor.lastName) {
        basicChanges.add({
          'field': 'last_name',
          'label': 'Last Name',
          'old': currentDoctor.lastName,
          'new': ln,
        });
      }
      if (fn != currentDoctor.firstName) {
        basicChanges.add({
          'field': 'first_name',
          'label': 'First Name',
          'old': currentDoctor.firstName,
          'new': fn,
        });
      }
      if (mn != (currentDoctor.middleName ?? '')) {
        basicChanges.add({
          'field': 'middle_name',
          'label': 'Middle Name',
          'old': currentDoctor.middleName ?? '-',
          'new': mn,
        });
      }
      if (_birthDateController.text.trim().isNotEmpty &&
          _birthDateController.text.trim() != (currentDoctor.birthDate ?? '')) {
        basicChanges.add({
          'field': 'birth_date',
          'label': 'Birth Date',
          'old': currentDoctor.birthDate ?? '-',
          'new': _birthDateController.text.trim(),
        });
      }
      final reviewPrc = _prcNumberController.text.trim();
      final reviewOldPrc = _initialPrcNumber.isNotEmpty
          ? _initialPrcNumber
          : (currentDoctor.prcNumber ?? '').trim();
      if (reviewPrc.isNotEmpty && reviewPrc != reviewOldPrc) {
        basicChanges.add({
          'field': 'prc_number',
          'label': 'PRC Number',
          'old': reviewOldPrc.isNotEmpty ? reviewOldPrc : '-',
          'new': reviewPrc,
        });
      }
      if (_selectedHcpType != null && _selectedHcpType != currentDoctor.hcpType) {
        basicChanges.add({
          'field': 'hcp_type',
          'label': 'HCP Type',
          'old': currentDoctor.hcpType,
          'new': _selectedHcpType ?? '-',
        });
      }
      if (_selectedPractice != currentDoctor.hcpPractice) {
        basicChanges.add({
          'field': 'hcp_practice',
          'label': 'HCP Practice',
          'old': currentDoctor.hcpPractice,
          'new': _selectedPractice,
        });
      }

      final oldSpecs = currentDoctor.specialties.map((s) => s.hcpSpecialty).toSet();
      final newSpecs = _selectedSpecialties.where((s) => s.hcpSpecialty != null).map((s) => s.hcpSpecialty!).toSet();
      for (var s in _selectedSpecialties) {
        if (s.hcpSpecialty != null && !oldSpecs.contains(s.hcpSpecialty)) {
          specAdded.add({
            'hcp_specialty': s.hcpSpecialty,
            if (s.subSpecialty != null) 'sub_specialty': s.subSpecialty,
            if (s.specialtyName != null) 'specialty_name': s.specialtyName,
          });
        }
      }
      for (var s in currentDoctor.specialties) {
        if (!newSpecs.contains(s.hcpSpecialty)) {
          specRemoved.add({
            'hcp_specialty': s.hcpSpecialty,
            if (s.subSpecialty != null) 'sub_specialty': s.subSpecialty,
          });
        }
      }

      final oldWps = currentDoctor.workplaces.map((w) => w.workplace).toSet();
      final newWps = _selectedWorkplaces.where((w) => w.hcpWorkplace != null).map((w) => w.hcpWorkplace!).toSet();
      for (var w in _selectedWorkplaces) {
        if (w.hcpWorkplace != null && !oldWps.contains(w.hcpWorkplace)) {
          wpAdded.add({
            'hcp_workplace': w.hcpWorkplace,
            if (w.workplaceName != null) 'workplace_name': w.workplaceName,
          });
        }
      }
      for (var w in currentDoctor.workplaces) {
        if (!newWps.contains(w.workplace)) {
          wpRemoved.add({
            'hcp_workplace': w.workplace,
          });
        }
      }

      final oldNums = currentDoctor.contacts.map((c) => (c.contactNumber ?? '').trim()).where((n) => n.isNotEmpty).toSet();
      final oldEmails = currentDoctor.contacts.map((c) => (c.emailAddress ?? '').trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();

      for (var c in _contacts) {
        final cNum = (c.contactNumber ?? '').trim();
        final cEmail = (c.emailAddress ?? '').trim().toLowerCase();
        final isNumNew = cNum.isNotEmpty && !oldNums.contains(cNum);
        final isEmailNew = cEmail.isNotEmpty && !oldEmails.contains(cEmail);
        if (isNumNew || isEmailNew) {
          contactAdded.add({
            if (c.contactNumber != null && c.contactNumber!.isNotEmpty) 'contact_number': c.contactNumber,
            if (c.emailAddress != null && c.emailAddress!.isNotEmpty) 'email_address': c.emailAddress,
          });
        }
      }
      for (var oc in currentDoctor.contacts) {
        final ocNum = (oc.contactNumber ?? '').trim();
        final ocEmail = (oc.emailAddress ?? '').trim().toLowerCase();
        final match = _contacts.any((c) =>
            (ocNum.isNotEmpty && (c.contactNumber ?? '').trim() == ocNum) ||
            (ocEmail.isNotEmpty && (c.emailAddress ?? '').trim().toLowerCase() == ocEmail));
        if (!match && (ocNum.isNotEmpty || ocEmail.isNotEmpty)) {
          contactRemoved.add({
            if (oc.contactNumber != null) 'contact_number': oc.contactNumber,
            if (oc.emailAddress != null) 'email_address': oc.emailAddress,
          });
        }
      }
    } else {
      // New Doctor Registration: initial assignments
      for (var s in _selectedSpecialties) {
        if (s.hcpSpecialty != null) {
          specAdded.add({
            'hcp_specialty': s.hcpSpecialty,
            if (s.subSpecialty != null) 'sub_specialty': s.subSpecialty,
            if (s.specialtyName != null) 'specialty_name': s.specialtyName,
          });
        }
      }
      for (var w in _selectedWorkplaces) {
        if (w.hcpWorkplace != null) {
          wpAdded.add({
            'hcp_workplace': w.hcpWorkplace,
            if (w.workplaceName != null) 'workplace_name': w.workplaceName,
          });
        }
      }
      for (var c in _contacts) {
        if ((c.contactNumber != null && c.contactNumber!.isNotEmpty) || (c.emailAddress != null && c.emailAddress!.isNotEmpty)) {
          contactAdded.add({
            if (c.contactNumber != null) 'contact_number': c.contactNumber,
            if (c.emailAddress != null) 'email_address': c.emailAddress,
          });
        }
      }
    }

    final bool hasAnyChanges = basicChanges.isNotEmpty ||
        specAdded.isNotEmpty ||
        specRemoved.isNotEmpty ||
        wpAdded.isNotEmpty ||
        wpRemoved.isNotEmpty ||
        contactAdded.isNotEmpty ||
        contactRemoved.isNotEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Summary of Changes',
                style: TextStyle(color: Color(0xFF0F172A), fontSize: 18, fontWeight: FontWeight.bold),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: isExistingDoctor ? const Color(0xFF2563EB).withOpacity(0.12) : const Color(0xFFF59E0B).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isExistingDoctor ? const Color(0xFF2563EB) : const Color(0xFFF59E0B),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isExistingDoctor ? Icons.verified_user_rounded : Icons.person_add_alt_1_rounded,
                      size: 15,
                      color: isExistingDoctor ? const Color(0xFF2563EB) : const Color(0xFFD97706),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isExistingDoctor ? 'Existing Doctor' : 'New Doctor',
                      style: TextStyle(
                        color: isExistingDoctor ? const Color(0xFF2563EB) : const Color(0xFFD97706),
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
          _buildRejectionReasonBanner(),

          if (_alreadySubmittedDuplicate == null && _getMissingSubmitRequirements().isNotEmpty) ...[
            Builder(
              builder: (_) {
                final missingItems = _getMissingSubmitRequirements();
                final firstStep = missingItems.first.stepIndex;
                return Container(
                  key: const Key('wizard_review_missing_requirements_banner'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 20),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _incompleteDraftWarningMessage,
                              style: TextStyle(
                                color: Color(0xFF92400E),
                                fontSize: 13.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ...missingItems.map(
                        (item) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: InkWell(
                            onTap: () => setState(() {
                              if (item.stepIndex == 2) {
                                _surveyValidationAttempted = true;
                              }
                              _currentStep = item.stepIndex;
                            }),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('• ', style: TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.bold)),
                                Expanded(
                                  child: Text(
                                    item.message,
                                    style: const TextStyle(color: Color(0xFF78350F), fontSize: 12.5, fontWeight: FontWeight.w500),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFB45309),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          ),
                          icon: const Icon(Icons.edit_rounded, size: 15),
                          label: Text(
                            firstStep == 0
                                ? 'Fix in Step 1'
                                : (firstStep == 1 ? 'Fix in Step 2' : 'Fix in Step 3'),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                          onPressed: () => setState(() {
                            if (firstStep == 2) {
                              _surveyValidationAttempted = true;
                            }
                            _currentStep = firstStep;
                          }),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],

          if (isExistingDoctor && !hasAnyChanges) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('No Changes Detected', style: TextStyle(color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 2),
                        Text(
                          'Profile for $fullDoctorName matches the master record. No field alterations detected.',
                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (basicChanges.isNotEmpty) ...[
            const Text('Basic Information', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...basicChanges.map((c) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c['label']!, style: const TextStyle(color: Color(0xFF475569), fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('From: ${c['old']} → To: ${c['new']}', style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13)),
                  ],
                ),
              );
            }),
            const SizedBox(height: 14),
          ],

          if (!isExistingDoctor) ...[
            const Text('New Doctor Details', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Full Name: $fullDoctorName', style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('Classification: ${LocationResolver.resolveHcpTypeName(_selectedHcpType, _hcpTypes)} • Practice: $_selectedPractice', style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                  if (_birthDateController.text.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('Birth Date: ${_birthDateController.text.trim()}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                  ],
                  if (_prcNumberController.text.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('PRC Number: ${_prcNumberController.text.trim()}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          if (specAdded.isNotEmpty || specRemoved.isNotEmpty || (!isExistingDoctor && _selectedSpecialties.isNotEmpty)) ...[
            const Text('Specializations', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (specAdded.isNotEmpty) ...[
              Row(
                children: const [
                  Icon(Icons.check, color: Color(0xFF0066FF), size: 16),
                  SizedBox(width: 6),
                  Text('Added', style: TextStyle(color: Color(0xFF0066FF), fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 4),
              ...specAdded.map((s) {
                final rawSpec = (s['specialty_name'] != null && s['specialty_name'].toString().isNotEmpty) ? s['specialty_name'].toString() : (s['hcp_specialty']?.toString() ?? '');
                final specName = LocationResolver.resolveSpecialtyName(rawSpec, _specializations);
                final rawSub = (s['sub_specialty_name'] != null && s['sub_specialty_name'].toString().isNotEmpty && s['sub_specialty_name'] != '-')
                    ? s['sub_specialty_name'].toString()
                    : ((s['sub_specialty'] != null && s['sub_specialty'].toString().isNotEmpty && s['sub_specialty'] != '-') ? s['sub_specialty'].toString() : '');
                final subName = LocationResolver.resolveSpecialtyName(rawSub, _specializations);
                return Padding(
                  padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                  child: Text('Specialty: $specName${subName.isNotEmpty ? ", Sub: $subName" : ""}', style: const TextStyle(color: Color(0xFF475569), fontSize: 13)),
                );
              }),
            ],
            if (specRemoved.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: const [
                  Icon(Icons.remove_circle_outline, color: Color(0xFFEF4444), size: 16),
                  SizedBox(width: 6),
                  Text('Removed', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 4),
              ...specRemoved.map((s) {
                final rawSpec = (s['specialty_name'] != null && s['specialty_name'].toString().isNotEmpty) ? s['specialty_name'].toString() : (s['hcp_specialty']?.toString() ?? '');
                final specName = LocationResolver.resolveSpecialtyName(rawSpec, _specializations);
                return Padding(
                  padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                  child: Text('Specialty: $specName', style: const TextStyle(color: Color(0xFFEF4444), fontSize: 13)),
                );
              }),
            ],
            const SizedBox(height: 14),
          ],

          if (wpAdded.isNotEmpty || wpRemoved.isNotEmpty || (!isExistingDoctor && _selectedWorkplaces.isNotEmpty)) ...[
            const Text('Workplaces', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (wpAdded.isNotEmpty) ...[
              Row(
                children: const [
                  Icon(Icons.check, color: Color(0xFF0066FF), size: 16),
                  SizedBox(width: 6),
                  Text('Added', style: TextStyle(color: Color(0xFF0066FF), fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 4),
              ...wpAdded.map((w) {
                final rawWp = (w['workplace_name'] ?? w['hcp_workplace'] ?? '').toString();
                final wpName = LocationResolver.resolveInstitutionName(rawWp, _institutions);
                final rawProv = (w['province_name'] ?? w['province_title'] ?? '').toString();
                final provName = LocationResolver.resolveProvinceName(rawProv);
                return Padding(
                  padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                  child: Text('${wpName.isNotEmpty ? wpName : "Manila Doctors Hospital"}${provName.isNotEmpty ? " ($provName)" : ""}', style: const TextStyle(color: Color(0xFF475569), fontSize: 13)),
                );
              }),
            ],
            if (wpRemoved.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: const [
                  Icon(Icons.remove_circle_outline, color: Color(0xFFEF4444), size: 16),
                  SizedBox(width: 6),
                  Text('Removed', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 4),
              ...wpRemoved.map((w) {
                final rawWp = (w['workplace_name'] ?? w['hcp_workplace'] ?? '').toString();
                final wpName = LocationResolver.resolveInstitutionName(rawWp, _institutions);
                return Padding(
                  padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                  child: Text(wpName.isNotEmpty ? wpName : rawWp, style: const TextStyle(color: Color(0xFFEF4444), fontSize: 13)),
                );
              }),
            ],
            const SizedBox(height: 14),
          ],

          if (contactAdded.isNotEmpty || contactRemoved.isNotEmpty || (!isExistingDoctor && _contacts.isNotEmpty)) ...[
            const Text('Contact Information', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (contactAdded.isNotEmpty) ...[
              Row(
                children: const [
                  Icon(Icons.check, color: Color(0xFF0066FF), size: 16),
                  SizedBox(width: 6),
                  Text('Added', style: TextStyle(color: Color(0xFF0066FF), fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 4),
              ...contactAdded.map((c) {
                return Padding(
                  padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                  child: Text('Contact No.: ${c['contact_number'] ?? "None"}, Email: ${c['email_address'] ?? "None"}', style: const TextStyle(color: Color(0xFF475569), fontSize: 13)),
                );
              }),
            ],
            if (contactRemoved.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: const [
                  Icon(Icons.remove_circle_outline, color: Color(0xFFEF4444), size: 16),
                  SizedBox(width: 6),
                  Text('Removed', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 4),
              ...contactRemoved.map((c) {
                return Padding(
                  padding: const EdgeInsets.only(left: 22.0, bottom: 4.0),
                  child: Text('Contact No.: ${c['contact_number'] ?? "None"}, Email: ${c['email_address'] ?? "None"}', style: const TextStyle(color: Color(0xFFEF4444), fontSize: 13)),
                );
              }),
            ],
            const SizedBox(height: 14),
          ],

          if (_buildSubmissionAnswers().isNotEmpty) ...[
            const Text('Survey & Detailing Assessment', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_activeSurvey != null) ...[
                    Text(
                      '${_activeSurvey!.templateName}${_activeSurvey!.name.isNotEmpty ? ' (${_activeSurvey!.name})' : ''}',
                      style: const TextStyle(color: Color(0xFF1D4ED8), fontSize: 12.5, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                  ],
                  ..._buildSubmissionAnswers().map((entry) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.quiz_outlined, size: 14, color: Color(0xFF0066FF)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RichText(
                              text: TextSpan(
                                style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5),
                                children: [
                                  TextSpan(
                                    text: '${entry.questionText}: ',
                                    style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                  ),
                                  TextSpan(
                                    text: SubmissionAnswer.formatAnswerForDisplay(entry.answer),
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0066FF)),
                                  ),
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
            const SizedBox(height: 14),
          ],

          const Text('Submission & Audit Summary', style: TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: const [
                BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 1)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSummaryDetailRow('Doctor Target', currentDoctor?.name != null && currentDoctor!.name!.isNotEmpty ? '${currentDoctor.name} ($fullDoctorName)' : fullDoctorName),
                _buildSummaryDetailRow('Workflow Action', isExistingDoctor ? 'Submit for Processing (Direct Auto-Merge)' : 'Submit for Approval (Requires SFE Approval)'),
                _buildSummaryDetailRow('Active Program', _selectedProgram.isNotEmpty ? _selectedProgram : (apiService.selectedProgram.isNotEmpty ? apiService.selectedProgram : 'General')),
                _buildSummaryDetailRow('Profiling MedRep', apiService.loggedInEmail ?? 'Current Active User'),
                _buildSummaryDetailRow('Specializations', '${_selectedSpecialties.length} specialty affiliation(s) encoded'),
                _buildSummaryDetailRow('Workplaces', '${_selectedWorkplaces.length} institution affiliation(s) encoded'),
                _buildSummaryDetailRow('Contacts', '${_contacts.length} communication channel(s) registered'),
                _buildSummaryDetailRow('Consent Status', _consentGiven ? 'Verified & Acknowledged' : 'Pending Confirmation'),
                _buildSummaryDetailRow(
                  'Consent Photo',
                  _hasConsentPhoto ? 'Attached (Tap preview below to inspect)' : 'Not Attached',
                ),
                if (_hasConsentPhoto) ...[
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: _showPhotoPreviewDialog,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      height: 110,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _buildConsentPhotoImage(apiService, fit: BoxFit.cover),
                            Positioned(
                              bottom: 6,
                              right: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.zoom_in_rounded, size: 13, color: Colors.white),
                                    SizedBox(width: 4),
                                    Text('Tap to view full photo', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (_answeredSurveyCount > 0)
                  _buildSummaryDetailRow(
                    'Survey Responses',
                    _hasAvailableSurvey
                        ? '$_answeredSurveyCount of ${_activeSurvey!.questions.length} question(s) answered in Step 3'
                        : '$_answeredSurveyCount question(s) answered in Step 3',
                  ),
                _buildSummaryDetailRow('Timestamp', DateTime.now().toString().split('.').first),
              ],
            ),
          ),
          const SizedBox(height: 16),

          DropdownButtonFormField<String>(
            value: _applicationStatus,
            dropdownColor: Colors.white,
            style: const TextStyle(color: Color(0xFF0F172A)),
            decoration: InputDecoration(
              labelText: 'Application Status',
              labelStyle: const TextStyle(color: Color(0xFF64748B)),
              filled: true,
              fillColor: Colors.white,
              enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFFCBD5E1)), borderRadius: BorderRadius.circular(8)),
              focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFF0066FF), width: 2), borderRadius: BorderRadius.circular(8)),
            ),
            items: const [
              DropdownMenuItem(value: 'Not Applied', child: Text('Not Applied')),
              DropdownMenuItem(value: 'Applying', child: Text('Applying')),
              DropdownMenuItem(value: 'Applied', child: Text('Applied')),
              DropdownMenuItem(value: 'Failed', child: Text('Failed')),
            ],
            onChanged: (val) {
              if (val != null) setState(() => _applicationStatus = val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final titles = _getTabTitles();
    final isLast = _currentStep == titles.length - 1;

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (_currentStep > 0)
            TextButton(
              onPressed: () {
                setState(() {
                  if (_currentStep == 3 && !_hasAvailableSurvey) {
                    _currentStep = 1;
                  } else {
                    _currentStep--;
                  }
                });
              },
              child: const Text('Previous', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
            )
          else
            const SizedBox.shrink(),
          if (isLast) ...[
            Flexible(
              child: Builder(
                builder: (ctx) {
                  final currentFn = _firstNameController.text.trim().toLowerCase();
                  final currentLn = _lastNameController.text.trim().toLowerCase();
                  final bool isDoctorExisting = !_isCreatingNewDoctor &&
                      ((_selectedDoctor != null && (_selectedDoctor!.name?.isNotEmpty ?? false)) ||
                          (currentFn.isNotEmpty &&
                              currentLn.isNotEmpty &&
                              _allDoctors.any((d) =>
                                  d.firstName.trim().toLowerCase() == currentFn &&
                                  d.lastName.trim().toLowerCase() == currentLn)));

                  if (widget.isResubmission) {
                    return ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD97706),
                        disabledBackgroundColor: const Color(0xFFD97706).withValues(alpha: 0.4),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: const Icon(Icons.replay_rounded, size: 18, color: Colors.white),
                      label: const Text(
                        'Resubmit for Approval',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      onPressed: (_isLoading || !_isStep1Accomplished() || !_isStep2Accomplished())
                          ? null
                          : () {
                              _submitForm(workflowAction: 'Submit for Approval');
                            },
                    );
                  }

                  final Widget saveDraftBtn = OutlinedButton.icon(
                    key: const Key('wizard_bottom_save_draft_button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F766E),
                      backgroundColor: const Color(0xFFF0FDFA),
                      side: const BorderSide(color: Color(0xFF0F766E), width: 1.5),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.save_outlined, size: 17),
                    label: const Text(
                      'Save',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    onPressed: (_isSavingDraft || _isLoading) ? null : _saveDraftLocally,
                  );

                  final bool isBlockedAsDuplicate = _alreadySubmittedDuplicate != null;
                  final bool isStep1Or2Incomplete = !_isStep1Accomplished() || !_isStep2Accomplished();
                  final Widget primarySubmitBtn = isBlockedAsDuplicate
                      ? ElevatedButton.icon(
                          key: isDoctorExisting
                              ? const Key('wizard_review_submit_processing_button')
                              : const Key('wizard_review_submit_approval_button'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFDC2626),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.block_rounded, size: 17, color: Colors.white),
                          label: const Text(
                            'Already Submitted',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          onPressed: _isLoading
                              ? null
                              : () {
                                  _showAlreadySubmittedDuplicateDialog(_alreadySubmittedDuplicate!);
                                },
                        )
                      : isDoctorExisting
                          ? ElevatedButton.icon(
                              key: const Key('wizard_review_submit_processing_button'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isStep1Or2Incomplete
                                    ? const Color(0xFF2563EB).withValues(alpha: 0.45)
                                    : const Color(0xFF2563EB),
                                disabledBackgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.4),
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              icon: const Icon(Icons.playlist_add_check_rounded, size: 18, color: Colors.white),
                              label: const Text(
                                'Submit for Processing',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              onPressed: _isLoading
                                  ? null
                                  : () {
                                      if (isStep1Or2Incomplete) {
                                        _showIncompleteDraftWarningSnackBar(_getMissingSubmitRequirements());
                                        return;
                                      }
                                      _submitForm(workflowAction: 'Submit for Processing');
                                    },
                            )
                          : ElevatedButton.icon(
                              key: const Key('wizard_review_submit_approval_button'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isStep1Or2Incomplete
                                    ? const Color(0xFFD97706).withValues(alpha: 0.45)
                                    : const Color(0xFFD97706),
                                disabledBackgroundColor: const Color(0xFFD97706).withValues(alpha: 0.4),
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              icon: const Icon(Icons.send_rounded, size: 16, color: Colors.white),
                              label: const Text(
                                'Submit for Approval',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              onPressed: _isLoading
                                  ? null
                                  : () {
                                      if (isStep1Or2Incomplete) {
                                        _showIncompleteDraftWarningSnackBar(_getMissingSubmitRequirements());
                                        return;
                                      }
                                      _submitForm(workflowAction: 'Submit for Approval');
                                    },
                            );

                  return Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 14,
                    runSpacing: 10,
                    children: [
                      if (_canShowSaveDraftButton) saveDraftBtn,
                      primarySubmitBtn,
                    ],
                  );
                },
              ),
            ),
          ] else ...[
            Flexible(
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (_canShowSaveDraftButton)
                    OutlinedButton.icon(
                      key: const Key('wizard_bottom_save_draft_button'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0F766E),
                        backgroundColor: const Color(0xFFF0FDFA),
                        side: const BorderSide(color: Color(0xFF0F766E), width: 1.5),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: const Text(
                        'Save',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      onPressed: (_isSavingDraft || _isLoading) ? null : _saveDraftLocally,
                    ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0B192C),
                      disabledBackgroundColor: const Color(0xFF0B192C).withValues(alpha: 0.4),
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () {
                      if (_isLocalDraftSession) {
                        if (_currentStep == 1 && !_hasAvailableSurvey && _surveyAnswers.isEmpty) {
                          setState(() => _currentStep = 3);
                          return;
                        }
                        setState(() => _currentStep++);
                        return;
                      }
                      if (_currentStep == 0) {
                  if (!_isStep1Accomplished()) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFFDC2626),
                        content: Text('Please check the consent confirmation box and affix signature or photo to proceed.'),
                      ),
                    );
                    return;
                  }
                } else if (_currentStep == 1) {
                  if (_firstNameController.text.trim().isEmpty || _lastNameController.text.trim().isEmpty) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFFDC2626),
                        content: Text('Please enter the doctor\'s First Name and Last Name.'),
                      ),
                    );
                    return;
                  }
                  if (_selectedSpecialties.isEmpty) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFFDC2626),
                        content: Text('Please add at least one Specialization for the doctor.'),
                      ),
                    );
                    return;
                  }
                  if (_selectedWorkplaces.isEmpty) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFFDC2626),
                        content: Text('Please add at least one Workplace/Institution for the doctor.'),
                      ),
                    );
                    return;
                  }
                  if (_selectedHcpType == null || _selectedHcpType!.isEmpty) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFFDC2626),
                        content: Text('Please select an HCP Type (e.g., Consultant, Resident, Fellow).'),
                      ),
                    );
                    return;
                  }
                  if (_selectedPractice.isEmpty) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFFDC2626),
                        content: Text('Please select an HCP Practice (e.g., Private, Government).'),
                      ),
                    );
                    return;
                  }
                  if (_hasUnapprovedWorkplaces()) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFFDC2626),
                        content: Text('Cannot proceed: "${_unapprovedWorkplaceNames()}" was rejected by SFE. Please choose an active or pending institution.'),
                      ),
                    );
                    return;
                  }
                  if (!_hasAvailableSurvey) {
                    setState(() => _currentStep = 3);
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF0284C7),
                        content: Text('No questionnaire configured for "$_selectedProgram" — proceeding to Review.'),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                    return;
                  }
                } else if (_currentStep == 2) {
                  final missingSurveyQs = _missingRequiredSurveyQuestions();
                  if (missingSurveyQs.isNotEmpty) {
                    setState(() => _surveyValidationAttempted = true);
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFFDC2626),
                        content: Text(
                          'Please answer ${missingSurveyQs.length} required survey question(s) before proceeding.',
                        ),
                      ),
                    );
                    return;
                  }
                }
                setState(() => _currentStep++);
              },
              child: const Text('Next', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
                ],
              ),
            ),
          ],
        ],
      ),
      ),
    );
  }
}

/// Renders drawn signature stroke points to a crisp white-background PNG data URI
/// compatible with ERPNext v15 Desk Attach Image fields and mobile clients.
Future<String> renderSignaturePointsToPngDataUri(
  List<Offset> points, {
  int width = 600,
  int height = 240,
}) async {
  final strokes = <List<Offset>>[];
  List<Offset> current = [];
  double minX = double.infinity, minY = double.infinity;
  double maxX = -double.infinity, maxY = -double.infinity;

  for (final pt in points) {
    if (!pt.dx.isFinite || !pt.dy.isFinite) {
      if (current.isNotEmpty) {
        strokes.add(current);
        current = [];
      }
      continue;
    }
    current.add(pt);
    if (pt.dx < minX) minX = pt.dx;
    if (pt.dx > maxX) maxX = pt.dx;
    if (pt.dy < minY) minY = pt.dy;
    if (pt.dy > maxY) maxY = pt.dy;
  }
  if (current.isNotEmpty) {
    strokes.add(current);
  }
  if (strokes.isEmpty) return '';

  const double padding = 24.0;
  final double bboxW = (maxX - minX) < 1.0 ? 1.0 : (maxX - minX);
  final double bboxH = (maxY - minY) < 1.0 ? 1.0 : (maxY - minY);
  final double availW = (width - padding * 2).clamp(1.0, double.infinity);
  final double availH = (height - padding * 2).clamp(1.0, double.infinity);
  final double scale = math.min(availW / bboxW, availH / bboxH).clamp(0.1, 2.5);
  final double offsetX = (width - bboxW * scale) / 2.0 - minX * scale;
  final double offsetY = (height - bboxH * scale) / 2.0 - minY * scale;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);

  final bgPaint = Paint()..color = Colors.white;
  canvas.drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), bgPaint);

  final strokePaint = Paint()
    ..color = const Color(0xFF0F172A)
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = 3.5
    ..style = PaintingStyle.stroke;

  final dotPaint = Paint()
    ..color = const Color(0xFF0F172A)
    ..style = PaintingStyle.fill;

  for (final stroke in strokes) {
    if (stroke.length == 1) {
      final p = Offset(stroke.first.dx * scale + offsetX, stroke.first.dy * scale + offsetY);
      canvas.drawCircle(p, 2.0, dotPaint);
    } else {
      final path = Path()
        ..moveTo(stroke.first.dx * scale + offsetX, stroke.first.dy * scale + offsetY);
      for (int i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx * scale + offsetX, stroke[i].dy * scale + offsetY);
      }
      canvas.drawPath(path, strokePaint);
    }
  }

  final picture = recorder.endRecording();
  final img = await picture.toImage(width, height);
  try {
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return '';
    return 'data:image/png;base64,${base64Encode(byteData.buffer.asUint8List())}';
  } finally {
    img.dispose();
  }
}

/// Eager single-pointer gesture recognizer for [SignatureCanvas].
///
/// Claims the Flutter Gesture Arena immediately on [PointerDownEvent] so an
/// ancestor [SingleChildScrollView] (`VerticalDragGestureRecognizer`) cannot
/// hijack vertical or angled finger strokes and drag the screen while signing.
class _SignatureDragGestureRecognizer extends OneSequenceGestureRecognizer {
  void Function(PointerDownEvent event) onDown;
  void Function(PointerMoveEvent event) onMove;
  void Function() onUp;
  void Function() onCancel;

  int? _activePointer;

  _SignatureDragGestureRecognizer({
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
  });

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) {
      return;
    }
    _activePointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onDown(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (event is PointerMoveEvent) {
      onMove(event);
    } else if (event is PointerUpEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onUp();
    } else if (event is PointerCancelEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onCancel();
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _activePointer) {
      _activePointer = null;
      stopTrackingPointer(pointer);
      onCancel();
    }
    super.rejectGesture(pointer);
  }

  @override
  String get debugDescription => 'signatureDrag';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _activePointer = null;
    super.dispose();
  }
}

class SignatureCanvas extends StatefulWidget {
  final ValueNotifier<List<Offset>> pointsNotifier;
  final ValueChanged<bool>? onSigningStateChanged;

  const SignatureCanvas({
    Key? key,
    required this.pointsNotifier,
    this.onSigningStateChanged,
  }) : super(key: key);

  @override
  State<SignatureCanvas> createState() => _SignatureCanvasState();
}

class _SignatureCanvasState extends State<SignatureCanvas> {
  bool _isSigning = false;

  Offset? _clampedLocalOffset(Offset globalPosition) {
    final renderObj = context.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) return null;
    final local = renderObj.globalToLocal(globalPosition);
    final size = renderObj.size;
    return Offset(
      local.dx.clamp(0.0, size.width).toDouble(),
      local.dy.clamp(0.0, size.height).toDouble(),
    );
  }

  void _setSigning(bool active) {
    if (_isSigning == active) return;
    _isSigning = active;
    widget.onSigningStateChanged?.call(active);
  }

  void _handlePointerDown(PointerDownEvent event) {
    _setSigning(true);
    final local = _clampedLocalOffset(event.position);
    if (local == null) return;
    widget.pointsNotifier.value = List<Offset>.from(widget.pointsNotifier.value)
      ..add(local);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final local = _clampedLocalOffset(event.position);
    if (local == null) return;
    final current = widget.pointsNotifier.value;
    if (current.isNotEmpty) {
      final last = current.last;
      if (last.dx.isFinite &&
          last.dy.isFinite &&
          (local - last).distanceSquared < 0.25) {
        return;
      }
    }
    widget.pointsNotifier.value = List<Offset>.from(current)..add(local);
  }

  void _handlePointerEnd() {
    final current = widget.pointsNotifier.value;
    if (current.isNotEmpty &&
        current.last.dx.isFinite &&
        current.last.dy.isFinite) {
      widget.pointsNotifier.value = List<Offset>.from(current)
        ..add(Offset.infinite);
    }
    _setSigning(false);
  }

  @override
  void dispose() {
    if (_isSigning) {
      _isSigning = false;
      widget.onSigningStateChanged?.call(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        _SignatureDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<
            _SignatureDragGestureRecognizer>(
          () => _SignatureDragGestureRecognizer(
            onDown: _handlePointerDown,
            onMove: _handlePointerMove,
            onUp: _handlePointerEnd,
            onCancel: _handlePointerEnd,
          ),
          (_SignatureDragGestureRecognizer instance) {
            instance
              ..onDown = _handlePointerDown
              ..onMove = _handlePointerMove
              ..onUp = _handlePointerEnd
              ..onCancel = _handlePointerEnd;
          },
        ),
      },
      child: ValueListenableBuilder<List<Offset>>(
        valueListenable: widget.pointsNotifier,
        builder: (context, points, child) {
          return CustomPaint(
            painter: SignaturePainter(points: points),
            size: Size.infinite,
          );
        },
      ),
    );
  }
}

class SignaturePainter extends CustomPainter {
  final List<Offset> points;
  SignaturePainter({required this.points});

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    final Paint dotPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final List<Offset> currentStroke = [];

    void flushStroke() {
      if (currentStroke.isEmpty) return;
      if (currentStroke.length == 1) {
        canvas.drawCircle(currentStroke.first, 1.8, dotPaint);
      } else if (currentStroke.length == 2) {
        canvas.drawLine(currentStroke[0], currentStroke[1], paint);
      } else {
        final path = Path()..moveTo(currentStroke.first.dx, currentStroke.first.dy);
        for (int i = 1; i < currentStroke.length - 1; i++) {
          final mid = Offset(
            (currentStroke[i].dx + currentStroke[i + 1].dx) / 2,
            (currentStroke[i].dy + currentStroke[i + 1].dy) / 2,
          );
          path.quadraticBezierTo(
            currentStroke[i].dx,
            currentStroke[i].dy,
            mid.dx,
            mid.dy,
          );
        }
        path.lineTo(currentStroke.last.dx, currentStroke.last.dy);
        canvas.drawPath(path, paint);
      }
      currentStroke.clear();
    }

    for (final pt in points) {
      if (!pt.dx.isFinite || !pt.dy.isFinite) {
        flushStroke();
      } else {
        currentStroke.add(pt);
      }
    }
    flushStroke();
  }

  @override
  bool shouldRepaint(SignaturePainter oldDelegate) =>
      !identical(oldDelegate.points, points) ||
      oldDelegate.points.length != points.length;
}
