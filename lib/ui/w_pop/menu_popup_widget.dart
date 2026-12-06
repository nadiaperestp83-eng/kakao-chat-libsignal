import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:wechat_flutter/tools/tr_zh.dart';
import 'package:wechat_flutter/ui/w_pop/popup_menu_route_layout.dart';
import 'triangle_painter.dart';

/// Menu suspenso do botão "+" no topo — estilo iOS (fundo branco).
class MenuPopWidget extends StatefulWidget {
  final BuildContext btnContext;
  final double height;
  final double width;
  final List<Map<String, String>> actions;
  final int pageMaxChildCount;
  final Color backgroundColor;
  final double menuWidth;
  final double menuHeight;
  final EdgeInsets padding;
  final EdgeInsets margin;

  MenuPopWidget({
    required this.btnContext,
    required this.height,
    required this.width,
    required this.actions,
    required this.pageMaxChildCount,
    required this.backgroundColor,
    required this.menuWidth,
    required this.menuHeight,
    required this.padding,
    required this.margin,
  });

  @override
  _MenuPopWidgetState createState() => _MenuPopWidgetState();
}

class _MenuPopWidgetState extends State<MenuPopWidget> {
  static const Color _fundo = Colors.white;
  static const Color _texto = Color(0xFF1C1C1E);
  static const Color _divisor = Color(0x1F000000);
  static const double _alturaItem = 52;
  static const double _triangleHeight = 8;

  bool isShow = true;

  late RenderBox button;
  late RenderBox overlay;
  late RelativeRect position;
  bool _pronto = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      button = widget.btnContext.findRenderObject() as RenderBox;
      overlay =
          Overlay.of(widget.btnContext)!.context.findRenderObject() as RenderBox;
      position = RelativeRect.fromRect(
        Rect.fromPoints(
          button.localToGlobal(Offset(-10, 100), ancestor: overlay),
          button.localToGlobal(Offset(-10, 0), ancestor: overlay),
        ),
        Offset.zero & overlay.size,
      );
      if (mounted) setState(() => _pronto = true);
    });
  }

  double get _alturaLista => widget.actions.length * _alturaItem;

  @override
  Widget build(BuildContext context) {
    if (!_pronto) return const SizedBox.shrink();
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: Builder(builder: (BuildContext context) {
        return CustomSingleChildLayout(
          delegate: PopupMenuRouteLayout(
            position,
            null,
            Directionality.of(widget.btnContext),
            widget.width,
            widget.menuWidth,
            widget.height,
          ),
          child: SizedBox(
            height: _alturaLista + _triangleHeight,
            width: widget.menuWidth,
            child: Material(
              color: Colors.transparent,
              child: _corpo(widget.menuWidth),
            ),
          ),
        );
      }),
    );
  }

  Widget _corpo(double largura) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Visibility(
          visible: isShow,
          child: CustomPaint(
            size: Size(largura, _triangleHeight),
            painter: TrianglePainter(
              color: _fundo,
              position: position,
              isInverted: true,
              size: button.size,
              screenWidth: MediaQuery.of(context).size.width,
            ),
          ),
        ),
        Visibility(
          visible: isShow,
          child: Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: _fundo,
                borderRadius: BorderRadius.circular(14),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 18,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: List<Widget>.generate(
                    widget.actions.length,
                    (int i) => _item(widget.actions[i], i == 0),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  IconData _icone(String titulo) {
    switch (titulo) {
      case '发起群聊':
        return CupertinoIcons.chat_bubble_2_fill;
      case '添加朋友':
        return CupertinoIcons.person_add_solid;
      case '扫一扫':
        return CupertinoIcons.qrcode_viewfinder;
      case '收付款':
        return CupertinoIcons.creditcard_fill;
      default:
        return CupertinoIcons.question_circle_fill;
    }
  }

  Widget _item(Map<String, String> item, bool primeiro) {
    final String titulo = item['title']!;
    return InkWell(
      onTap: () {
        setState(() => isShow = false);
        Navigator.of(context).pop(titulo);
      },
      child: Container(
        height: _alturaItem,
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          children: <Widget>[
            Icon(_icone(titulo), color: _texto, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Container(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  border: primeiro
                      ? null
                      : const Border(
                          top: BorderSide(color: _divisor, width: 0.5),
                        ),
                ),
                child: Text(
                  trZh(titulo),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _texto,
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
