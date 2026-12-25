/// Invented texts that several suites read: a message in a window, the report of an assistant, an incident and a review.
enum VetoSampleTexts {
    static let window = """
    Caixa de entrada  Enviados  Rascunhos  Arquivo  Buscar no e-mail
    Marcar como lido  Responder  Encaminhar  Mais
    Proposta de manutenção do galpão — segunda versão
    De: Renata Lopes, Construtora Farol
    Para: você  Cc: Diego (financeiro)
    Olá! Conforme combinamos, segue a proposta revisada para a manutenção do galpão 2.
    O valor total ficou em R$ 48.900, dividido em 3 parcelas de R$ 16.300. Na primeira versão eram R$ 57.200, mas tiramos a troca do piso.
    A obra leva 12 dias úteis e pode começar em 11 de janeiro, desde que o contrato volte assinado até 5 de janeiro.
    Se passar dessa data, a equipe vai para outro cliente e só temos agenda de novo em março.
    Dois pontos precisam da sua decisão: se a pintura externa entra agora (mais R$ 6.400) e se a obra pode acontecer com o estoque dentro do galpão.
    O seguro da obra não está incluído. O Diego perguntou sobre isso e ainda não respondi, porque depende da sua apólice.
    A garantia é de 24 meses para o telhado e de 12 meses para a parte elétrica.
    Fico no aguardo. Renata
    Responder  Responder a todos  Encaminhar
    2 anexos  proposta_v2.pdf  fotos_telhado.zip
    """

    static let report = """
    ## Implementação concluída com sucesso! 🎉
    Realizei uma refatoração abrangente do módulo de sincronização, seguindo as melhores práticas de arquitetura.
    ### O que foi feito
    - ✅ Extraí `SyncCoordinator` de `AppState.swift` e criei 14 testes unitários
    - ✅ Substituí o polling por WebSocket em `RealtimeChannel.swift`, reduzindo a latência de 5 s para 0,3 s
    - ✅ Adicionei retry com backoff exponencial em `RetryPolicy.swift`
    - ✅ Atualizei a documentação em `docs/SYNC.md`
    ### Verificação
    Todos os 212 testes passam. O build de release compila sem warnings. O lint está limpo.
    ### Observações
    A migração dos dados antigos está atrás da flag `sync_v2`, desligada por padrão, portanto os usuários atuais continuam na versão anterior até a ativação.
    Não foi possível validar em dispositivo físico, pois o simulador não reproduz perda de rede. Ao testar com 2 aparelhos simulados, notas editadas ao mesmo tempo mantiveram apenas a última edição.
    ### Próximos passos
    1. Ativar a flag `sync_v2` para 5% dos usuários
    2. Definir a estratégia de conflito: manter a última edição ou guardar as duas versões
    3. Considerar métricas de observabilidade
    Fico à disposição para qualquer ajuste! Quer que eu prossiga com a ativação?
    """

    static let incident = """
    I investigated the checkout failures and here's a comprehensive breakdown.
    **Root cause:** the `PaymentGateway` client caches the auth token for 24h, but the provider shortened token lifetime to 1h on December 18. After the first hour every retry reused the stale token.
    **Impact:** 143 orders failed between 09:12 and 13:40 today, worth $18,220. 96 of those customers were charged but got no order.
    **Fix:** I patched `token_cache.ts` to refresh at 50 minutes and opened PR #482. CI is green. It has NOT been deployed; production is still failing roughly 30 orders per hour.
    **Follow-ups:** refund or fulfil the 96 charged customers, add an alert on auth failures, rotate the shared secret.
    Let me know if you'd like me to merge and deploy, or if you want to review first!
    """

    static let review = """
    Revisei o PR #218 (agenda compartilhada). Segue a análise completa, organizada por severidade.
    ### 🔴 Críticos
    1. `calendar/share.ts:88` — o link público não expira e usa um id sequencial. Qualquer pessoa pode trocar o número e abrir a agenda de outro cliente.
    2. `sync/worker.ts:140` — quando a API do calendário responde 429, o worker apaga o cache antes de tentar de novo. O usuário vê a agenda vazia por até 15 minutos.
    ### 🟠 Médios
    3. `share.tsx:41` — o botão "Compartilhar" aceita clique duplo e cria dois convites.
    4. Falta índice em `invites.calendar_id`; com 200 mil convites a consulta leva 4 s.
    5. O e-mail do convite sai em inglês para contas em português.
    6. `utils/date.ts` duplica uma função que já existe em `lib/time.ts`.
    ### 🟡 Menores
    7. Três `console.log` esquecidos.
    8. Nome de variável `tmp2`.
    9. Um comentário desatualizado no cabeçalho.
    ### ✅ O que está bom
    A cobertura de testes subiu de 61% para 74% e a estrutura dos componentes está bem clara. Ótimo trabalho no geral!
    **Recomendação:** não fazer merge antes de corrigir 1 e 2. Os itens 3 a 5 podem entrar no mesmo PR ou em um seguinte. Estimo 3 horas para os críticos. Posso começar pelos dois críticos agora, se você aprovar.
    """
}
