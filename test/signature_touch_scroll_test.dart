import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/geotag_service.dart';

class _SignatureTestApiService extends ApiService {
  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => [];

  @override
  Future<List<Institution>> fetchInstitutions() async => [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
      ];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => [];

  @override
  Future<List<String>> fetchPrograms() async => const ['Abbott Diabetes Care'];

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'AD0101',
        territoryName: 'Manila Territory',
        territoryManager: 'Test Rep',
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
    GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
  });

  tearDown(() {
    GeotagService.lastKnownOverrideForTesting = null;
    GeotagService.captureOverrideForTesting = null;
  });

  group('SignatureCanvas touch-vs-scroll isolation', () {
    testWidgets('vertical finger drag inside SignatureCanvas draws smooth stroke without scrolling parent view', (tester) async {
      final pointsNotifier = ValueNotifier<List<Offset>>([]);
      final isSigningNotifier = ValueNotifier<bool>(false);
      final scrollController = ScrollController();
      addTearDown(pointsNotifier.dispose);
      addTearDown(isSigningNotifier.dispose);
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 600,
              child: ValueListenableBuilder<bool>(
                valueListenable: isSigningNotifier,
                builder: (context, isSigning, child) {
                  return SingleChildScrollView(
                    controller: scrollController,
                    physics: isSigning ? const NeverScrollableScrollPhysics() : null,
                    child: child,
                  );
                },
                child: Column(
                  children: [
                    const SizedBox(height: 300, child: Center(child: Text('Top Area'))),
                    SizedBox(
                      height: 180,
                      width: 350,
                      child: SignatureCanvas(
                        key: const Key('test_sig_canvas'),
                        pointsNotifier: pointsNotifier,
                        onSigningStateChanged: (active) => isSigningNotifier.value = active,
                      ),
                    ),
                    const SizedBox(height: 500, child: Center(child: Text('Bottom Area'))),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Scroll slightly down first so scrolling in both directions is possible
      scrollController.jumpTo(120);
      await tester.pump();
      expect(scrollController.offset, 120.0);

      // Perform a vertical up-and-down finger drag directly on the signature canvas
      final center = tester.getCenter(find.byKey(const Key('test_sig_canvas')));
      final gesture = await tester.startGesture(center, kind: PointerDeviceKind.touch);
      await tester.pump();

      expect(isSigningNotifier.value, isTrue);

      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await gesture.moveBy(const Offset(12, 65));
      await tester.pump();
      await gesture.moveBy(const Offset(-8, -50));
      await tester.pump();

      // Screen scroll offset MUST remain completely locked at 120.0
      expect(scrollController.offset, 120.0);

      await gesture.up();
      await tester.pump();

      // Signing unlocked cleanly, stroke points + delimiter recorded
      expect(isSigningNotifier.value, isFalse);
      expect(scrollController.offset, 120.0);
      expect(pointsNotifier.value.length, greaterThanOrEqualTo(5));
      expect(pointsNotifier.value.last, Offset.infinite);

      // Scrolling outside the signature pad works normally again immediately after lifting finger
      await tester.drag(find.text('Top Area'), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(scrollController.offset, greaterThan(120.0));
    });

    testWidgets('ignores secondary palm pointer and unlocks scrolling on PointerCancelEvent', (tester) async {
      final pointsNotifier = ValueNotifier<List<Offset>>([]);
      final isSigningNotifier = ValueNotifier<bool>(false);
      addTearDown(pointsNotifier.dispose);
      addTearDown(isSigningNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 180,
                child: SignatureCanvas(
                  key: const Key('palm_sig_canvas'),
                  pointsNotifier: pointsNotifier,
                  onSigningStateChanged: (active) => isSigningNotifier.value = active,
                ),
              ),
            ),
          ),
        ),
      );

      final topLeft = tester.getTopLeft(find.byKey(const Key('palm_sig_canvas')));
      final finger1 = await tester.startGesture(topLeft + const Offset(40, 40), kind: PointerDeviceKind.touch);
      await tester.pump();
      expect(isSigningNotifier.value, isTrue);

      await finger1.moveBy(const Offset(20, 30));
      await tester.pump();
      final countBeforeSecondFinger = pointsNotifier.value.length;

      // Accidental palm/second touch while primary finger is signing must be ignored
      final palm = await tester.startGesture(topLeft + const Offset(220, 140), kind: PointerDeviceKind.touch);
      await palm.moveBy(const Offset(-30, -30));
      await palm.up();
      await tester.pump();
      expect(pointsNotifier.value.length, countBeforeSecondFinger);

      // Cancel primary finger (e.g. OS notification/interruption)
      await finger1.cancel();
      await tester.pump();

      expect(isSigningNotifier.value, isFalse);
      expect(pointsNotifier.value.last, Offset.infinite);
    });

    testWidgets('HcpWizardScreen Step 1 does not scroll during vertical finger signing and resumes scrolling outside canvas', (tester) async {
      tester.view.physicalSize = const Size(390, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _SignatureTestApiService();

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpWizardScreen(isNewDoctor: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll down to consent confirmation checkbox (Dental Yes checkbox or General checkbox)
      final dentalYesFinder = find.byKey(const Key('dental_consent_yes_checkbox'));
      final checkboxFinder = dentalYesFinder.evaluate().isNotEmpty
          ? dentalYesFinder
          : find.byType(Checkbox).first;
      await tester.ensureVisible(checkboxFinder);
      await tester.pumpAndSettle();
      await tester.tap(checkboxFinder);
      await tester.pumpAndSettle();

      // Bring Step 1 signature canvas into view
      final sigFinder = find.byKey(const Key('step1_signature_canvas'));
      await tester.ensureVisible(sigFinder);
      await tester.pumpAndSettle();

      final scrollView = tester.widget<SingleChildScrollView>(
        find.byKey(const Key('step1_consent_scroll_view')),
      );
      final controller = scrollView.controller!;
      final offsetBeforeSigning = controller.offset;
      expect(offsetBeforeSigning, greaterThan(0));

      // Sign vertically inside the Step 1 signature pad using touch input
      final sigCenter = tester.getCenter(sigFinder);
      final touch = await tester.startGesture(sigCenter + const Offset(-30, -30), kind: PointerDeviceKind.touch);
      await tester.pump();
      await touch.moveBy(const Offset(10, 70));
      await tester.pump();
      await touch.moveBy(const Offset(25, -60));
      await tester.pump();
      await touch.moveBy(const Offset(20, 50));
      await tester.pump();
      await touch.up();
      await tester.pumpAndSettle();

      // Screen must NOT have scrolled a single pixel during signing
      expect(controller.offset, offsetBeforeSigning);
      // Clear button appears in header confirming stroke points were captured
      expect(find.text('Clear'), findsWidgets);

      // Dragging outside the signature pad (on the visible 'Sign inside the box' hint below it) still scrolls normally
      final hintFinder = find.text('Sign inside the box');
      await tester.drag(hintFinder, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(controller.offset, lessThan(offsetBeforeSigning));

      api.dispose();
    });
  });
}
