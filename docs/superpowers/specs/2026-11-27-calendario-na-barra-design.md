# Calendário na barra de menu (RelogioDuplo): design

Data: 2026-11-27. Decisões do Diego em conversa. Substitui o spec inicial do repositório local `~/Developer/RelogioDuplo`.

## Objetivo

1. O calendário de barra de menu (RelogioDuplo) passa a ser configurável por qualquer pessoa: cidades, quantidade de relógios, formato de hora, domingo vermelho.
2. Ele é distribuído junto com o DictationApp: a próxima release já instala o calendário.

## Calendário

App separado, `RelogioDuplo.app`, identificador `com.diegofaccipieri.RelogioDuplo`, macOS 14+, sem ícone no Dock. Fonte em `RelogioDuplo/` neste repositório.

### Barra de menu

Formato: `DDD MMM D - H:mm:ss SIGLA - H:mm:ss SIGLA ...`, um trecho por relógio, na ordem configurada. Exemplo: `Fri Nov 27 - 20:41:07 TO - 22:41:07 SP`.

Dia da semana, mês e segundos (Diego, 2026-11-27) vêm ligados por padrão e podem ser desligados no menu. Dia da semana e mês são os nomes curtos do idioma do sistema, sem ponto e com inicial maiúscula. No domingo, com "Domingo em vermelho" ligado, o dia da semana é escrito em vermelho sobre a placa (a imagem deixa de ser template e a placa é pintada conforme a barra clara ou escura). Com os segundos ligados, a barra atualiza a cada segundo.

Sem dia da semana, mês e segundos, o formato é `D - H:mm SIGLA - H:mm SIGLA ...`:

1. `D`: dia do mês no calendário do sistema.
2. 24h: `27 - 20:41 TO - 22:41 SP`. 12h: `27 - 8:41 PM TO - 10:41 PM SP`.
3. Hora sem zero à esquerda, minutos com dois dígitos. Em 12h, meia-noite e meio-dia são `12`.
4. Sigla vazia: o trecho fica só com a hora.
5. Fuso inválido: `--:--`.
6. Aparência em negativo: placa arredondada preenchida, texto vazado, imagem template. Siglas e AM/PM em fonte menor. Dígitos de largura fixa.
7. Atualiza na virada de cada minuto, ao acordar, na mudança de relógio, de fuso e de ajustes.

### Posição na barra

Sem posição salva, o item nasce como o primeiro ao lado da Central de Controle e do relógio do macOS (Diego, 2026-11-27). Quem mover com Command + arrastar mantém a posição escolhida.

### Relógio do macOS

O relógio do macOS não pode ser removido da barra, então o calendário o deixa compacto para substituí-lo (Diego, 2026-11-27): analógico, sem data e sem dia da semana (`com.apple.menuextra.clock`: `IsAnalog`, `ShowDate` = 2, `ShowDayOfWeek`). Ligado por padrão, com opção no menu. Os valores originais ficam guardados na chave `systemClockBackup` e voltam quando a opção é desligada ou quando o DictationApp desliga o calendário. Só quando algum valor muda, o `ControlCenter` é reiniciado para a barra reler os ajustes.

### Clique esquerdo

Painel colado logo abaixo da barra, na mesma posição do menu do clique direito (Diego, 2026-11-27: sem a seta e o afastamento de um popover), com a grade do mês: mês e ano, setas, "Hoje", iniciais dos dias, número da semana bem esmaecido (15%), 6 semanas fixas, hoje destacado, fim de semana esmaecido, dias de outros meses apagados. Clique em um dia abre esse dia no Calendar (AppleScript). Ao reabrir, volta ao mês atual. Sem rodapé e sem botão "Sair".

Domingo em vermelho (inicial e dias) quando a opção estiver ligada. Desligada, o domingo fica esmaecido como o sábado.

### Clique direito (ou Control + clique)

Menu:

1. "Cidades e relógios…": abre a janela de ajustes.
2. "Mês e dia da semana": marcado ou não.
3. "Segundos": marcado ou não.
4. "Formato 24 horas": marcado ou não.
5. "Domingo em vermelho": marcado ou não.
6. "Relógio do macOS analógico e sem data": marcado ou não.

### Janela "Cidades e relógios"

1. Lista dos relógios, na ordem da barra. De 1 a 4.
2. Cada linha: cidade (botão que abre uma lista com busca de todos os fusos do sistema), sigla (texto, até 4 caracteres, maiúsculas), mover para cima, mover para baixo, remover.
3. "Adicionar relógio": cria uma linha com a cidade do fuso do Mac. Desabilitado com 4.
4. Remover fica desabilitado quando só há 1 relógio.
5. Ao escolher uma cidade, a sigla é sugerida: iniciais das palavras (São Paulo: `SP`, New York: `NY`) ou as duas primeiras letras (Toronto: `TO`), sem acentos.
6. Mudanças valem na hora e são salvas.

