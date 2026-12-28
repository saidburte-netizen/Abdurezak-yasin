import '../../../core/validation/validators.dart';

enum VoidStatus {
  pending,
  approved,
  rejected;

  static VoidStatus fromDb(Object? value) {
    switch (value) {
      case 'approved':
        return VoidStatus.approved;
      case 'rejected':
        return VoidStatus.rejected;
      default:
        return VoidStatus.pending;
    }
  }

  String get label {
    switch (this) {
      case VoidStatus.pending:
        return 'Waiting for admin';
      case VoidStatus.approved:
        return 'Approved';
      case VoidStatus.rejected:
        return 'Rejected';
    }
  }
}

class VoidRequest {
  const VoidRequest({
    required this.id,
    required this.saleId,
    required this.requestedBy,
    required this.requestedByName,
    required this.receiptNumber,
    required this.saleTotal,
    required this.saleVoided,
    required this.shopName,
    required this.reason,
    required this.status,
    required this.reviewNote,
    required this.reviewedByName,
    required this.createdAt,
    required this.reviewedAt,
  });

  final String id;
  final String saleId;
  final String requestedBy;
  final String? requestedByName;
  final String receiptNumber;
  final num saleTotal;
  final bool saleVoided;
  final String? shopName;
  final String reason;
  final VoidStatus status;
  final String? reviewNote;
  final String? reviewedByName;
  final DateTime createdAt;
  final DateTime? reviewedAt;

  factory VoidRequest.fromMap(Map<String, dynamic> map) {
    final sale = map['sales'];
    final saleMap = sale is Map ? sale : const {};
    final shop = saleMap['shops'];
    final profile = map['profiles'];
    return VoidRequest(
      id: map['id'] as String,
      saleId: map['sale_id'] as String,
      requestedBy: map['requested_by'] as String,
      requestedByName: profile is Map ? profile['full_name'] as String? : null,
      receiptNumber: (saleMap['receipt_number'] as String?) ?? '',
      saleTotal: Validators.parseNumeric(saleMap['total']),
      saleVoided: saleMap['status'] == 'voided',
      shopName: shop is Map ? shop['name'] as String? : null,
      reason: (map['reason'] as String?) ?? '',
      status: VoidStatus.fromDb(map['status']),
      reviewNote: map['review_note'] as String?,
      reviewedByName:
          map['reviewed_by_name'] as String? ??
          (map['reviewed_by_profile'] is Map
              ? (map['reviewed_by_profile'] as Map)['full_name'] as String?
              : null),
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      reviewedAt: map['reviewed_at'] == null
          ? null
          : DateTime.parse(map['reviewed_at'] as String).toUtc(),
    );
  }
}

/// An offline sale the server refused during sync. The admin reviews it.
class SyncConflict {
  const SyncConflict({
    required this.id,
    required this.saleId,
    required this.shopId,
    required this.cashierName,
    required this.shopName,
    required this.reason,
    required this.status,
    required this.payload,
    required this.createdAt,
    required this.resolutionNote,
  });

  final String id;
  final String saleId;
  final String shopId;
  final String? cashierName;
  final String? shopName;
  final String reason;
  final String status;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final String? resolutionNote;

  bool get isOpen => status == 'open';

  factory SyncConflict.fromMap(Map<String, dynamic> map) {
    final profile = map['profiles'];
    final shop = map['shops'];
    final payload = map['payload'];
    return SyncConflict(
      id: map['id'] as String,
      saleId: map['sale_id'] as String,
      shopId: map['shop_id'] as String,
      cashierName: profile is Map ? profile['full_name'] as String? : null,
      shopName: shop is Map ? shop['name'] as String? : null,
      reason: (map['reason'] as String?) ?? '',
      status: (map['status'] as String?) ?? 'open',
      payload: payload is Map
          ? Map<String, dynamic>.from(payload)
          : const <String, dynamic>{},
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      resolutionNote: map['resolution_note'] as String?,
    );
  }
}
