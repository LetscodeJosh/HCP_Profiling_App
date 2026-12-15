import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/screens/components/propose_institution_dialog.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/geotag_service.dart';

class _NamingGuardTestApi extends ApiService {
  final List<Institution> localCached;
  final List<Institution> serverDirectory;
  final List<String> searchedQueries = [];
  int createCalls = 0;

  _NamingGuardTestApi({
    this.localCached = const [],
    this.serverDirectory = const [],
  }) : super.forTest();

  @override
  List<Institution> get cachedInstitutions => localCached;

  @override
  Future<List<PsgcLocation>> fetchPsgcLocations({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Institution>> fetchInstitutions({bool forceRefresh = false}) async => cachedInstitutions;

  @override
  Future<List<HcpType>> fetchHcpTypes({bool forceRefresh = false}) async => [
        HcpType(name: 'HCP-TYPE-04', typeName: 'Dentist'),
      ];

  @override
  Future<List<Specialization>> fetchSpecializations({bool forceRefresh = false}) async => [
        Specialization(name: 'SPEC-00001', specialty: 'General Dentistry', specialtyGroup: 'Dental Medicine'),
      ];

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => const [];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates({bool forceRefresh = false}) async => const [];

  @override
  Future<List<String>> fetchPrograms({bool forceRefresh = false}) async => const ['iNova-Dental'];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Institution>> searchAllInstitutionsForDuplicateCheck(String query) async {
    searchedQueries.add(query);
    final distinctive = LocationResolver.extractDistinctiveInstitutionTokens(query);
    final lowerQ = LocationResolver.normalizeInstitutionKey(query);
    return serverDirectory.where((inst) {
      final norm = LocationResolver.normalizeInstitutionKey(inst.institutionName);
      if (norm.contains(lowerQ) || lowerQ.contains(norm)) return true;
      return distinctive.any((t) => t.length >= 3 && norm.contains(t));
    }).toList();
  }

  @override
  Future<Institution> createInstitutionRequest({
    required String workplaceName,
    String? region,
    required String city,
    required String province,
    String? barangay,
    String? ownership,
    String? institutionType,
    String? serviceCapability,
    bool requiresDsmApproval = false,
    String? linkedDoctorName,
    String? streetAddress,
    bool isCertified = false,
    String? certificationNote,
    bool reuseExistingOnDuplicate = false,
  }) async {
    final cleanWp = InstitutionNameValidator.applyAutoSpacing(
      workplaceName,
      preserveTrailingSpace: false,
    ).trim();
    final effectiveCap = AppConfig.isDentalApp ? 'Dental Clinic' : serviceCapability;

    final dup = await findServerDuplicateInstitution(cleanWp, city: city, province: province);
    if (dup != null) {
      if (reuseExistingOnDuplicate) return dup;
      throw DuplicateInstitutionException(dup);
    }

    if (!reuseExistingOnDuplicate) {
      final validation = InstitutionNameValidator.validate(
        cleanWp,
        requireDentalClinic: effectiveCap == 'Dental Clinic',
        selectedRegion: region,
        selectedProvince: province,
        selectedCity: city,
        selectedBarangay: barangay,
      );
      if (!validation.isValid) {
        throw Exception(validation.errorMessage);
      }
    }

    createCalls++;
    return Institution(
      name: 'INST-NEW-$createCalls',
      institutionName: cleanWp,
      institutionType: AppConfig.isDentalApp ? 'Clinic' : institutionType,
      serviceCapability: effectiveCap,
      ownership: ownership,
      regionName: region,
      provinceName: province,
      cityMunicipality: city,
      barangayName: barangay,
      workflowState: 'Pending Approval',
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('fix/propose_institution_naming_and_duplicates', () {
    test('Requires "Dental Clinic" in proposed Dental names and provides clean quick-fix suggestions', () {
      final missingClinic = InstitutionNameValidator.validate(
        'Maravilla Dental',
        requireDentalClinic: true,
      );
      expect(missingClinic.isValid, isFalse);
      expect(missingClinic.errorCode, 'missing_dental_clinic');
      expect(missingClinic.suggestedFix, 'Maravilla Dental Clinic');

      final missingDental = InstitutionNameValidator.validate(
        'Maravilla Clinic',
        requireDentalClinic: true,
      );
      expect(missingDental.isValid, isFalse);
      expect(missingDental.errorCode, 'missing_dental_clinic');
      expect(missingDental.suggestedFix, 'Maravilla Dental Clinic');

      final studioOnly = InstitutionNameValidator.validate(
        'Brand New Oral Care Studio',
        requireDentalClinic: true,
      );
      expect(studioOnly.isValid, isFalse);
      expect(studioOnly.errorCode, 'missing_dental_clinic');
      expect(studioOnly.suggestedFix, 'Brand New Oral Care Studio Dental Clinic');

      final valid = InstitutionNameValidator.validate(
        'Maravilla Dental Clinic',
        requireDentalClinic: true,
      );
      expect(valid.isValid, isTrue);

      // Common Filipino doctor surnames like Cruz or Santos must remain valid!
      expect(
        InstitutionNameValidator.validate('Dr. Cruz Dental Clinic', requireDentalClinic: true).isValid,
        isTrue,
      );
      expect(
        InstitutionNameValidator.validate('Santos Dental Clinic', requireDentalClinic: true).isValid,
        isTrue,
      );
      expect(
        InstitutionNameValidator.validate('Smile Dental Clinic - BGC', requireDentalClinic: true).isValid,
        isTrue,
      );
    });

    test('Rejects ALL CAPS names (e.g. JOSH DENTAL CLINIC) and suggests clean Title Case', () {
      final allCaps = InstitutionNameValidator.validate(
        'JOSH DENTAL CLINIC',
        requireDentalClinic: true,
      );
      expect(allCaps.isValid, isFalse);
      expect(allCaps.errorCode, 'all_caps');
      expect(allCaps.suggestedFix, 'Josh Dental Clinic');

      final mixedShouting = InstitutionNameValidator.validate(
        'MARAVILLA Dental Clinic',
        requireDentalClinic: true,
      );
      expect(mixedShouting.isValid, isFalse);
      expect(mixedShouting.errorCode, 'all_caps');
      expect(mixedShouting.suggestedFix, 'Maravilla Dental Clinic');

      // Clean Title Case with short acronyms (BGC, JRM) passes
      expect(
        InstitutionNameValidator.validate('Josh Dental Clinic', requireDentalClinic: true).isValid,
        isTrue,
      );
      expect(
        InstitutionNameValidator.validate('JRM Dental Clinic - BGC', requireDentalClinic: true).isValid,
        isTrue,
      );
    });

    test('Rejects location-only submissions like Parañaque, Binangonan Rizal, NCR, and Parañaque Dental Clinic', () {
      const blockedInputs = [
        'Parañaque',
        'Parañaque City',
        'Binangonan, Rizal',
        'NCR',
        'Metro Manila',
        'Las Piñas',
        'Parañaque Dental Clinic',
        'Cainta Dental Clinic',
        'Dental Clinic',
        'Private Clinic',
      ];

      for (final bad in blockedInputs) {
        final res = InstitutionNameValidator.validate(bad, requireDentalClinic: true);
        expect(
          res.isValid,
          isFalse,
          reason: 'Expected "$bad" to be rejected in Dental mode',
        );
      }

      // Pure location name is also rejected in General mode
      expect(
        InstitutionNameValidator.validate('Parañaque', requireDentalClinic: false).errorCode,
        'location_only',
      );
      expect(
        InstitutionNameValidator.validate('Binangonan, Rizal', requireDentalClinic: false).errorCode,
        'location_only',
      );

      // Location combined with an actual clinic/doctor identifier passes
      expect(
        InstitutionNameValidator.validate('Maravilla Dental Clinic - Parañaque', requireDentalClinic: true).isValid,
        isTrue,
      );
    });

    test('Auto-spacing & auto-capitalization formatter spaces smashed words without mutating explicit ALL CAPS', () {
      final formatter = TitleCaseTextInputFormatter();

      TextEditingValue apply(String prev, String next) {
        return formatter.formatEditUpdate(
          TextEditingValue(text: prev, selection: TextSelection.collapsed(offset: prev.length)),
          TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length)),
        );
      }

      expect(apply('', 'dr.juan cruz dental clinic').text, 'Dr. Juan Cruz Dental Clinic');
      expect(apply('', 'joshdentalclinic').text, 'Josh Dental Clinic');
      expect(apply('', 'JoshDentalClinic').text, 'Josh Dental Clinic');
      expect(apply('', 'maravilla   dental   clinic').text, 'Maravilla Dental Clinic');
      // Legitimate words ending in -dental or -clinic are NOT broken apart
      expect(apply('', 'occidental mindoro polyclinic').text, 'Occidental Mindoro Polyclinic');
      // Explicit ALL CAPS stays ALL CAPS so validator catches & blocks JOSH DENTAL CLINIC
      expect(apply('', 'JOSH DENTAL CLINIC').text, 'JOSH DENTAL CLINIC');
      // Backspacing does not trap the user
      final deleted = formatter.formatEditUpdate(
        const TextEditingValue(text: 'Dr. Juan', selection: TextSelection.collapsed(offset: 4)),
        const TextEditingValue(text: 'Dr.Juan', selection: TextSelection.collapsed(offset: 3)),
      );
      expect(deleted.text, 'Dr.Juan');
    });

    test('Enhanced duplicate detection catches suffix & location-prefixed variants (Maravilla Dental vs Maravilla Dental Clinic)', () {
      final existingMaravilla = Institution(
        name: 'INST-0003101',
        institutionName: 'Maravilla Dental',
        institutionType: 'Clinic',
        serviceCapability: 'Dental Clinic',
        provinceName: 'Rizal',
        cityMunicipality: 'Binangonan',
        workflowState: 'Pending Approval',
      );
      final existingLocPrefixed = Institution(
        name: 'INST-0003102',
        institutionName: 'BINANGONAN RIZAL - VILLANUEVA DENTAL',
        institutionType: 'Clinic',
        serviceCapability: 'Dental Clinic',
        provinceName: 'Rizal',
        cityMunicipality: 'Binangonan',
        workflowState: 'Approved',
      );

      final dup1 = LocationResolver.findExactDuplicateInstitution(
        'Maravilla Dental Clinic',
        [existingMaravilla],
        city: 'Binangonan',
        province: 'Rizal',
      );
      expect(dup1, isNotNull);
      expect(dup1!.name, 'INST-0003101');

      final dup2 = LocationResolver.findExactDuplicateInstitution(
        'Villanueva Dental Clinic',
        [existingLocPrefixed],
        city: 'Binangonan',
        province: 'Rizal',
      );
      expect(dup2, isNotNull);
      expect(dup2!.name, 'INST-0003102');

      // Distinctive search token extraction skips generic words ("dental", "clinic")
      final tokens = LocationResolver.extractDistinctiveInstitutionTokens('Cruz Dental Clinic');
      expect(tokens, ['cruz']);
    });

    test('Frappe v15 search_link parser resolves human-readable label instead of raw INST-XXXXXXX description', () {
      // Exact payload shape returned by ERPNext v15 frappe.desk.search.search_link
      final frappeV15Row = {
        'value': 'INST-08189',
        'label': 'OCCIDENTAL MINDORO PROVINCIAL HOSPITAL',
        'description': 'INST-08189',
      };
      expect(
        LocationResolver.extractSearchLinkInstitutionName(frappeV15Row),
        'OCCIDENTAL MINDORO PROVINCIAL HOSPITAL',
      );

      // Institution.fromJson also refuses raw INST-* code when label/title is present
      final parsed = Institution.fromJson({
        'name': 'INST-08189',
        'institution_name': 'INST-08189',
        'label': 'OCCIDENTAL MINDORO PROVINCIAL HOSPITAL',
      });
      expect(parsed.institutionName, 'OCCIDENTAL MINDORO PROVINCIAL HOSPITAL');

      // registerInstitutions never overwrites a real name with an INST-* stub
      LocationResolver.clearDynamicInstitutions();
      LocationResolver.registerInstitutions([
        Institution(name: 'INST-09991', institutionName: 'Bright Smile Dental Clinic'),
      ]);
      LocationResolver.registerInstitutionNamesAdditive([
        Institution(name: 'INST-09991', institutionName: 'INST-09991'),
      ]);
      expect(
        LocationResolver.resolveInstitutionDisplayName(
          Institution(name: 'INST-09991', institutionName: 'INST-09991'),
        ),
        'Bright Smile Dental Clinic',
      );
    });

    testWidgets('ProposeInstitutionDialog blocks ALL CAPS, location-only, and missing "Dental Clinic", and 1-tap Fix unlocks valid proposal', (tester) async {
      final previousVariant = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previousVariant);

      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _NamingGuardTestApi();

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(body: ProposeInstitutionDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Location-only ("Parañaque") is blocked & certification checkbox does NOT appear
      await tester.enterText(find.byType(TextFormField).first, 'Parañaque');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('propose_inst_name_validation_card')), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);

      // 2. Missing "Dental Clinic" ("Maravilla Dental") is blocked & offers 1-tap fix
      await tester.enterText(find.byType(TextFormField).first, 'Maravilla Dental');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('propose_inst_name_validation_card')), findsOneWidget);
      expect(find.textContaining('Use "Maravilla Dental Clinic"'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);

      // 3. ALL CAPS ("JOSH DENTAL CLINIC") is blocked & offers 1-tap Title Case fix
      await tester.enterText(find.byType(TextFormField).first, 'JOSH DENTAL CLINIC');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('propose_inst_name_validation_card')), findsOneWidget);
      expect(find.textContaining('Use "Josh Dental Clinic"'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);

      // 4. Tap the 1-tap Fix button -> converts to "Josh Dental Clinic", clears warning, unlocks certification checkbox
      await tester.tap(find.byKey(const Key('propose_inst_quick_fix_button')));
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('propose_inst_name_validation_card')), findsNothing);
      expect(find.byType(Checkbox), findsOneWidget);

