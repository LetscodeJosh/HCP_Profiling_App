import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/screens/components/propose_institution_dialog.dart';
import 'package:hcp_profiling/services/api_service.dart';

class _DuplicateGuardTestApi extends ApiService {
  final List<Institution> localCached;
  final List<Institution> serverDirectory;
  int createCalls = 0;
  Map<String, dynamic>? lastCreateArgs;

  _DuplicateGuardTestApi({
    this.localCached = const [],
    this.serverDirectory = const [],
  }) : super.forTest();

  @override
  List<Institution> get cachedInstitutions => localCached;

  @override
  Future<List<PsgcLocation>> fetchPsgcLocations() async => const [];

  @override
  Future<List<String>> fetchPsgcBarangaysForCity(
    String cityNameOrCode, {
    String? provinceFilter,
  }) async =>
      LocationResolver.getBarangaysForCity(
        cityNameOrCode,
        provinceFilter: provinceFilter,
      );

  @override
  Future<List<Institution>> searchAllInstitutionsForDuplicateCheck(String query) async {
    final normQ = LocationResolver.normalizeInstitutionKey(query);
    if (normQ.isEmpty) return const [];
    final tokens = normQ.split(' ').where((t) => t.length >= 3).toList();
    return serverDirectory.where((inst) {
      final normName = LocationResolver.normalizeInstitutionKey(inst.institutionName);
      if (normName.contains(normQ)) return true;
      return tokens.any((t) => normName.contains(t));
    }).toList();
  }

  @override
  Future<Institution?> findServerDuplicateInstitution(
    String workplaceName, {
    String? city,
    String? province,
  }) async {
    final localDup = LocationResolver.findExactDuplicateInstitution(
      workplaceName,
      localCached,
      includePending: true,
      city: city,
      province: province,
    );
    if (localDup != null) return localDup;
    return LocationResolver.findExactDuplicateInstitution(
      workplaceName,
      serverDirectory,
      includePending: true,
      city: city,
      province: province,
    );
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
    final dup = await findServerDuplicateInstitution(workplaceName);
    if (dup != null) {
      if (reuseExistingOnDuplicate) return dup;
      throw DuplicateInstitutionException(dup);
    }
    createCalls++;
    lastCreateArgs = {
      'workplaceName': workplaceName,
      'ownership': ownership,
      'institutionType': institutionType,
      'serviceCapability': serviceCapability,
      'region': region,
      'province': province,
      'city': city,
      'barangay': barangay,
    };
    return Institution(
      name: 'INST-99901',
      institutionName: workplaceName,
      ownership: ownership,
      institutionType: institutionType,
      serviceCapability: serviceCapability,
      provinceName: province,
      cityMunicipality: city,
      workflowState: 'Pending Approval',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocationResolver.initializePsgc();
  });

