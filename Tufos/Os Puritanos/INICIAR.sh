#!/usr/bin/env bash
set -Eeuo pipefail

# Coloque este script na pasta das imagens e execute:
# bash "INICIAR_CORRIGIDO.sh"
PASTA="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DESTINO="$PASTA/PDF_IMAGENS_COMPACTADO.pdf"
AMBIENTE="${XDG_DATA_HOME:-$HOME/.local/share}/mv-imagens-pdf/venv"

instalar_python() {
  if ! command -v apt-get >/dev/null 2>&1; then
    echo "[ERRO] Instalação automática disponível em Ubuntu/Zorin/Debian (apt)."
    return 1
  fi

  echo "Instalando Python, pip e venv..."
  if [ "$(id -u)" -eq 0 ]; then
    apt-get update && apt-get install -y python3 python3-venv python3-pip
  else
    command -v sudo >/dev/null || { echo "[ERRO] sudo não encontrado."; return 1; }
    sudo apt-get update && sudo apt-get install -y python3 python3-venv python3-pip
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
if ! "$PY" -c 'import PIL, img2pdf' 2>/dev/null; then
  echo "Instalando Pillow e img2pdf..."
  "$PY" -m pip install --upgrade pillow img2pdf
fi

"$PY" - "$PASTA" "$DESTINO" <<'PYCODE'
import sys
import re
import io
from pathlib import Path

from PIL import Image, ImageOps
import img2pdf

folder, output = Path(sys.argv[1]), Path(sys.argv[2])
extensions = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".tif", ".tiff", ".gif", ".avif"}

# Todas as páginas terão exatamente a mesma largura física.
# A altura varia conforme a proporção de cada imagem, como em leitores de mangá.
# Uma margem branca discreta deixa a imagem centralizada sem cortar ou deformar.
LARGURA_PAGINA_MM = 210
MARGEM_LATERAL_MM = 3
MARGEM_VERTICAL_MM = 3
DPI = 150

LARGURA_PAGINA_PX = round(LARGURA_PAGINA_MM / 25.4 * DPI)
MARGEM_LATERAL_PX = round(MARGEM_LATERAL_MM / 25.4 * DPI)
MARGEM_VERTICAL_PX = round(MARGEM_VERTICAL_MM / 25.4 * DPI)
LARGURA_IMAGEM_PX = LARGURA_PAGINA_PX - (2 * MARGEM_LATERAL_PX)


def natural_key(path):
    """Ordena nomes naturalmente: 1, 2, 10 (e evita comparar texto com número)."""
    parts = re.split(r"(\d+)", path.name)
    return tuple((0, int(part)) if part.isdigit() else (1, part.casefold()) for part in parts)


def preparar(rgb):
    """Padroniza a largura e centraliza a imagem numa página de largura fixa."""
    largura_original, altura_original = rgb.size
    if largura_original <= 0 or altura_original <= 0:
        raise ValueError("Imagem com dimensões inválidas.")

    altura_nova = max(1, round(LARGURA_IMAGEM_PX * altura_original / largura_original))
    redimensionada = rgb.resize(
        (LARGURA_IMAGEM_PX, altura_nova),
        Image.Resampling.LANCZOS,
    )

    # A página tem sempre a mesma largura; a altura acompanha a imagem.
    # As margens laterais iguais centralizam todas as imagens.
    pagina = Image.new(
        "RGB",
        (LARGURA_PAGINA_PX, altura_nova + (2 * MARGEM_VERTICAL_PX)),
        "white",
    )
    pagina.paste(redimensionada, (MARGEM_LATERAL_PX, MARGEM_VERTICAL_PX))
    return pagina


images = sorted(
    (p for p in folder.iterdir() if p.is_file() and p.suffix.lower() in extensions),
    key=natural_key,
)

if not images:
    print("[AVISO] Nenhuma imagem encontrada na pasta.")
    sys.exit(0)

print(f"Encontradas {len(images)} imagens. Ordem:")
for index, path in enumerate(images, 1):
    print(f" {index:03d}. {path.name}")

buffers = []
errors = 0

for index, path in enumerate(images, 1):
    try:
        with Image.open(path) as source:
            # Corrige a orientação de fotos que usam metadados EXIF.
            source.seek(0)
            source = ImageOps.exif_transpose(source)

            # Converte transparência para branco antes de montar o PDF.
            if source.mode in ("RGBA", "LA") or "transparency" in source.info:
                rgba = source.convert("RGBA")
                rgb = Image.new("RGB", rgba.size, "white")
                rgb.paste(rgba, mask=rgba.getchannel("A"))
            else:
                rgb = source.convert("RGB")

            pagina = preparar(rgb)
            buffer = io.BytesIO()
            pagina.save(
                buffer,
                format="JPEG",
                quality=82,
                optimize=True,
                progressive=True,
                dpi=(DPI, DPI),
            )
            buffers.append(buffer.getvalue())

            orientacao = "vertical" if rgb.height >= rgb.width else "horizontal"
            print(f"[OK] {index}/{len(images)}: {path.name} ({orientacao})")

    except Exception as error:
        errors += 1
        print(f"[ERRO] {path.name}: {error}")

if not buffers:
    print("[ERRO] Nenhuma imagem válida.")
    sys.exit(1)

# Grava primeiro num temporário e só substitui o PDF final se tudo der certo.
temporary_output = output.with_suffix(".tmp.pdf")
try:
    with temporary_output.open("wb") as pdf_file:
        pdf_file.write(img2pdf.convert(buffers))
    temporary_output.replace(output)
except Exception:
    temporary_output.unlink(missing_ok=True)
    raise

print(f"\nPDF: {output}")
print(f"Tamanho: {output.stat().st_size / 1024 / 1024:.2f} MB")
print(f"Páginas: {len(buffers)} | Falhas: {errors}")
print(f"Largura padronizada: {LARGURA_PAGINA_MM} mm | Margem lateral: {MARGEM_LATERAL_MM} mm")
sys.exit(1 if errors else 0)
PYCODE
