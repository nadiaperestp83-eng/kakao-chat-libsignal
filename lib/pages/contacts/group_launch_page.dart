import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:tencent_cloud_chat_sdk/enum/conversation_type.dart';
import 'package:wechat_flutter/core/signal_core.dart';
import 'package:wechat_flutter/im/model/contacts.dart';
import 'package:wechat_flutter/pages/chat/chat_page.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';
import 'package:wechat_flutter/ui/dialog/confirmar_dialog.dart';

/// Criar grupo: escolhe contatos, dá um nome e abre o chat do grupo.
class GroupLaunchPage extends StatefulWidget {
  @override
  _GroupLaunchPageState createState() => _GroupLaunchPageState();
}

class _GroupLaunchPageState extends State<GroupLaunchPage> {
  static const Color _verde = Color.fromRGBO(8, 191, 98, 1.0);

  final List<Contact> _contatos = <Contact>[];
  final Set<String> _selecionados = <String>{};
  final TextEditingController _busca = TextEditingController();
  bool _carregando = true;
  bool _criando = false;

  int get _maximo => SignalCore.limiteGrupo - 1;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _busca.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    try {
      final List<Contact> lista = await ContactsPageData().listFriend();
      lista.sort((Contact a, Contact b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      _contatos
        ..clear()
        ..addAll(lista);
    } catch (_) {}
    if (mounted) setState(() => _carregando = false);
  }

  List<Contact> get _filtrados {
    final String q = _busca.text.trim().toLowerCase();
    if (q.isEmpty) return _contatos;
    return _contatos
        .where((Contact c) =>
            c.name.toLowerCase().contains(q) ||
            c.identifier.toLowerCase().contains(q))
        .toList();
  }

  void _alternar(Contact c) {
    setState(() {
      if (_selecionados.contains(c.identifier)) {
        _selecionados.remove(c.identifier);
      } else if (_selecionados.length >= _maximo) {
        showToast('Máximo de $_maximo pessoas além de você.');
      } else {
        _selecionados.add(c.identifier);
      }
    });
  }

  String _nomeSugerido() {
    final List<String> nomes = _contatos
        .where((Contact c) => _selecionados.contains(c.identifier))
        .take(3)
        .map((Contact c) => c.name)
        .toList();
    if (nomes.length == 1) return nomes.first;
    if (nomes.length == 2) return '${nomes[0]} e ${nomes[1]}';
    return '${nomes[0]}, ${nomes[1]} e ${nomes[2]}';
  }

  Future<void> _criar() async {
    if (_criando) return;
    if (_selecionados.isEmpty) {
      showToast('Escolha pelo menos uma pessoa.');
      return;
    }
    final String? nome = await pedirTextoDialogo(
      context,
      titulo: 'Nome do grupo',
      dica: 'Digite o nome do grupo',
      inicial: _nomeSugerido(),
      rotuloOk: 'Criar',
    );
    if (nome == null) return;
    setState(() => _criando = true);
    try {
      final String gid =
          await SignalCore().criarGrupo(nome, _selecionados.toList());
      showToast('Grupo criado');
      Get.off<void>(ChatPage(
        id: gid,
        title: nome,
        type: ConversationType.V2TIM_GROUP,
      ));
    } catch (e) {
      showToast(mensagemDeErro(e));
      if (mounted) setState(() => _criando = false);
    }
  }

  Widget _barraBusca() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 8.0),
      child: Container(
        height: 38.0,
        padding: const EdgeInsets.symmetric(horizontal: 10.0),
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F7),
          borderRadius: BorderRadius.circular(10.0),
        ),
        child: Row(
          children: <Widget>[
            const Icon(Icons.search, color: Colors.black45, size: 20.0),
            const SizedBox(width: 8.0),
            Expanded(
              child: TextField(
                controller: _busca,
                onChanged: (String _) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'Buscar contato',
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _linha(Contact c) {
    final bool marcado = _selecionados.contains(c.identifier);
    return InkWell(
      onTap: () => _alternar(c),
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        child: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(6.0),
              child: ImageView(
                img: c.avatar,
                width: 42.0,
                height: 42.0,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Text(
                c.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17.0),
              ),
            ),
            Icon(
              marcado ? Icons.check_circle : Icons.radio_button_unchecked,
              color: marcado ? _verde : Colors.black26,
              size: 24.0,
            ),
          ],
        ),
      ),
    );
  }

  Widget _corpo() {
    if (_carregando) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_contatos.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 32.0),
          child: Text(
            'Você ainda não tem contatos.\nAdicione amigos primeiro para criar um grupo.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54, fontSize: 15.0, height: 1.4),
          ),
        ),
      );
    }
    final List<Contact> lista = _filtrados;
    return Column(
      children: <Widget>[
        _barraBusca(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${_selecionados.length} de $_maximo selecionados',
              style: const TextStyle(color: Colors.black54, fontSize: 13.0),
            ),
          ),
        ),
        Expanded(
          child: lista.isEmpty
              ? const Center(
                  child: Text('Nenhum contato encontrado',
                      style: TextStyle(color: Colors.black54)),
                )
              : ListView.separated(
                  itemCount: lista.length,
                  separatorBuilder: (BuildContext c, int i) =>
                      const Divider(height: 0.5, indent: 70.0),
                  itemBuilder: (BuildContext c, int i) => _linha(lista[i]),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final String rotulo =
        _selecionados.isEmpty ? 'Criar' : 'Criar (${_selecionados.length})';
    return Scaffold(
      backgroundColor: appBarColor,
      appBar: ComMomBar(
        title: 'Criar grupo',
        rightDMActions: <Widget>[
          ComMomButton(
            text: rotulo,
            style: const TextStyle(color: Colors.white),
            width: 78.0,
            margin: const EdgeInsets.only(right: 10.0, top: 10.0, bottom: 10.0),
            radius: 4.0,
            onTap: _criando ? null : _criar,
          ),
        ],
      ),
      body: _corpo(),
    );
  }
}
