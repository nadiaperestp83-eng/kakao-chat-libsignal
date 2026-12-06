import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wechat_flutter/core/signal_core.dart';
import 'package:wechat_flutter/im/local_store.dart';
import 'package:wechat_flutter/im/model/contacts.dart';
import 'package:wechat_flutter/im/nome_contato.dart';
import 'package:wechat_flutter/tools/event/im_event.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';
import 'package:wechat_flutter/ui/dialog/confirmar_dialog.dart';

/// Informações do grupo: nome, membros, adicionar/remover (só o admin) e sair.
class GrupoInfoPage extends StatefulWidget {
  const GrupoInfoPage(this.gid, {Key? key}) : super(key: key);

  final String gid;

  @override
  State<GrupoInfoPage> createState() => _GrupoInfoPageState();
}

class _GrupoInfoPageState extends State<GrupoInfoPage> {
  static const Color _verde = Color.fromRGBO(8, 191, 98, 1.0);
  static const Color _vermelho = Color(0xFFFF3B30);

  Map<String, dynamic>? _g;
  String _eu = '';
  bool _ocupado = false;
  StreamSubscription<dynamic>? _sub;

  @override
  void initState() {
    super.initState();
    _ler();
    SharedUtil.instance.getString(Keys.account).then((String? v) {
      if (mounted) setState(() => _eu = (v ?? '').trim().toLowerCase());
    });
    _sub = eventBusNewMsg.listen((EventBusNewMsg e) {
      if (e.covId == widget.gid) _ler();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _ler() {
    if (mounted) setState(() => _g = SignalLocalStore.getGroup(widget.gid));
  }

  bool get _souAdmin => _g != null && _g!['admin'] == _eu;
  bool get _ativo => _g != null && _g!['ativo'] == true;

  List<String> get _membros =>
      ((_g?['members'] as List?) ?? <dynamic>[]).whereType<String>().toList();

  Future<void> _executar(Future<void> Function() acao) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await acao();
    } catch (e) {
      showToast(mensagemDeErro(e));
    }
    if (mounted) setState(() => _ocupado = false);
  }

  Future<void> _renomear() async {
    if (!_souAdmin || !_ativo) return;
    final String? nome = await pedirTextoDialogo(
      context,
      titulo: 'Nome do grupo',
      dica: 'Digite o nome do grupo',
      inicial: (_g!['name'] as String?) ?? '',
      rotuloOk: 'Salvar',
    );
    if (nome == null || nome == _g!['name']) return;
    await _executar(
        () => SignalCore().atualizarGrupo(widget.gid, novoNome: nome));
  }

  Future<void> _adicionar() async {
    final List<String> atuais = _membros;
    final int vagas = SignalCore.limiteGrupo - atuais.length;
    if (vagas <= 0) {
      showToast('O grupo já tem ${SignalCore.limiteGrupo} pessoas.');
      return;
    }
    final List<String>? novos = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute<List<String>>(
        builder: (BuildContext c) => _AdicionarMembrosPage(atuais, vagas),
      ),
    );
    if (novos == null || novos.isEmpty) return;
    await _executar(() => SignalCore()
        .atualizarGrupo(widget.gid, novosMembros: <String>[...atuais, ...novos]));
  }

  Future<void> _remover(String membro) async {
    final bool ok = await confirmarDialogo(
      context,
      titulo: 'Remover ${NomeContato.nome(membro)}?',
      texto: 'Essa pessoa deixará de receber mensagens do grupo.',
      rotuloOk: 'Remover',
      destrutivo: true,
    );
    if (!ok) return;
    await _executar(() => SignalCore().atualizarGrupo(widget.gid,
        novosMembros: _membros.where((String m) => m != membro).toList()));
  }

  Future<void> _sair() async {
    final bool ok = await confirmarDialogo(
      context,
      titulo: _ativo ? 'Sair do grupo?' : 'Excluir grupo?',
      texto: _ativo
          ? 'Você deixará de receber mensagens deste grupo e o histórico será apagado daqui.'
          : 'O histórico deste grupo será apagado daqui.',
      rotuloOk: _ativo ? 'Sair' : 'Excluir',
      destrutivo: true,
    );
    if (!ok) return;
    await _executar(() async {
      await SignalCore().sairDoGrupo(widget.gid);
      if (mounted) {
        Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
      }
    });
  }

  Widget _cartao(List<Widget> filhos) {
    return Container(
      margin: const EdgeInsets.only(top: 12.0),
      color: Colors.white,
      child: Column(children: filhos),
    );
  }