### Ajustes

Guardados em `UserDefaults` do calendário, chave `settings`, JSON em texto. Padrão de quem instala: um relógio com a cidade do fuso do Mac, 24h, domingo vermelho ligado. JSON ilegível: volta ao padrão.

### Login e controle pelo DictationApp

1. Ao iniciar, o calendário lê a chave `disabledByHost` do próprio domínio.
2. `false` ou ausente: registra-se no login (`SMAppService.mainApp`) e roda.
3. `true`: remove o registro do login e encerra.

### Placas soltas (Diego, 2026-11-29)

Na barra, a data, cada cidade e a contagem ficam cada uma em sua própria placa, com um pequeno vão entre elas, sem símbolo separador. O texto lido pela acessibilidade continua corrido, com " - " entre os trechos.

### Timers, cronômetro e alarmes (Diego, 2026-11-29)

O painel do clique esquerdo tem abas: Calendário, Timers, Cronômetro, Alarmes. Abre na última aba usada; o tamanho do painel é o mesmo em todas.

1. Timers: vários ao mesmo tempo, cada um com nome opcional e som. Atalhos de 1, 5, 10, 15 e 30 minutos; "+" abre o formulário (horas, minutos, segundos, nome, som). Cada timer pode ser pausado, retomado e apagado. "Recentes" guarda os 6 últimos, sem repetir, para iniciar de novo com um clique.
2. Cronômetro: iniciar, parar, volta, zerar; centésimos; lista de voltas com a mais rápida em verde e a mais lenta em vermelho (a partir de duas voltas fechadas).
3. Alarmes: hora, nome opcional, dias da semana em que repete (nenhum: toca uma vez e desliga), som, liga e desliga. Clique no alarme para editar ou apagar.
4. Barra de menu: enquanto algo conta, a placa ganha `⏱ 4:32` depois dos relógios: o timer rodando que termina primeiro ou, sem timer, o cronômetro. Nesse período a barra atualiza a cada segundo, mesmo com os segundos desligados.
5. Aviso: som em repetição e uma janela flutuante no topo da tela até dispensar. Timer: "Repetir" e "Parar". Alarme: "Soneca" (9 minutos) e "Parar". O som para sozinho depois de 10 minutos; a janela fica.
6. Tudo é gravado na chave `tools` (JSON). Timers e cronômetro continuam contando com o app fechado; um timer que terminou com o app fechado ou com o Mac dormindo toca ao voltar.
7. Alarmes só tocam com o Mac acordado e o app aberto. Alarme perdido por mais de 60 segundos não toca atrasado; o de uma vez só é desligado.

## DictationApp

1. Opção nova em Configurações: "Calendário na barra de menu", ligada por padrão (`calendarCompanionEnabled`).
2. Ao iniciar e ao mudar a opção, roda a sincronização:
   1. Ligada: se existir `RelogioDuplo.app` embutido em `Contents/Resources` e o instalado em `/Applications` estiver ausente ou com binário diferente, fecha o calendário, substitui e reabre. Grava `disabledByHost = false`. Abre o calendário se não estiver rodando.
   2. Desligada: grava `disabledByHost = true`, fecha o calendário e o abre uma vez para ele sair do login. Não apaga o app.
3. Sem app embutido (build de desenvolvimento): não instala nada; o resto funciona se o calendário já estiver instalado.
4. Falhas vão para o log e não interrompem o DictationApp.
5. Se já existir em `/Applications/RelogioDuplo.app` um app com outro identificador, ele não é tocado.
6. A troca é atômica: se falhar, o calendário antigo continua no lugar e volta a ser aberto.

## Release

`scripts/release.sh` passa a compilar o calendário, copiar para `DictationApp.app/Contents/Resources/RelogioDuplo.app` e assinar com o mesmo certificado, antes da assinatura do app principal. O atualizador não muda.

## Fora do escopo

Acordar o Mac para tocar um alarme, sons próprios, mais de 4 relógios, eventos na grade, escolha de cores, segundos, desinstalação automática do calendário.

## Testes

Unitários no pacote `RelogioDuplo` (lógica pura): texto da barra com 1 a 4 relógios, 12h e 24h, sigla vazia, fuso inválido, horário de verão; ajustes (padrão, limites, gravação e leitura, JSON ilegível); catálogo de cidades (busca sem acento, sugestão de sigla); grade do mês; script do Calendar.

`CalendarCompanion` do DictationApp: caminhos injetáveis, exercitado por `scripts/checks/calendar-companion.sh`, com pastas temporárias. Compilação do DictationApp verificada com `xcodebuild`.

Manual, com o Diego: cliques, menu, janela de cidades, opção no DictationApp.
