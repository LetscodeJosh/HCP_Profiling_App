import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/biometric_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/notification_service.dart';

class _DesktopTestApiService extends ApiService {
  _DesktopTestApiService() : super.forTest();

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => const [];

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Institution>> fetchInstitutions() async => const [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => const [];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
      ];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => const [];

  @override
  Future<List<String>> fetchPrograms() async => const ['iNova-Dental'];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'INOVA-01',
        territoryName: 'NCR Dental',
        territoryManager: 'Desktop Test Rep',
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Windows Laptop Desktop App — Runtime & Packaging Parity', () {
    test(
      'NotificationService skips unsupported Windows OS plugin cleanly while tracking rejections',
      () async {
        SharedPreferences.setMockInitialValues({});
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await NotificationService.init();
        await NotificationService.showInstitutionRejectedNotification(
          institutionName: 'Metro Dental Hub',
          reason: 'Duplicate entry',
          institutionId: 'INST-WIN-001',
        );
        await NotificationService.showInstitutionRemappedNotification(
          oldInstitutionName: 'Old Dental Clinic',
          newInstitutionName: 'Metro Dental Hub',
        );

        final notifiedIds =
            await NotificationService.getNotifiedRejectionIds();
        expect(notifiedIds, contains('INST-WIN-001'));
      },
    );

    test(
      'BiometricService degrades safely when desktop secure storage channel is unavailable',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await expectLater(
          BiometricService.saveCredentials('medrep@pims-marketing.com', 'secret'),
          completes,
        );
        final creds = await BiometricService.getSavedCredentials();
        expect(creds, anyOf(isNull, isA<Map<String, String>>()));
        await expectLater(BiometricService.clearCredentials(), completes);
      },
    );

    test(
      'Windows CMake, Runner branding, multi-res ICO icon, and CI/CD desktop job are configured',
      () {
        final cmake = File('windows/CMakeLists.txt').readAsStringSync();
        expect(cmake, contains('project(hcp_nexus LANGUAGES CXX)'));
        expect(cmake, contains('set(BINARY_NAME "HCP_Nexus")'));
        expect(cmake, contains('CMAKE_DISABLE_FIND_PACKAGE_JNI TRUE'));
        expect(
          cmake,
          contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS'),
        );
        expect(cmake, contains(r'if("${TARGET}" STREQUAL "${BINARY_NAME}")'));

        final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
        expect(mainCpp, contains('Win32Window::Size size(1366, 820);'));
        expect(mainCpp, contains('L"HCP Nexus'));

        final runnerRc = File('windows/runner/Runner.rc').readAsStringSync();
        expect(runnerRc, contains('"PIMS Marketing"'));
        expect(runnerRc, contains('"HCP_Nexus.exe"'));
        expect(runnerRc, contains('"HCP Nexus'));

        final iconBytes =
            File('windows/runner/resources/app_icon.ico').readAsBytesSync();
        // Valid ICO header: 00 00 01 00 + image count >= 4
        expect(iconBytes.length, greaterThan(1000));
        expect(iconBytes[0], equals(0));
        expect(iconBytes[1], equals(0));
        expect(iconBytes[2], equals(1));
        expect(iconBytes[3], equals(0));
        expect(iconBytes[4], greaterThanOrEqualTo(4));

        final ciYaml = File('.github/workflows/ci_cd.yml').readAsStringSync();
        expect(ciYaml, contains('build-windows-desktop:'));
        expect(ciYaml, contains('runs-on: windows-latest'));
        expect(ciYaml, contains('flutter build windows --release'));
        expect(ciYaml, contains('HCP_Nexus_Windows_Desktop_App'));
        expect(ciYaml, contains('prod-dental-v*'));
      },
    );

    testWidgets(
      'HcpWizardScreen renders full profiling workflow cleanly at 1366x820 Windows laptop viewport',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});

        tester.view.physicalSize = const Size(1366, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final api = _DesktopTestApiService();
        api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
        api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'medrep@pims-marketing.com',
          designation: 'Medical Representative',
          branch: 'iNova-Dental',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: const MaterialApp(
              home: HcpWizardScreen(
                isNewDoctor: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(HcpWizardScreen), findsOneWidget);
        expect(find.textContaining('Save'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  });
}
