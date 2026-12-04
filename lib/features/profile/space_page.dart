import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import 'profile_widgets.dart';
import 'site_space_page.dart';

class SpacePage extends StatelessWidget {
  const SpacePage({super.key, required this.id, this.details = false});
  final String id;
  final bool details;
  @override
  Widget build(BuildContext context) =>
      RegExp(r'^javbus:user:[1-9]\d*$').hasMatch(id)
      ? SiteSpacePage(uid: id.substring(12), details: details)
      : const PageFrame(
          title: '个人空间',
          child: Center(child: StatusView(message: '空间不存在或暂不可访问')),
        );
}
