# FiioController

App macOS de barra de menu para o FiiO K11 R2R com o protocolo HID de leitura
de estado, seleção de saída e ajuste exato de volume 0–99. Não instala nem
verifica firmware e não modifica o fluxo de áudio.

```sh
swift test
sh Scripts/make-app.sh
open .build/release/FiioController.app
```

O menu mostra a saída e o volume lidos do aparelho, oferece um slider 0–99 e
seleção PO/LO SE. As teclas de volume enviam passos do knob quando o K11 é a
saída padrão; mute passa para o macOS. ⌃⌥⌘O envia toggle mesmo quando o K11
não é a saída padrão. Conceda Acessibilidade e, quando solicitado,
Monitoramento de Entrada. Secure Input pode impedir as teclas de volume;
o atalho usa Carbon e pode conflitar com outro app.

Por padrão a leitura automática fica desativada: use Atualizar para consultar
o estado. Ative **Leitura automática** no menu para consultar a cada dois
segundos enquanto o K11 é a saída padrão, ao abrir o menu e após comandos.
A preferência fica salva. Com a leitura automática desativada, o estado é
limpo após cada comando e o slider e seletor exigem uma nova leitura manual.
Falhas interrompem a consulta automática e limpam o estado; use Atualizar para
tentar novamente. Antes de cada operação, inclusive comandos, o app ainda faz
uma leitura de controle da EEPROM. Uma resposta de escrita
confirma a ponte, não a execução pelo aparelho: o valor lido pode mudar
posteriormente. Comandos não são repetidos automaticamente após timeout.
Passos são serializados; o slider envia o novo valor ao soltar. Na troca de
saída o app não envia o volume anterior.

O OSD usa BetterDisplay quando disponível, com HUD interno como fallback.
No BetterDisplay, ative a integração por notificações e CLI. O áudio analógico,
mute e comportamento de silêncio no nível zero não são garantidos pelo app.
