/// Decisão do preflight de backup: qual caminho a exportação
/// segue, decidida ANTES de gravar qualquer byte de mídia.
///
/// O fluxo antigo tentava o temporário, gravava gigabytes,
/// batia na cota do aplicativo e só então adaptava — numa nota
/// de ~23 GB com cota restante de ~6 GB, cada tentativa
/// condenada custava minutos. O preflight soma os tamanhos já
/// registrados no banco (sem stat em cada arquivo), consulta a
/// cota restante e o alocável ao Android e escolhe de primeira:
///
/// - [temporary]: cabe no arquivo temporário dentro do app.
/// - [direct]: não cabe no temporário (salvando, temporário +
///   cópia no destino dobrariam a cota), mas cabe gravando
///   direto no destino escolhido, com pedido de alocação se
///   preciso.
/// - [batch]: não cabe inteiro em nenhum dos dois; o plano em
///   partes abre de imediato, sem tentativa condenada.
///
/// Erro no meio da gravação continua tratado como rede de
/// segurança por quem exporta; ele só deixa de ser o caminho
/// normal de adaptação.
enum BackupPath { temporary, direct, batch }

/// Resultado do preflight: a decisão e os números que a
/// sustentam, para a tela mostrar ao usuário em português
/// claro com tamanhos. [freeBytes] e [allocatableBytes] nulos =
/// o sistema não informou (API indisponível ou destino em outro
/// volume); a decisão então mantém o comportamento antigo em
/// vez de inventar número.
class BackupPreflight {
  final BackupPath path;

  /// Tamanho estimado do ZIP: mídia registrada no banco + texto
  /// + margem de manifesto/diretório, a mesma conta da
  /// conferência dentro da isolate de geração.
  final int estimatedBytes;

  /// Cota restante do aplicativo neste volume.
  final int? freeBytes;

  /// Quanto o Android libera para o aplicativo neste volume
  /// (`getAllocatableBytes`), podendo passar da cota restante
  /// apagando cache de outros aplicativos.
  final int? allocatableBytes;

  /// Anexos sem tamanho registrado no banco. Eles entram na
  /// estimativa como zero — declarado, nunca varredura lenta
  /// silenciosa para descobrir; a margem da estimativa e a rede
  /// de segurança do erro no meio cobrem o desvio.
  final int unknownSizeCount;

  const BackupPreflight({
    required this.path,
    required this.estimatedBytes,
    required this.freeBytes,
    required this.allocatableBytes,
    required this.unknownSizeCount,
  });

  /// Espaço liberado conhecido mais generoso, para textos de
  /// aviso; nulo quando o sistema não informou nenhum dos dois.
  int? get releasedBytes {
    final values = [?freeBytes, ?allocatableBytes];
    if (values.isEmpty) return null;
    return values.reduce((a, b) => a > b ? a : b);
  }
}

/// Decide o caminho a partir dos números do preflight. Função
/// pura: nenhum byte de mídia é gravado para decidir.
///
/// [saveToDevice] muda a conta do temporário: salvando, o ZIP
/// temporário e a cópia no destino coexistem e os dois contam
/// na cota, então o temporário só é o caminho quando o dobro
/// cabe; cabendo uma vez no alocável, o direto evita a cópia.
/// Compartilhando não há escrita direta: acima da cota
/// restante a decisão é [BackupPath.batch] e a tela avisa de
/// imediato oferecendo salvar direto (quando cabe no alocável)
/// ou fazer em partes — sem gerar nada antes.
BackupPath decideBackupPath({
  required int estimatedBytes,
  required int? freeBytes,
  required int? allocatableBytes,
  required bool saveToDevice,
}) {
  if (!saveToDevice) {
    if (freeBytes == null || estimatedBytes <= freeBytes) {
      return BackupPath.temporary;
    }
    return BackupPath.batch;
  }
  if (freeBytes != null && estimatedBytes * 2 <= freeBytes) {
    return BackupPath.temporary;
  }
  if (allocatableBytes != null) {
    return estimatedBytes <= allocatableBytes
        ? BackupPath.direct
        : BackupPath.batch;
  }
  if (freeBytes == null) return BackupPath.temporary;
  // Sem alocável informado (outro volume ou API indisponível):
  // o direto não dobra a cota e é a tentativa certa antes das
  // partes; se o destino recusar, a rede de segurança oferece
  // o lote com a causa nomeada.
  return BackupPath.direct;
}

/// Orçamento de tamanho por parte do lote, derivado do espaço
/// liberado no preflight: o menor entre cota restante e
/// alocável conhecidos, com margem de 20% para manifesto e
/// variação — nunca um teto fixo arbitrário. Nulo quando o
/// sistema não informou nenhum dos dois ou não libera nada.
int? batchBudgetBytes({
  required int? freeBytes,
  required int? allocatableBytes,
}) {
  final candidates = <int>[
    if (allocatableBytes != null && allocatableBytes > 0) allocatableBytes,
    if (freeBytes != null && freeBytes > 0) freeBytes,
  ];
  if (candidates.isEmpty) return null;
  final base = candidates.reduce((a, b) => a < b ? a : b);
  final budget = base * 4 ~/ 5;
  return budget > 0 ? budget : null;
}
