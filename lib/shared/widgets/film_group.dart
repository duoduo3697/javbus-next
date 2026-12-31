import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

ButtonStyle filmGroupActionStyle(BuildContext context) =>
    FilledButton.styleFrom(
      backgroundColor: context.theme.colors.primary,
      foregroundColor: context.theme.colors.primaryForeground,
    );

class FilmGroupCover extends StatelessWidget {
  const FilmGroupCover(this.posters, {super.key});
  final List<Widget> posters;
  @override
  Widget build(BuildContext context) {
    final images = posters.take(4).toList();
    Widget cell(int i) => Expanded(child: images[i]);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (images.length == 1)
          images.first
        else if (images.length == 2)
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [cell(0), const SizedBox(width: 2), cell(1)],
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: images.length == 3
                    ? images[0]
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [cell(0), const SizedBox(height: 2), cell(2)],
                      ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    cell(1),
                    const SizedBox(height: 2),
                    cell(images.length == 3 ? 2 : 3),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class FilmGroupNameDialog extends StatefulWidget {
  const FilmGroupNameDialog({
    super.key,
    required this.initial,
    required this.pictures,
  });
  final bool pictures;
  final String initial;
  @override
  State<FilmGroupNameDialog> createState() => FilmGroupNameDialogState();
}

class FilmGroupNameDialogState extends State<FilmGroupNameDialog> {
  late final controller = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void save() {
    if (controller.text.trim().isNotEmpty) {
      Navigator.pop(context, controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.initial.isEmpty ? (widget.pictures ? '新建图片组' : '新建片单') : '重命名',
    ),
    content: TextField(
      controller: controller,
      autofocus: true,
      maxLength: 40,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(labelText: widget.pictures ? '组名' : '片单名称'),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        style: filmGroupActionStyle(context),
        onPressed: controller.text.trim().isEmpty ? null : save,
        child: const Text('保存'),
      ),
    ],
  );
}
