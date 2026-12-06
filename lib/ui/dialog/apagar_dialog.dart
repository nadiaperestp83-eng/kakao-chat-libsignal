import 'package:flutter/material.dart';
import 'package:wechat_flutter/core/signal_core.dart';
import 'package:wechat_flutter/im/local_store.dart';
import 'package:wechat_flutter/im/nome_contato.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';

enum EscolhaApagar { paraMim, paraTodos }

const Color _textoEscuro = Color(0xFF1C1C1E);
const Color _vermelho = Color(0xFFFF3B30);
const Color _verde = Color.fromRGBO(8, 191, 98, 1.0);
const Color _divisor = Color(0x1F000000);

/// Caixa de confirmação no estilo do app: "Apagar para mim" ou
/// "Apagar também para [nome]". Devolve null se a pessoa cancelar.
Future<EscolhaApagar?> mostrarDialogoApagar(
  BuildContext context, {
  required String titulo,
  required String texto,
  required String nome,
  bool podeTodos = true,
  String? rotuloTodos,
}) {
  return showDialog<EscolhaApagar>(
    context: context,
    builder: (BuildContext c) {
      Widget linha(String rotulo, Color cor, FontWeight peso,
          EscolhaApagar? valor) {
        return InkWell(
          onTap: () => Navigator.of(c).pop(valor),
          child: Container(
            height: 52.0,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: _divisor, width: 0.5)),
            ),
            child: Text(
              rotulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cor,
                fontSize: 17.0,
                fontWeight: peso,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        );
      }

      return Dialog(
        backgroundColor: Colors.white,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 36.0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20.0, 22.0, 20.0, 16.0),
              child: Column(
                children: <Widget>[
                  Text(
                    titulo,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: _textoEscuro,
                      fontSize: 18.0,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8.0),
                  Text(
                    texto,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black54,
                      fontSize: 14.0,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            linha('Apagar para mim', _textoEscuro, FontWeight.w400,
                EscolhaApagar.paraMim),
            if (podeTodos)
              linha(rotuloTodos ?? 'Apagar também para $nome', _vermelho,
                  FontWeight.w500, EscolhaApagar.paraTodos),
            linha('Cancelar', _verde, FontWeight.w600, null),
          ],
        ),
      );
    },
  );
}

/// Segurar numa mensagem → Apagar. [conversa] é o e-mail da outra pessoa ou,
/// em grupo, o id do grupo. [minha] = a mensagem é minha.
Future<void> apagarMensagemComDialogo(
  BuildContext context, {
  required String conversa,
  required String msgId,
  bool grupo = false,
  bool minha = false,
}) async {
  if (conversa.isEmpty || msgId.isEmpty) return;

  bool podeTodos = true;
  String? rotuloTodos;
  String nome = '';
  if (grupo) {
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(conversa);
    final String eu =
        ((await SharedUtil.instance.getString(Keys.account)) ?? '')
            .trim()
            .toLowerCase();
    podeTodos = g != null && g['ativo'] == true && (minha || g['admin'] == eu);
    rotuloTodos = 'Apagar para todos';
  } else {
    nome = NomeContato.nome(conversa);
  }

  final EscolhaApagar? escolha = await mostrarDialogoApagar(
    context,
    titulo: 'Apagar mensagem?',
    texto: 'Esta ação não pode ser desfeita.',
    nome: nome,
    podeTodos: podeTodos,
    rotuloTodos: rotuloTodos,
  );
  if (escolha == null) return;
  try {
    if (escolha == EscolhaApagar.paraTodos) {
      if (grupo) {
        await SignalCore()
            .apagarMensagensGrupoParaTodos(conversa, <String>[msgId]);
      } else {
        await SignalCore().apagarMensagensParaTodos(conversa, <String>[msgId]);
      }
    } else {
      await SignalCore().apagarMensagensParaMim(conversa, <String>[msgId]);
    }
  } catch (e) {
    showToast(e is StateError
        ? e.message
        : 'Não consegui apagar para todos. Confira a conexão.');
  }
}

/// Segurar numa conversa da lista → Excluir. [aoTerminar] atualiza a lista.
Future<void> apagarConversaComDialogo(
  BuildContext context, {
  required String conversa,
  required VoidCallback aoTerminar,
}) async {
  if (conversa.isEmpty) return;
  final EscolhaApagar? escolha = await mostrarDialogoApagar(
    context,
    titulo: 'Excluir conversa?',
    texto: 'Todo o histórico desta conversa será apagado. '
        'Esta ação não pode ser desfeita.',
    nome: NomeContato.nome(conversa),
  );
  if (escolha == null) return;
  try {
    if (escolha == EscolhaApagar.paraTodos) {
      await SignalCore().apagarConversaParaTodos(conversa);
    } else {
      await SignalCore().apagarConversaParaMim(conversa);
    }
  } catch (e) {
    showToast('Não consegui apagar para todos. Confira a conexão.');
  }
  aoTerminar();
}
