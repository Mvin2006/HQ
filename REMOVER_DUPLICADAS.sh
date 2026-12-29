#!/usr/bin/env bash
set -Eeuo pipefail

# Execute este script dentro da pasta que contem as imagens:
# bash REMOVER_DUPLICADAS.sh
#
# Remove automaticamente (move para DUPLICADAS_REMOVIDAS/) imagens vizinhas
# na ordem numerica que tenham a mesma largura/altura e o mesmo tamanho em bytes.
# Nao gera relatorio e nao pede confirmacao.
# O script NAO apaga arquivos definitivamente.

PASTA="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AMBIENTE="${XDG_DATA_HOME:-$HOME/.local/share}/mv-duplicadas/venv"

instalar_python() {
  if ! command -v apt-get >/dev/null 2>&1; then
    echo "[ERRO] Instale Python 3, python3-venv e python3-pip."
    return 1
  fi
  echo "Instalando Python 3, pip e venv..."
  if [ "$(id -u)" -eq 0 ]; then
    apt-get update
    apt-get install -y python3 python3-venv python3-pip
  else
    command -v sudo >/dev/null || { echo "[ERRO] sudo nao encontrado."; return 1; }
    sudo apt-get update
    sudo apt-get install -y python3 python3-venv python3-pip
  fi
}

if ! command -v python3 >/dev/null 2>&1 || ! python3 -c 'import venv, ensurepip' >/dev/null 2>&1; then
  instalar_python
fi

if [ ! -x "$AMBIENTE/bin/python" ] || ! "$AMBIENTE/bin/python" -m pip --version >/dev/null 2>&1; then
  mkdir -p "$(dirname "$AMBIENTE")"
  if ! python3 -m venv "$AMBIENTE"; then
    instalar_python
    python3 -m venv "$AMBIENTE"
  fi
fi

PY="$AMBIENTE/bin/python"
if ! "$PY" -c 'import PIL' >/dev/null 2>&1; then
  echo "Instalando Pillow..."
  "$PY" -m pip install --upgrade pip
  "$PY" -m pip install Pillow
fi

"$PY" - "$PASTA" <<'PYCODE'
from pathlib import Path
from PIL import Image, ImageOps, UnidentifiedImageError
import re
import shutil
import sys

PASTA = Path(sys.argv[1])
QUARENTENA = PASTA / "DUPLICADAS_REMOVIDAS"
EXTENSOES = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".tif", ".tiff", ".gif", ".avif"}


def natural_key(path: Path):
    return [int(p) if p.isdigit() else p.casefold() for p in re.split(r"(\d+)", path.name)]


def nome_livre(destino: Path) -> Path:
    if not destino.exists():
        return destino
    base, extensao = destino.stem, destino.suffix
    numero = 1
    while True:
        candidato = destino.with_name(f"{base}__{numero}{extensao}")
        if not candidato.exists():
            return candidato
        numero += 1


arquivos = sorted(
    (p for p in PASTA.iterdir() if p.is_file() and p.suffix.lower() in EXTENSOES),
    key=natural_key,
)

if not arquivos:
    print("[AVISO] Nenhuma imagem encontrada na pasta do script.")
    sys.exit(0)

print(f"Encontradas {len(arquivos)} imagem(ns). Verificando duplicatas...\n")

validas = []
erros = []
for caminho in arquivos:
    try:
        tamanho_bytes = caminho.stat().st_size
        with Image.open(caminho) as imagem:
            largura, altura = ImageOps.exif_transpose(imagem).size
        validas.append({
            "path": caminho,
            "largura": largura,
            "altura": altura,
            "bytes": tamanho_bytes,
        })
    except (UnidentifiedImageError, OSError, ValueError) as exc:
        erros.append((caminho, str(exc)))
        print(f"[FALHA] {caminho.name}: {exc}")

# Varre em ordem numerica: remove o arquivo seguinte quando tem
# mesmas dimensoes e mesmo tamanho em bytes do ultimo arquivo preservado.
remover = []
ultimo_mantido = None
for item in validas:
    if ultimo_mantido is not None:
        mesma_dimensao = (item["largura"], item["altura"]) == (ultimo_mantido["largura"], ultimo_mantido["altura"])
        mesmo_tamanho = item["bytes"] == ultimo_mantido["bytes"]
        if mesma_dimensao and mesmo_tamanho:
            remover.append((item, ultimo_mantido))
            continue
    ultimo_mantido = item

if not remover:
    print("Nenhuma duplicada encontrada. Nenhum arquivo foi movido.")
    sys.exit(0)

QUARENTENA.mkdir(exist_ok=True)
for item, mantido in remover:
    destino = nome_livre(QUARENTENA / item["path"].name)
    shutil.move(str(item["path"]), str(destino))
    print(f"[REMOVIDA] {item['path'].name} (mantido: {mantido['path'].name}) -> {QUARENTENA.name}/{destino.name}")

print(f"\nConcluido: {len(remover)} duplicada(s) movida(s) para {QUARENTENA.name}/.")
print("Confira DUPLICADAS_REMOVIDAS/ antes de excluir qualquer arquivo definitivamente.")
PYCODE