  group('Propose New Institution Duplicate Detection & Dental Step 1 Lock', () {
    test('findExactDuplicateInstitution matches lowercase/mixed-case/punctuation variants across Approved, Pending Approval, and Draft while ignoring Rejected', () {
      final pool = [
        Institution(
          name: 'INST-08001',
          institutionName: 'SMILE CRAFT DENTAL CLINIC',
          institutionType: 'Clinic',
          workflowState: 'Pending Approval',
        ),
        Institution(
          name: 'INST-08002',
          institutionName: "St. Jude's Dental Hub",
          institutionType: 'Hospital',
          workflowState: 'Approved',
        ),
        Institution(
          name: 'INST-08003',
          institutionName: 'Rejected Old Clinic',
          institutionType: 'Clinic',
          workflowState: 'Rejected',
        ),
      ];

      // Lowercase & mixed-case matches Pending Approval record
      final match1 = LocationResolver.findExactDuplicateInstitution('smile craft dental clinic', pool);
      expect(match1, isNotNull);
      expect(match1!.name, 'INST-08001');

      final match2 = LocationResolver.findExactDuplicateInstitution('Smile  craft-dental clinic!', pool);
      expect(match2, isNotNull);
      expect(match2!.name, 'INST-08001');

      // Apostrophe / punctuation variant matches Approved Hospital record
      final match3 = LocationResolver.findExactDuplicateInstitution('st judes dental hub', pool);
      expect(match3, isNotNull);
      expect(match3!.name, 'INST-08002');

      // Rejected institution does not block re-proposal
      final matchRejected = LocationResolver.findExactDuplicateInstitution('rejected old clinic', pool);
      expect(matchRejected, isNull);
    });

    test('createInstitutionRequest throws DuplicateInstitutionException for lowercase duplicates and reuses existing when reuseExistingOnDuplicate is true', () async {
      final existing = Institution(
        name: 'INST-08555',
        institutionName: 'RIVAS ABANTO DENTAL CLINIC',
        institutionType: 'Clinic',
        workflowState: 'Pending Approval',
      );
      final api = _DuplicateGuardTestApi(serverDirectory: [existing]);

      await expectLater(
        () => api.createInstitutionRequest(
          workplaceName: 'rivas abanto dental clinic',
          city: 'Makati',
          province: 'Metro Manila-Makati',
        ),
        throwsA(isA<DuplicateInstitutionException>()),
      );
      expect(api.createCalls, 0);

      final reused = await api.createInstitutionRequest(
        workplaceName: 'Rivas abanto Dental clinic',
        city: 'Makati',
        province: 'Metro Manila-Makati',
        reuseExistingOnDuplicate: true,
      );
      expect(reused.name, 'INST-08555');
      expect(api.createCalls, 0);

      api.dispose();
    });

    testWidgets('Dental App auto-locks Institution Type to Clinic and Service Capability to Dental Clinic while keeping Ownership editable', (tester) async {
      final previousVariant = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previousVariant);

      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _DuplicateGuardTestApi();

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(
              body: ProposeInstitutionDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Ownership is editable, while Institution Type (Clinic) & Service Capability (Dental Clinic) are locked
      final ownershipDd = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const Key('propose_inst_ownership_dropdown')),
      );
      final typeDd = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const Key('propose_inst_type_dropdown')),
      );
      final capDd = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const Key('propose_inst_capability_dropdown')),
      );

      expect(ownershipDd.onChanged, isNotNull);
      expect(ownershipDd.initialValue, 'Private');
      expect(typeDd.onChanged, isNull);
      expect(typeDd.initialValue, 'Clinic');
      expect(capDd.onChanged, isNull);
      expect(capDd.initialValue, 'Dental Clinic');

      // Change Ownership from Private to Government
      await tester.tap(find.byKey(const Key('propose_inst_ownership_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Government').last);
      await tester.pumpAndSettle();

      // Enter a brand-new unique dental clinic name, certify, pick NO REGION -> auto-fills NO PROVINCE/NO CITY/NO BARANGAY, and submit
      await tester.enterText(find.byType(TextFormField).first, 'Brand New Oral Care Dental Clinic');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      final certifyCheckbox = find.byType(Checkbox);
      await tester.ensureVisible(certifyCheckbox);
      await tester.tap(certifyCheckbox);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('propose_inst_region_picker')));
      await tester.tap(find.byKey(const Key('propose_inst_region_picker')));
      await tester.pumpAndSettle();
      final regSearch = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(regSearch, 'NO REGION');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'NO REGION'));
      await tester.pumpAndSettle();

      final submitBtn = find.byKey(const Key('propose_inst_submit_btn'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(api.createCalls, 1);
      expect(api.lastCreateArgs?['ownership'], 'Government');
      expect(api.lastCreateArgs?['institutionType'], 'Clinic');
      expect(api.lastCreateArgs?['serviceCapability'], 'Dental Clinic');

      api.dispose();
    });

    testWidgets('General HCP App keeps Ownership, Institution Type, and Service Capability fully editable', (tester) async {
      final previousVariant = AppConfig.variant;
      AppConfig.variant = AppVariant.general;
      addTearDown(() => AppConfig.variant = previousVariant);

      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _DuplicateGuardTestApi();

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(
              body: ProposeInstitutionDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final ownershipDd = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const Key('propose_inst_ownership_dropdown')),
      );
      final typeDd = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const Key('propose_inst_type_dropdown')),
      );
      final capDd = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const Key('propose_inst_capability_dropdown')),
      );

      expect(ownershipDd.onChanged, isNotNull);
      expect(typeDd.onChanged, isNotNull);
      expect(typeDd.initialValue, 'Hospital');
      expect(capDd.onChanged, isNotNull);

      api.dispose();
    });

    testWidgets('ProposeInstitutionDialog detects existing unfiltered ERPNext institution even when local Dental cache is empty and casing differs', (tester) async {
      final previousVariant = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previousVariant);

      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Local Dental-filtered cache is EMPTY, while ERPNext already has a Pending Approval 'Clinic' record in ALL CAPS
      final existingServerInst = Institution(
        name: 'INST-08910',
        institutionName: 'SMILE CRAFT DENTAL CLINIC',
        institutionType: 'Clinic',
        serviceCapability: 'Dental Clinic',
        ownership: 'Private',
        provinceName: 'Metro Manila-Makati',
        cityMunicipality: 'Makati City',
        workflowState: 'Pending Approval',
      );
      final api = _DuplicateGuardTestApi(
        localCached: const [],
        serverDirectory: [existingServerInst],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(
              body: ProposeInstitutionDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // MedRep types lowercase/mixed-case variant
      await tester.enterText(find.byType(TextFormField).first, 'smile craft dental clinic');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      // Smart Detector MUST find the existing ERPNext institution and block certification/submission
      expect(find.text('SMILE CRAFT DENTAL CLINIC'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(api.createCalls, 0);

      api.dispose();
    });
  });
}
