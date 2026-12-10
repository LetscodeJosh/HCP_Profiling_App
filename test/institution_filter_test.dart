import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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
      serviceCapability: 'Level 3',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-00002',
      institutionName: 'Healthway General Clinic',
      institutionType: 'Clinic',
      serviceCapability: 'General Clinic',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-00003',
      institutionName: 'Hospital Misclassified Dental',
      institutionType: 'Hospital',
      serviceCapability: 'Dental Clinic',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-00004',
      institutionName: 'Legacy Type Dental Clinic',
      institutionType: 'Dental Clinic',
      serviceCapability: null,
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-00005',
      institutionName: 'Untyped Clinic Without Capability',
      institutionType: 'Clinic',
      serviceCapability: null,
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-05001',
      institutionName: 'Rivas Abanto Dental Clinic',
      institutionType: 'Clinic',
      serviceCapability: 'Dental Clinic',
      workflowState: 'Approved',
    ),
    Institution(
      name: 'INST-05002',
      institutionName: 'Bright Smile Dental Center',
      institutionType: ' clinic ',
      serviceCapability: ' dental clinic ',
      workflowState: 'Draft',
    ),
    Institution(
      name: 'INST-05003',
      institutionName: 'Unclassified Facility',
      institutionType: null,
      serviceCapability: null,
      workflowState: 'Approved',
    ),
  ];

  group('InstitutionFilter unit tests (Clinic + Dental Clinic)', () {
    test('isDentalClinic strictly requires BOTH Institution Type == Clinic AND Service Capability == Dental Clinic', () {
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[0]), isFalse); // Hospital / Level 3
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[1]), isFalse); // Clinic / General Clinic
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[2]), isFalse); // Hospital / Dental Clinic
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[3]), isFalse); // Dental Clinic / null
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[4]), isFalse); // Clinic / null
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[5]), isTrue);  // Clinic / Dental Clinic
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[6]), isTrue);  // clinic / dental clinic (trimmed/case-insensitive)
      expect(InstitutionFilter.isDentalClinic(sampleInstitutions[7]), isFalse); // null / null
    });

    test('filterByTypeAndCapability filters accurately by type, capability, or both', () {
      final dentalOnly = InstitutionFilter.filterByTypeAndCapability(
        sampleInstitutions,
        institutionType: 'Clinic',
        serviceCapability: 'Dental Clinic',
      );
      expect(dentalOnly.map((i) => i.name).toList(), ['INST-05001', 'INST-05002']);

      final clinicsOnly = InstitutionFilter.filterByType(
        sampleInstitutions,
        institutionType: 'Clinic',
      );
      expect(
        clinicsOnly.map((i) => i.name).toList(),
        ['INST-00002', 'INST-00005', 'INST-05001', 'INST-05002'],
      );

      final dentalCapabilityOnly = InstitutionFilter.filterByCapability(
        sampleInstitutions,
        serviceCapability: 'Dental Clinic',
      );
      expect(
        dentalCapabilityOnly.map((i) => i.name).toList(),
        ['INST-00003', 'INST-05001', 'INST-05002'],
      );

      final all = InstitutionFilter.filterByTypeAndCapability(
        sampleInstitutions,
        institutionType: 'All',
        serviceCapability: 'All',
      );
      expect(all.length, sampleInstitutions.length);
    });

    test('applyVariantScope leaves General HCP untouched and strictly filters + deduplicates Dental mode', () {
      final previous = AppConfig.variant;
      addTearDown(() => AppConfig.variant = previous);

      final withCaseDuplicate = [
        ...sampleInstitutions,
        Institution(
          name: 'inst-05001',
          institutionName: 'Rivas Abanto Dental Clinic (Duplicate Case)',
          institutionType: 'Clinic',
          serviceCapability: 'Dental Clinic',
          workflowState: 'Approved',
        ),
      ];

      AppConfig.variant = AppVariant.general;
      expect(InstitutionFilter.applyVariantScope(sampleInstitutions).length, 8);

      AppConfig.variant = AppVariant.dental;
      final dentalScoped = InstitutionFilter.applyVariantScope(withCaseDuplicate);
      expect(dentalScoped.map((i) => i.name).toList(), ['INST-05001', 'INST-05002']);
      expect(dentalScoped.length, 2);
    });
  });

  group('ApiService.fetchInstitutions strict Dental filter & exact count accuracy', () {
    test('sends Clinic + Dental Clinic server filters and paginates to exact get_count even under non-standard server page cap', () async {
      SharedPreferences.setMockInitialValues({});
      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previous);

      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(false);

      // 75 genuine Dental Clinics on ERPNext, served with a custom 30-row server cap (not in 20/50/100/200/250)
      final serverRows = List.generate(
        75,
        (idx) => {
          'name': 'INST-D${(idx + 1).toString().padLeft(4, '0')}',
          'institution_name': 'Dental Clinic #${idx + 1}',
          'institution_type': 'Clinic',
          'service_capability': 'Dental Clinic',
          'workflow_state': idx.isEven ? 'Approved' : 'Draft',
        },
      );

      final capturedFilterStrings = <String>[];
      api.institutionsHttpOverrideForTesting = (method, uri, headers, body) async {
        if (uri.path.contains('frappe.client.get_count')) {
          final flt = uri.queryParameters['filters'] ?? '';
          capturedFilterStrings.add(flt);
          return http.Response(jsonEncode({'message': 75}), 200);
        }
        if (uri.path.contains('/api/resource/Institution')) {
          final flt = uri.queryParameters['filters'] ?? '';
          capturedFilterStrings.add(flt);
          final start = int.tryParse(uri.queryParameters['limit_start'] ?? '0') ?? 0;
          final slice = start >= serverRows.length
              ? <Map<String, dynamic>>[]
              : serverRows.sublist(start, (start + 30).clamp(0, serverRows.length));
          return http.Response(jsonEncode({'data': slice}), 200);
        }
        if (uri.path.contains('/api/resource/Comment')) {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('{}', 404);
      };

      final fetched = await api.fetchInstitutions();
      expect(fetched.length, 75);
      expect(api.cachedInstitutions.length, 75);
      expect(
        capturedFilterStrings.every(
          (f) => f.contains('["institution_type","=","Clinic"]') &&
              f.contains('["service_capability","=","Dental Clinic"]'),
        ),
        isTrue,
      );
      expect(fetched.every(InstitutionFilter.isDentalClinic), isTrue);
    });

    test('discards truncated mid-pagination tier and recovers exact full count from next tier', () async {
      SharedPreferences.setMockInitialValues({});
      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previous);

      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(false);

      final serverRows = List.generate(
        512,
        (idx) => {
          'name': 'INST-M${(idx + 1).toString().padLeft(4, '0')}',
          'institution_name': 'Dental Practice #${idx + 1}',
          'institution_type': 'Clinic',
          'service_capability': 'Dental Clinic',
          'workflow_state': 'Approved',
        },
      );

      api.institutionsHttpOverrideForTesting = (method, uri, headers, body) async {
        if (uri.path.contains('frappe.client.get_count')) {
          return http.Response(jsonEncode({'message': 512}), 200);
        }
        if (uri.path.contains('/api/resource/Institution')) {
          final fields = uri.queryParameters['fields'] ?? '';
          final start = int.tryParse(uri.queryParameters['limit_start'] ?? '0') ?? 0;
          // Tier 0 (fields=["*"]) fails on page 2 -> must NOT truncate at 500
          if (fields == '["*"]' && start > 0) {
            return http.Response('{"exception":"Internal Error"}', 500);
          }
          final slice = start >= serverRows.length
              ? <Map<String, dynamic>>[]
              : serverRows.sublist(start, (start + 500).clamp(0, serverRows.length));
          return http.Response(jsonEncode({'data': slice}), 200);
        }
        if (uri.path.contains('/api/resource/Comment')) {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('{}', 404);
      };

      final fetched = await api.fetchInstitutions();
      expect(fetched.length, 512);
    });

    test('reportview.get fallback includes service_capability and dual Dental filters, and live classification resists stale PIMS_META comment', () async {
      SharedPreferences.setMockInitialValues({});
      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.dental;
      addTearDown(() => AppConfig.variant = previous);

      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(false);

      Map<String, dynamic>? capturedRvPayload;
      api.institutionsHttpOverrideForTesting = (method, uri, headers, body) async {
        if (uri.path.contains('frappe.client.get_count')) {
          return http.Response('{}', 403);
        }
        if (uri.path.contains('/api/resource/Institution') ||
            uri.path.contains('frappe.client.get_list')) {
          return http.Response('{}', 403);
        }
        if (uri.path.contains('frappe.desk.reportview.get')) {
          capturedRvPayload = jsonDecode(body.toString()) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'message': {
                'keys': [
                  'name',
                  'institution_name',
                  'institution_type',
                  'service_capability',
                  'workflow_state',
                ],
                'values': [
                  ['INST-RV1', 'Pearl White Dental Clinic', 'Clinic', 'Dental Clinic', 'Approved'],
                  ['INST-RV2', 'General Health Clinic', 'Clinic', 'General Clinic', 'Approved'],
                ],
              },
            }),
            200,
          );
        }
        if (uri.path.contains('/api/resource/Comment')) {
          // Stale comment trying to overwrite institution_type with legacy 'Dental Clinic'
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'COMM-1',
                  'reference_name': 'INST-RV1',
                  'content':
                      'Old proposal<!--PIMS_META:{"institution_type":"Dental Clinic","service_capability":"General Clinic","was_user_submitted":1}-->',
                  'comment_by': 'MedRep',
                  'owner': 'medrep@pmii-marketing.com',
                  'creation': '2026-11-01 10:00:00',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      };

      final fetched = await api.fetchInstitutions();
      expect(capturedRvPayload, isNotNull);
      final rvFields = (capturedRvPayload!['fields'] as List).cast<String>();
      expect(rvFields, contains('`tabInstitution`.`service_capability`'));
      expect(
        capturedRvPayload!['filters'],
        equals([
          ['Institution', 'institution_type', '=', 'Clinic'],
          ['Institution', 'service_capability', '=', 'Dental Clinic'],
        ]),
      );
      // Only INST-RV1 matches Clinic + Dental Clinic, and stale comment did NOT corrupt its live classification
      expect(fetched.map((e) => e.name).toList(), ['INST-RV1']);
      expect(fetched.first.institutionType, 'Clinic');
      expect(fetched.first.serviceCapability, 'Dental Clinic');
      expect(fetched.first.wasUserSubmitted, isTrue);
    });

    test('General HCP mode leaves fetchInstitutions unfiltered and returns all institution types', () async {
      SharedPreferences.setMockInitialValues({});
      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.general;
      addTearDown(() => AppConfig.variant = previous);

      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(false);

      String? capturedResourceFilters;
      api.institutionsHttpOverrideForTesting = (method, uri, headers, body) async {
        if (uri.path.contains('frappe.client.get_count')) {
          return http.Response(jsonEncode({'message': 3}), 200);
        }
        if (uri.path.contains('/api/resource/Institution')) {
          capturedResourceFilters = uri.queryParameters['filters'];
          return http.Response(
            jsonEncode({
              'data': [
                {'name': 'INST-1', 'institution_name': 'Hospital A', 'institution_type': 'Hospital', 'service_capability': 'Level 3'},
                {'name': 'INST-2', 'institution_name': 'General Clinic B', 'institution_type': 'Clinic', 'service_capability': 'General Clinic'},
                {'name': 'INST-3', 'institution_name': 'Dental Clinic C', 'institution_type': 'Clinic', 'service_capability': 'Dental Clinic'},
              ],
            }),
            200,
          );
        }
        if (uri.path.contains('/api/resource/Comment')) {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('{}', 404);
      };

      final fetched = await api.fetchInstitutions();
      expect(capturedResourceFilters, isNull);
      expect(fetched.length, 3);
    });
  });

  group('InstitutionDirectoryScreen Clinic + Dental Clinic UI & exact count', () {
    testWidgets('shows strictly Clinic + Dental Clinic institutions with exact accurate count when AppVariant.dental is active', (tester) async {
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
      expect(find.byKey(const Key('institution_capability_filter_dropdown')), findsOneWidget);
      expect(find.text('Type: Clinic'), findsOneWidget);
      expect(find.text('Capability: Dental Clinic'), findsOneWidget);

      // Strictly ONLY Clinic + Dental Clinic institutions displayed
      expect(find.text('Rivas Abanto Dental Clinic'), findsOneWidget);
      expect(find.text('Bright Smile Dental Center'), findsOneWidget);
      expect(find.text('St. Luke Medical Center'), findsNothing);
      expect(find.text('Healthway General Clinic'), findsNothing);
      expect(find.text('Hospital Misclassified Dental'), findsNothing);
      expect(find.text('Legacy Type Dental Clinic'), findsNothing);
      expect(find.text('Untyped Clinic Without Capability'), findsNothing);

      // Exact accurate count in header badge (2) and pagination footer (Showing 1–2 of 2 institutions)
      final countBadge = tester.widget<Text>(find.byKey(const Key('institution_directory_count_badge')));
      expect(countBadge.data, '2');
      expect(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == 'Showing 1\u20132 of 2 institutions',
        ),
        findsOneWidget,
      );

      // Searching narrows filtered count accurately (1 of 2)
      await tester.enterText(
        find.widgetWithText(TextField, 'Institution Name'),
        'Rivas',
      );
      await tester.pump();

      final filteredBadge = tester.widget<Text>(find.byKey(const Key('institution_directory_count_badge')));
      expect(filteredBadge.data, '1 of 2');
      expect(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == 'Showing 1\u20131 of 1 institutions',
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });

    testWidgets('defaults to All in General HCP mode and allows filtering by Type and Service Capability', (tester) async {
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
      expect(find.text('Capability: All'), findsOneWidget);
      final totalBadge = tester.widget<Text>(find.byKey(const Key('institution_directory_count_badge')));
      expect(totalBadge.data, '8');

      // Filter by Type: Clinic
      await tester.tap(find.byKey(const Key('institution_type_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Type: Clinic').last);
      await tester.pumpAndSettle();

      final clinicBadge = tester.widget<Text>(find.byKey(const Key('institution_directory_count_badge')));
      expect(clinicBadge.data, '4 of 8');

      // Also filter by Capability: Dental Clinic
      await tester.tap(find.byKey(const Key('institution_capability_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Capability: Dental Clinic').last);
      await tester.pumpAndSettle();

      final dentalBadge = tester.widget<Text>(find.byKey(const Key('institution_directory_count_badge')));
      expect(dentalBadge.data, '2 of 8');
      expect(find.text('Rivas Abanto Dental Clinic'), findsOneWidget);
      expect(find.text('Bright Smile Dental Center'), findsOneWidget);
      expect(find.text('Healthway General Clinic'), findsNothing);
      expect(find.text('St. Luke Medical Center'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });
}
