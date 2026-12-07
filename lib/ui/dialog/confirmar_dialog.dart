import 'package:flutter/material.dart';

const Color _textoEscuro = Color(0xFF1C1C1E);
const Color _vermelho = Color(0xFFFF3B30);
const Color _verde = Color.fromRGBO(8, 191, 98, 1.0);
const Color _divisor = Color(0x1F000000);

/// Mensagem amigável para mostrar num aviso (toast).
String mensagemDeErro(Object e) {
  if (e is StateError) return e.message;
  return 'Não consegui concluir. Confira a conexão.';
}

Widget _caixa(String titulo, String? texto, Widget? meio, List<Widget> linhas) {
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
              if (texto != null) ...<Widget>[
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
              if (meio != null) ...<Widget>[
                const SizedBox(height: 14.0),
                meio,
              ],
            ],
          ),
        ),
        ...linhas,
      ],
    ),
  );
}

Widget _linha(String rotulo, Color cor, FontWeight peso, VoidCallback aoTocar) {
  return InkWell(
    onTap: aoTocar,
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

/// Confirmação simples no estilo do app. true = confirmou.
Future<bool> confirmarDialogo(
  BuildContext context, {
  required String titulo,
  required String texto,
  required String rotuloOk,
  bool destrutivo = false,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext c) => _caixa(titulo, texto, null, <Widget>[
      _linha(rotuloOk, destrutivo ? _vermelho : _verde, FontWeight.w600,
          () => Navigator.of(c).pop(true)),
      _linha('Cancelar', _textoEscuro, FontWeight.w400,
          () => Navigator.of(c).pop(false)),
    ]),
  );
  return ok == true;
}

/// Pede um texto (nome do grupo). Devolve o texto sem espaços nas pontas,
/// ou null se cancelar.
Future<String?> pedirTextoDialogo(
  BuildContext context, {
  required String titulo,
  required String dica,
  String inicial = '',
  required String rotuloOk,
  int maxLength = 40,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext c) => _CaixaTexto(
      titulo: titulo,
      dica: dica,
      inicial: inicial,
      rotuloOk: rotuloOk,
      maxLength: maxLength,
    ),
  );
}

class _CaixaTexto extends StatefulWidget {
  const _CaixaTexto({
    required this.titulo,
    required this.dica,
    required this.inicial,
    required this.rotuloOk,
    required this.maxLength,
  });

  final String titulo;
  final String dica;
  final String inicial;
  final String rotuloOk;
  final int maxLength;

  @override
  State<_CaixaTexto> createState() => _CaixaTextoState();
}

class _CaixaTextoState extends State<_CaixaTexto> {
  late final TextEditingController _c;

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: widget.inicial);
    _c.selection =
        TextSelection(baseOffset: 0, extentOffset: widget.inicial.length);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _confirmar() {
    final String t = _c.text.trim();
    if (t.isEmpty) return;
    Navigator.of(context).pop(t);
  }

  @override
  Widget build(BuildContext context) {
    return _caixa(
      widget.titulo,
      null,
      TextField(
        controller: _c,
        autofocus: true,
        maxLength: widget.maxLength,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (_) => _confirmar(),
        decoration: InputDecoration(
          hintText: widget.dica,
          counterText: '',
          filled: true,
          fillColor: const Color(0xFFF2F2F7),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12.0, vertical: 12.0),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10.0),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      <Widget>[
        _linha(widget.rotuloOk, _verde, FontWeight.w600, _confirmar),
        _linha('Cancelar', _textoEscuro, FontWeight.w400,
            () => Navigator.of(context).pop()),
      ],
    );
  }
}
