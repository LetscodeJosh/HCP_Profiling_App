import 'dart:convert';

/// Verbatim legal text and structured payload helpers for the
/// HCP Nexus Dental App Privacy Notice and Consent Form
/// (Betadine URT Dental HCP Profiling and Engagement Program).
///
/// Rendered exclusively when `AppConfig.isDentalApp` is true (or when inspecting
/// a historical submission that carries `dental_consent` metadata).
class DentalPrivacyConsentContent {
  static const String title = 'HEALTHCARE PROFESSIONAL PRIVACY NOTICE AND CONSENT';
  static const String programSubtitle =
      'Betadine URT Dental HCP Profiling and Engagement Program';

  static const String section1Heading = '1. Who will process your information';
  static const List<String> section1Paragraphs = [
    'iNova Pharma Philippines Inc. (“iNova”) has engaged Pharmline Medforce, Inc. (“Pharmline”) to support its dental healthcare professional (“HCP”) coverage and engagement activities in the Philippines.',
    'As part of this program, Pharmline will collect and process personal information relating to dentists on behalf of iNova. Your information may be disclosed to and accessed by iNova for the purposes described below.',
  ];

  static const String section2Heading = '2. Information we may collect';
  static const String section2Intro =
      'Depending on what is reasonably necessary for the program, Pharmline may collect the following information from you:';
  static const List<String> section2Bullets = [
    'name and contact details, including telephone number and email address;',
    'clinic name, address, contact details, clinic schedule and practice information;',
    'profession, specialty and PRC registration number;',
    'relevant professional affiliations;',
    'information about your professional practice, including your areas of practice and relevant prescribing or product-use practices and preferences; and',
    'information regarding your interactions with Pharmline and/or iNova representatives and your preferences for future professional communications.',
  ];
  static const String section2Closing =
      'Pharmline and iNova will only collect and process information that is reasonably necessary for the purposes described below.';

  static const String section3Heading = '3. Why we collect and use your information';
  static const String section3Intro =
      'Your personal information may be processed for the following purposes:';
  static const List<String> section3NumberedItems = [
    'to establish and maintain an accurate profile of your professional practice;',
    'to understand relevant dental practice and prescribing patterns and professional interests;',
    'to identify and prioritise HCPs for appropriate professional engagement and coverage by Pharmline representatives on behalf of iNova;',
    'to plan, manage and evaluate iNova’s HCP engagement activities relating to Betadine URT and other relevant iNova products;',
    'to provide scientific, medical or product information that you request;',
    'where you have consented to receive such communications, to provide relevant promotional, educational or other professional communications through agreed channels;',
    'to respond to your questions, requests and feedback;',
    'to maintain appropriate records of interactions with HCPs and administer the program; and',
    'to comply with applicable legal, regulatory and compliance requirements.',
  ];
  static const String section3Closing =
      'Your information will not be used for purposes that are incompatible with the purposes described above without an appropriate legal basis and, where required, further notice or consent.';

  static const String section4Heading = '4. Sharing and protection of your information';
  static const List<String> section4Paragraphs = [
    'Your information may be accessed by Pharmline personnel assigned to the program and shared with iNova personnel who reasonably require access for the purposes described above.',
    'Pharmline and iNova will implement reasonable and appropriate organizational, physical and technical safeguards to protect your personal information against accidental or unlawful destruction, alteration or disclosure and against other unlawful processing.',
    'Your information will not be retained for longer than necessary for the purposes described in this notice or as required by applicable law and legitimate record-retention requirements. When it is no longer required, it will be securely deleted, destroyed or anonymized, as appropriate.',
  ];

  static const String section5Heading = '5. Your rights';
  static const String section5Intro =
      'Subject to the conditions and limitations provided by applicable Philippine data privacy laws, you may have the right to:';
  static const List<String> section5Bullets = [
    'be informed about the processing of your personal information;',
    'access personal information held about you;',
    'object to certain processing;',
    'request correction of inaccurate or incomplete information;',
    'request erasure or blocking of your information where legally appropriate;',
    'withdraw your consent where processing is based on consent;',
    'exercise your right to data portability, where applicable; and',
    'lodge a complaint with the National Privacy Commission.',
  ];
  static const String section5WithdrawalNote =
      'Withdrawal of consent will not affect processing that was lawful before your consent was withdrawn. Certain information may also need to be retained where required or permitted by law.';
  static const String dpoIntro =
      'To exercise your rights or raise a privacy-related question or concern, please contact:';
  static const String dpoCompany = 'Pharmline Medforce, Inc.';
  static const String dpoTitle = 'Data Protection Officer / Privacy Contact';
  static const String dpoEmailLine = 'Email: [insert Pharmline DPO/privacy email]';

