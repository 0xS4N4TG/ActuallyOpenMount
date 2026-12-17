#!/usr/bin/env bash
# Signs build/Lockling.dmg for Sparkle and writes site/public/appcast.xml,
# the feed every installed Lockling checks once a day. Run it after
# scripts/build-app.sh and before deploying the site:
#
#   SPARKLE_BIN=/path/to/Sparkle/bin scripts/publish-appcast.sh
#
# The release notes come from site/src/changelog.json, the same file the
# site's /changelog page shows, so add the new version's entry there first.
# (Passing notes as an argument, one line per change, still overrides it.)
#
# The DMG must be attached to the GitHub release tagged v<version>; the feed
# points at that exact file, not "latest", so a check can't race a release.
# sign_update reads the private key from the login Keychain (made once with
# Sparkle's generate_keys; the public half is config/sparkle-public-key).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Lockling.app"
DMG="$ROOT/build/Lockling.dmg"
FEED="$ROOT/site/public/appcast.xml"
CHANGELOG="$ROOT/site/src/changelog.json"
BIN="${SPARKLE_BIN:?set SPARKLE_BIN to the bin folder of a Sparkle release}"

[[ -f "$DMG" && -d "$APP" ]] || { echo "error: build the app first (scripts/build-app.sh)." >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist" 2>/dev/null || true)"
[[ -n "$KEY" ]] || { echo "error: this build has no SUPublicEDKey; add config/sparkle-public-key and rebuild." >&2; exit 1; }

# Notes: the argument if given, else this version's entry in the changelog.
if [[ $# -gt 0 ]]; then
  NOTES="$1"
else
  NOTES="$(python3 -I - "$CHANGELOG" "$VERSION" <<'PY'
import json, sys
entries = json.load(open(sys.argv[1]))
match = [e for e in entries if e.get("version") == sys.argv[2]]
if not match:
    sys.exit(f"error: no {sys.argv[2]} entry in site/src/changelog.json; add it first.")
if entries[0].get("version") != sys.argv[2]:
    sys.exit(f"error: {sys.argv[2]} must be the first (newest) entry in site/src/changelog.json.")
print("\n".join(c["text"] for c in match[0]["changes"]))
PY
)"
fi
[[ -n "$NOTES" ]] || { echo "error: no release notes." >&2; exit 1; }

# The Keychain key must be the one the app trusts, or every update is rejected.
KEYCHAIN_PUB="$("$BIN/generate_keys" --account lockling -p 2>/dev/null | tr -d '[:space:]')"
[[ "$KEYCHAIN_PUB" == "$KEY" ]] || { echo "error: the Keychain update key doesn't match SUPublicEDKey in the app." >&2; exit 1; }

# sign_update prints: sparkle:edSignature="..." length="..."
SIG_ATTRS="$("$BIN/sign_update" --account lockling "$DMG")"
[[ "$SIG_ATTRS" == *edSignature=* ]] || { echo "error: sign_update failed: $SIG_ATTRS" >&2; exit 1; }
# Refuse to publish a signature the app would reject.
SIG="$(sed -E 's/.*edSignature="([^"]+)".*/\1/' <<<"$SIG_ATTRS")"
"$BIN/sign_update" --account lockling --verify "$DMG" "$SIG" >/dev/null

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
ITEMS=""
while IFS= read -r line; do
  [[ -n "$line" ]] && ITEMS+="<li>$(esc <<<"$line")</li>"
done <<<"$NOTES"

mkdir -p "$(dirname "$FEED")"
cat >"$FEED" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Lockling</title>
    <link>https://actuallyopenmount.space/appcast.xml</link>
    <item>
      <title>Lockling $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<ul>$ITEMS</ul>]]></description>
      <enclosure url="https://github.com/0xS4N4TG/lockling/releases/download/v$VERSION/Lockling.dmg" type="application/octet-stream" $SIG_ATTRS />
    </item>
  </channel>
</rss>
EOF
plutil -lint "$FEED" >/dev/null 2>&1 || xmllint --noout "$FEED"
echo "Wrote $FEED for Lockling $VERSION (build $BUILD)."
echo "Next: attach build/Lockling.dmg to the GitHub release v$VERSION, then deploy the site."
