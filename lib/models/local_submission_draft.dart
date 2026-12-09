import 'dart:convert';
import 'dart:ui';
import 'submission.dart';

/// Persisted on-device Draft for an in-progress HCP Profile Submission.
///
/// Stored strictly locally in SQLite (`local_submission_drafts`) and NEVER sent
/// to ERPNext or queued for background auto-sync until the user explicitly
/// submits the form for Approval or Processing.
class LocalSubmissionDraft {
  final String draftId;
  final String ownerUser;
  final String program;
  final int lastStep; // 0: Step 1, 1: Step 2, 2: Step 3, 3: Review
  final bool isNewDoctor;
  final HcpProfileSubmission submission;
  final List<List<double>?> signaturePoints; // null delimits strokes
  final String? consentPhotoPath;
  final String? hcpPhotoPath;
  final String createdAt; // YYYY-MM-DD HH:MM:SS
  final String updatedAt; // YYYY-MM-DD HH:MM:SS

  const LocalSubmissionDraft({
    required this.draftId,
    required this.ownerUser,
    required this.program,
    required this.lastStep,
    required this.isNewDoctor,
    required this.submission,
    this.signaturePoints = const [],
    this.consentPhotoPath,
    this.hcpPhotoPath,
    required this.createdAt,
    required this.updatedAt,
  });

  static String formatTimestamp(DateTime dt) {
    return dt.toIso8601String().split('.').first.replaceFirst('T', ' ');
  }

  static List<List<double>?> encodeSignatureOffsets(List<Offset> offsets) {
    return offsets.map<List<double>?>((pt) {
      if (!pt.dx.isFinite || !pt.dy.isFinite) return null;
      return <double>[pt.dx, pt.dy];
    }).toList();
  }

  List<Offset> decodeSignatureOffsets() {
    return signaturePoints.map<Offset>((pt) {
      if (pt == null || pt.length < 2) return Offset.infinite;
      return Offset(pt[0], pt[1]);
    }).toList();
  }

  String get displayTitle {
    final full = (submission.hcpFullName ?? '').trim();
    if (full.isNotEmpty) return full;
    final fn = (submission.firstName ?? '').trim();
    final ln = (submission.lastName ?? '').trim();
    final joined = [if (fn.isNotEmpty) fn, if (ln.isNotEmpty) ln].join(' ').trim();
    if (joined.isNotEmpty) return joined;
    if (submission.hcpName.trim().isNotEmpty) return submission.hcpName.trim();
    final stepNum = lastStep.clamp(0, 3) + 1;
    return 'Untitled Draft (Step $stepNum)';
  }

  /// Converts this local Draft into a display-ready [HcpProfileSubmission] row
  /// for the HCP Profile Submissions dashboard (always strictly `Draft` state).
  HcpProfileSubmission toDisplaySubmission() {
    return submission.copyWith(
      name: draftId,
      hcpFullName: displayTitle,
      accountOrProgram: (submission.accountOrProgram != null && submission.accountOrProgram!.trim().isNotEmpty)
          ? submission.accountOrProgram
          : (program.isNotEmpty ? program : null),
      medrepEmail: (submission.medrepEmail != null && submission.medrepEmail!.trim().isNotEmpty)
          ? submission.medrepEmail
          : ownerUser,
      userId: (submission.userId != null && submission.userId!.trim().isNotEmpty)
          ? submission.userId
          : ownerUser,
      owner: ownerUser,
      submissionDate: updatedAt,
      status: 'Draft',
      workflowState: 'Draft',
      applicationStatus: 'Not Applied',
      docstatus: 0,
      profileAction: isNewDoctor ? 'New HCP' : 'Existing HCP',
      isPendingSync: false,
      isLocalDraft: true,
      localDraftId: draftId,
    );
  }

