#!/usr/bin/env bash
# Builds a signed release APK for the live server and puts it on the site.
#
#   tool/release_android.sh "What's new, in one line"
#
# 1. Bump `version:` in pubspec.yaml first (e.g. 1.0.0+1 → 1.0.1+2). The
#    number after + must go up, or phones won't treat it as an update.
# 2. Run this. It reads DOMAIN from Aura-backend/deploy/.env.prod, builds
#    with the app pointed at https://DOMAIN, and rebuilds the site.
# 3. Publish: Aura-backend/deploy/deploy.sh ubuntu@<host> (copies the site).
#
# Signing uses android/key.properties → ~/.saarthi-release/ (see README.txt).
set -euo pipefail
cd "$(dirname "$0")/.."            # saarthi/
NOTES="${1:-}"
ENV=../Aura-backend/deploy/.env.prod
DOMAIN=$(grep '^DOMAIN=' "$ENV" | cut -d= -f2)
case "$DOMAIN" in ""|*example*) echo "Set DOMAIN in $ENV first"; exit 1;; esac
[ -f android/key.properties ] || { echo "android/key.properties missing: the release key isn't set up"; exit 1; }

VERSION_LINE=$(grep '^version:' pubspec.yaml | awk '{print $2}')
VERSION=${VERSION_LINE%%+*}
BUILD=${VERSION_LINE##*+}
echo "== Saarthi $VERSION ($BUILD) for https://$DOMAIN"

flutter build apk --release \
  --dart-define=AURA_API_BASE_URL="https://$DOMAIN" \
  --dart-define=AURA_SITE_URL="https://$DOMAIN"

python3 tool/build_site.py --apk build/app/outputs/flutter-apk/app-release.apk \
  --version "$VERSION" --build "$BUILD" --notes "$NOTES"
echo "Next: ../Aura-backend/deploy/deploy.sh ubuntu@<host>   (publishes the site with the APK)"
