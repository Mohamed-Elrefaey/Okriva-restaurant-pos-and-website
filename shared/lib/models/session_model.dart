class CashierSession {
  final String id;
  final String userId;
  final String? userName;
  final DateTime openedAt;
  final double openingBalance;
  final DateTime? closedAt;
  final double? closingBalance;
  final double? expectedAmount;
  final double? difference;
  final String status;
  final String? notes;

  CashierSession({
    required this.id,
    required this.userId,
    this.userName,
    required this.openedAt,
    required this.openingBalance,
    this.closedAt,
    this.closingBalance,
    this.expectedAmount,
    this.difference,
    this.status = 'OPEN',
    this.notes,
  });

  factory CashierSession.fromJson(Map<String, dynamic> json) {
    return CashierSession(
      id: json['id'],
      userId: json['userId'],
      userName: json['user']?['name'],
      openedAt: DateTime.parse(json['openedAt']),
      openingBalance: (json['openingBalance'] ?? 0).toDouble(),
      closedAt:
          json['closedAt'] != null ? DateTime.parse(json['closedAt']) : null,
      closingBalance: json['closingBalance']?.toDouble(),
      expectedAmount: json['expectedAmount']?.toDouble(),
      difference: json['difference']?.toDouble(),
      status: json['status'] ?? 'OPEN',
      notes: json['notes'],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'userName': userName,
        'openedAt': openedAt.toIso8601String(),
        'openingBalance': openingBalance,
        'closedAt': closedAt?.toIso8601String(),
        'closingBalance': closingBalance,
        'expectedAmount': expectedAmount,
        'difference': difference,
        'status': status,
        'notes': notes,
      };
}
