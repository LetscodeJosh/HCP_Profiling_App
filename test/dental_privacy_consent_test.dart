import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/constants/dental_privacy_consent.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';

class _MockDentalConsentApiService extends ApiService {
  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => [];

  @override
  Future<List<Institution>> fetchInstitutions() async => [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => [];

  @override
  Future<List<String>> fetchPrograms() async => ['Betadine URT Dental'];

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'DENTAL-01',
        territoryName: 'Dental Territory 01',
        territoryManager: 'Dental Rep',
      );
}

void main() {
  group('HCP Nexus Dental App — Privacy Notice & Consent Form', () {
    test('AppConfig.resolveVariant maps general, dental, inova, and dev-dental defaults cleanly', () {
      expect(AppConfig.resolveVariant('general'), AppVariant.general);
      expect(AppConfig.resolveVariant('gen'), AppVariant.general);
      expect(AppConfig.resolveVariant('dental'), AppVariant.dental);
      expect(AppConfig.resolveVariant('inova'), AppVariant.dental);
      expect(
        AppConfig.resolveVariant('', fallback: AppVariant.dental),
        AppVariant.dental,
      );
      expect(
        AppConfig.resolveVariant('', fallback: AppVariant.general),
        AppVariant.general,
      );
      expect(AppVariant.values, contains(AppConfig.defaultVariant));
      expect(Environment.values, contains(AppConfig.defaultEnvironment));
    });

    test('DentalConsentData serializes, hydrates from changes_json, and escapes HTML safely', () {
      const data = DentalConsentData(
        consentGiven: true,
        promotionalChannels: [
          DentalPrivacyConsentContent.channelInPerson,
          DentalPrivacyConsentContent.channelEmail,
        ],
        optOutPromotional: false,
        hcpName: 'Dr. Maria Santos',
        prcNumber: '0045678',
        specialty: 'General Dentistry',
        clinicPractice: 'Bright Smile <Dental> & Clinic',
        consentDate: 'December 8, 2026',
      );

      final changesJson = jsonEncode({'dental_consent': data.toJson()});
      final hydrated = DentalConsentData.tryParseFromChangesJson(changesJson);
      expect(hydrated, isNotNull);
      expect(hydrated!.consentGiven, isTrue);
      expect(hydrated.optOutPromotional, isFalse);
      expect(hydrated.promotionalChannels, [
        DentalPrivacyConsentContent.channelInPerson,
        DentalPrivacyConsentContent.channelEmail,
      ]);
      expect(hydrated.hcpName, 'Dr. Maria Santos');
      expect(hydrated.prcNumber, '0045678');
      expect(hydrated.specialty, 'General Dentistry');
      expect(hydrated.clinicPractice, 'Bright Smile <Dental> & Clinic');
      expect(hydrated.consentDate, 'December 8, 2026');

      final html = hydrated.toErpNextHtmlBlock();
      expect(html, contains('Betadine URT Dental HCP Profiling and Engagement Program'));
      expect(html, contains('Dr. Maria Santos'));
      expect(html, contains('0045678'));
      expect(html, contains('Bright Smile &lt;Dental&gt; &amp; Clinic'));
      expect(html, isNot(contains('<Dental>')));

      // Opt-out must clear promotional channels in serialized output
      const optOutData = DentalConsentData(
        consentGiven: true,
        promotionalChannels: [DentalPrivacyConsentContent.channelEmail],
        optOutPromotional: true,
      );
      expect(optOutData.toJson()['promotional_channels'], isEmpty);
      expect(
        optOutData.toErpNextHtmlBlock(),
        contains(DentalPrivacyConsentContent.channelOptOut),
      );
    });

    testWidgets(
      'Step 1 renders Betadine URT Dental Consent Form exclusively when AppVariant.dental is active',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final previousVariant = AppConfig.variant;
        AppConfig.variant = AppVariant.dental;
        addTearDown(() => AppConfig.variant = previousVariant);

        final api = _MockDentalConsentApiService();
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'dental.rep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'Betadine URT Dental',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: const MaterialApp(
              home: HcpWizardScreen(isNewDoctor: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verbatim header & all 5 numbered sections present locally (without local consent badge)
        expect(find.text('HCP NEXUS DENTAL APP • LOCAL CONSENT FORM'), findsNothing);
        expect(find.text(DentalPrivacyConsentContent.title), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.programSubtitle), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.section1Heading), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.section2Heading), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.section3Heading), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.section4Heading), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.section5Heading), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.dpoCompany), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.consentHeading), findsOneWidget);

        // Promotional section hidden before selecting Yes, and Dentist / Consent Details removed from Step 1
        expect(find.text(DentalPrivacyConsentContent.promoHeading), findsNothing);
        expect(find.text('Dentist / Consent Details'), findsNothing);
        expect(find.byKey(const Key('dental_consent_prc_number')), findsNothing);

        // Select "No" -> keeps promotional/signature hidden and warns consent is required
        final noCheckbox = find.byKey(const Key('dental_consent_no_checkbox'));
        await tester.ensureVisible(noCheckbox);
        await tester.tap(noCheckbox);
        await tester.pumpAndSettle();
        expect(find.textContaining('Consent is required to continue profiling'), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.promoHeading), findsNothing);

        // Select "Yes" -> reveals Optional promotional communications and Signature/Photo (no Dentist / Consent Details card)
        final yesCheckbox = find.byKey(const Key('dental_consent_yes_checkbox'));
        await tester.ensureVisible(yesCheckbox);
        await tester.tap(yesCheckbox);
        await tester.pumpAndSettle();

        expect(find.text(DentalPrivacyConsentContent.promoHeading), findsOneWidget);
        expect(find.text('Dentist / Consent Details'), findsNothing);
        expect(find.byKey(const Key('dental_consent_hcp_name')), findsNothing);
        expect(find.byKey(const Key('dental_consent_prc_number')), findsNothing);
        expect(find.byKey(const Key('dental_consent_specialty')), findsNothing);
        expect(find.byKey(const Key('dental_consent_clinic_practice')), findsNothing);
        expect(find.byKey(const Key('dental_consent_date_value')), findsNothing);
        expect(find.text('Affix signature and/or take a group photo'), findsOneWidget);

        // Verify mutual exclusion between promotional channel checkboxes and opt-out checkbox
        final emailTile = find.byKey(const Key('dental_promo_email'));
        final optOutTile = find.byKey(const Key('dental_promo_opt_out'));
        await tester.ensureVisible(emailTile);
        await tester.tap(emailTile);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(emailTile).value, isTrue);
        expect(tester.widget<CheckboxListTile>(optOutTile).value, isFalse);

        await tester.ensureVisible(optOutTile);
        await tester.tap(optOutTile);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(optOutTile).value, isTrue);
        expect(tester.widget<CheckboxListTile>(emailTile).value, isFalse);

        await tester.ensureVisible(emailTile);
        await tester.tap(emailTile);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(emailTile).value, isTrue);
        expect(tester.widget<CheckboxListTile>(optOutTile).value, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        api.dispose();
      },
    );

    testWidgets(
      'Step 1 preserves original General Consent Form when AppVariant.general is active (zero Dental bleed)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final previousVariant = AppConfig.variant;
        AppConfig.variant = AppVariant.general;
        addTearDown(() => AppConfig.variant = previousVariant);

        final api = _MockDentalConsentApiService();
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'general.rep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'COREnergy',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: const MaterialApp(
              home: HcpWizardScreen(isNewDoctor: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('PRIVACY NOTICE AND CONSENT'), findsOneWidget);
        expect(find.text(DentalPrivacyConsentContent.programSubtitle), findsNothing);
        expect(find.byKey(const Key('dental_consent_yes_checkbox')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        api.dispose();
      },
    );

    test('ERPNext 5 promotional checkbox fields map 1:1 in DentalConsentData and HcpProfileSubmission', () {
      const selectedConsent = DentalConsentData(
        consentGiven: true,
        promotionalChannels: [
          DentalPrivacyConsentContent.channelInPerson,
          DentalPrivacyConsentContent.channelEmail,
          DentalPrivacyConsentContent.channelTelephone,
          DentalPrivacyConsentContent.channelSms,
        ],
        optOutPromotional: false,
      );
      expect(selectedConsent.toErpNextCheckFields(), {
        'opt_in_person': 1,
        'opt_email': 1,
        'opt_telephone': 1,
        'opt_sms': 1,
        'opt_no_thanks': 0,
      });

      // Mutual exclusivity when opt_no_thanks is active
      const optOutConsent = DentalConsentData(
        consentGiven: true,
        promotionalChannels: [DentalPrivacyConsentContent.channelEmail],
        optOutPromotional: true,
      );
      expect(optOutConsent.toErpNextCheckFields(), {
        'opt_in_person': 0,
        'opt_email': 0,
        'opt_telephone': 0,
        'opt_sms': 0,
        'opt_no_thanks': 1,
      });

      // Top-level ERPNext Check field round-trip in HcpProfileSubmission
      final fromErp = HcpProfileSubmission.fromJson({
        'name': 'SUB-OPT-1',
        'hcp_name': 'HCP-001',
        'first_name': 'Ana',
        'last_name': 'Santos',
        'consent_privacy_understood': 1,
        'opt_in_person': 1,
        'opt_email': 0,
        'opt_telephone': 1,
        'opt_sms': 1,
        'opt_no_thanks': 0,
      });
      expect(fromErp.optInPerson, isTrue);
      expect(fromErp.optEmail, isFalse);
      expect(fromErp.optTelephone, isTrue);
      expect(fromErp.optSms, isTrue);
      expect(fromErp.optNoThanks, isFalse);
      expect(fromErp.hasAnyPromotionalOptField, isTrue);

      final serialized = fromErp.toJson();
      expect(serialized['opt_in_person'], 1);
      expect(serialized['opt_email'], 0);
      expect(serialized['opt_telephone'], 1);
      expect(serialized['opt_sms'], 1);
      expect(serialized['opt_no_thanks'], 0);

      // Enforces mutual exclusion when optNoThanks is copied to true
      final optedOut = fromErp.copyWith(optNoThanks: true);
      final optedOutJson = optedOut.toJson();
      expect(optedOutJson['opt_in_person'], 0);
      expect(optedOutJson['opt_email'], 0);
      expect(optedOutJson['opt_telephone'], 0);
      expect(optedOutJson['opt_sms'], 0);
      expect(optedOutJson['opt_no_thanks'], 1);

      // Legacy fallback: parses from changes_json['dental_consent'] when top-level opt_* are absent
      final fromLegacy = HcpProfileSubmission.fromJson({
        'name': 'SUB-LEGACY-1',
        'hcp_name': 'HCP-002',
        'first_name': 'Ben',
        'last_name': 'Cruz',
        'changes_json': '{"dental_consent":{"consent_given":true,"promotional_channels":["Email","SMS or other electronic messaging"],"opt_out_promotional":false}}',
      });
      expect(fromLegacy.optInPerson, isFalse);
      expect(fromLegacy.optEmail, isTrue);
      expect(fromLegacy.optTelephone, isFalse);
      expect(fromLegacy.optSms, isTrue);
      expect(fromLegacy.optNoThanks, isFalse);
    });
  });
}
