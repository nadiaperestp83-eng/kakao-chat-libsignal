import 'package:flutter/material.dart';
import 'package:wechat_flutter/core/radar_service.dart';
import 'package:wechat_flutter/im/friend_handle.dart';
import 'package:wechat_flutter/im/local_store.dart';
import 'package:wechat_flutter/tools/tr_app.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';
import 'package:wechat_flutter/ui/new_friend_card.dart';
import 'package:wechat_flutter/ui/view/perfil_foto.dart';

/// Radar de amigos: contas cadastradas que ativaram "Aparecer no Radar de
/// amigos" (Configurações → Privacidade). Tocar em Adicionar salva a pessoa
/// direto como contato.
class UserPage extends StatefulWidget {
  @override
  _UserPageState createState() => _UserPageState();
}

class _UserPageState extends State<UserPage> {
  List<RadarPessoa> _pessoas = <RadarPessoa>[];
  final Set<String> _adicionados = <String>{};
  bool _carregando = true;
  bool _erro = false;

  @override
  void initState() {
    super.initState();
    RadarService.instance.carregar();
    _carregar();
  }

  Set<String> _contatosAtuais() {
    final Set<String> ids = <String>{};
    for (final Map<String, dynamic> c in SignalLocalStore.getContacts()) {
      final dynamic phone = c['phone'];
      if (phone is String && phone.isNotEmpty && !phone.startsWith('self:')) {
        ids.add(phone);
      }
    }
    return ids;
  }

  Future<void> _carregar() async {
    if (mounted) setState(() => _erro = false);
    try {
      final List<RadarPessoa> lista = await RadarService.instance.sugestoes();
      _adicionados
        ..clear()
        ..addAll(_contatosAtuais());
      if (!mounted) return;
      setState(() {
        _pessoas = lista;
        _carregando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _erro = true;
        _carregando = false;
      });
    }
  }

  /// "na***@gmail.com": mostra só o começo do e-mail.
  String _mascarar(String id) {
    final int i = id.indexOf('@');
    if (i <= 0) return id;
    final String usuario = id.substring(0, i);
    final String dominio = id.substring(i);
    final String inicio =
        usuario.length <= 2 ? usuario.substring(0, 1) : usuario.substring(0, 2);
    return '$inicio***$dominio';
  }

  void _adicionar(RadarPessoa p) {
    addFriend(
      p.id,
      context,
      name: p.nome,
      suCc: (bool ok) {
        if (ok && mounted) setState(() => _adicionados.add(p.id));
      },
    );
  }

  Widget _mensagem(String texto) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: <Widget>[
        SizedBox(height: 120.0),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 32.0),
          child: Text(
            texto,
            textAlign: TextAlign.center,
            style: TextStyle(color: mainTextColor, fontSize: 15.0, height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _corpo() {
    if (_carregando) return LoadingView(isStr: false);
    if (_erro) {
      return _mensagem(trApp(
          'Não consegui carregar o Radar.\nPuxe a tela para tentar de novo.',
          en: 'Could not load the Radar.\nPull down to try again.'));
    }
    if (_pessoas.isEmpty) {
      return _mensagem(trApp(
          'Ninguém no Radar por enquanto.\nPeça para seus amigos ativarem "Aparecer no Radar de amigos" em Configurações → Privacidade.',
          en: 'Nobody on the Radar yet.\nAsk your friends to turn on "Show me on Friends Radar" in Settings → Privacy.'));
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: _pessoas.length,
      itemBuilder: (BuildContext context, int index) {
        final RadarPessoa p = _pessoas[index];
        final String mascarado = _mascarar(p.id);
        return NewFriendCard(
          img: urlDePerfil(p.id),
          name: p.nome ?? mascarado,
          subtitle: p.nome == null ? null : mascarado,
          isAdd: _adicionados.contains(p.id),
          onTap: () => _adicionar(p),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appBarColor,
      appBar: ComMomBar(
          title: trApp('Radar de amigos', en: 'Friends Radar', zh: '雷达加朋友')),
      body: RefreshIndicator(onRefresh: _carregar, child: _corpo()),
    );
  }
}
