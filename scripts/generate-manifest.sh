#!/bin/bash
set -uo pipefail  # mantenemos -u y -o pipefail; quitamos -e para poder manejar errores nosotros

echo "🧭 PWD: $(pwd)"
echo "📘 Generando manifest dinámico según commits..."

BASE_DIR="SF_AguasAndinas"
FORCEAPP_DIR="$BASE_DIR/force-app"
TEMP_DIR="$BASE_DIR/temp_changed"
MANIFEST_DIR="$TEMP_DIR/manifest"
MARKER_FILE="$BASE_DIR/deploy-marker/deploy_marker.json"
CHANGED_LIST="$BASE_DIR/changed_files.txt"
MANIFEST_PATH="$MANIFEST_DIR/package.xml"

# ---------- 1) Último commit desplegado ----------
LAST_COMMIT=""
if [ -f "$MARKER_FILE" ] && command -v jq >/dev/null 2>&1; then
  LAST_COMMIT=$(jq -r '.commit' "$MARKER_FILE" | tr -d '\r')
fi

if [ -n "$LAST_COMMIT" ] && git cat-file -e "${LAST_COMMIT}^{commit}" 2>/dev/null; then
  echo "🔹 Último commit desplegado: $LAST_COMMIT"
  git -c core.quotepath=false diff --name-only "$LAST_COMMIT" HEAD -- "$FORCEAPP_DIR" > "$CHANGED_LIST"
else
  echo "⚠️ No hay marcador válido. Se listará todo 'force-app'."
  git -c core.quotepath=false ls-files "$FORCEAPP_DIR" > "$CHANGED_LIST"
fi

echo ""
echo "🔍 Archivos detectados:"
if [ -s "$CHANGED_LIST" ]; then
  cat "$CHANGED_LIST"
else
  echo "(ninguno)"
fi
echo ""

# ---------- 2) Preparar carpeta temporal y copiar ----------
echo "📦 Preparando carpeta temporal..."
rm -rf "$TEMP_DIR"
mkdir -p "$TEMP_DIR"

count=0
copy_errors=0

# IFS= y read -r para respetar espacios
while IFS= read -r file; do
  [ -z "$file" ] && continue
  if [ ! -f "$file" ]; then
    echo "⚠️ No existe el archivo (se omite): $file"
    continue
  fi

  # ruta relativa a SF_AguasAndinas sin usar realpath
  rel_path="$file"
  case "$file" in
    "$BASE_DIR"/*) rel_path="${file#${BASE_DIR}/}";;
  esac

  target="$TEMP_DIR/$rel_path"
  target_dir="$(dirname "$target")"

  echo "➡️  Copiando: '$file' → '$target'"
  mkdir -p "$target_dir" || { echo "❌ mkdir falló: $target_dir"; copy_errors=$((copy_errors+1)); continue; }
  cp "$file" "$target"   || { echo "❌ cp falló: $file → $target"; copy_errors=$((copy_errors+1)); continue; }
  count=$((count+1))
done < "$CHANGED_LIST"

echo ""
echo "📦 Total de archivos copiados: $count  |  Errores de copia: $copy_errors"
echo ""

echo "🔎 Auditando <fullName> de los .field-meta.xml copiados:"
grep -R --line-number --include="*.field-meta.xml" -E "<fullName>.*</fullName>" SF_AguasAndinas/temp_changed/force-app || true
echo ""


# ---------- 3) Si algo salió raro, mostrar estructura para depurar ----------
echo "📁 Arbol de '$TEMP_DIR' (profundidad 4):"
# 'find' no rompe por espacios
find "$TEMP_DIR" -maxdepth 4 -print 2>/dev/null | sed -n '1,200p'
echo ""

# ---------- 4) Generar manifest con CLI (desde la carpeta del proyecto) ----------
APP_DIR="SF_AguasAndinas"

# fuente preferida: temp_changed/force-app (si existe); si no, fallback a force-app completo
GEN_FROM_REL="temp_changed/force-app"
if [ ! -d "$APP_DIR/$GEN_FROM_REL" ]; then
  echo "🔁 Fallback: no existe '$APP_DIR/$GEN_FROM_REL'. Se generará desde '$APP_DIR/force-app'."
  GEN_FROM_REL="force-app"
fi

echo "⚙️ Generando manifest desde dentro del proyecto: '$APP_DIR'..."
(
  cd "$APP_DIR" || exit 1
  echo "   CWD: $(pwd)"
  echo "   Ejecutando: sf project generate manifest --source-dir '$GEN_FROM_REL' --name package"
  sf project generate manifest --source-dir "$GEN_FROM_REL" --name package
)

MANIFEST_PATH="$APP_DIR/package.xml"
if [ -f "$MANIFEST_PATH" ]; then
  echo ""
  echo "✅ Manifest generado en: $MANIFEST_PATH"
  sed -n '1,180p' "$MANIFEST_PATH"
  echo ""
  echo "✅ Manifest dinámico completado con éxito."
else
  echo "❌ No se encontró el manifest en: $MANIFEST_PATH"
  exit 1
fi
