# ARMSX3 + PS2: um app só para PS3 e PS2 no iPhone

Este kit acrescenta jogos de PS2 ao **ARMSX3**, o emulador de PS3 para iOS feito a partir do RPCS3. O PS2 é emulado pelo **Play!** (purei.org), que é open source e já funciona no iOS. O resultado é **um único app**: a tela de jogos do ARMSX3 ganha um botão **PS2**, que abre a biblioteca de PS2 com controle na tela, suporte a controle físico, save states e configurações próprias.

> O kit foi testado com o ARMSX3 no commit `6e2d86b9efcf` e o Play! no commit `c15873b58aea`. O instalador baixa essa versão do Play! sozinho. Se o seu ARMSX3 for mais novo e algum arquivo tiver mudado, o instalador para sem alterar nada.

## Como funciona

- **PS3:** continua exatamente como no ARMSX3 (RPCS3, LLVM, Vulkan via MoltenVK).
- **PS2:** o núcleo do Play! é compilado como uma biblioteca estática (`libarmsx3_ps2_core.a`) e ligado ao mesmo app.
- **JIT compartilhado:** nos iOS mais recentes, o Play! não consegue mais criar código executável por conta própria. O kit modifica o gerador de código do Play! (CodeGen) para pegar memória de JIT no mesmo bloco que o ARMSX3 já prepara para o PS3. O código é escrito por um "alias" gravável e executado pelo endereço executável, que é a única forma permitida. Então, se o JIT estiver funcionando para PS3, também vai funcionar para PS2.
- **Vídeo:** OpenGL ES (padrão, o mais testado no iPhone) ou Vulkan pelo mesmo MoltenVK do ARMSX3.
- **Áudio:** OpenAL.
- **BIOS:** o Play! emula a BIOS do PS2 por software, então **não precisa de arquivo de BIOS**.

## O que você precisa

- Um **Mac com Xcode**. Apps de iOS só podem ser compilados no macOS.
- As ferramentas que o ARMSX3 já pede: `brew install cmake ninja xcodegen` e `rustup target add aarch64-apple-ios`.
- iPhone ou iPad com chip **A14 ou mais novo** e **iOS 17.4 ou superior** (exigência do ARMSX3).
- AltStore ou SideStore para instalar, e o JIT configurado como o ARMSX3 explica.

## Sem Mac: compilar na nuvem do GitHub

O Xcode só roda em macOS e não pode ir dentro do app. Mas o GitHub empresta Macs com Xcode de graça para repositórios públicos. O arquivo `github/ps2-ipa.yml` faz a compilação inteira lá e devolve o IPA pronto:

1. Crie uma conta no GitHub e faça um **fork** de https://github.com/ARMSX2/ARMSX3.
2. No fork, envie a pasta deste kit como `ps2-kit/` e o arquivo `github/ps2-ipa.yml` como `.github/workflows/ps2-ipa.yml` (dá para fazer pelo site, em "Add file › Upload files").
3. Abra a aba **Actions**, escolha **ARMSX3 + PS2 IPA** e toque em **Run workflow**.
4. Quando terminar, baixe o arquivo **armsx3-ps2-ios** na página da execução e instale o IPA com AltStore ou SideStore.

A primeira execução compila o LLVM para iOS e pode passar do limite de 6 horas. Se isso acontecer, rode de novo: ela continua de onde parou. As próximas levam bem menos tempo. O Mac usado é o `macos-26`, com o Xcode mais novo que ele tiver. Para trocar, informe outro nome (por exemplo `macos-15` ou `xcode-27`). Se o GitHub estiver sem Mac livre, o arquivo `github/ps2-mac-retry.yml` (copie para `.github/workflows/`) tenta de novo sozinho até 12 vezes no campo **runner** ao rodar.

## Passo a passo (com Mac)

