#!/bin/sh
# Распространение корневого сертификата Step CA на узел и контейнеры стенда.
set -eu
CA_URL=https://bmstu.edu/roots.pem
CA_NAME=bmstu-root-ca.pem
ANCHORS=/etc/pki/ca-trust/source/anchors
DEBIAN_ANCHORS=/usr/local/share/ca-certificates

curl -fsSk "$CA_URL" -o "/tmp/$CA_NAME"
echo "SHA-256: $(sha256sum "/tmp/$CA_NAME" | cut -d' ' -f1)"

if [ -d "$ANCHORS" ]; then
    cp "/tmp/$CA_NAME" "$ANCHORS/$CA_NAME"; update-ca-trust
else
    cp "/tmp/$CA_NAME" "$DEBIAN_ANCHORS/${CA_NAME%.pem}.crt"; update-ca-certificates
fi
echo "корневой CA установлен на узле"

for ct in 101 102; do
    pct push "$ct" "/tmp/$CA_NAME" "/tmp/$CA_NAME" 2>/dev/null || continue
    pct exec "$ct" -- sh -c "cp /tmp/$CA_NAME $ANCHORS/ 2>/dev/null && update-ca-trust || \
        (cp /tmp/$CA_NAME $DEBIAN_ANCHORS/${CA_NAME%.pem}.crt && update-ca-certificates)"
    echo "корневой CA установлен в CT $ct"
done

echo "--- проверка доверия ---"
curl -fsS https://voiceapi.srv.bmstu.edu/health && echo "HTTPS доверенный"
