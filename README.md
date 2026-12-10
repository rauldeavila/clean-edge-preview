# Clean Edge Preview

Extensão para Aseprite 1.3 que mostra o sprite ativo como ele aparece no
Mountain Heart: quantizador de paleta e depois o filtro Clean Edge, na mesma ordem
do jogo. O sprite original não é alterado.

## Instalar

Em **Edit > Preferences > Extensions > Add Extension**, selecione
`dist/clean-edge-preview.aseprite-extension` e reinicie o Aseprite.

Na primeira abertura o Aseprite pede permissão para ler
`Content/levels/editor-settings.json` do jogo. Marque **Give full trust to this
script** para não ver o aviso de novo.

## Usar

**[** ou **]** (ou **View > Clean Edge Preview**) abre e fecha a janela. Essas teclas
deixam de navegar pelas cores da paleta; para mudar isso, use **Edit > Keyboard
Shortcuts**.

- Atualiza a cada traço concluído, troca de frame ou sprite e durante a
  reprodução da animação.
- **Clean Edge** e **Game Palette** ligam e desligam cada filtro para comparar.
- A cor é o fundo da cena. Ela importa: no jogo o filtro vê o sprite já desenhado
  sobre o cenário, então o contorno muda conforme o que está atrás.
- `-`, `+` ou a roda do mouse mudam a escala; arrastar move a vista. O botão do
  meio volta para 6x, a escala do jogo em 1920x1080, e centraliza.
- Com o **Tiled Mode** do Aseprite ligado, o sprite se repete e as bordas do tile
  encontram as vizinhas, como no jogo.

## Fidelidade

`clean_edge.lua` é um port dos shaders `CleanEdge.fx` e `PaletteQuantize.fx`. O
resultado é idêntico ao da GPU, pixel a pixel, nas escalas pares, as únicas
oferecidas. Se o shader ou seus parâmetros mudarem no jogo, o port precisa mudar
junto.

A paleta e o modo de distância são lidos do perfil `mineracao` ao abrir a janela.
Não entram no preview: iluminação da caverna, efeitos de clima, dithering e a
paleta extra de fundo do quantizador.

## Build e testes

```sh
./build.sh
/Applications/Aseprite.app/Contents/MacOS/aseprite --batch --script tests/test.lua
```

O caminho do jogo e o perfil ficam no topo de `main.lua`.
