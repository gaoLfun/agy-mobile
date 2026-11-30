/// iPad 与宽屏自适应聊天脚手架：窄屏保持原生抽屉 Scaffold，宽屏切换为左侧常驻侧边栏 + 右侧主聊天双栏布局。
library;

import 'package:material_ui/material_ui.dart';

/// 响应式聊天容器：宽度达到 [wideBreakpoint] 时将 [drawer] 固定展示于左侧边栏。
class AdaptiveChatScaffold extends StatelessWidget {
  final GlobalKey<ScaffoldState>? scaffoldKey;
  final PreferredSizeWidget? Function(bool isWideLayout) appBarBuilder;
  final Widget drawer;
  final Widget body;
  final DrawerCallback? onDrawerChanged;
  final double wideBreakpoint;
  final double sidebarWidth;

  const AdaptiveChatScaffold({
    super.key,
    this.scaffoldKey,
    required this.appBarBuilder,
    required this.drawer,
    required this.body,
    this.onDrawerChanged,
    this.wideBreakpoint = 840,
    this.sidebarWidth = 320,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= wideBreakpoint) {
          return Row(
            children: [
              SizedBox(
                width: sidebarWidth,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: drawer,
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Scaffold(
                  appBar: appBarBuilder(true),
                  body: body,
                ),
              ),
            ],
          );
        }
        return Scaffold(
          key: scaffoldKey,
          onDrawerChanged: onDrawerChanged,
          drawer: drawer,
          appBar: appBarBuilder(false),
          body: body,
        );
      },
    );
  }
}
