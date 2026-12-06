import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import 'package:tencent_cloud_chat_sdk/enum/message_elem_type.dart';
import 'package:wechat_flutter/core/call_service.dart';
import 'package:wechat_flutter/core/moments_service.dart';
import 'package:wechat_flutter/core/profile_service.dart';
import 'package:wechat_flutter/core/session_healing.dart';
import 'package:wechat_flutter/im/local_store.dart';
import 'package:wechat_flutter/im/nome_contato.dart';
import 'package:wechat_flutter/tools/event/im_event.dart';

/// Resultado de cifrar algo na sessão Signal sem enviar pela caixa de correio
/// (usado pelos Momentos, que viajam por Realtime Broadcast).
class CanalCifrado {
  final String payload; // base64
  final int tipo;
  const CanalCifrado(this.payload, this.tipo);
}

class MensagemDescriptografada {
  final String remetente;
  final String texto;
  final DateTime timestamp;

  MensagemDescriptografada({
    required this.remetente,
    required this.texto,
    required this.timestamp,
  });
}

/// Status de mensagem enviada (guardado em 'status' no Hive):
///   1 = enviando, 2 = enviada ao servidor (1 visto cinza),
///   6 = entregue no aparelho do destinatário (2 vistos cinza),
///   7 = lida (2 vistos azuis), 3/4 = falha.
class StatusMensagem {
  static const int enviando = 1;
  static const int enviada = 2;
  static const int entregue = 6;
  static const int lida = 7;
}

class SignalCore {
  static final SignalCore _instance = SignalCore._internal();
  factory SignalCore() => _instance;
  SignalCore._internal();

  static const String _nomeCofre = 'signal_keys';
  static const int _minimoPreKeys = 30;
  static const int _lotePreKeys = 70;

  bool _inicializado = false;
  RealtimeChannel? _canal;
  String _meuUserId = '';

  late IdentityKeyPair _identityKeyPair;
  late int _registrationId;
  late SignedPreKeyRecord _signedPreKey;

  late InMemorySessionStore _sessionStore;
  late InMemoryPreKeyStore _preKeyStore;
  late InMemorySignedPreKeyStore _signedPreKeyStore;
  late InMemoryIdentityKeyStore _identityKeyStore;

  // Persistência das chaves no aparelho (sem isso, ao fechar o app as chaves
  // se perdiam e mensagens recebidas com o app fechado não abriam).
  Box<String>? _cofre;
  final Set<String> _remotos = <String>{};
  final Set<int> _preKeyIds = <int>{};
  final Set<int> _preKeysEnviadas = <int>{};
  int _proximoPreKeyId = 1;

  final Set<String> _sessoesEstabelecidas = {};

  /// Fila única: criptografar/descriptografar mexe no estado das sessões,
  /// então tudo roda um de cada vez (evita corrida entre envio e recebimento).
  Future<void> _fila = Future<void>.value();
  final Set<String> _linhasVistas = <String>{};

  final StreamController<MensagemDescriptografada> _streamController =
      StreamController<MensagemDescriptografada>.broadcast();

  Stream<MensagemDescriptografada> get mensagensRecebidas =>
      _streamController.stream;
  bool get estaInicializado => _inicializado;
  String get meuUserId => _meuUserId;

  SupabaseClient get _supabase => Supabase.instance.client;

