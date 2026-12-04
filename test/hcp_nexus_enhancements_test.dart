import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/components/app_drawer.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/screens/institution_approvals_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/data_sanitizer.dart';
import 'package:hcp_profiling/services/notification_service.dart';

void main() {
  group('UserInitialsAvatar & ApiService.computeInitials', () {
    test('computes first + last initials for two and three+ word names', () {
      expect(ApiService.computeInitials('Joshua Tan'), 'JT');
      expect(ApiService.computeInitials('Dexter Huinda'), 'DH');
      expect(ApiService.computeInitials('Dexter Abaigar Huinda'), 'DH');
      expect(ApiService.computeInitials('Allen Paul Miole'), 'AM');
    });

    test('falls back cleanly for single word names and emails', () {
      expect(ApiService.computeInitials('Administrator'), 'AD');
      expect(ApiService.computeInitials('', email: 'joshua.tan@profinsights.biz'), 'JT');
      expect(ApiService.computeInitials(null, email: 'ammiole@profinsights.biz'), 'AM');
      expect(ApiService.computeInitials(null, email: null), 'U');
    });
  });

  group('HcpProfileSubmission New Doctor label retention', () {
    test('pending New HCP returns isNewDoctorSubmission == true', () {
      final sub = HcpProfileSubmission.fromJson({
        'name': 'HCP-PROF-2026-00100',
        'hcp_name': '',
        'profile_action': 'New HCP',
        'workflow_state': 'Pending Approval',
      });
      expect(sub.profileAction, 'New HCP');
      expect(sub.isNewDoctorSubmission, isTrue);
    });

    test('approved & merged New HCP with populated hcp_name retains New Doctor label', () {
      final sub = HcpProfileSubmission.fromJson({
        'name': 'HCP-PROF-2026-00101',
        'hcp_name': 'HCP-0006136',
        'profile_action': 'New HCP',
        'workflow_state': 'Approved',
        'docstatus': 1,
      });
      expect(sub.hcpName, 'HCP-0006136');
      expect(sub.profileAction, 'New HCP');
      expect(sub.isNewDoctorSubmission, isTrue);
    });

    test('merged New HCP with empty profile_action recovers New HCP via changes_json', () {
      final sub = HcpProfileSubmission.fromJson({
        'name': 'HCP-PROF-2026-00102',
        'hcp_name': 'HCP-0006137',
        'profile_action': '',
        'workflow_state': 'Approved',
        'changes_json': '{"hcp":"","is_new_doctor":true,"changes":{}}',
      });
      expect(sub.profileAction, 'New HCP');
      expect(sub.isNewDoctorSubmission, isTrue);
    });

    test('merged New HCP with empty profile_action and empty changes_json recovers via HTML', () {
      final sub = HcpProfileSubmission.fromJson({
        'name': 'HCP-PROF-2026-00103',
        'hcp_name': 'HCP-0006138',
        'profile_action': '',
        'workflow_state': 'Approved',
        'change_summary_html': '<h3>New Doctor Information</h3><br>',
      });
      expect(sub.profileAction, 'New HCP');
      expect(sub.isNewDoctorSubmission, isTrue);
    });

    test('Existing HCP from masterlist returns isNewDoctorSubmission == false', () {
      final sub = HcpProfileSubmission.fromJson({
        'name': 'HCP-PROF-2026-00104',
        'hcp_name': 'HCP-0001001',
        'profile_action': 'Existing HCP',
        'workflow_state': 'Processed',
        'changes_json': '{"hcp":"HCP-0001001","is_new_doctor":false,"changes":{}}',
      });
      expect(sub.profileAction, 'Existing HCP');
      expect(sub.isNewDoctorSubmission, isFalse);
    });
  });

  group('Signature PNG Data URI Rendering', () {
    test('encodes drawn strokes to a valid data:image/png;base64 payload', () async {
      final uri = await renderSignaturePointsToPngDataUri([
        const Offset(20, 40),
        const Offset(120, 90),
        const Offset(280, 50),
        Offset.infinite,
        const Offset(340, 80),
        const Offset(480, 110),
      ]);
      expect(uri.startsWith('data:image/png;base64,'), isTrue);
      final bytes = base64Decode(uri.split(',').last);
      // PNG file signature: 89 50 4E 47 0D 0A 1A 0A
      expect(bytes.length, greaterThan(100));
      expect(bytes.sublist(0, 4), equals([0x89, 0x50, 0x4E, 0x47]));
    });

    test('returns empty string for empty or separator-only points', () async {
      expect(await renderSignaturePointsToPngDataUri([]), '');
      expect(await renderSignaturePointsToPngDataUri([Offset.infinite]), '');
    });

    test('HcpProfileSubmission.toJson preserves case-sensitive PNG signature, photos, JSON, and HTML', () async {
      final uri = await renderSignaturePointsToPngDataUri([
        const Offset(10, 20),
        const Offset(150, 80),
      ]);
      final sub = HcpProfileSubmission(
        hcpName: '',
        firstName: 'Joshua',
        lastName: 'Tan',
        consentSignature: uri,
        consentPhoto: '/files/Consent_Test.jpg',
        changesJson: '{"is_new_doctor":true}',
        changeSummaryHtml: '<h3>New Doctor Information</h3>',
      );
      final json = sub.toJson();
      expect(json['consent_signature'], uri);
      expect(json['consent_signature'].toString().startsWith('data:image/png;base64,'), isTrue);
      final decoded = base64Decode(json['consent_signature'].toString().split(',').last);
      expect(decoded.sublist(0, 4), equals([0x89, 0x50, 0x4E, 0x47]));
      expect(json['consent_photo'], '/files/Consent_Test.jpg');
      expect(json['changes_json'], '{"is_new_doctor":true}');
      expect(json['change_summary_html'], '<h3>New Doctor Information</h3>');
    });
  });

  group('HCP Account Sync Safety (Email & Link ID Preservation)', () {
    test('ApiService.isValidEmailAddress rejects non-email contact type labels', () {
      expect(ApiService.isValidEmailAddress('Email'), isFalse);
      expect(ApiService.isValidEmailAddress('Mobile'), isFalse);
      expect(ApiService.isValidEmailAddress('Phone'), isFalse);
      expect(ApiService.isValidEmailAddress(''), isFalse);
      expect(ApiService.isValidEmailAddress(null), isFalse);
      expect(ApiService.isValidEmailAddress('doctor@hospital.com'), isTrue);
    });

    test('DataSanitizer.sanitizePayload preserves ERPNext Link IDs and program keys', () {
      final sanitized = DataSanitizer.sanitizePayload({
        'hcp_type': 'HCP-TYPE-04',
        'hcp_name': 'HCP-0006136',
        'hcp_workplace': 'INST-00412',
        'workplace': 'INST-00412',
        'institution': 'INST-00412',
        'hcp_specialty': 'SPEC-00008',
        'sub_specialty': 'SUBSPEC-00019',
        'account_or_program': 'COREnergy',
        'profile_action': 'Existing HCP',
        'workflow_state': 'Processed',
        'survey_template': 'SURVEY-CORE-2026',
      });
      expect(sanitized['hcp_type'], 'HCP-TYPE-04');
      expect(sanitized['hcp_name'], 'HCP-0006136');
      expect(sanitized['hcp_workplace'], 'INST-00412');
      expect(sanitized['workplace'], 'INST-00412');
      expect(sanitized['institution'], 'INST-00412');
      expect(sanitized['hcp_specialty'], 'SPEC-00008');
      expect(sanitized['sub_specialty'], 'SUBSPEC-00019');
      expect(sanitized['account_or_program'], 'COREnergy');
      expect(sanitized['profile_action'], 'Existing HCP');
      expect(sanitized['workflow_state'], 'Processed');
      expect(sanitized['survey_template'], 'SURVEY-CORE-2026');
    });
  });

  group('Task T1: MedRep Institution Count & Live Link ID Resolution', () {
    test('mySubmittedInstitutions ignores ownerless baseline institutions and matches real owner', () {
      SharedPreferences.setMockInitialValues({});
      final apiService = ApiService.forTest();
      addTearDown(apiService.dispose);
      apiService.loggedInEmail = 'medrep@pmii-marketing.com';
      apiService.setCachedInstitutionsForTesting([
        Institution(name: 'INST-00001', institutionName: 'Manila Doctors Hospital', workflowState: 'Approved', owner: null),
        Institution(name: 'INST-00002', institutionName: 'Makati Medical Center', workflowState: 'Approved', owner: ''),
        Institution(name: 'INST-00950', institutionName: 'MedRep Clinic', workflowState: 'Pending Approval', owner: 'medrep@pmii-marketing.com'),
      ]);

      final mine = apiService.mySubmittedInstitutions;
      expect(mine.length, 1);
      expect(mine.first.name, 'INST-00950');
    });

    test('LocationResolver maps stale offline INST-00001 to live Staging Institution ID when live list differs', () {
      LocationResolver.clearDynamicInstitutions();
      final liveStagingInsts = [
        Institution(
          name: 'INST-00999',
          institutionName: 'Manila Doctors Hospital',
          cityMunicipality: 'City of Manila',
          provinceName: 'Metro Manila',
          regionName: 'National Capital Region (NCR)',
          workflowState: 'Approved',
        ),
      ];
      expect(LocationResolver.resolveInstitutionId('INST-00001', liveStagingInsts), 'INST-00999');
      final resolved = LocationResolver.resolveCompleteWorkplaceLocation(
        workplaceNameOrId: 'INST-00001',
        institutionName: 'Manila Doctors Hospital',
        institutions: liveStagingInsts,
      );
      expect(resolved.workplaceId, 'INST-00999');
      expect(resolved.workplaceName, 'Manila Doctors Hospital');
    });
  });

  group('Task T2: SFE Dual-Role Admin & Hamburger Menu Branch/Program Selector', () {
    test('SFE user with Admin role keeps BOTH isAdmin and isSfe active; pure Admin keeps isSfe false', () {
      SharedPreferences.setMockInitialValues({});
      final apiService = ApiService.forTest();
      addTearDown(apiService.dispose);

      // Pure IT / System Admin (no SFE role/designation/department/branch)
      apiService.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager', 'Administrator'],
        email: 'it.admin@profinsights.biz',
        designation: 'IT Administrator',
        branch: 'PIMS-ADMIN',
        department: 'Corporate Innovation Group',
      );
      expect(apiService.isAdmin, isTrue);
      expect(apiService.isSfe, isFalse);

      // SFE Specialist who ALSO holds System Manager / Administrator role
      apiService.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager', 'Sales Force Effectiveness'],
        email: 'ammiole@profinsights.biz',
        designation: 'SFE Specialist',
        branch: 'SFE - PIMS',
        department: 'Sales Force Effectiveness',
      );
      expect(apiService.isAdmin, isTrue);
      expect(apiService.isSfe, isTrue);
      expect(apiService.hasSfeRole, isTrue);
      expect(apiService.userDesignationTitle, 'SFE');

      // SFE Manager designation preserves 'SFE Mgr' label
      apiService.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager', 'Sales Force Effectiveness'],
        email: 'sfe.mgr@profinsights.biz',
        designation: 'Sales Force Effectiveness Manager',
        branch: 'SFE - PIMS',
        department: 'Sales Force Effectiveness',
      );
      expect(apiService.isAdmin, isTrue);
      expect(apiService.isSfe, isTrue);
      expect(apiService.userDesignationTitle, 'SFE Mgr');

      // Logout clears dual SFE flag and live institution server flag
      apiService.logout();
      expect(apiService.isSfe, isFalse);
      expect(apiService.hasSfeRole, isFalse);
      expect(apiService.institutionsLoadedFromServer, isFalse);
    });

    testWidgets('AppDrawer shows static assigned branch only (no Program Selector dropdown) for both SFE+Admin and pure Admin', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final apiService = ApiService.forTest();
      addTearDown(apiService.dispose);
      apiService.selectedProgram = 'Abbott Diabetes Care';
      apiService.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager', 'Sales Force Effectiveness'],
        email: 'sfe.admin@profinsights.biz',
        designation: 'SFE Specialist',
        branch: 'SFE - PIMS',
        department: 'Sales Force Effectiveness',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: apiService,
          child: const MaterialApp(
            home: Scaffold(
              body: AppDrawer(currentItem: DrawerItem.dashboard),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('SFE - PIMS'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_drop_down), findsNothing);

      // Now switch to pure non-SFE Admin: shows static branch only, no dropdown
      apiService.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager'],
        email: 'it.only@profinsights.biz',
        designation: 'IT Administrator',
        branch: 'CIG-IT',
        department: 'Corporate Innovation Group',
      );
      await tester.pump();

      expect(find.text('CIG-IT'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_drop_down), findsNothing);
    });
  });

  group('Human-Readable Error Formatter (ApiService.formatUserFriendlyError)', () {
    test('turns raw Frappe 417 LinkValidationError JSON traceback into clean plain-English message with code', () {
      const rawError = 'Exception: Failed to create submission: 417 - '
          '{"exception":"frappe.exceptions.LinkValidationError: Could not find Row #1: Workplace: INST-00001",'
          '"exc_type":"LinkValidationError","exc":"[\\"Traceback (most recent call last):\\n...\\"]"}';
      final msg = ApiService.formatUserFriendlyError(rawError, actionLabel: 'submit doctor profile');
      expect(msg, contains('workplace'));
      expect(msg, contains('(Exception Error: 417)'));
      expect(msg, isNot(contains('Traceback')));
      expect(msg, isNot(contains('LinkValidationError')));
      expect(msg, isNot(contains('{')));
    });

    test('formats 403 permission, 500 server, and offline network errors cleanly', () {
      final err403 = ApiService.formatUserFriendlyError('Exception: HTTP 403 Forbidden - PermissionError');
      expect(err403, contains('(Exception Error: 403)'));
      expect(err403, isNot(contains('Exception: HTTP')));

      final err500 = ApiService.formatUserFriendlyError('Exception: Server returned 500 Internal Server Error');
      expect(err500, contains('(Exception Error: 500)'));

      final errNet = ApiService.formatUserFriendlyError('SocketException: Failed host lookup: staging.pmii-marketing.com');
      expect(errNet.toLowerCase(), contains('internet connection'));
      expect(errNet, isNot(contains('SocketException')));
    });

    test('separates 401 session expiry, 403 permission denial, WorkflowPermissionError, 400 CSRF, 409 mismatch without ambiguous "or" wording', () {
      final err401 = ApiService.formatUserFriendlyError('Exception: HTTP 401 Unauthorized - AuthenticationError');
      expect(err401.toLowerCase(), contains('session has expired'));
      expect(err401.toLowerCase(), isNot(contains(' or ')));
      expect(err401, contains('(Exception Error: 401)'));

      final err403 = ApiService.formatUserFriendlyError(
        'Exception: Failed to create submission: 403 - {"exc_type":"PermissionError","exception":"frappe.exceptions.PermissionError: No permission for HCP Profile Submission"}',
      );
      expect(err403, contains('does not have permission for HCP Profile Submission'));
      expect(err403.toLowerCase(), isNot(contains('session expired')));
      expect(err403.toLowerCase(), isNot(contains(' or ')));
      expect(err403, contains('(Exception Error: 403)'));

      final errWf = ApiService.formatUserFriendlyError(
        'Exception: HTTP 403 - {"exc_type":"WorkflowPermissionError","exception":"frappe.model.workflow.WorkflowPermissionError: Transition not allowed"}',
      );
      expect(errWf.toLowerCase(), contains('workflow transition is not allowed'));
      expect(errWf.toLowerCase(), isNot(contains(' or ')));
      expect(errWf, contains('(Exception Error: 403)'));

      final errCsrf = ApiService.formatUserFriendlyError(
        'Exception: HTTP 400 - {"exc_type":"CSRFTokenError"}',
      );
      expect(errCsrf.toLowerCase(), contains('security token expired'));
      expect(errCsrf, contains('(Exception Error: 400)'));

      final err409 = ApiService.formatUserFriendlyError(
        'Exception: HTTP 409 - {"exc_type":"TimestampMismatchError"}',
      );
      expect(err409.toLowerCase(), contains('updated by another user'));
      expect(err409, contains('(Exception Error: 409)'));
    });

    test('preserves clean domain validation notices without Exception prefix', () {
      final msg = ApiService.formatUserFriendlyError(
        'Exception: Cannot submit doctor profile: Workplace "Test Clinic" was rejected by SFE Specialist.',
      );
      expect(msg, startsWith('Cannot submit doctor profile:'));
      expect(msg, isNot(startsWith('Exception:')));
    });
  });

  group('Owner-Only Institution Rejection Notification Isolation', () {
    test('NotificationService.isInstitutionOwnedByUser matches strictly exact submitter email only', () {
      final instMedRepA = Institution(
        name: 'INST-PROP-101',
        institutionName: 'Clinic Alpha',
        workflowState: 'Rejected',
        owner: 'medrep.a@pmii-marketing.com',
      );
      final instAdmin = Institution(
        name: 'INST-PROP-102',
        institutionName: 'Clinic Admin',
        workflowState: 'Rejected',
        owner: 'Administrator',
      );
      final instBlank = Institution(
        name: 'INST-PROP-103',
        institutionName: 'Clinic Blank',
        workflowState: 'Rejected',
        owner: '',
      );

      expect(NotificationService.isInstitutionOwnedByUser(instMedRepA, 'MEDREP.A@pmii-marketing.com'), isTrue);
      expect(NotificationService.isInstitutionOwnedByUser(instMedRepA, 'medrep.b@pmii-marketing.com'), isFalse);
      expect(NotificationService.isInstitutionOwnedByUser(instAdmin, 'medrep.a@pmii-marketing.com'), isFalse);
      expect(NotificationService.isInstitutionOwnedByUser(instBlank, 'medrep.a@pmii-marketing.com'), isFalse);
      expect(NotificationService.isInstitutionOwnedByUser(instMedRepA, ''), isFalse);
      expect(NotificationService.isInstitutionOwnedByUser(instMedRepA, null), isFalse);
    });

    test('myRejectedInstitutionCount isolates rejections strictly to the responsible account', () {
      SharedPreferences.setMockInitialValues({});
      final apiService = ApiService.forTest();
      addTearDown(apiService.dispose);
      apiService.loggedInEmail = 'medrep.a@pmii-marketing.com';
      apiService.setCachedInstitutionsForTesting([
        Institution(name: 'INST-1', institutionName: 'My Rejected Clinic', workflowState: 'Rejected', owner: 'medrep.a@pmii-marketing.com'),
        Institution(name: 'INST-2', institutionName: 'Other Rep Rejected Clinic', workflowState: 'Rejected', owner: 'medrep.b@pmii-marketing.com'),
        Institution(name: 'INST-3', institutionName: 'Admin Rejected Clinic', workflowState: 'Rejected', owner: 'Administrator'),
        Institution(name: 'INST-4', institutionName: 'Ownerless Rejected Clinic', workflowState: 'Rejected', owner: ''),
      ]);

      expect(apiService.myRejectedInstitutionCount, 1);
      expect(apiService.mySubmittedInstitutions.map((e) => e.name).toList(), ['INST-1']);
    });

    test('Institution.fromJson resolves submitted_by when ERPNext owner is Administrator', () {
      final inst = Institution.fromJson({
        'name': 'INST-PROP-200',
        'institution_name': 'MedRep Proposed Hospital',
        'owner': 'Administrator',
        'submitted_by': 'medrep.c@pmii-marketing.com',
        'workflow_state': 'Rejected',
      });
      expect(inst.owner, 'medrep.c@pmii-marketing.com');
      expect(NotificationService.isInstitutionOwnedByUser(inst, 'medrep.c@pmii-marketing.com'), isTrue);
      expect(NotificationService.isInstitutionOwnedByUser(inst, 'medrep.a@pmii-marketing.com'), isFalse);
    });
  });

  group('Task T3: Live Institution Approval Status Sync in Doctor Detail', () {
    test('resolveInstitutionApprovalDisplay maps Approved -> green text, Pending/Draft -> red unapproved text, Rejected -> red rejected tag', () {
      final approvedInst = Institution(
        name: 'INST-08100',
        institutionName: 'St. Luke Medical Center BGC',
        workflowState: 'Approved',
        docstatus: 1,
      );
      final pendingInst = Institution(
        name: 'INST-08101',
        institutionName: 'New Community Clinic',
        workflowState: 'Pending Approval',
        docstatus: 0,
      );
      final rejectedInst = Institution(
        name: 'INST-08102',
        institutionName: 'Duplicate Test Clinic',
        workflowState: 'Rejected',
        rejectionReason: 'Duplicate facility',
        docstatus: 0,
      );
      final liveList = [approvedInst, pendingInst, rejectedInst];

      final approvedDisplay = LocationResolver.resolveInstitutionApprovalDisplay(
        'INST-08100',
        liveList,
        fallbackNote: 'this institution is not yet approved',
      );
      expect(approvedDisplay.isApproved, isTrue);
      expect(approvedDisplay.isUnapproved, isFalse);
      expect(approvedDisplay.isRejected, isFalse);
      expect(approvedDisplay.message, isEmpty);

      final pendingDisplay = LocationResolver.resolveInstitutionApprovalDisplay(
        'INST-08101',
        liveList,
      );
      expect(pendingDisplay.isUnapproved, isTrue);
      expect(pendingDisplay.isApproved, isFalse);
      expect(pendingDisplay.message, 'this institution is not yet approved');

      final rejectedDisplay = LocationResolver.resolveInstitutionApprovalDisplay(
        'INST-08102',
        liveList,
      );
      expect(rejectedDisplay.isRejected, isTrue);
      expect(rejectedDisplay.isApproved, isFalse);
      expect(rejectedDisplay.message, '[REJECTED INSTITUTION: Duplicate facility]');
    });

    test('HcpAccount.getEffectiveWorkplaceApprovalNote prioritizes live Institution over stale workplaceApprovalNote', () {
      final staleAccount = HcpAccount(
        name: 'ACC-0001',
        hcp: 'HCP-0001',
        accountName: 'BCH',
        workplaceId: 'INST-08100',
        workplaceApprovalNote: 'this institution is not yet approved',
      );
      final liveApproved = Institution(
        name: 'INST-08100',
        institutionName: 'Approved Hospital',
        workflowState: 'Approved',
        docstatus: 1,
      );

      expect(
        staleAccount.getEffectiveWorkplaceApprovalNote([liveApproved]),
        isEmpty,
      );
      expect(staleAccount.isWorkplaceRejected([liveApproved]), isFalse);
    });

    test('status-less fallback Institution rows do not falsely mark baseline institutions unapproved', () {
      final statuslessRow = Institution(
        name: 'INST-00015',
        institutionName: 'Manila Doctors Hospital',
      );
      final display = LocationResolver.resolveInstitutionApprovalDisplay(
        'INST-00015',
        [statuslessRow],
      );
      expect(display.isApproved, isTrue);
      expect(display.message, isEmpty);
    });
  });

  group('MedRep & DSM Territory / District Isolation', () {
    List<TerritoryInfo> buildStagingTree() => [
          // Bayer tree (GM -> DSM -> MedRep)
          TerritoryInfo(name: 'Bayer', territoryName: 'Bayer', territoryManager: 'Laiza Villarosa', parentTerritory: 'All Territories', isGroup: true, customUserId: 'lvillarosa@profinsights.biz'),
          TerritoryInfo(name: 'BA1', territoryName: 'BA1', territoryManager: 'Raymond Viray', parentTerritory: 'Bayer', isGroup: true, customUserId: 'rbviray@profinsights.biz'),
          TerritoryInfo(name: 'BA1-01', territoryName: 'Makati', territoryManager: 'KC Casandra Enriquez (BA1-01)', parentTerritory: 'BA1', isGroup: false, customUserId: 'cdci.kccassandraenriquez@gmail.com'),
          TerritoryInfo(name: 'BA1-02', territoryName: 'Makati / Taguig', territoryManager: 'Dimple Mozo (BA1-02)', parentTerritory: 'BA1', isGroup: false, customUserId: 'dmozo.pmii@gmail.com'),
          TerritoryInfo(name: 'BA1-03', territoryName: 'Paranaque', territoryManager: 'Arlane Ferraren (BA1-03)', parentTerritory: 'BA1', isGroup: false, customUserId: 'arlaneferraren8@gmail.com'),
          TerritoryInfo(name: 'BA2', territoryName: 'North East GMA', territoryManager: 'Mark Kevin Carisma', parentTerritory: 'Bayer', isGroup: true, customUserId: 'mscarisma@profinsights.biz'),
          TerritoryInfo(name: 'BA2-01', territoryName: 'Quezon City 1', territoryManager: 'Rhoda Gem Franco (BA2-01)', parentTerritory: 'BA2', isGroup: false, customUserId: 'rvfranco@profinsights.biz'),
          TerritoryInfo(name: 'BA2-02', territoryName: 'Quezon City 2', territoryManager: 'Carlo Pascual (BA2-02)', parentTerritory: 'BA2', isGroup: false, customUserId: 'carlopascual181995@gmail.com'),
          TerritoryInfo(name: 'BA2-03', territoryName: 'Quezon City 3', territoryManager: 'Roberto Resoreccion (BA2-03)', parentTerritory: 'BA2', isGroup: false, customUserId: 'rresoreccion@profinsights.biz'),
          TerritoryInfo(name: 'BA3', territoryName: 'South Luzon | CDO', territoryManager: 'Christopher Rinon', parentTerritory: 'Bayer', isGroup: true, customUserId: 'cmrinon@profinsights.biz'),
          TerritoryInfo(name: 'BA3-01', territoryName: 'Upper Cavite', territoryManager: 'Arrianne Garcia (BA3-01)', parentTerritory: 'BA3', isGroup: false, customUserId: 'agarcia@profinsights.biz'),
          TerritoryInfo(name: 'BA3-02', territoryName: 'Lower Cavite', territoryManager: 'Richellyn Dimaunahan (BA3-02)', parentTerritory: 'BA3', isGroup: false, customUserId: 'rdimaunahan@profinsights.biz'),
          TerritoryInfo(name: 'BA3-03', territoryName: 'Upper Laguna', territoryManager: 'Nelson Rivera (BA3-03)', parentTerritory: 'BA3', isGroup: false, customUserId: 'nrivera@profinsights.biz'),
          // ADC tree (NSM -> DSM -> Coordinator -> MedRep)
          TerritoryInfo(name: 'ADC-NSM', territoryName: 'ADC-NSM', territoryManager: 'Jennifer Luna', parentTerritory: 'All Territories', isGroup: true, customUserId: 'jluna@profinsights.biz'),
          TerritoryInfo(name: 'AD2', territoryName: 'AD2', territoryManager: 'Adrian Mendoza', parentTerritory: 'ADC-NSM', isGroup: true, customUserId: 'admendoza@profinsights.biz'),
          TerritoryInfo(name: 'AD0104', territoryName: 'AD0104', territoryManager: 'Vina Tamayo (AD0104)', parentTerritory: 'AD2', isGroup: false, customUserId: 'vtamayo@profinsights.biz'),
          TerritoryInfo(name: 'AD0111', territoryName: 'AD0111', territoryManager: 'RECELYN NAZARENO (AD0111)', parentTerritory: 'AD2', isGroup: false, customUserId: 'rnazareno@profinsights.biz'),
          TerritoryInfo(name: 'AD0112', territoryName: 'AD0112', territoryManager: 'ANGEL DOCTOR (AD0112)', parentTerritory: 'AD2', isGroup: false, customUserId: 'adoctor@profinsights.biz'),
          TerritoryInfo(name: 'AD0105', territoryName: 'AD0105', territoryManager: 'Sarah Yucaran (AD0105)', parentTerritory: 'AD2', isGroup: true, customUserId: 'syucaran@profinsights.biz'),
          TerritoryInfo(name: 'AD0118', territoryName: 'AD0118', territoryManager: 'Angel Nasis (AD0118)', parentTerritory: 'AD0105', isGroup: false, customUserId: 'anasis@profinsights.biz'),
          TerritoryInfo(name: 'AD0117', territoryName: 'AD0117', territoryManager: 'Richelle Berimoy (AD0117)', parentTerritory: 'AD0105', isGroup: false, customUserId: 'rberimoy@profinsights.biz'),
          TerritoryInfo(name: 'AD0106', territoryName: 'AD0106', territoryManager: 'Jonel Apsay (AD0106)', parentTerritory: 'AD0105', isGroup: false, customUserId: 'japsay@profinsights.biz'),
          TerritoryInfo(name: 'AD1', territoryName: 'AD1', territoryManager: 'Regalado Banasihan', parentTerritory: 'ADC-NSM', isGroup: true, customUserId: 'rlbanasihan@profinsights.biz'),
          TerritoryInfo(name: 'AD0101', territoryName: 'AD0101', territoryManager: 'Graziel Rivo (AD0101)', parentTerritory: 'AD1', isGroup: false, customUserId: 'grivo@profinsights.biz'),
          TerritoryInfo(name: 'AD0113', territoryName: 'AD0113', territoryManager: 'JP Gonzales (AD0113)', parentTerritory: 'AD1', isGroup: false, customUserId: 'jgonzales@profinsights.biz'),
          TerritoryInfo(name: 'AD0102', territoryName: 'AD0102', territoryManager: 'Liza Roxas (AD0102)', parentTerritory: 'AD1', isGroup: false, customUserId: 'lroxas@profinsights.biz'),
        ];

    HcpAccount mkAccount(String id, String territory, {String program = 'Bayer', String? userId, String? salesPerson}) {
      return HcpAccount.fromJson({
        'name': id,
        'account_or_program': program,
        'territory': territory,
        'user_id': userId,
        'sales_person': salesPerson,
        'hcp': 'HCP-$id',
        'hcp_name': 'Dr. $id',
      });
    }

    test('MedRep BA1-01 sees ONLY BA1-01 accounts (excludes siblings BA1-02 and other districts)', () {
      final api = ApiService();
      api.setTerritoryInfosForTesting(buildStagingTree());
      api.applyPositionForTesting(
        roleProfile: 'Sales User',
        roleNames: const ['Sales User'],
        email: 'cdci.kccassandraenriquez@gmail.com',
        designation: 'Medical Representative',
      );
      api.setEmployeeContextForTesting(fullName: 'KC Casandra Enriquez');

      expect(api.isMedRep, isTrue);
      expect(api.getAssignedTerritoryCodesForCurrentUser(), equals({'BA1-01'}));

      // Own territory (even if user_id belonged to previous rep before SFE reconfig)
      expect(api.canCurrentUserAccessAccount(mkAccount('1', 'ba1-01', userId: 'old.rep@gmail.com')), isTrue);
      // Reassigned away to BA1-02 (even if stale user_id still has her email) -> MUST be blocked
      expect(api.canCurrentUserAccessAccount(mkAccount('2', 'BA1-02', userId: 'cdci.kccassandraenriquez@gmail.com')), isFalse);
      // Sibling territory in same district -> blocked
      expect(api.canCurrentUserAccessAccount(mkAccount('3', 'BA1-03')), isFalse);
      // Other districts -> blocked
      expect(api.canCurrentUserAccessAccount(mkAccount('4', 'BA2-01')), isFalse);
      expect(api.canCurrentUserAccessAccount(mkAccount('5', 'BA3-01')), isFalse);
      expect(api.canCurrentUserAccessAccount(mkAccount('6', 'AD0101', program: 'Abbott Diabetes Care')), isFalse);
      // Empty territory: fail-closed unless owned by her (testing uppercase HcpAccount.userId!)
      expect(api.canCurrentUserAccessAccount(mkAccount('7', '', userId: 'cdci.kccassandraenriquez@gmail.com')), isTrue);
      expect(api.canCurrentUserAccessAccount(mkAccount('8', '', userId: 'dmozo.pmii@gmail.com')), isFalse);
    });

    test('MedRep name matcher prevents first-name collision between Angel Doctor (AD0112) and Angel Nasis (AD0118)', () {
      final api = ApiService();
      api.setTerritoryInfosForTesting(buildStagingTree());
      api.applyPositionForTesting(
        roleProfile: 'Sales User',
        roleNames: const ['Sales User'],
        email: 'adoctor@profinsights.biz',
        designation: 'Medical Representative',
      );
      api.setEmployeeContextForTesting(fullName: 'Angel Doctor');

      expect(api.getAssignedTerritoryCodesForCurrentUser(), equals({'AD0112'}));
      expect(api.canCurrentUserAccessAccount(mkAccount('10', 'AD0112', program: 'Abbott Diabetes Care')), isTrue);
      expect(api.canCurrentUserAccessAccount(mkAccount('11', 'AD0118', program: 'Abbott Diabetes Care')), isFalse);
      expect(api.canCurrentUserAccessAccount(mkAccount('12', '', program: 'Abbott Diabetes Care', salesPerson: 'Angel Nasis (AD0118)')), isFalse);
    });

    test('DSM BA1, BA2, and BA3 (live Staging cmrinon -> BA3) are strictly isolated per district', () {
      final tree = buildStagingTree();

      // BA1 DSM - Raymond Viray
      final ba1Dsm = ApiService();
      ba1Dsm.setTerritoryInfosForTesting(tree);
      ba1Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'rbviray@profinsights.biz', designation: 'District Sales Manager');
      ba1Dsm.setEmployeeContextForTesting(fullName: 'Raymond Viray');
      expect(ba1Dsm.canCurrentUserAccessAccount(mkAccount('1', 'BA1-01')), isTrue);
      expect(ba1Dsm.canCurrentUserAccessAccount(mkAccount('2', 'BA1-02')), isTrue);
      expect(ba1Dsm.canCurrentUserAccessAccount(mkAccount('3', 'BA1-03')), isTrue);
      expect(ba1Dsm.canCurrentUserAccessAccount(mkAccount('4', 'BA2-01')), isFalse);
      expect(ba1Dsm.canCurrentUserAccessAccount(mkAccount('5', 'BA3-01')), isFalse);

      // BA2 DSM - Mark Kevin Carisma
      final ba2Dsm = ApiService();
      ba2Dsm.setTerritoryInfosForTesting(tree);
      ba2Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'mscarisma@profinsights.biz', designation: 'District Sales Manager');
      ba2Dsm.setEmployeeContextForTesting(fullName: 'Mark Kevin Carisma');
      expect(ba2Dsm.canCurrentUserAccessAccount(mkAccount('1', 'BA2-01')), isTrue);
      expect(ba2Dsm.canCurrentUserAccessAccount(mkAccount('2', 'BA2-02')), isTrue);
      expect(ba2Dsm.canCurrentUserAccessAccount(mkAccount('3', 'BA2-03')), isTrue);
      expect(ba2Dsm.canCurrentUserAccessAccount(mkAccount('4', 'BA1-01')), isFalse);
      expect(ba2Dsm.canCurrentUserAccessAccount(mkAccount('5', 'BA3-01')), isFalse);

      // BA3 DSM - Christopher Rinon (live Staging BA3, NOT legacy 2025 BA4)
      final ba3Dsm = ApiService();
      ba3Dsm.setTerritoryInfosForTesting(tree);
      ba3Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'cmrinon@profinsights.biz', designation: 'District Sales Manager');
      ba3Dsm.setEmployeeContextForTesting(fullName: 'Christopher Rinon');
      expect(ba3Dsm.canCurrentUserAccessAccount(mkAccount('1', 'BA3-01')), isTrue);
      expect(ba3Dsm.canCurrentUserAccessAccount(mkAccount('2', 'BA3-02')), isTrue);
      expect(ba3Dsm.canCurrentUserAccessAccount(mkAccount('3', 'BA3-03')), isTrue);
      expect(ba3Dsm.canCurrentUserAccessAccount(mkAccount('4', 'BA4-01')), isFalse);
      expect(ba3Dsm.canCurrentUserAccessAccount(mkAccount('5', 'BA1-01')), isFalse);
    });

    test('Multi-hop recursive tree traversal works for GM (Bayer) and DSM -> Coordinator -> MedRep (ADC AD2 vs AD1)', () {
      final tree = buildStagingTree();

      // Bayer GM (Laiza Villarosa): Bayer -> BA1..BA3 -> BA1-01..BA3-03 (2+ hops)
      final bayerGm = ApiService();
      bayerGm.setTerritoryInfosForTesting(tree);
      bayerGm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'lvillarosa@profinsights.biz', designation: 'General Manager');
      bayerGm.setEmployeeContextForTesting(fullName: 'Laiza Villarosa');
      expect(bayerGm.canCurrentUserAccessAccount(mkAccount('1', 'BA1-01')), isTrue);
      expect(bayerGm.canCurrentUserAccessAccount(mkAccount('2', 'BA2-02')), isTrue);
      expect(bayerGm.canCurrentUserAccessAccount(mkAccount('3', 'BA3-03')), isTrue);
      expect(bayerGm.canCurrentUserAccessAccount(mkAccount('4', 'AD0101', program: 'Abbott Diabetes Care')), isFalse);

      // ADC AD2 DSM (Adrian Mendoza): AD2 -> direct leaves + Coordinator AD0105 -> AD0118/AD0117/AD0106
      final ad2Dsm = ApiService();
      ad2Dsm.setTerritoryInfosForTesting(tree);
      ad2Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'admendoza@profinsights.biz', designation: 'District Sales Manager');
      ad2Dsm.setEmployeeContextForTesting(fullName: 'Adrian Mendoza');
      expect(ad2Dsm.canCurrentUserAccessAccount(mkAccount('1', 'AD0104', program: 'Abbott Diabetes Care')), isTrue);
      expect(ad2Dsm.canCurrentUserAccessAccount(mkAccount('2', 'AD0112', program: 'Abbott Diabetes Care')), isTrue);
      expect(ad2Dsm.canCurrentUserAccessAccount(mkAccount('3', 'AD0118', program: 'Abbott Diabetes Care')), isTrue);
      expect(ad2Dsm.canCurrentUserAccessAccount(mkAccount('4', 'AD0106', program: 'Abbott Diabetes Care')), isTrue);
      // Strictly excludes AD1
      expect(ad2Dsm.canCurrentUserAccessAccount(mkAccount('5', 'AD0101', program: 'Abbott Diabetes Care')), isFalse);
      expect(ad2Dsm.canCurrentUserAccessAccount(mkAccount('6', 'AD0113', program: 'Abbott Diabetes Care')), isFalse);

      // ADC AD1 DSM (Regalado Banasihan): strictly AD1 leaves only
      final ad1Dsm = ApiService();
      ad1Dsm.setTerritoryInfosForTesting(tree);
      ad1Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'rlbanasihan@profinsights.biz', designation: 'District Sales Manager');
      ad1Dsm.setEmployeeContextForTesting(fullName: 'Regalado Banasihan');
      expect(ad1Dsm.canCurrentUserAccessAccount(mkAccount('1', 'AD0101', program: 'Abbott Diabetes Care')), isTrue);
      expect(ad1Dsm.canCurrentUserAccessAccount(mkAccount('2', 'AD0113', program: 'Abbott Diabetes Care')), isTrue);
      expect(ad1Dsm.canCurrentUserAccessAccount(mkAccount('3', 'AD0102', program: 'Abbott Diabetes Care')), isTrue);
      expect(ad1Dsm.canCurrentUserAccessAccount(mkAccount('4', 'AD0104', program: 'Abbott Diabetes Care')), isFalse);
      expect(ad1Dsm.canCurrentUserAccessAccount(mkAccount('5', 'AD0118', program: 'Abbott Diabetes Care')), isFalse);
    });

    test('Sales Person hierarchy resolves MedRep and DSM territories when Territory lacks custom_user_id', () {
      final api = ApiService();
      api.setTerritoryInfosForTesting([
        TerritoryInfo(name: 'BA2-01', territoryName: 'BA2-01', territoryManager: '', parentTerritory: 'All Territories'),
        TerritoryInfo(name: 'BA2-02', territoryName: 'BA2-02', territoryManager: '', parentTerritory: 'All Territories'),
        TerritoryInfo(name: 'BA1-01', territoryName: 'BA1-01', territoryManager: '', parentTerritory: 'All Territories'),
      ]);
      api.setSalesPersonsForTesting([
        {'name': 'Mark Kevin Carisma (BA2)', 'sales_person_name': 'Mark Kevin Carisma (BA2)', 'parent_sales_person': 'Sales Team', 'employee': 'HR-EMP-0010', 'is_group': 1},
        {'name': 'Rhoda Gem Franco (BA2-01)', 'sales_person_name': 'Rhoda Gem Franco (BA2-01)', 'parent_sales_person': 'Mark Kevin Carisma (BA2)', 'employee': 'HR-EMP-0011', 'is_group': 0},
        {'name': 'Carlo Pascual (BA2-02)', 'sales_person_name': 'Carlo Pascual (BA2-02)', 'parent_sales_person': 'Mark Kevin Carisma (BA2)', 'employee': 'HR-EMP-0012', 'is_group': 0},
      ]);

      // MedRep via employeeId -> only BA2-01
      api.applyPositionForTesting(roleProfile: 'Sales User', roleNames: const ['Sales User'], email: 'rvfranco@profinsights.biz', designation: 'Medical Representative');
      api.setEmployeeContextForTesting(fullName: 'Rhoda Gem Franco', empId: 'HR-EMP-0011');
      expect(api.getAssignedTerritoryCodesForCurrentUser(), equals({'BA2-01'}));
      expect(api.canCurrentUserAccessAccount(mkAccount('1', 'BA2-01')), isTrue);
      expect(api.canCurrentUserAccessAccount(mkAccount('2', 'BA2-02')), isFalse);

      // DSM via employeeId -> BA2 + BA2-01 + BA2-02 (excludes BA1-01)
      api.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'mscarisma@profinsights.biz', designation: 'District Sales Manager');
      api.setEmployeeContextForTesting(fullName: 'Mark Kevin Carisma', empId: 'HR-EMP-0010');
      expect(api.canCurrentUserAccessAccount(mkAccount('1', 'BA2-01')), isTrue);
      expect(api.canCurrentUserAccessAccount(mkAccount('2', 'BA2-02')), isTrue);
      expect(api.canCurrentUserAccessAccount(mkAccount('3', 'BA1-01')), isFalse);
    });

    test('Admin and SFE retain unrestricted visibility across all programs and districts', () {
      final tree = buildStagingTree();

      final admin = ApiService();
      admin.setTerritoryInfosForTesting(tree);
      admin.applyPositionForTesting(roleProfile: 'System Manager', roleNames: const ['System Manager'], email: 'jptan@profinsights.biz', designation: 'System Manager');
      expect(admin.canCurrentUserAccessAccount(mkAccount('1', 'BA1-01')), isTrue);
      expect(admin.canCurrentUserAccessAccount(mkAccount('2', 'BA3-03')), isTrue);
      expect(admin.canCurrentUserAccessAccount(mkAccount('3', 'AD0118', program: 'Abbott Diabetes Care')), isTrue);

      final sfe = ApiService();
      sfe.setTerritoryInfosForTesting(tree);
      sfe.applyPositionForTesting(roleProfile: 'SFE', roleNames: const ['SFE', 'Sales User'], email: 'sfe.lead@profinsights.biz', designation: 'SFE Lead');
      expect(sfe.isSfe, isTrue);
      expect(sfe.canCurrentUserAccessAccount(mkAccount('1', 'BA1-01')), isTrue);
      expect(sfe.canCurrentUserAccessAccount(mkAccount('2', 'AD0118', program: 'Abbott Diabetes Care')), isTrue);
    });
  });

  group('Pre-Production UAT Fixes (T1, T2, T3, T5, T6)', () {
    test('T1: Main Specialty excludes sub-specialties, Midwifery never duplicates, and empty sub-specialties never leak other specialties', () {
      final rawSpecs = [
        Specialization.fromJson({'name': 'All Specializations', 'specialty': 'All Specializations', 'specialty_group': '', 'parent_specialization': '', 'is_group': 1}),
        Specialization.fromJson({'name': 'SPEC-00004', 'specialty': 'Internal Medicine', 'specialty_group': 'Medicine', 'parent_specialization': null, 'is_group': 1}),
        Specialization.fromJson({'name': 'SPEC-00013', 'specialty': 'Pediatrics', 'specialty_group': 'Medicine', 'parent_specialization': '', 'is_group': 1}),
        Specialization.fromJson({'name': 'SPEC-00102', 'specialty': 'Midwifery', 'specialty_group': 'Midwifery', 'parent_specialization': '', 'is_group': 1}),
        // Child sub-specialties beyond Midwifery
        Specialization.fromJson({'name': 'SPEC-00022', 'specialty': 'Cardiology', 'specialty_group': 'Medicine', 'parent_specialization': 'SPEC-00004', 'is_group': 0}),
        Specialization.fromJson({'name': 'SPEC-00024', 'specialty': 'Endocrinology', 'specialty_group': 'Medicine', 'parent_specialization': 'SPEC-00004', 'is_group': 0}),
        Specialization.fromJson({'name': 'SPEC-00035', 'specialty': 'Pediatric Cardiology', 'specialty_group': 'Medicine', 'parent_specialization': 'SPEC-00013', 'is_group': 0}),
        // Duplicate child rows for Midwifery
        Specialization.fromJson({'name': 'SPEC-00103', 'specialty': 'Midwifery', 'specialty_group': 'Midwifery', 'parent_specialization': 'SPEC-00102', 'is_group': 0}),
        Specialization.fromJson({'name': 'SPEC-00104', 'specialty': 'Midwifery', 'specialty_group': 'Midwifery', 'parent_specialization': 'SPEC-00102', 'is_group': 0}),
        // Standalone main specialty with no sub-specialties
        Specialization.fromJson({'name': 'SPEC-00105', 'specialty': 'Dentistry', 'specialty_group': 'Dental', 'parent_specialization': '', 'is_group': 0}),
      ];

      final mains = LocationResolver.filterMainSpecialties(rawSpecs);
      final mainNames = mains.map((s) => s.specialty).toList();
      expect(mainNames, equals(['Internal Medicine', 'Pediatrics', 'Midwifery', 'Dentistry']));
      expect(mainNames.contains('Cardiology'), isFalse);
      expect(mainNames.contains('Pediatric Cardiology'), isFalse);
      expect(mainNames.contains('All Specializations'), isFalse);

      // Internal Medicine gets strictly Cardiology & Endocrinology (never Pediatric Cardiology)
      final imSpec = LocationResolver.findSpecializationByIdOrTitle(mains, 'Internal Medicine');
      final imSubs = LocationResolver.filterSubSpecialties(rawSpecs, imSpec);
      expect(imSubs.map((s) => s.specialty).toList(), equals(['Cardiology', 'Endocrinology']));

      // Midwifery NEVER shows 2 instances of Midwifery
      final midSpec = LocationResolver.findSpecializationByIdOrTitle(mains, 'Midwifery');
      final midSubs = LocationResolver.filterSubSpecialties(rawSpecs, midSpec);
      expect(midSubs.length, 1);
      expect(midSubs.first.specialty, 'Midwifery');

      // Dentistry (no child sub-specialties) returns empty — NEVER dumps Cardiology/Endocrinology
      final dentSpec = LocationResolver.findSpecializationByIdOrTitle(mains, 'Dentistry');
      final dentSubs = LocationResolver.filterSubSpecialties(rawSpecs, dentSpec);
      expect(dentSubs, isEmpty);
    });

    test('T2: SubmissionContact.fromJson ignores legacy contact_type Mobile/Phone and preserves doctor email', () {
      final phoneOnly = SubmissionContact.fromJson({
        'contact_number': '09171234567',
        'contact_type': 'Mobile',
        'preferred': 1,
      });
      expect(phoneOnly.contactNumber, '09171234567');
      expect(phoneOnly.emailAddress, isNull);

      final withEmail = SubmissionContact.fromJson({
        'contact_number': '09171234567',
        'email_address': 'dr.santos@hospital.ph',
        'preferred': 1,
      });
      expect(withEmail.contactNumber, '09171234567');
      expect(withEmail.emailAddress, 'dr.santos@hospital.ph');
    });

    test('T3: Approved Institution has empty approvalStatusNote while Draft/Pending shows not yet approved', () {
      final approved = Institution(name: 'INST-0001', institutionName: 'Makati Med', workflowState: 'Approved', docstatus: 1);
      final draft = Institution(name: 'INST-9999', institutionName: 'New Clinic', workflowState: 'Draft', docstatus: 0);
      final rejected = Institution(name: 'INST-9998', institutionName: 'Bad Clinic', workflowState: 'Rejected', rejectionReason: 'Duplicate');

      expect(approved.approvalStatusNote, isEmpty);
      expect(draft.approvalStatusNote, 'this institution is not yet approved');
      expect(rejected.approvalStatusNote, '[REJECTED INSTITUTION: Duplicate]');
    });

    test('T5: Institution Submission Approved card excludes baseline 1,328 masterlist and scopes strictly to user/account/program submissions', () {
      final baselineApproved = Institution.fromJson({
        'name': 'INST-00001',
        'institution_name': 'Philippine General Hospital',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'owner': 'Administrator',
      });
      final ba1RepApproved = Institution.fromJson({
        'name': 'INST-08501',
        'institution_name': 'Makati Heart Clinic',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'is_proposal': 0,
        'was_user_submitted': 1,
        'owner': 'cdci.kccassandraenriquez@gmail.com',
        'submitted_by': 'KC Casandra Enriquez',
        'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
        'program': 'Bayer',
        'territory': 'BA1-01',
      });
      final ba2RepApproved = Institution.fromJson({
        'name': 'INST-08502',
        'institution_name': 'QC Wellness Clinic',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'is_proposal': 0,
        'was_user_submitted': 1,
        'owner': 'rvfranco@profinsights.biz',
        'submitted_by': 'Rhoda Gem Franco',
        'submitted_by_email': 'rvfranco@profinsights.biz',
        'program': 'Bayer',
        'territory': 'BA2-01',
      });

      final allInsts = [baselineApproved, ba1RepApproved, ba2RepApproved];
      expect(baselineApproved.isUserSubmittedProposal, isFalse);
      expect(ba1RepApproved.isUserSubmittedProposal, isTrue);

      final tree = [
        TerritoryInfo(name: 'BA1', territoryName: 'BA1', territoryManager: 'Raymond Viray', parentTerritory: 'Bayer', isGroup: true, customUserId: 'rbviray@profinsights.biz'),
        TerritoryInfo(name: 'BA1-01', territoryName: 'Makati', territoryManager: 'KC Casandra Enriquez (BA1-01)', parentTerritory: 'BA1', isGroup: false, customUserId: 'cdci.kccassandraenriquez@gmail.com'),
        TerritoryInfo(name: 'BA2', territoryName: 'BA2', territoryManager: 'Mark Kevin Carisma', parentTerritory: 'Bayer', isGroup: true, customUserId: 'mscarisma@profinsights.biz'),
        TerritoryInfo(name: 'BA2-01', territoryName: 'Quezon City 1', territoryManager: 'Rhoda Gem Franco (BA2-01)', parentTerritory: 'BA2', isGroup: false, customUserId: 'rvfranco@profinsights.biz'),
      ];

      // MedRep BA1-01 sees ONLY her own approved submission (0 baseline, 0 from BA2-01)
      final repApi = ApiService();
      repApi.setTerritoryInfosForTesting(tree);
      repApi.applyPositionForTesting(roleProfile: 'Sales User', roleNames: const ['Sales User'], email: 'cdci.kccassandraenriquez@gmail.com', designation: 'Medical Representative', branch: 'Bayer');
      repApi.setEmployeeContextForTesting(fullName: 'KC Casandra Enriquez');
      repApi.setProgram('Bayer');
      final repApproved = repApi.getApprovedSubmittedInstitutionsForCurrentUser(allInsts);
      expect(repApproved.map((i) => i.name).toList(), equals(['INST-08501']));

      // DSM BA1 sees ONLY BA1 district approved submissions (0 baseline, 0 from BA2)
      final dsmApi = ApiService();
      dsmApi.setTerritoryInfosForTesting(tree);
      dsmApi.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'rbviray@profinsights.biz', designation: 'District Sales Manager', branch: 'Bayer');
      dsmApi.setEmployeeContextForTesting(fullName: 'Raymond Viray');
      dsmApi.setProgram('Bayer');
      final dsmApproved = dsmApi.getApprovedSubmittedInstitutionsForCurrentUser(allInsts);
      expect(dsmApproved.map((i) => i.name).toList(), equals(['INST-08501']));

      // Global Admin/SFE sees all user-submitted approved institutions, NEVER the 1,328 baseline imports
      final adminApi = ApiService();
      adminApi.setTerritoryInfosForTesting(tree);
      adminApi.applyPositionForTesting(roleProfile: 'System Manager', roleNames: const ['System Manager'], email: 'jptan@profinsights.biz', designation: 'System Manager', branch: 'Head Office');
      final adminApproved = adminApi.getApprovedSubmittedInstitutionsForCurrentUser(allInsts);
      expect(adminApproved.map((i) => i.name).toList(), equals(['INST-08501', 'INST-08502']));
    });

    test('T6: DSM BA1 (rbviray) resolves strictly to BA1 (never BA2) even without custom_user_id and stays isolated from BA2', () async {
      // Simulate worst-case order where BA2-05 is listed FIRST and custom_user_id is omitted (fieldTiers[1] fallback!)
      final treeWithoutCustomUid = [
        TerritoryInfo(name: 'BA2-05', territoryName: 'BA2-05', territoryManager: 'Ivy Marie Mateo (BA2-05)', parentTerritory: 'BA2', isGroup: false),
        TerritoryInfo(name: 'BA2', territoryName: 'North East GMA', territoryManager: 'Mark Kevin Carisma', parentTerritory: 'Bayer', isGroup: true),
        TerritoryInfo(name: 'BA2-01', territoryName: 'Quezon City 1', territoryManager: 'Rhoda Gem Franco (BA2-01)', parentTerritory: 'BA2', isGroup: false),
        TerritoryInfo(name: 'BA1', territoryName: 'BA1', territoryManager: 'Raymond Viray', parentTerritory: 'Bayer', isGroup: true),
        TerritoryInfo(name: 'BA1-01', territoryName: 'Makati', territoryManager: 'KC Casandra Enriquez (BA1-01)', parentTerritory: 'BA1', isGroup: false),
        TerritoryInfo(name: 'BA1-02', territoryName: 'Makati / Taguig', territoryManager: 'Dimple Mozo (BA1-02)', parentTerritory: 'BA1', isGroup: false),
      ];

      final ba1Dsm = ApiService();
      ba1Dsm.setTerritoryInfosForTesting(treeWithoutCustomUid);
      ba1Dsm.setSalesPersonsForTesting([
        {'name': 'Raymond Viray (DSM)', 'sales_person_name': 'Raymond Viray', 'parent_sales_person': 'Laiza Villarosa', 'employee': 'HR-EMP-BA1', 'is_group': 1},
        {'name': 'Mark Kevin Carisma (DSM)', 'sales_person_name': 'Mark Kevin Carisma', 'parent_sales_person': 'Laiza Villarosa', 'employee': 'HR-EMP-BA2', 'is_group': 1},
      ]);
      ba1Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'rbviray@profinsights.biz', designation: 'District Sales Manager', branch: 'Bayer');
      ba1Dsm.setEmployeeContextForTesting(fullName: 'Raymond Viray', empId: 'HR-EMP-BA1');
      ba1Dsm.setProgram('Bayer');

      // 1. rbviray MUST resolve to BA1 (NOT BA2-05, NOT DSM!)
      final resolvedBa1 = await ba1Dsm.resolveUserTerritory(program: 'Bayer');
      expect(resolvedBa1.territoryCode, 'BA1');

      // 2. BA1 submission & account MUST appear in BA1 and NEVER in BA2
      final ba1Sub = HcpProfileSubmission.fromJson({
        'name': 'SUB-BA1-001',
        'hcp_name': 'HCP-00100',
        'account_or_program': 'Bayer',
        'territory': resolvedBa1.territoryCode,
        'sales_person': resolvedBa1.territoryManager,
        'user_id': 'rbviray@profinsights.biz',
      });
      final ba1Acc = HcpAccount.fromJson({
        'name': 'ACC-BA1-001',
        'hcp': 'HCP-00100',
        'account_or_program': 'Bayer',
        'territory': resolvedBa1.territoryCode,
        'sales_person': resolvedBa1.territoryManager,
        'user_id': 'rbviray@profinsights.biz',
      });

      expect(ba1Dsm.canCurrentUserAccessSubmission(ba1Sub), isTrue);
      expect(ba1Dsm.canCurrentUserAccessAccount(ba1Acc), isTrue);

      // Verify BA2 DSM (mscarisma) resolves strictly to BA2 and CANNOT see BA1's submission or account
      final ba2Dsm = ApiService();
      ba2Dsm.setTerritoryInfosForTesting(treeWithoutCustomUid);
      ba2Dsm.setSalesPersonsForTesting(ba1Dsm.salesPersons);
      ba2Dsm.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'mscarisma@profinsights.biz', designation: 'District Sales Manager', branch: 'Bayer');
      ba2Dsm.setEmployeeContextForTesting(fullName: 'Mark Kevin Carisma', empId: 'HR-EMP-BA2');
      ba2Dsm.setProgram('Bayer');

      final resolvedBa2 = await ba2Dsm.resolveUserTerritory(program: 'Bayer');
      expect(resolvedBa2.territoryCode, 'BA2');
      expect(ba2Dsm.canCurrentUserAccessSubmission(ba1Sub), isFalse);
      expect(ba2Dsm.canCurrentUserAccessAccount(ba1Acc), isFalse);

      // 3. Approving Admin resolving rbviray's submission MUST NOT leak Admin's own employeeId/name -> still BA1!
      final approverApi = ApiService();
      approverApi.setTerritoryInfosForTesting(treeWithoutCustomUid);
      approverApi.setSalesPersonsForTesting(ba1Dsm.salesPersons);
      approverApi.applyPositionForTesting(roleProfile: 'System Manager', roleNames: const ['System Manager'], email: 'jptan@profinsights.biz', designation: 'System Manager');
      approverApi.setEmployeeContextForTesting(fullName: 'Joshua Tan', empId: 'HR-EMP-ADMIN');
      final resolvedDuringApproval = await approverApi.resolveUserTerritory(
        userEmail: 'rbviray@profinsights.biz',
        program: 'Bayer',
        currentTerritory: 'BA1',
        currentSalesPerson: 'Raymond Viray',
      );
      expect(resolvedDuringApproval.territoryCode, 'BA1');

      // 4. Monthly rollover preserves distinct BA1 and BA2 accounts for the same doctor under Bayer
      final oldBa1 = HcpAccount.fromJson({
        'name': 'ACC-OLD-BA1',
        'hcp': 'HCP-00100',
        'account_or_program': 'Bayer',
        'territory': 'BA1',
        'valid_from': '2026-11-01',
        'valid_to': '2026-11-30',
        'is_active': 1,
      });
      final currBa2 = HcpAccount.fromJson({
        'name': 'ACC-CURR-BA2',
        'hcp': 'HCP-00100',
        'account_or_program': 'Bayer',
        'territory': 'BA2-01',
        'valid_from': '2026-12-01',
        'valid_to': '2026-12-31',
        'is_active': 1,
      });
      final rolled = ba1Dsm.applyMonthlyAutoRollover([oldBa1, currBa2], referenceDate: DateTime(2026, 12, 4), persistToServer: false);
      expect(rolled.any((a) => a.territory == 'BA1' && (a.validFrom ?? '').startsWith('2026-12-01')), isTrue);
      expect(rolled.any((a) => a.territory == 'BA2-01' && (a.validFrom ?? '').startsWith('2026-12-01')), isTrue);
    });

    test('v.1.0.5-alpha: Institution Submission All card excludes baseline masterlist and scopes Step 2 submissions strictly per role/district', () {
      final baselineApproved = Institution.fromJson({
        'name': 'INST-00001',
        'institution_name': 'Philippine General Hospital',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'owner': 'Administrator',
      });
      final baselineDraft = Institution.fromJson({
        'name': 'INST-00002',
        'institution_name': 'St. Luke Medical Center',
        'workflow_state': 'Draft',
        'docstatus': 0,
        'owner': 'Administrator',
      });
      // Admin-email bulk-imported baseline masterlist row (no proposal flags) must ALSO be excluded from All & Approved!
      final adminImportedBaseline = Institution.fromJson({
        'name': 'INST-00003',
        'institution_name': 'Manila Doctors Hospital',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'owner': 'jptan@profinsights.biz',
      });
      final ba1Pending = Institution.fromJson({
        'name': 'INST-09001',
        'institution_name': 'Makati Step 2 Pending Clinic',
        'workflow_state': 'Pending Approval',
        'docstatus': 0,
        'is_proposal': 1,
        'was_user_submitted': 1,
        'owner': 'cdci.kccassandraenriquez@gmail.com',
        'submitted_by': 'KC Casandra Enriquez',
        'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
        'program': 'Bayer',
        'territory': 'BA1-01',
      });
      final ba1DsmPending = Institution.fromJson({
        'name': 'INST-09002',
        'institution_name': 'Makati Step 2 DSM Clinic',
        'workflow_state': 'Pending DSM Approval',
        'docstatus': 0,
        'was_user_submitted': 1,
        'requires_dsm_approval': 1,
        'owner': 'cdci.kccassandraenriquez@gmail.com',
        'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
        'program': 'Bayer',
      });
      final ba1Approved = Institution.fromJson({
        'name': 'INST-09003',
        'institution_name': 'Makati Step 2 Approved Clinic',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'was_user_submitted': 1,
        'owner': 'cdci.kccassandraenriquez@gmail.com',
        'submitted_by': 'KC Casandra Enriquez',
        'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
        'program': 'Bayer',
        'territory': 'BA1-01',
      });
      final ba1Rejected = Institution.fromJson({
        'name': 'INST-09004',
        'institution_name': 'Makati Step 2 Rejected Clinic',
        'workflow_state': 'Rejected',
        'docstatus': 0,
        'was_user_submitted': 1,
        'rejection_reason': 'Duplicate facility',
        'owner': 'cdci.kccassandraenriquez@gmail.com',
        'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
        'program': 'Bayer',
        'territory': 'BA1-01',
      });
      // BA2 submission with missing territory (regression guard against same-program cross-district leak!)
      final ba2NoTerritory = Institution.fromJson({
        'name': 'INST-09005',
        'institution_name': 'QC Step 2 Pending Clinic',
        'workflow_state': 'Pending Approval',
        'docstatus': 0,
        'was_user_submitted': 1,
        'owner': 'rvfranco@profinsights.biz',
        'submitted_by': 'Rhoda Gem Franco',
        'submitted_by_email': 'rvfranco@profinsights.biz',
        'program': 'Bayer',
      });

      // Space-separated district root submission by DSM BA1 (e.g. BA1 PHSS / BA1 - SOUTH GMA/...)
      final ba1DsmSpaceRoot = Institution.fromJson({
        'name': 'INST-09006',
        'institution_name': 'Alabang Medical Hub',
        'workflow_state': 'Approved',
        'docstatus': 1,
        'was_user_submitted': 1,
        'owner': 'rbviray@profinsights.biz',
        'submitted_by': 'Raymond Viray',
        'submitted_by_email': 'rbviray@profinsights.biz',
        'program': 'Bayer',
        'territory': 'BA1 PHSS',
      });

      final allInsts = [
        baselineApproved,
        baselineDraft,
        adminImportedBaseline,
        ba1Pending,
        ba1DsmPending,
        ba1Approved,
        ba1Rejected,
        ba2NoTerritory,
        ba1DsmSpaceRoot,
      ];

      expect(adminImportedBaseline.isUserSubmittedProposal, isFalse);

      final tree = [
        TerritoryInfo(name: 'BA1 PHSS', territoryName: 'BA1 PHSS', territoryManager: 'Raymond Viray', parentTerritory: 'Bayer', isGroup: true, customUserId: 'rbviray@profinsights.biz'),
        TerritoryInfo(name: 'BA1-01', territoryName: 'Makati', territoryManager: 'KC Casandra Enriquez (BA1-01)', parentTerritory: 'BA1 PHSS', isGroup: false, customUserId: 'cdci.kccassandraenriquez@gmail.com'),
        TerritoryInfo(name: 'BA2', territoryName: 'BA2', territoryManager: 'Mark Kevin Carisma', parentTerritory: 'Bayer', isGroup: true, customUserId: 'mscarisma@profinsights.biz'),
        TerritoryInfo(name: 'BA2-01', territoryName: 'Quezon City 1', territoryManager: 'Rhoda Gem Franco (BA2-01)', parentTerritory: 'BA2', isGroup: false, customUserId: 'rvfranco@profinsights.biz'),
      ];

      // 1. MedRep BA1-01 sees strictly her own 4 Step 2 submissions across all statuses (0 baseline, 0 BA2, 0 DSM)
      final repApi = ApiService.forTest();
      repApi.setTerritoryInfosForTesting(tree);
      repApi.applyPositionForTesting(roleProfile: 'Sales User', roleNames: const ['Sales User'], email: 'cdci.kccassandraenriquez@gmail.com', designation: 'Medical Representative', branch: 'Bayer');
      repApi.setEmployeeContextForTesting(fullName: 'KC Casandra Enriquez');
      repApi.setProgram('Bayer');
      final repAll = repApi.getSubmittedInstitutionsForCurrentUser(allInsts);
      expect(repAll.map((i) => i.name).toList(), equals(['INST-09001', 'INST-09002', 'INST-09003', 'INST-09004']));
      expect(repApi.getApprovedSubmittedInstitutionsForCurrentUser(allInsts).map((i) => i.name).toList(), equals(['INST-09003']));

      // 2. DSM BA1 sees BA1 district submissions (including BA1-01, territory-less INST-09002 via subordinate email,
      //    and space-separated BA1 PHSS) and NEVER sees baseline/admin-imported imports or BA2's INST-09005
      final dsmApi = ApiService.forTest();
      dsmApi.setTerritoryInfosForTesting(tree);
      dsmApi.applyPositionForTesting(roleProfile: 'Sales Manager', roleNames: const ['Sales Manager'], email: 'rbviray@profinsights.biz', designation: 'District Sales Manager', branch: 'Bayer');
      dsmApi.setEmployeeContextForTesting(fullName: 'Raymond Viray');
      dsmApi.setProgram('Bayer');
      final dsmAll = dsmApi.getSubmittedInstitutionsForCurrentUser(allInsts);
      expect(dsmAll.map((i) => i.name).toList(), equals(['INST-09001', 'INST-09002', 'INST-09003', 'INST-09004', 'INST-09006']));
      expect(dsmApi.getApprovedSubmittedInstitutionsForCurrentUser(allInsts).map((i) => i.name).toList(), equals(['INST-09003', 'INST-09006']));

      // 3. Global Admin/SFE sees all 6 user-submitted institutions across statuses, NEVER baseline/admin-imported masterlist
      final adminApi = ApiService.forTest();
      adminApi.setTerritoryInfosForTesting(tree);
      adminApi.applyPositionForTesting(roleProfile: 'System Manager', roleNames: const ['System Manager'], email: 'jptan@profinsights.biz', designation: 'System Manager', branch: 'Head Office');
      final adminAll = adminApi.getSubmittedInstitutionsForCurrentUser(allInsts);
      expect(adminAll.map((i) => i.name).toList(), equals(['INST-09001', 'INST-09002', 'INST-09003', 'INST-09004', 'INST-09005', 'INST-09006']));
      expect(adminApi.getApprovedSubmittedInstitutionsForCurrentUser(allInsts).map((i) => i.name).toList(), equals(['INST-09003', 'INST-09006']));
    });

    testWidgets('v.1.0.5-alpha: InstitutionApprovalsScreen All and Approved tabs show only MedRep submitted institutions with submitter & territory metadata', (WidgetTester tester) async {
      final api = _MockInstitutionApprovalsApiService();
      api.setTerritoryInfosForTesting([
        TerritoryInfo(name: 'BA1 PHSS', territoryName: 'BA1 PHSS', territoryManager: 'Raymond Viray', parentTerritory: 'Bayer', isGroup: true, customUserId: 'rbviray@profinsights.biz'),
        TerritoryInfo(name: 'BA1-01', territoryName: 'Makati', territoryManager: 'KC Casandra Enriquez (BA1-01)', parentTerritory: 'BA1 PHSS', isGroup: false, customUserId: 'cdci.kccassandraenriquez@gmail.com'),
      ]);
      api.applyPositionForTesting(
        roleProfile: 'Sales User',
        roleNames: const ['Sales User'],
        email: 'cdci.kccassandraenriquez@gmail.com',
        designation: 'Medical Representative',
        branch: 'Bayer',
      );
      api.setEmployeeContextForTesting(fullName: 'KC Casandra Enriquez');
      api.setProgram('Bayer');
      api.setCachedInstitutionsForTesting([
        Institution.fromJson({
          'name': 'INST-00001',
          'institution_name': 'Baseline Masterlist Hospital',
          'workflow_state': 'Approved',
          'docstatus': 1,
          'owner': 'Administrator',
        }),
        Institution.fromJson({
          'name': 'INST-00002',
          'institution_name': 'Admin Imported Masterlist Hospital',
          'workflow_state': 'Approved',
          'docstatus': 1,
          'owner': 'jptan@profinsights.biz',
        }),
        Institution.fromJson({
          'name': 'INST-09101',
          'institution_name': 'MedRep Pending Step 2 Clinic',
          'workflow_state': 'Pending Approval',
          'docstatus': 0,
          'is_proposal': 1,
          'was_user_submitted': 1,
          'owner': 'cdci.kccassandraenriquez@gmail.com',
          'submitted_by': 'KC Casandra Enriquez',
          'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
          'program': 'Bayer',
          'territory': 'BA1-01',
        }),
        Institution.fromJson({
          'name': 'INST-09102',
          'institution_name': 'MedRep Approved Step 2 Clinic',
          'workflow_state': 'Approved',
          'docstatus': 1,
          'was_user_submitted': 1,
          'owner': 'cdci.kccassandraenriquez@gmail.com',
          'submitted_by': 'KC Casandra Enriquez',
          'submitted_by_email': 'cdci.kccassandraenriquez@gmail.com',
          'program': 'Bayer',
          'territory': 'BA1-01',
        }),
        Institution.fromJson({
          'name': 'INST-09103',
          'institution_name': 'Other Rep Step 2 Clinic',
          'workflow_state': 'Approved',
          'docstatus': 1,
          'was_user_submitted': 1,
          'owner': 'rvfranco@profinsights.biz',
          'submitted_by': 'Rhoda Gem Franco',
          'submitted_by_email': 'rvfranco@profinsights.biz',
          'program': 'Bayer',
          'territory': 'BA2-01',
        }),
      ]);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(home: InstitutionApprovalsScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 1. All tab shows strictly the MedRep's 2 Step 2 submissions with visible submitter & territory metadata
      expect(find.text('MedRep Pending Step 2 Clinic'), findsOneWidget);
      expect(find.text('MedRep Approved Step 2 Clinic'), findsOneWidget);
      expect(find.text('Submitted by: KC Casandra Enriquez'), findsNWidgets(2));
      expect(find.text('BA1-01'), findsNWidgets(2));
      expect(find.text('Baseline Masterlist Hospital'), findsNothing);
      expect(find.text('Admin Imported Masterlist Hospital'), findsNothing);
      expect(find.text('Other Rep Step 2 Clinic'), findsNothing);

      // 2. Tap Approved tab -> shows strictly the MedRep's 1 Approved Step 2 submission (NEVER masterlist or other rep)
      await tester.tap(find.text('APPROVED'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('MedRep Approved Step 2 Clinic'), findsOneWidget);
      expect(find.text('MedRep Pending Step 2 Clinic'), findsNothing);
      expect(find.text('Baseline Masterlist Hospital'), findsNothing);
      expect(find.text('Admin Imported Masterlist Hospital'), findsNothing);
      expect(find.text('Other Rep Step 2 Clinic'), findsNothing);

      // Tear down screen so periodic timers cancel cleanly
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}

class _MockInstitutionApprovalsApiService extends ApiService {
  _MockInstitutionApprovalsApiService() : super.forTest();

  @override
  Future<List<Institution>> fetchInstitutions() async => cachedInstitutions;

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => const [];
}