  Widget _cabecalho() {
    final int total = _membros.length;
    return _cartao(<Widget>[
      InkWell(
        onTap: (_souAdmin && _ativo) ? _renomear : null,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            children: <Widget>[
              Container(
                width: 56.0,
                height: 56.0,
                decoration: BoxDecoration(
                  color: const Color(0xFF34C759),
                  borderRadius: BorderRadius.circular(13.0),
                ),
                child: const Icon(Icons.group, color: Colors.white, size: 32.0),
              ),
              const SizedBox(width: 14.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      (_g!['name'] as String?) ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 19.0, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3.0),
                    Text(
                      '$total de ${SignalCore.limiteGrupo} membros',
                      style: const TextStyle(
                          color: Colors.black54, fontSize: 13.0),
                    ),
                  ],
                ),
              ),
              if (_souAdmin && _ativo)
                const Icon(Icons.edit, color: Colors.black38, size: 20.0),
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _linhaMembro(String m) {
    final bool eu = m == _eu;
    final bool admin = m == _g!['admin'];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(6.0),
            child: ImageView(
              img: 'perfil:$m',
              width: 42.0,
              height: 42.0,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 12.0),
          Expanded(
            child: Text(
              eu ? 'Você' : NomeContato.nome(m),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17.0),
            ),
          ),
          if (admin)
            const Text('Administrador',
                style: TextStyle(color: _verde, fontSize: 13.0)),
          if (_souAdmin && _ativo && !eu)
            IconButton(
              icon: const Icon(Icons.remove_circle_outline, color: _vermelho),
              tooltip: 'Remover',
              onPressed: () => _remover(m),
            ),
        ],
      ),
    );
  }

  Widget _botao(String rotulo, IconData icone, Color cor, VoidCallback aoTocar) {
    return InkWell(
      onTap: _ocupado ? null : aoTocar,
      child: Container(
        height: 52.0,
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Row(
          children: <Widget>[
            Icon(icone, color: cor, size: 24.0),
            const SizedBox(width: 14.0),
            Text(rotulo, style: TextStyle(color: cor, fontSize: 17.0)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_g == null) {
      return Scaffold(
        backgroundColor: appBarColor,
        appBar: ComMomBar(title: 'Informações do grupo'),
        body: const Center(child: Text('Grupo não encontrado')),
      );
    }
    final List<String> membros = _membros;
    return Scaffold(
      backgroundColor: appBarColor,
      appBar: ComMomBar(title: 'Informações do grupo'),
      body: ListView(
        children: <Widget>[
          _cabecalho(),
          if (!_ativo)
            Container(
              margin: const EdgeInsets.only(top: 12.0),
              padding: const EdgeInsets.all(14.0),
              color: Colors.white,
              child: const Text(
                'Você não faz mais parte deste grupo.',
                style: TextStyle(color: _vermelho, fontSize: 15.0),
              ),
            ),
          _cartao(<Widget>[
            ...membros.map(_linhaMembro),
            if (_souAdmin && _ativo)
              _botao('Adicionar membros', Icons.person_add_alt_1, _verde,
                  _adicionar),
          ]),
          _cartao(<Widget>[
            _botao(_ativo ? 'Sair do grupo' : 'Excluir grupo',
                Icons.exit_to_app, _vermelho, _sair),
          ]),
          const SizedBox(height: 24.0),
        ],
      ),
    );
  }
}

/// Escolhe contatos que ainda não estão no grupo.
class _AdicionarMembrosPage extends StatefulWidget {
  const _AdicionarMembrosPage(this.jaNoGrupo, this.vagas);

  final List<String> jaNoGrupo;
  final int vagas;

  @override
  State<_AdicionarMembrosPage> createState() => _AdicionarMembrosPageState();
}

class _AdicionarMembrosPageState extends State<_AdicionarMembrosPage> {
  static const Color _verde = Color.fromRGBO(8, 191, 98, 1.0);

  final List<Contact> _contatos = <Contact>[];
  final Set<String> _sel = <String>{};
  bool _carregando = true;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    try {
      final List<Contact> lista = await ContactsPageData().listFriend();
      lista.sort((Contact a, Contact b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      _contatos
        ..clear()
        ..addAll(lista
            .where((Contact c) => !widget.jaNoGrupo.contains(c.identifier)));
    } catch (_) {}
    if (mounted) setState(() => _carregando = false);
  }

  void _alternar(Contact c) {
    setState(() {
      if (_sel.contains(c.identifier)) {
        _sel.remove(c.identifier);
      } else if (_sel.length >= widget.vagas) {
        showToast('Só cabem mais ${widget.vagas} pessoas no grupo.');
      } else {
        _sel.add(c.identifier);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appBarColor,
      appBar: ComMomBar(
        title: 'Adicionar membros',
        rightDMActions: <Widget>[
          ComMomButton(
            text: _sel.isEmpty ? 'Adicionar' : 'Adicionar (${_sel.length})',
            style: const TextStyle(color: Colors.white),
            width: 110.0,
            margin: const EdgeInsets.only(right: 10.0, top: 10.0, bottom: 10.0),
            radius: 4.0,
            onTap: _sel.isEmpty
                ? null
                : () => Navigator.of(context).pop(_sel.toList()),
          ),
        ],
      ),
      body: _carregando
          ? const Center(child: CircularProgressIndicator())
          : _contatos.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 32.0),
                    child: Text(
                      'Nenhum contato disponível para adicionar.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black54, fontSize: 15.0),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: _contatos.length,
                  separatorBuilder: (BuildContext c, int i) =>
                      const Divider(height: 0.5, indent: 70.0),
                  itemBuilder: (BuildContext c, int i) {
                    final Contact ct = _contatos[i];
                    final bool marcado = _sel.contains(ct.identifier);
                    return InkWell(
                      onTap: () => _alternar(ct),
                      child: Container(
                        color: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16.0, vertical: 8.0),
                        child: Row(
                          children: <Widget>[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6.0),
                              child: ImageView(
                                img: ct.avatar,
                                width: 42.0,
                                height: 42.0,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 12.0),
                            Expanded(
                              child: Text(ct.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 17.0)),
                            ),
                            Icon(
                              marcado
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              color: marcado ? _verde : Colors.black26,
                              size: 24.0,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
