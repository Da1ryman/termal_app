import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/theme.dart';
import '../widgets/camera_viewfinder.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Проба лица вне входа — для нового эталона или самопроверки из настроек.
/// Собранная проба возвращается через `Navigator.pop`.
class FaceSamplePage extends StatefulWidget {
  const FaceSamplePage({super.key, required this.title, required this.action});

  final String title;

  /// Подпись кнопки, например «Снять эталон».
  final String action;

  @override
  State<FaceSamplePage> createState() => _FaceSamplePageState();
}

class _FaceSamplePageState extends State<FaceSamplePage> {
  bool _busy = false;
  String? _hint;

  /// Ссылка берётся заранее: в dispose() обращаться к предкам уже нельзя.
  late final VaultController _controller;

  @override
  void initState() {
    super.initState();
    _controller = context.read<VaultController>();
    WidgetsBinding.instance.addPostFrameCallback((_) => _controller.startCamera());
  }

  @override
  void dispose() {
    _controller.stopCamera();
    super.dispose();
  }

  Future<void> _collect() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _hint = null;
    });
    final probe = await controller.collectFaceProbe(
      frames: 7,
      timeout: const Duration(seconds: 6),
    );
    if (!mounted) return;
    if (probe.ok) {
      Navigator.pop(context, probe);
      return;
    }
    setState(() {
      _busy = false;
      _hint = probe.failureReason;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            GlassCard(
              padding: const EdgeInsets.all(12),
              child: CameraViewfinder(
                controller: controller.camera.controller,
                observations: controller.observations,
                placeholder: CameraPlaceholder(error: controller.cameraError),
              ),
            ),
            const SizedBox(height: 12),
            FaceHint(observations: controller.observations),
            if (_hint != null) ...[
              const SizedBox(height: 12),
              Text(
                _hint!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.amber,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 16),
            GradientButton(
              label: _busy ? 'Снимаем…' : widget.action,
              icon: Icons.face_retouching_natural,
              loading: _busy,
              onPressed: _busy ? null : _collect,
            ),
          ],
        ),
      ),
    );
  }
}
