class QuizResult {
  const QuizResult({
    required this.id,
    this.languageFilter,
    required this.totalQuestions,
    required this.correctAnswers,
    required this.completedAt,
    this.mode = 'quiz',
    this.strictAccents,
  });

  final String id;
  final String? languageFilter;
  final int totalQuestions;
  final int correctAnswers;
  final DateTime completedAt;
  final String mode;
  final bool? strictAccents;

  double get accuracy =>
      totalQuestions == 0 ? 0 : (correctAnswers / totalQuestions) * 100;

  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'language_filter': languageFilter,
      'total_questions': totalQuestions,
      'correct_answers': correctAnswers,
      'completed_at': completedAt.toUtc().toIso8601String(),
    };
  }

  Map<String, dynamic> toCloudJson() {
    return {
      'id': id,
      'mode': mode,
      'language_filter': languageFilter,
      'total_questions': totalQuestions,
      'correct_answers': correctAnswers,
      if (strictAccents != null) 'strict_accents': strictAccents,
      'completed_at': completedAt.toUtc().toIso8601String(),
    };
  }

  factory QuizResult.fromDbMap(Map<String, Object?> map) {
    return QuizResult(
      id: map['id'] as String,
      languageFilter: map['language_filter'] as String?,
      totalQuestions: (map['total_questions'] as num).toInt(),
      correctAnswers: (map['correct_answers'] as num).toInt(),
      completedAt:
          DateTime.tryParse((map['completed_at'] as String?) ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
      mode: (map['mode'] as String?) ?? 'quiz',
      strictAccents: map['strict_accents'] as bool?,
    );
  }

  factory QuizResult.fromCloudJson(Map<String, dynamic> json) {
    return QuizResult(
      id: json['id'] as String,
      languageFilter: json['language_filter'] as String?,
      totalQuestions: (json['total_questions'] as num?)?.toInt() ?? 1,
      correctAnswers: (json['correct_answers'] as num?)?.toInt() ?? 0,
      completedAt:
          DateTime.tryParse((json['completed_at'] as String?) ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
      mode: (json['mode'] as String?) ?? 'quiz',
      strictAccents: json['strict_accents'] as bool?,
    );
  }
}