```sh
# 1. Baixe o ARMSX3
git clone https://github.com/ARMSX2/ARMSX3.git
cd ARMSX3
bash ios/scripts/bootstrap-submodules.sh --with-llvm

# 2. Instale o kit do PS2 (baixa o Play!, aplica os patches e liga a tela de PS2)
bash /caminho/para/ARMSX3-PS2/install.sh .

# 3. Compile as dependências e o núcleo do PS3 (igual ao ios/BUILDING.md)
bash ios/scripts/build-llvm-ios.sh
bash ios/scripts/build-ffmpeg-ios.sh
bash ios/scripts/build-librashader-ios.sh
bash ios/scripts/fetch-moltenvk.sh
bash ios/jit-enabler/fetch-sources.sh
bash ios/jit-enabler/build-idevice.sh
bash ios/configure.sh ios-llvm
cmake --build ios/build/ios-llvm --target rpcs3_emu armsx3_bridge armsx3_ios_render -- -j 8
bash ios/scripts/collect-ios-archives.sh ios-llvm

# 4. Compile o núcleo do PS2
bash ios/scripts/build-ps2-core-ios.sh

# 5. Gere o IPA
SIGN=0 bash ios/scripts/build-ios-ipa.sh
```

O IPA fica em `ios/build/ipa/`. Instale com AltStore ou SideStore.

## Usando

1. Abra o app e vá para a tela **Games** (o modo lista, não o XMB).
2. Toque em **PS2** no canto superior.
3. Toque em **+** para importar suas ISOs de PS2 (`.iso`, `.chd`, `.cso`), ou copie pelo app Arquivos para **ARMSX3 › ps2 › games**. ISOs de PS2 colocadas por engano em **ARMSX3 › games** também aparecem.
4. Toque no jogo. O botão de pausa no canto abre o menu com **salvar/carregar estado (3 slots)** e **sair**.
5. Com um controle Bluetooth conectado, o controle na tela some sozinho. O botão Home do controle abre o menu.

As configurações (engrenagem) têm: renderizador, som, contador de FPS e opacidade do controle na tela. Memory cards e save states ficam em **ARMSX3 › ps2 › data**.

## Testes

O núcleo do PS2 (sessão, detecção de discos, alocador de JIT) tem um teste que roda no Linux ou no macOS sem o SDK do iOS. Ele usa um JIT com mapeamento duplo de verdade (páginas executáveis nunca graváveis), igual ao do iPhone:

```sh
cmake -S ios/ps2/tests -B build-ps2-tests -G Ninja -DPLAY_SOURCE_DIR=$PWD/ios/ps2/Play
cmake --build build-ps2-tests
./build-ps2-tests/ps2_core_test /tmp/ps2-test
```

Ele inicia um executável MIPS, confere que o JIT rodou e ligou os blocos de código, salva e carrega estado, e verifica que toda a memória de JIT é liberada ao sair. Com `PS2_TEST_BROKEN_ALIAS=1`, ele simula a escrita na página executável e precisa travar, o que prova que o teste detecta o erro.

## Se algo der errado

- **Erro de símbolo duplicado ao ligar o app:** os dois núcleos trazem cópias de algumas bibliotecas (zstd, xxHash). O `build-ps2-core-ios.sh` lista os símbolos em comum em `ios/build/ps2/shared-symbols.txt`. Remova do arquivo do PS2 o membro que causa o conflito.
- **Tela preta com Vulkan:** volte para OpenGL ES nas configurações de PS2.
- **O jogo fecha ao abrir:** o JIT não está ativo. Confira se jogos de PS3 abrem. Se não abrirem, o problema é a configuração do JIT e não o PS2.

## Licenças

- ARMSX3 / RPCS3: GPL-2.0. Os arquivos deste kit também são GPL-2.0.
- Play!: licença BSD de 2 cláusulas, compatível com GPL. O aviso de copyright do Play! precisa acompanhar o app distribuído.
- Se você distribuir o app, o código-fonte (incluindo este kit) precisa estar disponível.

Use apenas jogos que você possui.