      api.dispose();
    });

    testWidgets('ProposeInstitutionDialog detects server suffix-variant duplicate (Maravilla Dental vs Maravilla Dental Clinic) and resolves INST- codes cleanly', (tester) async {
      final previousVariant = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previousVariant);

      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      LocationResolver.clearDynamicInstitutions();
      LocationResolver.registerInstitutions([
        Institution(
          name: 'INST-0003199',
          institutionName: 'Maravilla Dental',
          provinceName: 'Rizal',
          cityMunicipality: 'Binangonan',
          workflowState: 'Pending Approval',
        ),
      ]);

      final api = _NamingGuardTestApi(
        localCached: [
          Institution(
            name: 'INST-0003199',
            institutionName: 'INST-0003199',
            provinceName: 'Rizal',
            cityMunicipality: 'Binangonan',
            workflowState: 'Pending Approval',
          ),
        ],
        serverDirectory: [
          Institution(
            name: 'INST-0003199',
            institutionName: 'Maravilla Dental',
            institutionType: 'Clinic',
            serviceCapability: 'Dental Clinic',
            provinceName: 'Rizal',
            cityMunicipality: 'Binangonan',
            workflowState: 'Pending Approval',
          ),
        ],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(body: ProposeInstitutionDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Maravilla Dental Clinic');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      // Must detect existing "Maravilla Dental" as duplicate, hide checkbox, and render human name (never INST-0003199)
      expect(find.textContaining('Smart Detector: Found'), findsOneWidget);
      expect(find.text('Maravilla Dental'), findsOneWidget);
      expect(find.text('INST-0003199'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);

      api.dispose();
    });

    testWidgets('UI Enhancement: HcpWizardScreen removes redundant top-right Save button while keeping bottom Save button', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
      GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
      addTearDown(() {
        GeotagService.lastKnownOverrideForTesting = null;
        GeotagService.captureOverrideForTesting = null;
      });

      final api = _NamingGuardTestApi();
      api.setOfflineModeForTesting(true);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpWizardScreen(isNewDoctor: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('wizard_appbar_save_draft_button')), findsNothing);
      expect(find.byKey(const Key('wizard_bottom_save_draft_button')), findsOneWidget);

      api.dispose();
    });
  });
}
