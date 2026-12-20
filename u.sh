#!/data/data/com.termux/files/usr/bin/bash

echo "🧼 Digite o caminho completo da imagem:"
read caminho

if [ -f "$caminho" ]; then
    if exiftool -all= -overwrite_original "$caminho"; then
        echo "✅ Metadados removidos com sucesso!"
    else
        echo "❌ Falha ao remover metadados; a imagem não foi sanitizada!" >&2
        exit 1
    fi
else
    echo "❌ Arquivo não encontrado!"
fi