  static const String consentHeading = 'CONSENT';
  static const String consentConfirmIntro = 'I confirm that:';
  static const List<String> consentConfirmBullets = [
    'I have read and understood the Privacy Notice above;',
    'I understand what personal information will be collected, how it will be used and with whom it may be shared; and',
    'I voluntarily consent to Pharmline collecting and processing my personal information on behalf of iNova, and to the disclosure of that information to iNova, for the HCP profiling and engagement purposes described in this Privacy Notice.',
  ];
  static const String consentQuestion =
      'I consent to the collection, processing and sharing described above:';

  static const String promoHeading = 'Optional promotional communications';
  static const String promoIntro =
      'I also consent to receiving promotional and professional communications concerning relevant iNova products through the channels I select below. I understand that I may withdraw this consent at any time.';

  static const String channelInPerson =
      'In-person communication through authorised representatives';
  static const String channelEmail = 'Email';
  static const String channelTelephone = 'Telephone/mobile';
  static const String channelSms = 'SMS or other electronic messaging';
  static const String channelOptOut =
      'I do not wish to receive promotional communications';

  static const String fieldOptInPerson = 'opt_in_person';
  static const String fieldOptEmail = 'opt_email';
  static const String fieldOptTelephone = 'opt_telephone';
  static const String fieldOptSms = 'opt_sms';
  static const String fieldOptNoThanks = 'opt_no_thanks';

  static const List<String> erpNextOptFields = [
    fieldOptInPerson,
    fieldOptEmail,
    fieldOptTelephone,
    fieldOptSms,
    fieldOptNoThanks,
  ];

  static const Map<String, String> channelToErpNextField = {
    channelInPerson: fieldOptInPerson,
    channelEmail: fieldOptEmail,
    channelTelephone: fieldOptTelephone,
    channelSms: fieldOptSms,
  };

  static const List<String> promotionalChannels = [
    channelInPerson,
    channelEmail,
    channelTelephone,
    channelSms,
  ];
}

/// Structured Dental Privacy Consent metadata stored non-destructively inside
/// `changes_json` and rendered cleanly in `change_summary_html` and Submission History.
class DentalConsentData {
  final String formTitle;
  final bool consentGiven;
  final List<String> promotionalChannels;
  final bool optOutPromotional;
  final String hcpName;
  final String prcNumber;
  final String specialty;
  final String clinicPractice;
  final String consentDate;

  const DentalConsentData({
    this.formTitle = DentalPrivacyConsentContent.programSubtitle,
    required this.consentGiven,
    this.promotionalChannels = const [],
    this.optOutPromotional = false,
    this.hcpName = '',
    this.prcNumber = '',
    this.specialty = '',
    this.clinicPractice = '',
    this.consentDate = '',
  });

  bool get optInPerson =>
      !optOutPromotional &&
      promotionalChannels.contains(DentalPrivacyConsentContent.channelInPerson);
  bool get optEmail =>
      !optOutPromotional &&
      promotionalChannels.contains(DentalPrivacyConsentContent.channelEmail);
  bool get optTelephone =>
      !optOutPromotional &&
      promotionalChannels.contains(DentalPrivacyConsentContent.channelTelephone);
  bool get optSms =>
      !optOutPromotional &&
      promotionalChannels.contains(DentalPrivacyConsentContent.channelSms);
  bool get optNoThanks => optOutPromotional;

  /// Returns the 5 ERPNext `Check` fields (`0`/`1`) mapped 1:1 to the
  /// Optional Promotional Communications checkboxes on `HCP Profile Submission`.
  Map<String, int> toErpNextCheckFields() {
    return {
      DentalPrivacyConsentContent.fieldOptInPerson: optInPerson ? 1 : 0,
      DentalPrivacyConsentContent.fieldOptEmail: optEmail ? 1 : 0,
      DentalPrivacyConsentContent.fieldOptTelephone: optTelephone ? 1 : 0,
      DentalPrivacyConsentContent.fieldOptSms: optSms ? 1 : 0,
      DentalPrivacyConsentContent.fieldOptNoThanks: optNoThanks ? 1 : 0,
    };
  }

  /// Reconstructs promotional channels from the 5 top-level ERPNext `opt_*` booleans.
  static List<String> channelsFromOptFlags({
    required bool optInPerson,
    required bool optEmail,
    required bool optTelephone,
    required bool optSms,
    required bool optNoThanks,
  }) {
    if (optNoThanks) return const [];
    return [
      if (optInPerson) DentalPrivacyConsentContent.channelInPerson,
      if (optEmail) DentalPrivacyConsentContent.channelEmail,
      if (optTelephone) DentalPrivacyConsentContent.channelTelephone,
      if (optSms) DentalPrivacyConsentContent.channelSms,
    ];
  }

