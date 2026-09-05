/// Тип содержимого файла — определяет иконку и способ предпросмотра.
enum VaultFileKind { thermal, image, text, document, archive, other }

/// Метаданные файла в зашифрованном хранилище.
/// Сам байтовый поток лежит отдельным AES-GCM контейнером в `blobs/<id>.bin`.
class VaultFile {
  VaultFile({
    required this.id,
    required this.name,
    required this.extension,
    required this.size,
    required this.createdAt,
    required this.kind,
    required this.sha256,
    this.note = '',
    this.thermalMeta,
  });

  final String id;
  final String name;
  final String extension;
  final int size;
  final DateTime createdAt;
  final VaultFileKind kind;
  final String sha256;
  final String note;

  /// Для термограмм: min/max/avg температура и размеры кадра.
  final Map<String, dynamic>? thermalMeta;

  String get sizeLabel {
    if (size < 1024) return '$size Б';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} КБ';
    return '${(size / (1024 * 1024)).toStringAsFixed(2)} МБ';
  }

  VaultFile copyWith({String? name, String? note}) => VaultFile(
        id: id,
        name: name ?? this.name,
        extension: extension,
        size: size,
        createdAt: createdAt,
        kind: kind,
        sha256: sha256,
        note: note ?? this.note,
        thermalMeta: thermalMeta,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'extension': extension,
        'size': size,
        'createdAt': createdAt.toIso8601String(),
        'kind': kind.name,
        'sha256': sha256,
        'note': note,
        'thermalMeta': thermalMeta,
      };

  factory VaultFile.fromJson(Map<String, dynamic> json) => VaultFile(
        id: json['id'] as String,
        name: json['name'] as String,
        extension: json['extension'] as String? ?? '',
        size: json['size'] as int? ?? 0,
        createdAt: DateTime.parse(json['createdAt'] as String),
        kind: VaultFileKind.values.firstWhere(
          (k) => k.name == json['kind'],
          orElse: () => VaultFileKind.other,
        ),
        sha256: json['sha256'] as String? ?? '',
        note: json['note'] as String? ?? '',
        thermalMeta: (json['thermalMeta'] as Map?)?.cast<String, dynamic>(),
      );

  static VaultFileKind kindForExtension(String ext) {
    final e = ext.toLowerCase().replaceAll('.', '');
    if (e == 'thermal') return VaultFileKind.thermal;
    if (['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'].contains(e)) {
      return VaultFileKind.image;
    }
    if (['txt', 'md', 'json', 'csv', 'log', 'xml', 'yaml', 'yml', 'dart']
        .contains(e)) {
      return VaultFileKind.text;
    }
    if (['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'].contains(e)) {
      return VaultFileKind.document;
    }
    if (['zip', 'rar', '7z', 'tar', 'gz', 'apk'].contains(e)) {
      return VaultFileKind.archive;
    }
    return VaultFileKind.other;
  }
}
