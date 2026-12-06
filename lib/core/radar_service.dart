import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';

/// Uma pessoa sugerida no Radar de amigos.
class RadarPessoa {
  final String id; // e-mail
  final String? nome;

  const RadarPessoa(this.id, this.nome);
}

/// Radar de amigos: lista contas cadastradas que escolheram aparecer.
/// A escolha fica na coluna `signal_accounts.aparece_no_radar`
/// (padrão: desligado).
class RadarService {
  RadarService._();
  static final RadarService instance = RadarService._();

  static const String _chavePref = 'aparecerNoRadar';
  static const int _limite = 100;

  /// true = eu apareço no Radar dos outros.
  final ValueNotifier<bool> aparecer = ValueNotifier<bool>(false);

  SupabaseClient get _supabase => Supabase.instance.client;

  Future<String> _meuId() async {
    final String? conta = await SharedUtil.instance.getString(Keys.account);
    return (conta ?? '').trim().toLowerCase();
  }

  /// Lê a minha escolha (aparelho primeiro, depois confirma no servidor).
  Future<void> carregar() async {
    aparecer.value = await SharedUtil.instance.getBoolean(_chavePref);
    final String id = await _meuId();
    if (id.isEmpty) return;
    try {
      final dynamic linha = await _supabase
          .from('signal_accounts')
          .select('aparece_no_radar')
          .eq('phone', id)
          .maybeSingle();
      if (linha is Map) {
        final dynamic v = linha['aparece_no_radar'];
        if (v is bool) {
          aparecer.value = v;
          await SharedUtil.instance.saveBoolean(_chavePref, v);
        }
      }
    } catch (e) {
      debugPrint('[RadarService] não consegui ler a opção: $e');
    }
  }

  /// Liga/desliga a minha aparição. Lança exceção se o servidor recusar.
  Future<void> definir(bool valor) async {
    final String id = await _meuId();
    if (id.isEmpty) throw StateError('Sessão inválida');
    final bool antigo = aparecer.value;
    aparecer.value = valor;
    try {
      await _supabase.from('signal_accounts').upsert(<String, dynamic>{
        'phone': id,
        'aparece_no_radar': valor,
      });
      await SharedUtil.instance.saveBoolean(_chavePref, valor);
    } catch (e) {
      aparecer.value = antigo;
      rethrow;
    }
  }

  /// Contas que ativaram o Radar (sem eu mesmo), as mais recentes primeiro.
  Future<List<RadarPessoa>> sugestoes() async {
    final String meuId = await _meuId();
    final dynamic linhas = await _supabase
        .from('signal_accounts')
        .select('phone, display_name')
        .eq('aparece_no_radar', true)
        .neq('phone', meuId)
        .order('updated_at', ascending: false)
        .limit(_limite);

    final List<RadarPessoa> lista = <RadarPessoa>[];
    for (final dynamic l in (linhas as List<dynamic>)) {
      final Map<dynamic, dynamic> m = l as Map<dynamic, dynamic>;
      final String? phone = m['phone'] as String?;
      if (phone == null || phone.isEmpty) continue;
      final String? nome = (m['display_name'] as String?)?.trim();
      lista.add(RadarPessoa(phone, (nome == null || nome.isEmpty) ? null : nome));
    }
    return lista;
  }
}
