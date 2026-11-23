import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/theme.dart';
import '../../data/models/experiment.dart';
import '../widgets/camera_viewfinder.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import 'experiment_page.dart';

/// Создание опыта: название и эталоны участника. Когда эталонов достаточно,
/// опыт открывается, и можно проводить попытки.
///
/// Запись опыта появляется в истории вместе с первым снятым эталоном:
/// если уйти с экрана, ничего не сняв, опыт не создаётся.
class NewExperimentPage extends StatefulWidget {
  const NewExperimentPage({super.key});

  @override
  State<NewExperimentPage> createState() => _NewExperimentPageState();
}

class _NewExperimentPageState extends State<NewExperimentPage> {
  /// Ссылка берётся заранее: в dispose() обращаться к предкам уже нельзя.
  late final VaultController _controller;
  final TextEditingController _name = TextEditingController();
  Experiment? _experiment;
  bool _busy = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _controller = context.read<VaultController>();
    WidgetsBinding.instance.addPostFrameCallback((_) => _controller.startCamera());
  }

  @override
  void dispose() {
    _controller.stopCamera();
    _name.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    setState(() {
      _busy = true;
      _hint = null;
    });
    final probe = await _controller.collectFaceProbe(
      frames: 7,
      timeout: const Duration(seconds: 6),
    );
    if (!mounted) return;
    if (!probe.ok) {
      setState(() {
        _busy = false;
        _hint = probe.failureReason;
      });
      return;
    }
    final experiment =
        _experiment ??= await _controller.createExperiment(name: _name.text);
    await _controller.addExperimentTemplate(experiment.number, probe);
    if (!mounted) return;
    final count = _controller.experimentTemplates(experiment.number).length;
    setState(() {
      _busy = false;
      _hint = count >= VaultController.requiredSamples
          ? 'Эталонов достаточно — можно начинать опыт.'
          : 'Эталон принят. Слегка измените положение головы, оставаясь '
              'в анфас, и снимите ещё.';
    });
  }

  void _start() {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => ExperimentPage(number: _experiment!.number),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final experiment = _experiment;
    final count = experiment == null
        ? 0
        : controller.experimentTemplates(experiment.number).length;
    const required = VaultController.requiredSamples;
    final enough = count >= required;

    return Scaffold(
      appBar: AppBar(
        title: Text(experiment == null ? 'Новый опыт' : 'Опыт № ${experiment.number}'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            TextField(
              controller: _name,
              enabled: experiment == null,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Название (необязательно)',
                hintText: 'Например: участник 3, дневной свет',
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Снимите $required эталонов участника тыловой камерой — смотрите '
              'прямо в объектив с расстояния 30–50 см. С ними будут '
              'сравниваться все попытки этого опыта; вход в хранилище они '
              'не затрагивают.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textDim, height: 1.45),
            ),
            const SizedBox(height: 14),
            GlassCard(
              padding: const EdgeInsets.all(12),
              accent: enough ? AppColors.mint : AppColors.cold,
              highlighted: enough,
              child: Column(
                children: [
                  CameraViewfinder(
                    controller: controller.camera.controller,
                    observations: controller.observations,
                    placeholder: CameraPlaceholder(error: controller.cameraError),
                  ),
                  const SizedBox(height: 12),
                  FaceHint(observations: controller.observations),
                  const SizedBox(height: 14),
                  _SampleDots(done: count.clamp(0, required), total: required),
                ],
              ),
            ),
            if (_hint != null) ...[
              const SizedBox(height: 12),
              Text(
                _hint!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: AppColors.cold, height: 1.4),
              ),
            ],
            const SizedBox(height: 16),
            GradientButton(
              label: count == 0 ? 'Снять эталон' : 'Снять ещё эталон',
              icon: Icons.add_a_photo_outlined,
              loading: _busy,
              onPressed: _busy ? null : _capture,
            ),
            if (enough) ...[
              const SizedBox(height: 12),
              OutlineButton(
                label: 'Начать опыт',
                icon: Icons.play_arrow_rounded,
                color: AppColors.mint,
                onPressed: _busy ? null : _start,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SampleDots extends StatelessWidget {
  const _SampleDots({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(total, (i) {
        final filled = i < done;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: filled ? 28 : 11,
          height: 11,
          decoration: BoxDecoration(
            color: filled ? AppColors.mint : AppColors.surfaceHi,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: filled ? AppColors.mint : AppColors.stroke),
          ),
        );
      }),
    );
  }
}
