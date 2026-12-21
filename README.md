# FiioController

App macOS de barra de menu para o FiiO K11 R2R com o firmware custom
`M79-REMOTE-TOGGLE-STEPS-OFFLINE-UNVERIFIED`, assumido instalado. Não instala
nem verifica firmware e não modifica o fluxo de áudio.

```sh
swift test
sh Scripts/make-app.sh
open .build/release/FiioController.app
```

As teclas de volume enviam um passo do knob quando o K11 é a saída padrão.
Mute passa para o macOS, mas não foi validado no aparelho e não deve ser
usado como proteção. ⌃⌥⌘O envia um toggle, inclusive quando o K11 não for a
saída padrão. O menu permite passos, seleção PO/LO SE e toggle.
Conceda Acessibilidade e, quando solicitado, Monitoramento de Entrada.
Secure Input pode impedir a captura das teclas de volume; o atalho usa Carbon.
Outro app com o mesmo atalho pode impedir seu registro.

O app não lê o volume ou a saída local e não mostra valores presumidos.
A resposta HID confirma apenas a ponte, não a execução pelo aparelho; com o
menu do aparelho aberto ou em outros estados o firmware pode descartar comandos.
Um comando por vez: ações durante uma operação pendente são descartadas, não
enfileiradas. Após timeout, a ação pode ter ocorrido e nunca é reenviada
automaticamente. O app não envia comandos ao iniciar; em cada ação ele valida
o descritor e faz a leitura de controle positivo da EEPROM antes do comando.

**Segurança:** passos e toggle da imagem mais recente ainda não foram
confirmados fisicamente. Efeito analógico e mute não foram validados. A variante
neutraliza a atenuação UAC; o volume do Mac pode não proteger a saída.
Inicialmente desconecte ou mute externamente fones e amplificador. Nível 0
local não foi confirmado como silêncio. Não há leitura de volta do firmware.
