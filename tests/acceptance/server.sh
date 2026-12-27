#!/bin/sh
# サーバーの端末（install.sh --server）の受け入れ検査:
# - モデルの名前・文脈の長さ・package の版が、ばらばらの設定の間で揃っている
# - bin/pi-discord を偽の Discord と偽の pi につなぎ、許した人だけが使えること・確認の往復・つなぎ直しを見る（tests/pi/discord.mjs）
# - 本物の pi があれば、サーバーの設定のまま偽の oMLX につないで動かす
#   sh tests/acceptance/server.sh      失敗した項目と要約だけ
#   V=1 sh tests/acceptance/server.sh  通った項目も
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
P="$ROOT/config/pi/server"; O="$ROOT/config/omlx"
fail=0
ok() { [ -n "${V:-}" ] && echo "ok   $1"; return 0; }
ng() { echo "FAIL $1"; fail=1; }
skip() { echo "省いた $1"; }
chk() { n="$1"; shift; if "$@"; then ok "$n"; else ng "$n"; fi; }

same() { jq -en "$@" > /dev/null; }

for t in jq node pi; do # HOME を替えると mise の shim が使えないので、先に本物の場所を PATH に入れる
  p="$(mise which "$t" 2>/dev/null || command -v "$t")" && PATH="$(dirname "$p"):$PATH"
done
T=""; trap 'trap "" HUP INT TERM; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
T="$(trap '' HUP INT TERM; mktemp -d)"
export TMPDIR="$T"

m="$(sed -n 's|^REPO=.*/||p' "$ROOT/setup/server.sh")"
chk "モデルの名前が揃っている（${m}）" same --arg m "$m" --slurpfile s "$P/settings.json" --slurpfile p "$P/models.json" --slurpfile o "$O/model_settings.json" \
  '$s[0].defaultModel == $m and $s[0].enabledModels == ["omlx/" + $m] and $p[0].providers.omlx.models[0].id == $m and ($o[0].models | keys) == [$m]'
chk "auto mode の判定のモデルが、pi と oMLX の両方にある" same --slurpfile a "$P/automode.json" --slurpfile p "$P/models.json" --slurpfile o "$O/model_settings.json" \
  '($a[0].autoMode.classifierModel | ltrimstr("omlx/")) as $j | ($p[0].providers.omlx.models | any(.id == $j)) and ($o[0].models[].additional_aliases | index($j)) != null'
chk "文脈の長さが揃っている" same --slurpfile p "$P/models.json" --slurpfile o "$O/model_settings.json" '[$p[0].providers.omlx.models[].contextWindow, $o[0].models[].max_context_window] | unique | length == 1'
chk "pi のつなぎ先が oMLX の待ち受けと同じ" same --slurpfile p "$P/models.json" --slurpfile o "$O/settings.json" '$p[0].providers.omlx.baseUrl == "http://\($o[0].server.host):\($o[0].server.port)/v1"'
chk "auto mode の規則は、判定のモデルのほかは共通のものと同じ" same --slurpfile a "$P/automode.json" --slurpfile b "$ROOT/config/pi/automode.json" '($a[0] | del(.autoMode.classifierModel)) == ($b[0] | del(.autoMode.classifierModel))'
chk "package の版は共通のものと同じ" same --slurpfile a "$P/settings.json" --slurpfile b "$ROOT/config/pi/settings.json" '$a[0].packages - $b[0].packages == []'
chk "モデルはコミットに固定" grep -qE '^REV=[0-9a-f]{40}$' "$ROOT/setup/server.sh"

if node -e 'process.exit(typeof WebSocket === "function" ? 0 : 1)' 2>/dev/null; then
  o="$(node "$ROOT/tests/pi/discord.mjs" "$ROOT" "$T/h" 2>&1)" && ok "pi-discord の振る舞い" || ng "pi-discord の振る舞い: $o"
  if [ -n "${V:-}" ]; then printf '%s\n' "$o"; else printf '%s\n' "$o" | grep '^省いた'; fi
else skip "pi-discord の振る舞い（WebSocket のある node が無い）"
fi

[ "$fail" = 0 ] && echo "acceptance server: ok"
[ "$fail" = 0 ]
