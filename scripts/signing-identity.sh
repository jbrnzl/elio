#!/bin/zsh
# Prints the SHA-1 of a valid signing identity of the given kind, only if its certificate belongs to the personal team.
set -euo pipefail
TEAM=8U28828DZ7
kind=$1
for hash in $(security find-identity -v -p codesigning | grep "\"$kind:" | grep -v REVOKED | awk '{print $2}'); do
    subject=$(security find-certificate -a -Z -p | awk -v h="$hash" '
        /^SHA-1 hash:/ { take = ($3 == h); next }
        take { print }
        take && /END CERTIFICATE/ { take = 0 }' | openssl x509 -noout -subject)
    if [[ $subject == *"OU=$TEAM,"* ]]; then
        echo "$hash"
        exit 0
    fi
done
exit 1
