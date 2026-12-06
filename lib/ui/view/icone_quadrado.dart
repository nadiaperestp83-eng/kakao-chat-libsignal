import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Ícone próprio do app: quadrado arredondado colorido com glifo branco.
/// Substitui os PNGs do fork (Novos amigos e Grupos na aba Contatos).
class IconeQuadrado extends StatelessWidget {
  const IconeQuadrado({
    Key? key,
    required this.icone,
    required this.cor,
    this.tamanho = 42.0,
  }) : super(key: key);

  final IconData icone;
  final Color cor;
  final double tamanho;

  static const Color laranja = Color(0xFFFF9500);
  static const Color verde = Color(0xFF34C759);

  /// Converte avatares do tipo 'icone:nome' no widget; null se não for.
  static Widget? deAvatar(String avatar, double tamanho) {
    switch (avatar) {
      case 'icone:novos_amigos':
        return IconeQuadrado(
          icone: CupertinoIcons.person_crop_circle_badge_plus,
          cor: laranja,
          tamanho: tamanho,
        );
      case 'icone:grupos':
        return IconeQuadrado(
          icone: CupertinoIcons.person_3_fill,
          cor: verde,
          tamanho: tamanho,
        );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: tamanho,
      height: tamanho,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cor,
        borderRadius: BorderRadius.circular(tamanho * 0.24),
      ),
      child: Icon(icone, color: Colors.white, size: tamanho * 0.62),
    );
  }
}