  static bool _asBool(dynamic value) {
    return value == true || value == 1 || value == '1';
  }

  Map<String, dynamic> toJson() {
    return {
      'form_title': formTitle,
      'consent_given': consentGiven,
      'promotional_channels': optOutPromotional ? const <String>[] : promotionalChannels,
      'opt_out_promotional': optOutPromotional,
      ...toErpNextCheckFields(),
      'hcp_name': hcpName.trim(),
      'prc_number': prcNumber.trim(),
      'specialty': specialty.trim(),
      'clinic_practice': clinicPractice.trim(),
      'consent_date': consentDate.trim(),
    };
  }

  factory DentalConsentData.fromJson(Map<String, dynamic> json) {
    final rawChannels = json['promotional_channels'];
    final List<String> parsedChannels = rawChannels is List
        ? rawChannels.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : const [];
    final bool hasTopOptFlags = DentalPrivacyConsentContent.erpNextOptFields
        .any((k) => json.containsKey(k));
    final bool optOut = _asBool(json['opt_out_promotional']) ||
        _asBool(json[DentalPrivacyConsentContent.fieldOptNoThanks]);
    final List<String> effectiveChannels = optOut
        ? const []
        : (parsedChannels.isNotEmpty
            ? parsedChannels
            : (hasTopOptFlags
                ? channelsFromOptFlags(
                    optInPerson: _asBool(json[DentalPrivacyConsentContent.fieldOptInPerson]),
                    optEmail: _asBool(json[DentalPrivacyConsentContent.fieldOptEmail]),
                    optTelephone: _asBool(json[DentalPrivacyConsentContent.fieldOptTelephone]),
                    optSms: _asBool(json[DentalPrivacyConsentContent.fieldOptSms]),
                    optNoThanks: optOut,
                  )
                : const []));
    return DentalConsentData(
      formTitle: (json['form_title'] ?? DentalPrivacyConsentContent.programSubtitle).toString(),
      consentGiven: _asBool(json['consent_given']),
      promotionalChannels: effectiveChannels,
      optOutPromotional: optOut,
      hcpName: (json['hcp_name'] ?? '').toString(),
      prcNumber: (json['prc_number'] ?? '').toString(),
      specialty: (json['specialty'] ?? '').toString(),
      clinicPractice: (json['clinic_practice'] ?? '').toString(),
      consentDate: (json['consent_date'] ?? '').toString(),
    );
  }

  static DentalConsentData? tryParseFromChangesJson(String? changesJson) {
    if (changesJson == null || changesJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(changesJson);
      if (decoded is Map<String, dynamic>) {
        final dc = decoded['dental_consent'];
        if (dc is Map<String, dynamic>) {
          return DentalConsentData.fromJson(dc);
        }
        if (dc is Map) {
          return DentalConsentData.fromJson(Map<String, dynamic>.from(dc));
        }
      }
    } catch (_) {}
    return null;
  }

  static String _escapeHtml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  String toErpNextHtmlBlock() {
    final sb = StringBuffer();
    sb.write('<br><h4>Dental Privacy Consent (${_escapeHtml(formTitle)})</h4>');
    sb.write('<b>Consent Given:</b> ${consentGiven ? "Yes" : "No"}<br>');
    if (optOutPromotional) {
      sb.write('<b>Promotional Communications:</b> ${_escapeHtml(DentalPrivacyConsentContent.channelOptOut)}<br>');
    } else if (promotionalChannels.isNotEmpty) {
      sb.write('<b>Promotional Channels:</b> ${promotionalChannels.map(_escapeHtml).join(", ")}<br>');
    } else {
      sb.write('<b>Promotional Channels:</b> None selected<br>');
    }
    if (hcpName.trim().isNotEmpty) {
      sb.write('<b>HCP Name:</b> ${_escapeHtml(hcpName.trim())}<br>');
    }
    if (prcNumber.trim().isNotEmpty) {
      sb.write('<b>PRC Number:</b> ${_escapeHtml(prcNumber.trim())}<br>');
    }
    if (specialty.trim().isNotEmpty) {
      sb.write('<b>Specialty:</b> ${_escapeHtml(specialty.trim())}<br>');
    }
    if (clinicPractice.trim().isNotEmpty) {
      sb.write('<b>Clinic/Practice:</b> ${_escapeHtml(clinicPractice.trim())}<br>');
    }
    if (consentDate.trim().isNotEmpty) {
      sb.write('<b>Consent Date:</b> ${_escapeHtml(consentDate.trim())}<br>');
    }
    return sb.toString();
  }
}
