class ReviewLog {
  const ReviewLog({
    required this.id,
    required this.vocabularyId,
    required this.rating,
    required this.reviewedAt,
    this.word,
    this.language,
    this.previousInterval,
    this.intervalDays,
    this.stage,
  });

  final String id;
  final String vocabularyId;
  final String rating;
  final DateTime reviewedAt;
  final String? word;
  final String? language;
  final double? previousInterval;
  final double? intervalDays;
  final String? stage;

  bool get isSuccessfulRecall => rating == 'good' || rating == 'easy';

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'vocabulary_id': vocabularyId,
      'rating': rating,
      'reviewed_at': reviewedAt.toUtc().toIso8601String(),
    };
  }

  Map<String, dynamic> toCloudJson() {
    return {
      'id': id,
      'vocabulary_id': vocabularyId,
      'rating': rating,
      'reviewed_at': reviewedAt.toUtc().toIso8601String(),
      if (word != null && word!.isNotEmpty) 'word': word,
      if (language != null && language!.isNotEmpty) 'language': language,
      if (previousInterval != null)
        'previous_interval': previousInterval!.round(),
      if (intervalDays != null) 'interval_days': intervalDays!.round(),
      if (stage != null && stage!.isNotEmpty) 'stage': stage,
    };
  }

  factory ReviewLog.fromDbMap(Map<String, Object?> map) {
    return ReviewLog(
      id: map['id'] as String,
      vocabularyId: map['vocabulary_id'] as String,
      rating: map['rating'] as String,
      reviewedAt:
          DateTime.tryParse((map['reviewed_at'] as String?) ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
      word: map['word'] as String?,
      language: map['language'] as String?,
      previousInterval: (map['previous_interval'] as num?)?.toDouble(),
      intervalDays: (map['interval_days'] as num?)?.toDouble(),
      stage: map['stage'] as String?,
    );
  }

  factory ReviewLog.fromCloudJson(Map<String, dynamic> json) {
    return ReviewLog(
      id: json['id'] as String,
      vocabularyId: json['vocabulary_id'] as String,
      rating: (json['rating'] as String?) ?? 'good',
      reviewedAt:
          DateTime.tryParse((json['reviewed_at'] as String?) ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
      word: json['word'] as String?,
      language: json['language'] as String?,
      previousInterval: (json['previous_interval'] as num?)?.toDouble(),
      intervalDays: (json['interval_days'] as num?)?.toDouble(),
      stage: json['stage'] as String?,
    );
  }
}
