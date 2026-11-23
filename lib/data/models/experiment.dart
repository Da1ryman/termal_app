/// Опыт: серия попыток со своими эталонами.
class Experiment {
  const Experiment({
    required this.number,
    required this.createdAt,
    this.name = '',
    this.exportedAt,
  });

  final int number;
  final DateTime createdAt;

  /// Необязательное название, например «участник 3, дневной свет».
  final String name;

  /// Когда опыт последний раз выгружали; `null` — ещё не выгружался.
  final DateTime? exportedAt;

  String get title => name.isEmpty ? 'Опыт № $number' : 'Опыт № $number · $name';

  Experiment copyWith({DateTime? exportedAt}) => Experiment(
        number: number,
        createdAt: createdAt,
        name: name,
        exportedAt: exportedAt ?? this.exportedAt,
      );

  Map<String, dynamic> toJson() => {
        'number': number,
        'createdAt': createdAt.toIso8601String(),
        'name': name,
        'exportedAt': exportedAt?.toIso8601String(),
      };

  factory Experiment.fromJson(Map<String, dynamic> json) {
    final exported = json['exportedAt'] as String?;
    return Experiment(
      number: json['number'] as int,
      createdAt: DateTime.parse(json['createdAt'] as String),
      name: json['name'] as String? ?? '',
      exportedAt: exported == null ? null : DateTime.tryParse(exported),
    );
  }
}
