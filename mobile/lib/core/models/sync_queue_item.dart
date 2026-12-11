enum SyncOperation {
  upsert,
  delete,
  reviewLog,
  quizResult;

  static SyncOperation fromString(String value) {
    switch (value) {
      case 'delete':
        return SyncOperation.delete;
      case 'reviewLog':
        return SyncOperation.reviewLog;
      case 'quizResult':
        return SyncOperation.quizResult;
      case 'upsert':
      default:
        return SyncOperation.upsert;
    }
  }
}

/// Durable offline mutation recorded whenever local vocabulary or review history changes.
class SyncQueueItem {
  const SyncQueueItem({
    required this.id,
    required this.entityId,
    required this.operation,
    required this.payload,
    required this.createdAt,
    this.retryCount = 0,
    this.lastError,
  });

  final String id;
  final String entityId;
  final SyncOperation operation;
  final String payload;
  final DateTime createdAt;
  final int retryCount;
  final String? lastError;

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'entity_id': entityId,
      'operation': operation.name,
      'payload': payload,
      'created_at': createdAt.toUtc().toIso8601String(),
      'retry_count': retryCount,
      'last_error': lastError,
    };
  }

  factory SyncQueueItem.fromDbMap(Map<String, Object?> map) {
    return SyncQueueItem(
      id: map['id'] as String,
      entityId: map['entity_id'] as String,
      operation: SyncOperation.fromString(map['operation'] as String),
      payload: map['payload'] as String,
      createdAt:
          DateTime.tryParse(map['created_at'] as String)?.toUtc() ??
              DateTime.now().toUtc(),
      retryCount: (map['retry_count'] as num?)?.toInt() ?? 0,
      lastError: map['last_error'] as String?,
    );
  }
}