  Future<T> _serializar<T>(Future<T> Function() tarefa) {
    final Completer<T> completer = Completer<T>();
    _fila = _fila.then((_) async {
      try {
        completer.complete(await tarefa());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  // ------------------------------------------------------------ inicialização

  String _k(String nome) => '$_meuUserId:$nome';

  void _criarStoresVazios() {
    _sessionStore = InMemorySessionStore();
    _preKeyStore = InMemoryPreKeyStore();
    _signedPreKeyStore = InMemorySignedPreKeyStore();
    _remotos.clear();
    _preKeyIds.clear();
    _preKeysEnviadas.clear();
    _proximoPreKeyId = 1;
  }

  Future<void> inicializarCasulo({required String meuUserId}) async {
    if (_inicializado) return;
    _meuUserId = meuUserId;
    _sessoesEstabelecidas.clear();
    _linhasVistas.clear();
    _fila = Future<void>.value();

    _cofre = await Hive.openBox<String>(_nomeCofre);

    // Reaproveita as chaves guardadas neste aparelho; só gera novas na
    // primeira vez (ou se o cofre estiver corrompido).
    _criarStoresVazios();
    final bool restaurado = await _restaurarEstado();
    if (!restaurado) {
      _criarStoresVazios();
      await _gerarChavesNovas();
    }

    await _publicarMeuBundle(primeiraVez: !restaurado);
    _escutarMensagensEntrantes();
    await verificarMensagensPendentes();

    _inicializado = true;
    // Momentos efêmeros (Broadcast + Hive local).
    unawaited(MomentsService.instance.iniciar(meuUserId));
    // Autorrecuperação de sessão (sinalização volátil).
    unawaited(SessionHealing.instance.iniciar(meuUserId));
  }

  Future<void> _gerarChavesNovas() async {
    _identityKeyPair = generateIdentityKeyPair();
    _registrationId = generateRegistrationId(false);
    _identityKeyStore =
        InMemoryIdentityKeyStore(_identityKeyPair, _registrationId);

    _signedPreKey = generateSignedPreKey(_identityKeyPair, 0);
    await _signedPreKeyStore.storeSignedPreKey(_signedPreKey.id, _signedPreKey);

    await _gerarPreKeys(100);

    final cofre = _cofre!;
    await cofre.put(
        _k('identity'), base64Encode(_identityKeyPair.serialize()));
    await cofre.put(_k('regid'), _registrationId.toString());
    await cofre.put(_k('signed'), base64Encode(_signedPreKey.serialize()));
    await _persistirEstado();
  }

  Future<void> _gerarPreKeys(int quantidade) async {
    final int inicio = _proximoPreKeyId < 1 ? 1 : _proximoPreKeyId;
    final novas = generatePreKeys(inicio, quantidade);
    for (final p in novas) {
      await _preKeyStore.storePreKey(p.id, p);
      _preKeyIds.add(p.id);
    }
    _proximoPreKeyId = inicio + quantidade;
  }

  /// Lê as chaves/sessões salvas. Retorna false se não há nada (ou se falhar).
  Future<bool> _restaurarEstado() async {
    final cofre = _cofre!;
    final String? identidade = cofre.get(_k('identity'));
    final String? regId = cofre.get(_k('regid'));
    final String? assinada = cofre.get(_k('signed'));
    if (identidade == null || regId == null || assinada == null) return false;

    try {
      _identityKeyPair =
          IdentityKeyPair.fromSerialized(base64Decode(identidade));
      _registrationId = int.parse(regId);
      _identityKeyStore =
          InMemoryIdentityKeyStore(_identityKeyPair, _registrationId);

      _signedPreKey = SignedPreKeyRecord.fromSerialized(base64Decode(assinada));
      await _signedPreKeyStore.storeSignedPreKey(
          _signedPreKey.id, _signedPreKey);

      final Map<String, dynamic> prekeys =
          (jsonDecode(cofre.get(_k('prekeys')) ?? '{}') as Map)
              .cast<String, dynamic>();
      for (final e in prekeys.entries) {
        final int id = int.parse(e.key);
        await _preKeyStore.storePreKey(
            id, PreKeyRecord.fromBuffer(base64Decode(e.value as String)));
        _preKeyIds.add(id);
      }

      _preKeysEnviadas.addAll(
          ((jsonDecode(cofre.get(_k('enviadas')) ?? '[]')) as List)
              .map((e) => (e as num).toInt()));
      _proximoPreKeyId =
          int.tryParse(cofre.get(_k('proximoPreKeyId')) ?? '') ?? 1;

      _remotos.addAll(((jsonDecode(cofre.get(_k('remotos')) ?? '[]')) as List)
          .cast<String>());

      final Map<String, dynamic> sessoes =
          (jsonDecode(cofre.get(_k('sessoes')) ?? '{}') as Map)
              .cast<String, dynamic>();
      for (final e in sessoes.entries) {
        await _sessionStore.storeSession(
          SignalProtocolAddress(e.key, 1),
          SessionRecord.fromSerialized(base64Decode(e.value as String)),
        );
      }

      final Map<String, dynamic> identidades =
          (jsonDecode(cofre.get(_k('identidades')) ?? '{}') as Map)
              .cast<String, dynamic>();
      for (final e in identidades.entries) {
        await _identityKeyStore.saveIdentity(
          SignalProtocolAddress(e.key, 1),
          IdentityKey.fromBytes(base64Decode(e.value as String), 0),
        );
      }
      return true;
    } catch (e) {
      print('Cofre de chaves ilegível, gerando chaves novas: $e');
      return false;
    }
  }

  /// Grava no aparelho o estado atual (sessões, identidades, prekeys).
  /// Chamado ANTES de enviar e ANTES de apagar a mensagem do servidor, pra
  /// nunca perder o avanço do ratchet se o app fechar no meio.
  Future<void> _persistirEstado() async {
    final cofre = _cofre;
    if (cofre == null) return;

    final Map<String, String> sessoes = <String, String>{};
    final Map<String, String> identidades = <String, String>{};
    for (final String r in _remotos) {
      final address = SignalProtocolAddress(r, 1);
      if (await _sessionStore.containsSession(address)) {
        final registro = await _sessionStore.loadSession(address);
        sessoes[r] = base64Encode(registro.serialize());
      }
      final identidade = await _identityKeyStore.getIdentity(address);
      if (identidade != null) {
        identidades[r] = base64Encode(identidade.serialize());
      }
    }

    // One-time prekeys que ainda existem (as usadas foram removidas pela lib).
    final Map<String, String> prekeys = <String, String>{};
    final List<int> restantes = <int>[];
    for (final int id in _preKeyIds) {
      if (await _preKeyStore.containsPreKey(id)) {
        final registro = await _preKeyStore.loadPreKey(id);
        prekeys['$id'] = base64Encode(registro.serialize());
        restantes.add(id);
      }
    }
    _preKeyIds
      ..clear()
      ..addAll(restantes);

    await cofre.putAll(<String, String>{
      _k('sessoes'): jsonEncode(sessoes),
      _k('identidades'): jsonEncode(identidades),
      _k('prekeys'): jsonEncode(prekeys),
      _k('enviadas'): jsonEncode(_preKeysEnviadas.toList()),
      _k('proximoPreKeyId'): _proximoPreKeyId.toString(),
      _k('remotos'): jsonEncode(_remotos.toList()),
    });
  }

  Future<void> encerrarCasulo() async {
    await MomentsService.instance.parar();
    await SessionHealing.instance.parar();
    final canal = _canal;
    _canal = null;
    if (canal != null) {
      try {
        await _supabase.removeChannel(canal);
      } catch (_) {}
    }
    _inicializado = false;
  }

  Future<void> reconectarSeNecessario() async {
    if (!_inicializado || _meuUserId.isEmpty) return;
    try {
      _escutarMensagensEntrantes();
      await verificarMensagensPendentes();
      await MomentsService.instance.reconectar();
      await SessionHealing.instance.reconectar();
    } catch (e) {
      print('Erro ao reconectar o Casulo: $e');
    }
  }

  /// Busca na caixa de correio (Supabase) o que chegou enquanto o app
  /// estava fechado e processa em ordem.
  Future<void> verificarMensagensPendentes() async {
    if (_meuUserId.isEmpty) return;
    try {
      final linhas = await _supabase
          .from('signal_chat_messages')
          .select()
          .eq('recipient_id', _meuUserId)
          .order('created_at', ascending: true);
      for (final l in (linhas as List)) {
        _enfileirar(Map<String, dynamic>.from(l as Map));
      }
      await _fila;
    } catch (e) {
      print('Erro ao verificar mensagens pendentes: $e');
    }
  }

  Future<void> _publicarMeuBundle({required bool primeiraVez}) async {
    await _supabase.from('signal_bundles').upsert({
      'user_id': _meuUserId,
      'registration_id': _registrationId,
      'identity_key':
          base64Encode(_identityKeyPair.getPublicKey().serialize()),
      'signed_pre_key_id': _signedPreKey.id,
      'signed_pre_key_public':
          base64Encode(_signedPreKey.getKeyPair().publicKey.serialize()),
      'signed_pre_key_signature': base64Encode(_signedPreKey.signature),
    }, onConflict: 'user_id');

    if (primeiraVez) {
      // Chaves novas: as prekeys antigas do servidor não servem mais.
      await _supabase.from('signal_prekeys').delete().eq('user_id', _meuUserId);
      _preKeysEnviadas.clear();
    } else {
      // Chaves reaproveitadas: só repõe se o estoque do servidor baixou.
      final restantes = await _supabase
          .from('signal_prekeys')
          .select('pre_key_id')
          .eq('user_id', _meuUserId);
      if ((restantes as List).length < _minimoPreKeys) {
        await _gerarPreKeys(_lotePreKeys);
      }
    }

    await _enviarPreKeysNovas();
    await _persistirEstado();
  }

  /// Sobe só as prekeys que nunca foram enviadas (as já usadas por outros não
  /// voltam pro servidor, pra uma mesma prekey nunca ser usada duas vezes).
  Future<void> _enviarPreKeysNovas() async {
    final List<Map<String, dynamic>> linhas = <Map<String, dynamic>>[];
    final List<int> ids = <int>[];
    for (final int id in _preKeyIds) {
      if (_preKeysEnviadas.contains(id)) continue;
      if (!await _preKeyStore.containsPreKey(id)) continue;
      final registro = await _preKeyStore.loadPreKey(id);
      linhas.add(<String, dynamic>{
        'user_id': _meuUserId,
        'pre_key_id': id,
        'pre_key_public':
            base64Encode(registro.getKeyPair().publicKey.serialize()),
      });
      ids.add(id);
    }
    if (linhas.isEmpty) return;
    await _supabase.from('signal_prekeys').insert(linhas);
    _preKeysEnviadas.addAll(ids);
  }

  void _escutarMensagensEntrantes() {
    final antigo = _canal;
    if (antigo != null) {
      _supabase.removeChannel(antigo);
    }
    // O RLS já entrega só as linhas em que sou o destinatário.
    _canal = _supabase
        .channel('signal_chat_inbox')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'signal_chat_messages',
          callback: (PostgresChangePayload payload) {
            final Map<String, dynamic> linha =
                Map<String, dynamic>.from(payload.newRecord);
            if (linha['recipient_id'] == _meuUserId) {
              _enfileirar(linha);
            }
          },
        )
        .subscribe();
  }

  void _enfileirar(Map<String, dynamic> linha) {
    final String? id = linha['id']?.toString();
    if (id == null || _linhasVistas.contains(id)) return;
    _linhasVistas.add(id);
    _serializar<void>(() => _processarLinha(linha)).catchError((Object e) {
      print('Erro ao processar linha $id: $e');
    });
  }

  // ------------------------------------------------------------------ sessão

  String _chaveEmBase64(IdentityKey k) => base64Encode(k.serialize());

  Future<void> _garantirSessao(String userId) async {
    final address = SignalProtocolAddress(userId, 1);

    final bundleRow = await _supabase
        .from('signal_bundles')
        .select()
        .eq('user_id', userId)
        .maybeSingle();

    if (bundleRow == null) {
      throw StateError('Usuário $userId ainda não publicou um bundle de chaves.');
    }

    final identityKey = IdentityKey(
        Curve.decodePoint(base64Decode(bundleRow['identity_key']), 0));

    if (await _sessionStore.containsSession(address)) {
      final conhecida = await _identityKeyStore.getIdentity(address);
      if (conhecida != null &&
          _chaveEmBase64(conhecida) == _chaveEmBase64(identityKey)) {
        _sessoesEstabelecidas.add(userId);
        _remotos.add(userId);
        return;
      }
      // O outro lado trocou de chaves (reinstalou o app): descarta a sessão
      // antiga e aceita a nova identidade.
      await _sessionStore.deleteSession(address);
      await _identityKeyStore.saveIdentity(address, identityKey);
      _sessoesEstabelecidas.remove(userId);
    }

    // Sem sessão (ex.: acabei de descartá-la para renegociar): se a pessoa
    // trocou de chaves, aceita a identidade nova que ela publicou.
    // Contato novo não tem identidade guardada: dependendo da versão da
    // biblioteca a leitura devolve null ou lança erro, então protege a leitura.
    IdentityKey? conhecidaSemSessao;
    try {
      conhecidaSemSessao = await _identityKeyStore.getIdentity(address);
    } catch (_) {
      conhecidaSemSessao = null;
    }
    if (conhecidaSemSessao != null &&
        _chaveEmBase64(conhecidaSemSessao) != _chaveEmBase64(identityKey)) {
      await _identityKeyStore.saveIdentity(address, identityKey);
    }

    final preKeyResult = await _supabase
        .rpc('consume_one_time_prekey', params: {'target_user_id': userId});

    if (preKeyResult is! List || preKeyResult.isEmpty) {
      throw StateError(
          'Usuário $userId está sem one-time prekeys disponíveis no momento.');
    }

    final preKeyId = preKeyResult.first['pre_key_id'] as int;
    final preKeyPublicB64 = preKeyResult.first['pre_key_public'] as String;
    final preKeyPublic = Curve.decodePoint(base64Decode(preKeyPublicB64), 0);

    final signedPreKeyPublic = Curve.decodePoint(
        base64Decode(bundleRow['signed_pre_key_public']), 0);
    final signedPreKeySignature =
        base64Decode(bundleRow['signed_pre_key_signature']);

    final bundle = PreKeyBundle(
      bundleRow['registration_id'] as int,
      1,
      preKeyId,
      preKeyPublic,
      bundleRow['signed_pre_key_id'] as int,
      signedPreKeyPublic,
      signedPreKeySignature,
      identityKey,
    );

    final sessionBuilder = SessionBuilder(
      _sessionStore,
      _preKeyStore,
      _signedPreKeyStore,
      _identityKeyStore,
      address,
    );

    await sessionBuilder.processPreKeyBundle(bundle);
    _sessoesEstabelecidas.add(userId);
    _remotos.add(userId);
  }

  // ------------------------------------------------------------------ envio

  /// Criptografa [texto] na sessão com [destino] e põe na caixa de correio.
  /// [push] = false nos recibos: eles não geram notificação no aparelho.
  Future<void> _cifrarEEnviar(String destino, String texto,
      {bool push = true}) async {
    await _garantirSessao(destino);

    final address = SignalProtocolAddress(destino, 1);
    final sessionCipher = SessionCipher(
      _sessionStore,
      _preKeyStore,
      _signedPreKeyStore,
      _identityKeyStore,
      address,
    );

    final ciphertextMessage =
        await sessionCipher.encrypt(Uint8List.fromList(utf8.encode(texto)));

    // Estado salvo antes de enviar: se o app fechar agora, o ratchet não perde
    // o passo já dado.
    await _persistirEstado();

    await _supabase.from('signal_chat_messages').insert({
      'sender_id': _meuUserId,
      'recipient_id': destino,
      'payload': base64Encode(ciphertextMessage.serialize()),
      'payload_type': ciphertextMessage.getType(),
      'push': push,
    });
  }

  /// Envia uma mensagem de texto. O [msgId] viaja dentro do conteúdo
  /// criptografado e é a chave dos recibos de entrega/leitura.
  Future<void> enviarMensagemSegura(String numeroDestino, String textoPuro,
      {String? msgId, bool push = true}) async {
    if (!_inicializado) {
      throw StateError(
          'SignalCore não inicializado. Chame inicializarCasulo() primeiro.');
    }
    final String id =
        msgId ?? 'm_${DateTime.now().millisecondsSinceEpoch}';
    // Como no Signal: a Profile Key segue dentro da mensagem E2E, para o
    // contato poder decifrar a minha foto de perfil.
    final Uint8List chavePerfil =
        await ProfileService.instance.minhaChave(_meuUserId);
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'msg',
      'id': id,
      'text': textoPuro,
      'pk': base64Encode(chavePerfil),
    });
    await _serializar<void>(
        () => _cifrarEEnviar(numeroDestino, envelope, push: push));
  }

  /// Entrega a minha Profile Key (criptografada, sem notificação) a quem já
  /// conversa comigo. Chamado depois de definir/alterar a foto de perfil.
  Future<void> compartilharChaveDePerfil() async {
    if (!_inicializado) return;
    final Uint8List chave =
        await ProfileService.instance.minhaChave(_meuUserId);
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'pk',
      'pk': base64Encode(chave),
    });

