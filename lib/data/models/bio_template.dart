/// Биометрический шаблон — L2-нормированный вектор признаков термограммы.
/// Хранится только в зашифрованном виде; исходный кадр не сохраняется.
class BioTemplate {
  BioTemplate({
    required this.id,
    required this.createdAt,
    required this.vector,
    required this.ambient,
    this.label = 'owner',
  });

  final String id;
  final DateTime createdAt;
  final List<double> vector;

  /// Средняя температура сцены на момент снятия — для контроля дрейфа.
  final double ambient;
  final String label;

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'vector': vector,
        'ambient': ambient,
        'label': label,
      };

  factory BioTemplate.fromJson(Map<String, dynamic> json) => BioTemplate(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        vector: (json['vector'] as List).map((e) => (e as num).toDouble()).toList(),
        ambient: (json['ambient'] as num?)?.toDouble() ?? 0,
        label: json['label'] as String? ?? 'owner',
      );
}