  LocalSubmissionDraft copyWith({
    String? draftId,
    String? ownerUser,
    String? program,
    int? lastStep,
    bool? isNewDoctor,
    HcpProfileSubmission? submission,
    List<List<double>?>? signaturePoints,
    String? consentPhotoPath,
    bool clearConsentPhotoPath = false,
    String? hcpPhotoPath,
    bool clearHcpPhotoPath = false,
    String? createdAt,
    String? updatedAt,
  }) {
    return LocalSubmissionDraft(
      draftId: draftId ?? this.draftId,
      ownerUser: ownerUser ?? this.ownerUser,
      program: program ?? this.program,
      lastStep: lastStep ?? this.lastStep,
      isNewDoctor: isNewDoctor ?? this.isNewDoctor,
      submission: submission ?? this.submission,
      signaturePoints: signaturePoints ?? this.signaturePoints,
      consentPhotoPath: clearConsentPhotoPath ? null : (consentPhotoPath ?? this.consentPhotoPath),
      hcpPhotoPath: clearHcpPhotoPath ? null : (hcpPhotoPath ?? this.hcpPhotoPath),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    final payload = <String, dynamic>{
      'submission': submission.toJson(),
      'is_new_doctor': isNewDoctor,
      'last_step': lastStep.clamp(0, 3),
      'signature_points': signaturePoints,
    };
    return {
      'draft_id': draftId,
      'owner_user': ownerUser.trim().toLowerCase(),
      'program': program.trim(),
      'last_step': lastStep.clamp(0, 3),
      'payload_json': jsonEncode(payload),
      'consent_photo_path': consentPhotoPath,
      'hcp_photo_path': hcpPhotoPath,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory LocalSubmissionDraft.fromDbMap(Map<String, dynamic> map) {
    Map<String, dynamic> decoded = {};
    final rawPayload = map['payload_json'];
    if (rawPayload is String && rawPayload.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawPayload);
        if (parsed is Map) {
          decoded = Map<String, dynamic>.from(parsed);
        }
      } catch (_) {}
    } else if (rawPayload is Map) {
      decoded = Map<String, dynamic>.from(rawPayload);
    }

    final rawSub = decoded['submission'] is Map
        ? Map<String, dynamic>.from(decoded['submission'] as Map)
        : <String, dynamic>{};

    final parsedSub = HcpProfileSubmission.fromJson({
      ...rawSub,
      'name': (map['draft_id'] ?? rawSub['name'] ?? '').toString(),
      'workflow_state': 'Draft',
      'status': 'Draft',
      'application_status': 'Not Applied',
      'docstatus': 0,
      'is_local_draft': true,
      'local_draft_id': (map['draft_id'] ?? '').toString(),
    });

    final List<List<double>?> sigPoints = [];
    final rawSigPts = decoded['signature_points'];
    if (rawSigPts is List) {
      for (final item in rawSigPts) {
        if (item == null) {
          sigPoints.add(null);
        } else if (item is List && item.length >= 2) {
          final dx = (item[0] is num) ? (item[0] as num).toDouble() : double.tryParse('${item[0]}');
          final dy = (item[1] is num) ? (item[1] as num).toDouble() : double.tryParse('${item[1]}');
          if (dx != null && dy != null && dx.isFinite && dy.isFinite) {
            sigPoints.add(<double>[dx, dy]);
          }
        }
      }
    }

    final rawStep = map['last_step'] ?? decoded['last_step'] ?? 0;
    final parsedStep = rawStep is int ? rawStep : (int.tryParse('$rawStep') ?? 0);
    final rawIsNew = decoded['is_new_doctor'];
    final parsedIsNew = rawIsNew == true ||
        rawIsNew == 1 ||
        (rawIsNew == null && (parsedSub.profileAction == 'New HCP' || parsedSub.hcpName.isEmpty));

    final nowTs = formatTimestamp(DateTime.now());
    return LocalSubmissionDraft(
      draftId: (map['draft_id'] ?? '').toString(),
      ownerUser: (map['owner_user'] ?? '').toString().trim().toLowerCase(),
      program: (map['program'] ?? parsedSub.accountOrProgram ?? '').toString().trim(),
      lastStep: parsedStep.clamp(0, 3),
      isNewDoctor: parsedIsNew,
      submission: parsedSub,
      signaturePoints: sigPoints,
      consentPhotoPath: map['consent_photo_path']?.toString(),
      hcpPhotoPath: map['hcp_photo_path']?.toString(),
      createdAt: (map['created_at'] ?? nowTs).toString(),
      updatedAt: (map['updated_at'] ?? nowTs).toString(),
    );
  }
}