    final Set<String> destinos = <String>{
      for (final Map<String, dynamic> c in SignalLocalStore.getConversations())
        if (c['groupID'] == null && c['conversationID'] is String)
          c['conversationID'] as String,
      ..._remotos,
    }..remove(_meuUserId);

    for (final String destino in destinos) {
      try {
        await _serializar<void>(
            () => _cifrarEEnviar(destino, envelope, push: false));
      } catch (e) {
        print('Não consegui enviar a chave de perfil para $destino: $e');
      }
    }
  }

  Future<void> _guardarChaveDePerfil(String remetente, dynamic bruto) async {
    if (bruto is! String || bruto.isEmpty) return;
    try {
      await ProfileService.instance.guardarChaveDoContato(
          remetente, Uint8List.fromList(base64Decode(bruto)));
    } catch (e) {
      print('Chave de perfil inválida de $remetente: $e');
    }
  }

  /// Envia o convite de uma chamada pela caixa de mensagens do chat (cifrado).
  /// O aviso de "Nova mensagem" do destinatário acorda o app dele.
  Future<void> enviarConviteChamada(String destino, String envelopeJson) {
    return _serializar<void>(() => _cifrarEEnviar(destino, envelopeJson));
  }

  /// Cifra [texto] na sessão com [destino] SEM gravar nada no servidor.
  /// Quem chama entrega o resultado por Realtime Broadcast.
  Future<CanalCifrado> cifrarParaCanal(String destino, String texto) {
    return _serializar<CanalCifrado>(() async {
      await _garantirSessao(destino);
      final address = SignalProtocolAddress(destino, 1);
      final sessionCipher = SessionCipher(
        _sessionStore,
        _preKeyStore,
        _signedPreKeyStore,
        _identityKeyStore,
        address,
      );
      final mensagem =
          await sessionCipher.encrypt(Uint8List.fromList(utf8.encode(texto)));
      await _persistirEstado();
      return CanalCifrado(
          base64Encode(mensagem.serialize()), mensagem.getType());
    });
  }

  /// Abre algo cifrado por [cifrarParaCanal] do outro lado. Se [remetente]
  /// não for quem diz ser, a descriptografia falha.
  Future<String> decifrarDeCanal(
      String remetente, String payloadBase64, int tipo) {
    return _serializar<String>(() => _decifrar(remetente, <String, dynamic>{
          'payload': payloadBase64,
          'payload_type': tipo,
        }));
  }

  Future<void> _enviarReciboInterno(
      String destino, String tipo, List<String> ids) {
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'rcpt',
      'k': tipo, // 'delivery' | 'read'
      'ids': ids,
    });
    return _cifrarEEnviar(destino, envelope, push: false);
  }

  /// Confirmação de leitura: avisa o remetente (criptografado) que as
  /// mensagens recebidas nesta conversa já foram vistas.
  Future<void> enviarRecibosDeLeitura(String conversa) async {
    if (!_inicializado || conversa.isEmpty) return;

    final List<String> pendentes = SignalLocalStore.getMessages(conversa)
        .where((m) =>
            m['isSelf'] != true &&
            m['receiptable'] == true &&
            m['readReceiptSent'] != true)
        .map((m) => m['msgID'] as String)
        .toList();
    if (pendentes.isEmpty) return;

    await SignalLocalStore.markReadReceiptSent(conversa, pendentes, true);
    await SignalLocalStore.setUnreadCount(conversa, 0);
    try {
      await _serializar<void>(
          () => _enviarReciboInterno(conversa, 'read', pendentes));
    } catch (e) {
      await SignalLocalStore.markReadReceiptSent(conversa, pendentes, false);
      print('Erro ao enviar recibo de leitura: $e');
    }
  }

  // ---------------------------------------------------------------- recebimento

  Future<String> _decifrar(String remetente, Map<String, dynamic> linha) async {
    final Uint8List payloadBytes = base64Decode(linha['payload'] as String);
    final int payloadTipo = (linha['payload_type'] as num).toInt();

    final address = SignalProtocolAddress(remetente, 1);
    final sessionCipher = SessionCipher(
      _sessionStore,
      _preKeyStore,
      _signedPreKeyStore,
      _identityKeyStore,
      address,
    );

    Future<Uint8List> abrir() async {
      if (payloadTipo == CiphertextMessage.prekeyType) {
        final mensagem = PreKeySignalMessage(payloadBytes);
        return sessionCipher.decrypt(mensagem);
      }
      final mensagem = SignalMessage.fromSerialized(payloadBytes);
      return sessionCipher.decryptFromSignal(mensagem);
    }

    Uint8List textoPlanoBytes;
    try {
      textoPlanoBytes = await abrir();
    } catch (e) {
      // A pessoa trocou de chaves (reinstalou o app): aceita a identidade
      // nova que ela publicou e tenta mais uma vez.
      if (e.runtimeType.toString() == 'UntrustedIdentityException' &&
          payloadTipo == CiphertextMessage.prekeyType) {
        await _aceitarNovaIdentidade(remetente);
        textoPlanoBytes = await abrir();
      } else {
        rethrow;
      }
    }

    _sessoesEstabelecidas.add(remetente);
    _remotos.add(remetente);
    // Salvo antes de apagar a linha do servidor: depois disso não há volta.
    await _persistirEstado();
    return utf8.decode(textoPlanoBytes);
  }

  Future<void> _apagarLinha(String linhaId) async {
    try {
      // Como no Signal: depois de entregue, nada fica no servidor.
      await _supabase.from('signal_chat_messages').delete().eq('id', linhaId);
    } catch (e) {
      print('Erro ao apagar linha entregue: $e');
    }
  }

  Future<void> _processarLinha(Map<String, dynamic> linha) async {
    final String linhaId = linha['id'].toString();
    final String remetente = linha['sender_id'] as String;

    String textoBruto;
    try {
      textoBruto = await _decifrar(remetente, linha);
    } catch (e) {
      // Reentrega de algo que já foi processado: só limpa o servidor.
      if (e.runtimeType.toString() != 'DuplicateMessageException') {
        print('Não consegui descriptografar mensagem de $remetente: $e');
        await _aoFalharDecifrar(remetente, linha);
      }
      await _apagarLinha(linhaId);
      return;
    }

    // A sessão está boa: se havia uma recuperação em andamento, termina.
    await _aoDecifrarComSucesso(remetente);

    try {
      await _tratarConteudo(remetente, textoBruto);
    } catch (e) {
      print('Erro ao tratar conteúdo recebido: $e');
    }
    await _apagarLinha(linhaId);
  }

  Future<void> _tratarConteudo(String remetente, String texto) async {
    Map<String, dynamic>? envelope;
    try {
      final dynamic decodificado = jsonDecode(texto);
      if (decodificado is Map<String, dynamic> && decodificado['t'] is String) {
        envelope = decodificado;
      }
    } catch (_) {}

    // Texto puro: mensagens de versões antigas do app (sem recibos).
    if (envelope == null) {
      await _receberTexto(remetente, texto, msgId: null);
      return;
    }

    switch (envelope['t'] as String) {
      case 'msg':
        await _guardarChaveDePerfil(remetente, envelope['pk']);
        await _receberTexto(remetente, (envelope['text'] as String?) ?? '',
            msgId: envelope['id'] as String?);
        break;
      case 'pk':
        await _guardarChaveDePerfil(remetente, envelope['pk']);
        eventBusNewMsg.value = EventBusNewMsg(remetente);
        break;
      case 'rcpt':
        await _receberRecibo(remetente, envelope);
        break;
      case 'gsync':
        await _receberSyncGrupo(remetente, envelope);
        break;
      case 'gmsg':
        await _receberMensagemGrupo(remetente, envelope);
        break;
      case 'gleave':
        await _receberSaidaGrupo(remetente, envelope);
        break;
      case 'gdel':
        await _receberApagarGrupo(remetente, envelope);
        break;
      case 'del':
        // O outro lado apagou mensagens desta conversa "para todos".
        await _receberApagar(remetente, envelope);
        break;
      case 'delchat':
        // O outro lado apagou a conversa inteira "para todos".
        await _apagarConversaLocal(remetente);
        break;
      case 'rst':
        // Pacote de inicialização da sessão renegociada: o simples fato de
        // ter sido decifrado já restabeleceu a sessão.
        break;
      case 'call':
        // Convite de chamada de voz/vídeo (cifrado, pela caixa do chat).
        await CallService.instance.aoReceberConvite(remetente, envelope);
        break;
      default:
        print('Tipo de conteúdo desconhecido: ${envelope['t']}');
    }
  }

  Future<void> _salvarMensagemRecebida(
    String remetente,
    String msgID,
    String texto, {
    required bool comRecibo,
  }) async {
    final int agora = DateTime.now().millisecondsSinceEpoch;

    // Salva no Hive local — histórico fica só no aparelho, não na nuvem
    await SignalLocalStore.appendMessage(remetente, {
      'msgID': msgID,
      'timestamp': agora,
      'sender': remetente,
      'userID': remetente,
      'groupID': null,
      'isSelf': false,
      'elemType': MessageElemType.V2TIM_ELEM_TYPE_TEXT,
      'text': texto,
      'status': 3,
      'receiptable': comRecibo,
      'readReceiptSent': false,
    });

    final conversas = SignalLocalStore.getConversations()
        .where((c) => c['conversationID'] == remetente)
        .toList();
    final Map<String, dynamic>? anterior =
        conversas.isEmpty ? null : conversas.first;
    final int naoLidas = ((anterior?['unreadCount'] as int?) ?? 0) + 1;

    await SignalLocalStore.upsertConversation({
      'conversationID': remetente,
      'type': 1,
      'userID': remetente,
      'showName': anterior?['showName'],
      'faceUrl': anterior?['faceUrl'],
      'unreadCount': naoLidas,
      'orderkey': agora,
      'lastMessage': {
        'msgID': msgID,
        'timestamp': agora,
        'sender': remetente,
        'isSelf': false,
        'elemType': MessageElemType.V2TIM_ELEM_TYPE_TEXT,
        'text': texto,
      },
    });

    // Notifica a UI pra atualizar o chat em tempo real
    eventBusNewMsg.value = EventBusNewMsg(remetente);
  }

  Future<void> _receberTexto(String remetente, String texto,
      {String? msgId}) async {
    // Mensagem repetida (por exemplo, reenviada na recuperação de sessão):
    // não duplica a bolha, só avisa uma vez e reconfirma a entrega.
    if (msgId != null &&
        SignalLocalStore.getMessages(remetente)
            .any((Map<String, dynamic> m) => m['msgID'] == msgId)) {
      await _avisarRepetida(remetente, msgId);
      return;
    }

    final int agora = DateTime.now().millisecondsSinceEpoch;
    final String msgID = msgId ?? 'in_${remetente}_$agora';

    await _salvarMensagemRecebida(remetente, msgID, texto,
        comRecibo: msgId != null);

    _streamController.add(MensagemDescriptografada(
      remetente: remetente,
      texto: texto,
      timestamp: DateTime.now(),
    ));

    // Entrega confirmada: a mensagem já está guardada neste aparelho.
    if (msgId != null) {
      try {
        await _enviarReciboInterno(remetente, 'delivery', <String>[msgID]);
      } catch (e) {
        print('Erro ao enviar recibo de entrega: $e');
      }
    }
  }

  Future<void> _receberRecibo(
      String remetente, Map<String, dynamic> envelope) async {
    final String tipo = (envelope['k'] as String?) ?? 'delivery';
    final List<String> ids =
        ((envelope['ids'] as List?) ?? <dynamic>[]).whereType<String>().toList();
    if (ids.isEmpty) return;

    final int status =
        tipo == 'read' ? StatusMensagem.lida : StatusMensagem.entregue;
    await SignalLocalStore.upgradeMessageStatus(remetente, ids, status);
    eventBusNewMsg.value = EventBusNewMsg(remetente);
  }

  // ---------------------------------------------------- apagar mensagens

  /// Apaga mensagens só neste aparelho.
  Future<void> apagarMensagensParaMim(String conversa, List<String> ids) {
    return _removerMensagensLocais(conversa, ids);
  }

  /// Apaga nos dois aparelhos. A ordem viaja cifrada, como qualquer mensagem.
  /// Se não der para enviar (sem internet), lança erro e NADA é apagado.
  Future<void> apagarMensagensParaTodos(
      String conversa, List<String> ids) async {
    if (!_inicializado) {
      throw StateError('SignalCore não inicializado.');
    }
    final List<String> lista =
        ids.where((String i) => i.isNotEmpty).toSet().toList();
    if (lista.isEmpty) return;
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'del',
      'ids': lista,
    });
    await _serializar<void>(
        () => _cifrarEEnviar(conversa, envelope, push: false));
    await _removerMensagensLocais(conversa, lista);
  }

  /// Apaga a conversa inteira só neste aparelho.
  Future<void> apagarConversaParaMim(String conversa) {
    return _apagarConversaLocal(conversa);
  }

  /// Apaga a conversa inteira nos dois aparelhos. Sem internet: lança erro e
  /// nada é apagado.
  Future<void> apagarConversaParaTodos(String conversa) async {
    if (!_inicializado) {
      throw StateError('SignalCore não inicializado.');
    }
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'delchat',
    });
    await _serializar<void>(
        () => _cifrarEEnviar(conversa, envelope, push: false));
    await _apagarConversaLocal(conversa);
  }

  /// Ordem recebida: só mexe na conversa com quem mandou (o remetente é
  /// autenticado pela própria sessão Signal).
  Future<void> _receberApagar(
      String remetente, Map<String, dynamic> envelope) async {
    final List<String> ids = ((envelope['ids'] as List?) ?? <dynamic>[])
        .whereType<String>()
        .take(500)
        .toList();
    if (ids.isEmpty) return;
    await _removerMensagensLocais(remetente, ids);
  }

  Future<void> _apagarConversaLocal(String conversa) async {
    await SignalLocalStore.deleteMessages(conversa);
    await SignalLocalStore.deleteConversation(conversa);
    eventBusNewMsg.value = EventBusNewMsg(conversa);
  }

  /// Tira as mensagens do histórico e acerta a última mensagem e o contador
  /// de não lidas da conversa.
  Future<void> _removerMensagensLocais(
      String conversa, List<String> ids) async {
    final Set<String> alvo = ids.toSet();
    final List<Map<String, dynamic>> removidas = SignalLocalStore
        .getMessages(conversa)
        .where((Map<String, dynamic> m) => alvo.contains(m['msgID']))
        .toList();
    if (removidas.isEmpty) return;

    final int naoLidasRemovidas = removidas
        .where((Map<String, dynamic> m) =>
            m['isSelf'] != true &&
            m['receiptable'] == true &&
            m['readReceiptSent'] != true)
        .length;

    for (final Map<String, dynamic> m in removidas) {
      await SignalLocalStore.removeMessage(conversa, m['msgID'] as String);
    }

    final List<Map<String, dynamic>> conversas = SignalLocalStore
        .getConversations()
        .where((Map<String, dynamic> c) => c['conversationID'] == conversa)
        .toList();
    if (conversas.isNotEmpty) {
      final Map<String, dynamic> c = Map<String, dynamic>.from(conversas.first);
      final List<Map<String, dynamic>> restantes =
          SignalLocalStore.getMessages(conversa);
      final dynamic ultima = c['lastMessage'];
      if (restantes.isNotEmpty) {
        final Map<String, dynamic> m = restantes.last;
        c['lastMessage'] = <String, dynamic>{
          'msgID': m['msgID'],
          'timestamp': m['timestamp'],
          'sender': m['sender'],
          'isSelf': m['isSelf'],
          'elemType': m['elemType'],
          'text': m['text'],
        };
      } else if (ultima is Map) {
        c['lastMessage'] = <String, dynamic>{...ultima, 'text': ''};
      }
      final int naoLidas = (c['unreadCount'] as int?) ?? 0;
      c['unreadCount'] =
          naoLidas > naoLidasRemovidas ? naoLidas - naoLidasRemovidas : 0;
      await SignalLocalStore.upsertConversation(c);
    }
    eventBusNewMsg.value = EventBusNewMsg(conversa);
  }

  // ------------------------------------------------------------------ grupos
  //
  // O grupo existe só nos aparelhos dos membros (nada no servidor). Cada
  // mensagem é cifrada uma vez para cada membro, pelas sessões Signal
  // individuais, e sai pela mesma caixa de mensagens das conversas diretas.
  // Ordens do grupo (criar/alterar, sair, apagar) também viajam cifradas.

  static const int limiteGrupo = 20;

  List<String> _listaDeEmails(dynamic bruto) {
    final List<dynamic> itens = bruto is List ? bruto : <dynamic>[];
    return itens
        .whereType<String>()
        .map((String s) => s.trim().toLowerCase())
        .where((String s) => s.isNotEmpty)
        .toSet()
        .take(limiteGrupo + 5)
        .toList();
  }

  /// Cifra e envia [envelope] separadamente para cada pessoa de [destinos]
  /// (menos eu). Devolve quantas receberam; lança erro se TODAS falharem.
  Future<int> _enviarParaVarios(Iterable<String> destinos, String envelope,
      {bool push = true}) async {
    final List<String> lista = destinos
        .where((String d) => d.isNotEmpty && d != _meuUserId)
        .toSet()
        .toList();
    if (lista.isEmpty) return 0;
    int enviados = 0;
    Object? ultimoErro;
    await _serializar<void>(() async {
      for (final String d in lista) {
        try {
          await _cifrarEEnviar(d, envelope, push: push);
          enviados++;
        } catch (e) {
          ultimoErro = e;
          print('Grupo: não consegui enviar para $d: $e');
        }
      }
    });
    if (enviados == 0 && ultimoErro != null) {
      throw ultimoErro!;
    }
    return enviados;
  }

  String _envelopeGrupo(Map<String, dynamic> g) {
    return jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'gsync',
      'gid': g['id'],
      'name': g['name'],
      'admin': g['admin'],
      'members': g['members'],
      'rev': g['rev'],
    });
  }

  /// Cria/atualiza a conversa do grupo na lista (nome e última mensagem).
  Future<void> _upsertConversaGrupo(
    Map<String, dynamic> grupo, {
    required String texto,
    required String remetente,
    required bool euMesmo,
    int naoLidasMais = 0,
    String? msgId,
  }) async {
    final String gid = grupo['id'] as String;
    final int agora = DateTime.now().millisecondsSinceEpoch;
    final List<Map<String, dynamic>> anteriores = SignalLocalStore
        .getConversations()
        .where((Map<String, dynamic> c) => c['conversationID'] == gid)
        .toList();
    final dynamic naoLidasAntes =
        anteriores.isEmpty ? 0 : anteriores.first['unreadCount'];
    final int naoLidas = (naoLidasAntes is int ? naoLidasAntes : 0) + naoLidasMais;
    await SignalLocalStore.upsertConversation(<String, dynamic>{
      'conversationID': gid,
      'type': 2,
      'userID': null,
      'groupID': gid,
      'showName': grupo['name'],
      'faceUrl': null,
      'unreadCount': naoLidas,
      'orderkey': agora,
      'lastMessage': <String, dynamic>{
        'msgID': msgId ?? 'gsys_$agora',
        'timestamp': agora,
        'sender': remetente,
        'isSelf': euMesmo,
        'elemType': MessageElemType.V2TIM_ELEM_TYPE_TEXT,
        'text': texto,
      },
    });
  }

  /// Cria um grupo e avisa cada membro (cifrado). Devolve o id do grupo.
  Future<String> criarGrupo(String nome, List<String> membros) async {
    if (!_inicializado) {
      throw StateError('SignalCore não inicializado.');
    }
    final String eu = _meuUserId;
    final List<String> lista = <String>{
      eu,
      ...membros.map((String m) => m.trim().toLowerCase()),
    }.where((String m) => m.isNotEmpty).toList();
    if (lista.length < 2) {
      throw StateError('Escolha pelo menos uma pessoa.');
    }
    if (lista.length > limiteGrupo) {
      throw StateError('Um grupo aceita até $limiteGrupo pessoas.');
    }
    final String nomeLimpo = nome.trim();
    if (nomeLimpo.isEmpty) {
      throw StateError('Dê um nome ao grupo.');
    }

    final String gid =
        'g_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(1 << 30)}';
    final Map<String, dynamic> grupo = <String, dynamic>{
      'id': gid,
      'name': nomeLimpo,
      'admin': eu,
      'members': lista,
      'rev': 1,
      'ativo': true,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    };

    await _enviarParaVarios(lista, _envelopeGrupo(grupo));
    await SignalLocalStore.upsertGroup(grupo);
    await _upsertConversaGrupo(grupo,
        texto: 'Você criou o grupo', remetente: eu, euMesmo: true);
    eventBusNewMsg.value = EventBusNewMsg(gid);
    return gid;
  }

  /// Só o administrador: renomeia e/ou troca a lista de membros. Quem saiu da
  /// lista também recebe a ordem, para saber que foi removido.
  Future<void> atualizarGrupo(String gid,
      {String? novoNome, List<String>? novosMembros}) async {
    if (!_inicializado) {
      throw StateError('SignalCore não inicializado.');
    }
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g == null) throw StateError('Grupo não encontrado.');
    if (g['admin'] != _meuUserId) {
      throw StateError('Só o administrador pode alterar o grupo.');
    }

    final List<String> antigos = _listaDeEmails(g['members']);
    final List<String> novos = novosMembros == null
        ? antigos
        : <String>{_meuUserId, ...novosMembros.map((String m) => m.trim().toLowerCase())}
            .where((String m) => m.isNotEmpty)
            .toList();
    if (novos.length > limiteGrupo) {
      throw StateError('Um grupo aceita até $limiteGrupo pessoas.');
    }
    final String nome = (novoNome ?? g['name'] as String).trim();
    if (nome.isEmpty) throw StateError('Dê um nome ao grupo.');

    final Map<String, dynamic> atualizado = <String, dynamic>{
      ...g,
      'name': nome,
      'members': novos,
      'rev': ((g['rev'] as int?) ?? 0) + 1,
      'ativo': true,
    };
    await _enviarParaVarios(<String>{...antigos, ...novos}, _envelopeGrupo(atualizado));
    await SignalLocalStore.upsertGroup(atualizado);

    final String texto = nome != g['name']
        ? 'Você renomeou o grupo para "$nome"'
        : 'Você atualizou os membros do grupo';
    await _upsertConversaGrupo(atualizado,
        texto: texto, remetente: _meuUserId, euMesmo: true);
    eventBusNewMsg.value = EventBusNewMsg(gid);
  }

  /// Sai do grupo: avisa os membros (cifrado) e apaga o grupo daqui.
  /// Sem internet: lança erro e continua no grupo.
  Future<void> sairDoGrupo(String gid) async {
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g != null && g['ativo'] == true) {
      if (!_inicializado) {
        throw StateError('SignalCore não inicializado.');
      }
      final String envelope = jsonEncode(<String, dynamic>{
        'v': 1,
        't': 'gleave',
        'gid': gid,
      });
      await _enviarParaVarios(_listaDeEmails(g['members']), envelope,
          push: false);
    }
    await SignalLocalStore.deleteGroup(gid);
    await SignalLocalStore.deleteMessages(gid);
    await SignalLocalStore.deleteConversation(gid);
    eventBusNewMsg.value = EventBusNewMsg(gid);
  }

  /// Envia uma mensagem de texto/GIF para todos os membros do grupo.
  Future<void> enviarMensagemGrupo(String gid, String texto,
      {required String msgId}) async {
    if (!_inicializado) {
      throw StateError('SignalCore não inicializado.');
    }
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g == null) throw StateError('Grupo não encontrado.');
    if (g['ativo'] != true) {
      throw StateError('Você não faz mais parte deste grupo.');
    }
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'gmsg',
      'gid': gid,
      'id': msgId,
      'text': texto,
    });
    await _enviarParaVarios(_listaDeEmails(g['members']), envelope);
  }

  /// Apaga mensagens do grupo para todos. Cada pessoa só pode apagar as
  /// próprias; o administrador pode apagar qualquer uma.
  Future<void> apagarMensagensGrupoParaTodos(
      String gid, List<String> ids) async {
    if (!_inicializado) {
      throw StateError('SignalCore não inicializado.');
    }
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g == null || g['ativo'] != true) {
      throw StateError('Você não faz mais parte deste grupo.');
    }
    final bool souAdmin = g['admin'] == _meuUserId;
    final Set<String> pedidos = ids.where((String i) => i.isNotEmpty).toSet();
    final List<String> permitidos = SignalLocalStore.getMessages(gid)
        .where((Map<String, dynamic> m) =>
            pedidos.contains(m['msgID']) &&
            (souAdmin || m['sender'] == _meuUserId))
        .map((Map<String, dynamic> m) => m['msgID'] as String)
        .toList();
    if (permitidos.isEmpty) {
      throw StateError('Você só pode apagar para todos as suas mensagens.');
    }
    final String envelope = jsonEncode(<String, dynamic>{
      'v': 1,
      't': 'gdel',
      'gid': gid,
      'ids': permitidos,
    });
    await _enviarParaVarios(_listaDeEmails(g['members']), envelope,
        push: false);
    await _removerMensagensLocais(gid, permitidos);
  }

  // ---- recebimento ----

  Future<void> _receberSyncGrupo(
      String remetente, Map<String, dynamic> env) async {
    final String gid = (env['gid'] as String?) ?? '';
    final String nome = ((env['name'] as String?) ?? '').trim();
    final String admin = ((env['admin'] as String?) ?? '').trim().toLowerCase();
    final List<String> membros = _listaDeEmails(env['members']);
    final int rev = (env['rev'] as num?)?.toInt() ?? 0;
    if (!gid.startsWith('g_') || nome.isEmpty || nome.length > 60) return;
    if (membros.length > limiteGrupo || !membros.contains(admin)) return;
    if (remetente != admin) return;
    final bool euEstou = membros.contains(_meuUserId);

    final Map<String, dynamic>? atual = SignalLocalStore.getGroup(gid);
    if (atual == null) {
      // Grupo novo: só vale se eu estiver nele e quem mandou for o admin.
      if (!euEstou) return;
      final Map<String, dynamic> novo = <String, dynamic>{
        'id': gid,
        'name': nome,
        'admin': admin,
        'members': membros,
        'rev': rev,
        'ativo': true,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      };
      await SignalLocalStore.upsertGroup(novo);
      await _upsertConversaGrupo(novo,
          texto: '${NomeContato.nome(remetente)} criou o grupo',
          remetente: remetente,
          euMesmo: false,
          naoLidasMais: 1);
      eventBusNewMsg.value = EventBusNewMsg(gid);
      return;
    }

    // Grupo conhecido: só o administrador atual altera, e só com revisão maior.
    if (remetente != atual['admin']) return;
    final int revAtual = (atual['rev'] as num?)?.toInt() ?? 0;
    if (rev <= revAtual) return;

    final Map<String, dynamic> atualizado = <String, dynamic>{
      ...atual,
      'name': nome,
      'admin': admin,
      'members': membros,
      'rev': rev,
      'ativo': euEstou,
    };
    await SignalLocalStore.upsertGroup(atualizado);
    final String texto = !euEstou
        ? 'Você foi removido do grupo'
        : (nome != atual['name']
            ? 'Grupo renomeado para "$nome"'
            : 'Membros do grupo atualizados');
    await _upsertConversaGrupo(atualizado,
        texto: texto, remetente: remetente, euMesmo: false);
    eventBusNewMsg.value = EventBusNewMsg(gid);
  }

  Future<void> _receberMensagemGrupo(
      String remetente, Map<String, dynamic> env) async {
    final String gid = (env['gid'] as String?) ?? '';
    final String id = (env['id'] as String?) ?? '';
    final String texto = (env['text'] as String?) ?? '';
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g == null || g['ativo'] != true || id.isEmpty) return;
    if (!_listaDeEmails(g['members']).contains(remetente)) return;
    final bool repetida = SignalLocalStore.getMessages(gid)
        .any((Map<String, dynamic> m) => m['msgID'] == id);
    if (repetida) return;

    final int agora = DateTime.now().millisecondsSinceEpoch;
    await SignalLocalStore.appendMessage(gid, <String, dynamic>{
      'msgID': id,
      'timestamp': agora,
      'sender': remetente,
      'userID': null,
      'groupID': gid,
      'isSelf': false,
      'elemType': MessageElemType.V2TIM_ELEM_TYPE_TEXT,
      'text': texto,
      'status': 3,
      'receiptable': false,
      'readReceiptSent': false,
    });
    final String previa = texto.startsWith('[gif]') ? '[GIF]' : texto;
    await _upsertConversaGrupo(g,
        texto: '${NomeContato.nome(remetente)}: $previa',
        remetente: remetente,
        euMesmo: false,
        naoLidasMais: 1,
        msgId: id);
    eventBusNewMsg.value = EventBusNewMsg(gid);
  }

  Future<void> _receberSaidaGrupo(
      String remetente, Map<String, dynamic> env) async {
    final String gid = (env['gid'] as String?) ?? '';
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g == null) return;
    final List<String> membros = _listaDeEmails(g['members']);
    if (!membros.contains(remetente)) return;
    final List<String> restantes =
        membros.where((String m) => m != remetente).toList();
    // Se o admin saiu, o próximo da lista assume (igual em todos os aparelhos).
    final String admin = g['admin'] == remetente && restantes.isNotEmpty
        ? restantes.first
        : g['admin'] as String;
    final Map<String, dynamic> atualizado = <String, dynamic>{
      ...g,
      'members': restantes,
      'admin': admin,
    };
    await SignalLocalStore.upsertGroup(atualizado);
    await _upsertConversaGrupo(atualizado,
        texto: '${NomeContato.nome(remetente)} saiu do grupo',
        remetente: remetente,
        euMesmo: false);
    eventBusNewMsg.value = EventBusNewMsg(gid);
  }

  Future<void> _receberApagarGrupo(
      String remetente, Map<String, dynamic> env) async {
    final String gid = (env['gid'] as String?) ?? '';
    final Map<String, dynamic>? g = SignalLocalStore.getGroup(gid);
    if (g == null) return;
    if (!_listaDeEmails(g['members']).contains(remetente)) return;
    final Set<String> pedidos = ((env['ids'] as List?) ?? <dynamic>[])
        .whereType<String>()
        .take(500)
        .toSet();
    if (pedidos.isEmpty) return;
    final bool remetenteEAdmin = g['admin'] == remetente;
    final List<String> permitidos = SignalLocalStore.getMessages(gid)
        .where((Map<String, dynamic> m) =>
            pedidos.contains(m['msgID']) &&
            (remetenteEAdmin || m['sender'] == remetente))
        .map((Map<String, dynamic> m) => m['msgID'] as String)
        .toList();
    if (permitidos.isEmpty) return;
    await _removerMensagensLocais(gid, permitidos);
  }

  // ------------------------------------------------ autorrecuperação de sessão

  final Map<String, List<int>> _avisosRepetida = <String, List<int>>{};

  /// Uma mensagem de [remetente] não abriu: mostra UM aviso na conversa e pede
  /// (por sinal volátil) que a pessoa renegocie a sessão.
  /// Roda dentro da fila do Signal: não espera nada demorado.
  Future<void> _aoFalharDecifrar(
      String remetente, Map<String, dynamic> linha) async {
    await _mostrarAvisoRestaurando(remetente);
    final int? criadoEm =
        DateTime.tryParse('${linha['created_at']}')?.millisecondsSinceEpoch;
    SessionHealing.instance.aoFalharDecifrar(remetente, criadoEm: criadoEm);
  }

  Future<void> _mostrarAvisoRestaurando(String remetente) async {
    final String id = 'heal_$remetente';
    final bool jaTem = SignalLocalStore.getMessages(remetente)
        .any((Map<String, dynamic> m) => m['msgID'] == id);
    if (jaTem) return;
    await _salvarMensagemRecebida(
      remetente,
      id,
      'Restaurando conexão segura…',
      comRecibo: false,
    );
  }

  /// A sessão com [remetente] voltou a funcionar: tira o aviso.
  Future<void> _aoDecifrarComSucesso(String remetente) async {
    if (!SessionHealing.instance.temPendencia(remetente)) return;
    SessionHealing.instance.aoRestaurar(remetente);

    final String id = 'heal_$remetente';
    await SignalLocalStore.removeMessage(remetente, id);

    final conversas = SignalLocalStore.getConversations()
        .where((Map<String, dynamic> c) => c['conversationID'] == remetente)
        .toList();
    if (conversas.isNotEmpty) {
      final Map<String, dynamic> c = Map<String, dynamic>.from(conversas.first);
      final dynamic ultima = c['lastMessage'];
      if (ultima is Map && ultima['msgID'] == id) {
        final restantes = SignalLocalStore.getMessages(remetente);
        if (restantes.isNotEmpty) {
          final Map<String, dynamic> m = restantes.last;
          c['lastMessage'] = <String, dynamic>{
            'msgID': m['msgID'],
            'timestamp': m['timestamp'],
            'sender': m['sender'],
            'isSelf': m['isSelf'],
            'elemType': m['elemType'],
            'text': m['text'],
          };
        } else {
          c['lastMessage'] = <String, dynamic>{...ultima, 'text': ''};
        }
        final int naoLidas = (c['unreadCount'] as int?) ?? 0;
        c['unreadCount'] = naoLidas > 0 ? naoLidas - 1 : 0;
        await SignalLocalStore.upsertConversation(c);
      }
    }
    eventBusNewMsg.value = EventBusNewMsg(remetente);
  }

  /// A pessoa reinstalou o app e mandou um pacote de sessão novo: aceita a
  /// identidade que ela publicou (como o Signal faz por padrão).
  Future<void> _aceitarNovaIdentidade(String userId) async {
    final bundleRow = await _supabase
        .from('signal_bundles')
        .select()
        .eq('user_id', userId)
        .maybeSingle();
    if (bundleRow == null) {
      throw StateError('$userId não tem bundle publicado.');
    }
    final identityKey = IdentityKey(
        Curve.decodePoint(base64Decode(bundleRow['identity_key']), 0));
    final address = SignalProtocolAddress(userId, 1);
    if (await _sessionStore.containsSession(address)) {
      await _sessionStore.deleteSession(address);
    }
    _sessoesEstabelecidas.remove(userId);
    await _identityKeyStore.saveIdentity(address, identityKey);
  }

  /// Pedido de [userId] (recebido pelo canal volátil): descarta a sessão,
  /// abre uma nova com o bundle que ele publicou, manda o pacote de
  /// inicialização e reenvia o que ele ainda não recebeu.
  Future<void> renegociarSessao(String userId, {int? desde}) async {
    if (!_inicializado) return;

    await _serializar<void>(() async {
      final address = SignalProtocolAddress(userId, 1);
      if (await _sessionStore.containsSession(address)) {
        await _sessionStore.deleteSession(address);
      }
      _sessoesEstabelecidas.remove(userId);
      await _persistirEstado();

      // Pacote de inicialização: _cifrarEEnviar cria a sessão nova (PreKey)
      // e o destinatário a grava no Hive dele ao decifrar.
      final String inicio = jsonEncode(<String, dynamic>{
        'v': 1,
        't': 'rst',
        'id': 'rst_${DateTime.now().millisecondsSinceEpoch}',
      });
      await _cifrarEEnviar(userId, inicio, push: false);
    });

    await _reenviarPendentes(userId, desde: desde);
  }

  /// Reenvia (do histórico local) as minhas mensagens que [userId] não
  /// confirmou. No máximo 20, só das últimas 24 horas.
  Future<void> _reenviarPendentes(String userId, {int? desde}) async {
    final int agora = DateTime.now().millisecondsSinceEpoch;
    final int limite = max(desde ?? 0, agora - 24 * 60 * 60 * 1000);

    final List<Map<String, dynamic>> pendentes =
        SignalLocalStore.getMessages(userId).where((Map<String, dynamic> m) {
      if (m['isSelf'] != true) return false;
      if (m['elemType'] != MessageElemType.V2TIM_ELEM_TYPE_TEXT) return false;
      final int? status = (m['status'] as num?)?.toInt();
      if (status == StatusMensagem.entregue || status == StatusMensagem.lida) {
        return false;
      }
      final int ts = (m['timestamp'] as num?)?.toInt() ?? 0;
      // Mensagem acabada de sair (em trânsito) não precisa de reenvio.
      if (ts < limite || agora - ts < 15 * 1000) return false;
      final dynamic texto = m['text'];
      return texto is String && texto.isNotEmpty && m['msgID'] is String;
    }).toList();

    final List<Map<String, dynamic>> ultimos = pendentes.length > 20
        ? pendentes.sublist(pendentes.length - 20)
        : pendentes;

    for (final Map<String, dynamic> m in ultimos) {
      final String id = m['msgID'] as String;
      try {
        // Mesmo msgID: se o destinatário já tiver a mensagem, ele descarta a
        // cópia e avisa "Mensagem já enviada".
        await enviarMensagemSegura(userId, m['text'] as String,
            msgId: id, push: false);
        await SignalLocalStore.upgradeMessageStatus(
            userId, <String>[id], StatusMensagem.enviada);
      } catch (e) {
        print('Não consegui reenviar $id para $userId: $e');
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    eventBusNewMsg.value = EventBusNewMsg(userId);
  }

  /// Cópia repetida de uma mensagem que já está aqui. Reconfirma a entrega
  /// (o remetente para de reenviar) e mostra no máximo 3 avisos por 10 minutos
  /// por pessoa; o resto é descartado em silêncio (anti-spam).
  Future<void> _avisarRepetida(String remetente, String msgId) async {
    try {
      await _enviarReciboInterno(remetente, 'delivery', <String>[msgId]);
    } catch (_) {}

    final int agora = DateTime.now().millisecondsSinceEpoch;
    final List<int> lista =
        _avisosRepetida.putIfAbsent(remetente, () => <int>[]);
    lista.removeWhere((int t) => agora - t > 10 * 60 * 1000);
    if (lista.length >= 3) return;
    lista.add(agora);

    await SignalLocalStore.appendMessage(remetente, <String, dynamic>{
      'msgID': 'dup_$msgId',
      'timestamp': agora,
      'sender': remetente,
      'userID': remetente,
      'groupID': null,
      'isSelf': false,
      'elemType': MessageElemType.V2TIM_ELEM_TYPE_TEXT,
      'text': 'Mensagem já enviada: a cópia repetida foi ignorada.',
      'status': 3,
      'receiptable': false,
      'readReceiptSent': false,
    });
    eventBusNewMsg.value = EventBusNewMsg(remetente);
  }

  Future<String> enviarFotoTemporaria(
      List<int> bytes, String nomeArquivo) async {
    final caminho =
        'fotos_temporarias/${DateTime.now().millisecondsSinceEpoch}_$nomeArquivo';

    await _supabase.storage.from('fotos_temporarias').uploadBinary(
          caminho,
          Uint8List.fromList(bytes),
        );

    return _supabase.storage
        .from('fotos_temporarias')
        .getPublicUrl(caminho);
  }
}
