import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Живой JPEG-поток видоискателя.
///
/// `Image.memory` здесь не годится: каждый кадр — новый ключ в глобальном
/// `ImageCache`, и при ~10 к/с кэш забивается сотнями декодированных
/// кадров. Этот виджет держит ровно один кадр, освобождает предыдущий
/// сразу после замены, а если декодер не успевает — пропускает
/// промежуточные кадры и берёт только самый свежий.
class LivePicture extends StatefulWidget {
  const LivePicture({
    super.key,
    required this.bytes,
    this.fit = BoxFit.cover,
    this.filterQuality = FilterQuality.low,
  });

  final Uint8List bytes;
  final BoxFit fit;
  final FilterQuality filterQuality;

  @override
  State<LivePicture> createState() => _LivePictureState();
}

class _LivePictureState extends State<LivePicture> {
  ui.Image? _image;
  bool _decoding = false;
  Uint8List? _pending;

  @override
  void initState() {
    super.initState();
    _schedule(widget.bytes);
  }

  @override
  void didUpdateWidget(covariant LivePicture old) {
    super.didUpdateWidget(old);
    if (!identical(old.bytes, widget.bytes)) _schedule(widget.bytes);
  }

  @override
  void dispose() {
    _pending = null;
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  void _schedule(Uint8List bytes) {
    _pending = bytes;
    if (!_decoding) _drain();
  }

  Future<void> _drain() async {
    _decoding = true;
    try {
      while (mounted && _pending != null) {
        final bytes = _pending!;
        _pending = null;
        final ui.Image image;
        try {
          final codec = await ui.instantiateImageCodec(bytes);
          try {
            image = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
        } catch (_) {
          // Битый кадр просто пропускаем: следующий придёт через ~100 мс.
          continue;
        }
        if (!mounted) {
          image.dispose();
          return;
        }
        setState(() {
          _image?.dispose();
          _image = image;
        });
      }
    } finally {
      _decoding = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) return const SizedBox.expand();
    return RawImage(
      image: image,
      fit: widget.fit,
      filterQuality: widget.filterQuality,
    );
  }
}
