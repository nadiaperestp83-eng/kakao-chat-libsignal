import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:tencent_cloud_chat_sdk/enum/conversation_type.dart';
import 'package:wechat_flutter/im/local_store.dart';
import 'package:wechat_flutter/pages/chat/chat_page.dart';
import 'package:wechat_flutter/pages/contacts/group_launch_page.dart';
import 'package:wechat_flutter/tools/event/im_event.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';

/// Lista dos grupos de que faço parte (guardados só neste aparelho).
class GroupListPage extends StatefulWidget {
  @override
  _GroupListPageState createState() => _GroupListPageState();
}

class _GroupListPageState extends State<GroupListPage> {
  List<Map<String, dynamic>> _grupos = <Map<String, dynamic>>[];
  StreamSubscription<dynamic>? _sub;

  @override
  void initState() {
    super.initState();
    _ler();
    _sub = eventBusNewMsg.listen((EventBusNewMsg _) => _ler());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _ler() {
    final List<Map<String, dynamic>> lista = SignalLocalStore.getGroups()
        .where((Map<String, dynamic> g) => g['ativo'] == true)
        .toList()
      ..sort((Map<String, dynamic> a, Map<String, dynamic> b) =>
          (a['name'] as String)
              .toLowerCase()
              .compareTo((b['name'] as String).toLowerCase()));
    if (mounted) setState(() => _grupos = lista);
  }

  Widget _linha(Map<String, dynamic> g) {
    final int total = ((g['members'] as List?) ?? <dynamic>[]).length;
    return InkWell(
      onTap: () => Get.to<void>(ChatPage(
        id: g['id'] as String,
        title: g['name'] as String,
        type: ConversationType.V2TIM_GROUP,
      )),
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
        child: Row(
          children: <Widget>[
            Container(
              width: 46.0,
              height: 46.0,
              decoration: BoxDecoration(
                color: const Color(0xFF34C759),
                borderRadius: BorderRadius.circular(11.0),
              ),
              child: const Icon(Icons.group, color: Colors.white, size: 26.0),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    g['name'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17.0),
                  ),
                  const SizedBox(height: 2.0),
                  Text(
                    total == 1 ? '1 membro' : '$total membros',
                    style:
                        const TextStyle(color: Colors.black54, fontSize: 13.0),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appBarColor,
      appBar: ComMomBar(
        title: 'Grupos',
        rightDMActions: <Widget>[
          IconButton(
            icon: const Icon(Icons.add, color: Colors.black87),
            tooltip: 'Criar grupo',
            onPressed: () => Get.to<void>(GroupLaunchPage()),
          ),
        ],
      ),
      body: _grupos.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 32.0),
                child: Text(
                  'Nenhum grupo ainda.\nToque em + para criar o primeiro.',
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(color: Colors.black54, fontSize: 15.0, height: 1.4),
                ),
              ),
            )
          : ListView.separated(
              itemCount: _grupos.length,
              separatorBuilder: (BuildContext c, int i) =>
                  const Divider(height: 0.5, indent: 74.0),
              itemBuilder: (BuildContext c, int i) => _linha(_grupos[i]),
            ),
    );
  }
}
