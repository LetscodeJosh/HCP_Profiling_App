import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/screens/institution_directory_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/institution_filter.dart';

class _MockInstitutionDirectoryApiService extends ApiService {
  final List<Institution> mockInstitutions;

  _MockInstitutionDirectoryApiService(this.mockInstitutions) : super.forTest() {
    setOfflineStoreForTesting(InMemoryOfflineSyncStore());
    setOfflineModeForTesting(true);
    applyPositionForTesting(
      roleProfile: 'System Manager',
      roleNames: ['System Manager'],
      email: 'admin@profinsights.biz',
      designation: 'System Manager',
      branch: 'All',
    );
  }

  @override
  List<Institution> get cachedInstitutions => mockInstitutions;

  @override
  Future<List<Institution>> fetchInstitutions() async => mockInstitutions;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleInstitutions = [
    Institution(
      name: 'INST-00001',
      institutionName: 'St. Luke Medical Center',
      institutionType: 'Hospital',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-00002',
      institutionName: 'Healthway Clinic',
      institutionType: 'Clinic',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-05001',
      institutionName: 'Rivas Abanto Dental Clinic',
      institutionType: 'Dental Clinic',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-05002',
      institutionName: 'Bright Smile Center',
      institutionType: 'dental clinic',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-05003',
      institutionName: 'Unclassified Facility',
      institutionType: null,
      workflowState: 'Approved',
    ),
  ];

  group('InstitutionFilter unit tests', () {
    test('isDentalClinic strictly matches Institution Type == Dental Clinic (case-insensitive)', () {
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[0]), isFalse);
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[1]), isFalse);
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[2]), isTrue);
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[3]), isTrue);
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[4]), isFalse);
    });

    test('filterByType filters cleanly by exact institutionType and leaves All untouched', () {
      final dentalOnly = InstitutionFilter.filterByType(
        sampleInstitutions,
        institutionType: 'Dental Clinic',
      );
      expect(dentalOnly.map((i) => i.name).toList(), ['INST-05001', 'INST-05002']);

      final hospitalsOnly = InstitutionFilter.filterByType(
        sampleInstitutions,
        institutionType: 'Hospital',
      );
      expect(hospitalsOnly.map((i) => i.name).toList(), ['INST-00001']);

      final all = InstitutionFilter.filterByType(
        sampleInstitutions,
        institutionType: 'All',
      );
      expect(all.length, sampleInstitutions.length);
    });

    test('applyVariantScope leaves General HCP untouched and filters strictly to Dental Clinic in Dental mode', () {
      final previous = AppConfig.variant;
      addTearDown(() => AppConfig.variant = previous);

      AppConfig.variant = AppVariant.general;
      expect(InstitutionFilter.applyVariantScope(sampleInstitutions).length, 5);

      AppConfig.variant = AppVariant.dental;
      final dentalScoped = InstitutionFilter.applyVariantScope(sampleInstitutions);
      expect(dentalScoped.map((i) => i.name).toList(), ['INST-05001', 'INST-05002']);
    });
  });

  group('InstitutionDirectoryScreen Institution Type filter UI', () {
    testWidgets('shows strictly Dental Clinic institutions when AppVariant.dental is active', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previous);

      final api = _MockInstitutionDirectoryApiService(sampleInstitutions);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: InstitutionDirectoryScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('institution_type_filter_dropdown')), findsOneWidget);
      expect(find.text('Type: Dental Clinic'), findsOneWidget);
      expect(find.text('Rivas Abanto Dental Clinic'), findsOneWidget);
      expect(find.text('Bright Smile Center'), findsOneWidget);
      expect(find.text('St. Luke Medical Center'), findsNothing);
      expect(find.text('Healthway Clinic'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });

    testWidgets('defaults to All in General HCP mode and allows filtering to Dental Clinic', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.general;
      addTearDown(() => AppConfig.variant = previous);

      final api = _MockInstitutionDirectoryApiService(sampleInstitutions);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: InstitutionDirectoryScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Type: All'), findsOneWidget);
      expect(find.text('St. Luke Medical Center'), findsOneWidget);
      expect(find.text('Rivas Abanto Dental Clinic'), findsOneWidget);

      // Select Dental Clinic in the Institution Type filter dropdown
      await tester.tap(find.byKey(const Key('institution_type_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Type: Dental Clinic').last);
      await tester.pumpAndSettle();

      expect(find.text('Rivas Abanto Dental Clinic'), findsOneWidget);
      expect(find.text('Bright Smile Center'), findsOneWidget);
      expect(find.text('St. Luke Medical Center'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });
}
