#!/bin/sh
# pi の設定と拡張の受け入れ検査:
# - config/pi の JSON が読め、パッケージの版が固定され、役の名前とモデルが揃い、モデルの提供元が guard.ts の許可の中にある
# - guard.ts の判定（tests/pi/guard.mjs。node だけで動く）
# - 本物の pi を RPC で偽のモデルのサーバーにつなぎ、自作の拡張と（PACKAGES=1 なら）package の振る舞いを見る（tests/pi/rpc.mjs。pi が無ければ省く）
# Windows は Git Bash で動かす（シンボリックリンクを作れること）。端末と Paseo のつなぎは、NODE_PTY=<node-pty を入れたディレクトリ> で tests/pi/paseo-pty.mjs が見る
#   sh tests/acceptance/pi.sh      失敗した項目と要約だけ
#   V=1 sh tests/acceptance/pi.sh  通った項目も
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
P="$ROOT/config/pi"
fail=0
ok() { [ -n "${V:-}" ] && echo "ok   $1"; return 0; }
ng() { echo "FAIL $1"; fail=1; }
skip() { echo "省いた $1"; }
install() { (cd "$H" && athome "$H" pi install "$1" > "$T/log" 2>&1) || { cat "$T/log"; return 1; }; }
chk() { n="$1"; shift; if "$@"; then ok "$n"; else ng "$n"; fi; }

case "$(uname -s)" in MINGW* | MSYS*)
  win=1; export MSYS=winsymlinks:nativestrict ;;
*) win="" ;; esac
# HOME を <1> にする（Windows の pi と node は USERPROFILE を見る）
athome() { h="$1"; shift; if [ -n "$win" ]; then HOME="$h" USERPROFILE="$(cygpath -w "$h")" "$@"; else HOME="$h" "$@"; fi; }
# 偽の道具 <1>（sh のスクリプト）を起動できる形にする。Windows は .exe しか起動しないので、隣のスクリプトを sh で動かすだけの .exe を並べる
fake() {
  chmod +x "$1"
  [ -n "$win" ] || return 0
  [ -e "$T/fake.exe" ] || FAKE_SH="$(cygpath -w "$(command -v sh)")" FAKE_OUT="$(cygpath -w "$T/fake.exe")" powershell.exe -NoProfile -Command '
    $src = "using System; using System.Diagnostics; class P { static int Main(string[] a) { string me = Process.GetCurrentProcess().MainModule.FileName; ProcessStartInfo i = new ProcessStartInfo(@SH@, (char)34 + me.Substring(0, me.Length - 4) + (char)34 + (char)32 + String.Join(((char)32).ToString(), a)); i.UseShellExecute = false; Process p = Process.Start(i); p.WaitForExit(); return p.ExitCode; } }"
    Add-Type -TypeDefinition $src.Replace("@SH@", "@" + [char]34 + $env:FAKE_SH + [char]34) -OutputAssembly $env:FAKE_OUT -OutputType ConsoleApplication'
  cp "$T/fake.exe" "$1.exe"
}

# HOME を替えると mise の shim が設定を読めないので、替える前に本物の場所を PATH の先頭に入れる
for t in jq uv node pi; do
  p="$(mise which "$t" 2>/dev/null || command -v "$t")" || continue
  [ -z "$win" ] || p="$(cygpath -u "$p")"
  PATH="$(dirname "$p"):$PATH"
done
[ -z "$win" ] || PATH="$ROOT/windows/posix/shims:$PATH" # jq は CR を付けない方を使う
T=""; trap 'trap "" HUP INT TERM; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
T="$(trap '' HUP INT TERM; mktemp -d)"
export TMPDIR="$T" # npm で入れた pi は、一時ディレクトリの直下にキャッシュを残す

for f in settings mcp subagents automode web-search; do chk "$f.json は JSON として読める" jq -e . "$P/$f.json" >/dev/null; done
loose="$(jq -r '.packages[] | if type == "object" then .source else . end | select(test("^npm:.+@[0-9]+\\.[0-9]+\\.[0-9]+$|^git:.+@v[0-9.]+$") | not)' "$P/settings.json")"
chk "パッケージの版はすべて固定（${loose:-固定でないもの無し}）" test -z "$loose"
allowed="$(sed -n 's/^export const ALLOWED_PROVIDERS = \[\(.*\)\];$/\1/p' "$P/extensions/guard.ts" | tr -d '",')"
chk "web の検索は OpenAI だけ（中国の提供元も入っている package なので）" jq -e '.provider == "openai" and .webSearch.allowedProviders == ["openai"] and .fetchRouting == {providers: ["http"], allowRemoteHostedProviders: false}' "$P/web-search.json" >/dev/null
for m in $(jq -r '.defaultProvider + "/", .enabledModels[]' "$P/settings.json") $(jq -r .autoMode.classifierModel "$P/automode.json") $(sed -n 's/^model: //p' "$P"/agents/*.md); do
  case " $allowed " in *" ${m%%/*} "*) ok "提供元は許可の中: $m" ;; *) ng "提供元が guard.ts の許可に無い: $m" ;; esac
done
v="$(sed -n 's|^"github:earendil-works/pi" = "\([0-9.]*\)".*|\1|p' "$ROOT/config/mise/config.toml")"
chk "CI の pi の版は mise と同じ（${v:-なし}）" grep -qF "pi-coding-agent@${v:-なし}" "$ROOT/.github/workflows/check.yml"
for m in $(jq -r '.compaction.modelOverrides | keys[]' "$P/settings.json"); do chk "要約の設定のモデルを使っている: $m" jq -e --arg m "$m" '.enabledModels | index($m)' "$P/settings.json" >/dev/null; done
for r in plan impl verify explore; do chk "役の名前: $r" grep -qx "name: $r" "$P/agents/$r.md"; done

# 拡張は TypeScript のまま読むので、型を外せる node（22.18 以降）が要る
if node -e 'process.exit(process.features.typescript ? 0 : 1)' 2>/dev/null; then
  mkdir "$T/real" "$T/probe"; ln -s real "$T/g" # HOME がリンクでも守る
  o="$(athome "$T/probe" env NODE_NO_WARNINGS=1 node "$ROOT/tests/pi/guard.mjs" "$P/extensions/guard.ts" 2>&1)" && rc=0 || rc=$?
  chk "一時 HOME の指定がない guard は書き込まず拒否" sh -c '[ "$1" != 0 ] && printf "%s" "$2" | grep -q "一時 HOME が一致しません" && [ -z "$(ls -A "$3")" ]' sh "$rc" "$o" "$T/probe"
  mkdir -p "$T/probe/.pi/agent" "$T/probe/repo" "$T/other"
  # macOS には timeout がない。拒否が壊れてサーバーが残っても Node 内で終える。
  deadline='data:text/javascript,setTimeout(()=>process.exit(124),5000).unref()'
  for script in rpc paseo-pty; do
    for supplied in missing mismatch cwd; do
      case "$supplied" in
        missing) set -- "$T/probe/repo" "$ROOT/bin/pi-paseo" "$T/probe" ;;
        mismatch) set -- "$T/probe/repo" "$ROOT/bin/pi-paseo" "$T/probe" "$T/other" ;;
        cwd) set -- "$T/other" "$ROOT/bin/pi-paseo" "$T/probe" "$T/probe" ;;
      esac
      if [ "$script" = rpc ]; then
        case "$supplied" in missing) set -- "$T/probe/repo" ;; mismatch) set -- "$T/probe/repo" "$T/other" ;; cwd) set -- "$T/other" "$T/probe" ;; esac
      fi
      o="$(athome "$T/probe" env NODE_NO_WARNINGS=1 node --import "$deadline" "$ROOT/tests/pi/$script.mjs" "$@" 2>&1)" && rc=0 || rc=$?
      chk "$script: $supplied HOME は副作用前に拒否" sh -c '[ "$1" != 0 ] && printf "%s" "$2" | grep -q "一時 HOME が一致しません" && [ -z "$(ls -A "$3/.pi/agent")" ] && [ -z "$(ls -A "$3/repo")" ] && [ -z "$(ls -A "$4")" ]' sh "$rc" "$o" "$T/probe" "$T/other"
      rm -f "$T/probe/.pi/agent/models.json"
    done
  done
  o="$(athome "$T/g" env NODE_NO_WARNINGS=1 node "$ROOT/tests/pi/guard.mjs" "$P/extensions/guard.ts" "$T/g" 2>&1)" && ok "guard の判定" || ng "guard の判定: $o"
  [ -z "${V:-}" ] || printf '%s\n' "$o"
  o="$(NODE_NO_WARNINGS=1 node "$ROOT/tests/pi/status.mjs" "$P/extensions/status.ts" 2>&1)" && ok "通知の判定" || ng "通知の判定: $o"
else skip "guard と通知の判定（TypeScript を読める node が無い）"
fi

if command -v pi >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  # 指定したモデルを、固定した版の pi が知っている（無い名前でも pi は起動する）。ログインしていない提供元は一覧に出ないので、偽のログインを置く
  mkdir "$T/pihome"
  printf '%s' '{"openai-codex":{"type":"oauth","access":"x","refresh":"x","expires":9999999999999}}' > "$T/pihome/auth.json"
  athome "$T" env PI_CODING_AGENT_DIR="$T/pihome" PI_OFFLINE=1 pi --list-models gpt 2>&1 | awk '{ print $1 "/" $2, $3 }' > "$T/models"
  for m in $(jq -r '.defaultProvider + "/" + .defaultModel, .enabledModels[]' "$P/settings.json") $(jq -r .autoMode.classifierModel "$P/automode.json") $(sed -n 's/^model: //p' "$P"/agents/*.md); do
    chk "pi が知っているモデル: $m" grep -q "^$m " "$T/models"
  done
  for m in $(jq -r '.compaction.modelOverrides | keys[]' "$P/settings.json"); do
    chk "要約の設定は窓が 500K のモデルだけ: $m" grep -qx "$m 500K" "$T/models"
  done
  H="$T/h"; A="$H/.pi/agent"; mkdir -p "$A/extensions" "$H/bin" "$H/repo"
  ln -s "$P"/extensions/*.ts "$A/extensions/"; ln -s "$P/themes" "$A/themes"; ln -s "$P/agents" "$A/agents"
  jq '.packages = [] | del(.enabledModels)' "$P/settings.json" > "$A/settings.json" # パッケージの取得はしない（ネットワーク無し）
  ln -s "$ROOT/bin/integrate-hook" "$ROOT/bin/integrate" "$ROOT/bin/japanese-check" "$ROOT/bin/pi-paseo" "$H/bin/"
  printf '#!/bin/sh\necho "a.py:1:1: F401 unused"; exit 1\n' > "$H/bin/ruff"; fake "$H/bin/ruff"
  if [ -n "$win" ]; then ln -s "$ROOT" "$H/dotfiles"; fi
  # PACKAGES=1: 本物の package（npm と GitHub から取る）も入れて、一緒に動くことと auto mode の判定を見る。CI が使う
  if [ -n "${PACKAGES:-}" ]; then
    mkdir -p "$A/extensions/pi-automode"; ln -s "$P/subagents.json" "$A/"
    sed -n 's|^"~/\(.*web-search.json\)" = .*|\1|p' "$ROOT/dotfiles.toml" | while read -r l; do ln -s "$P/web-search.json" "$H/$l"; done # 実際の置き先に
    jq '.autoMode.classifierModel = "openai/gate"' "$P/automode.json" > "$A/extensions/pi-automode/config.json"
    jq 'del(.enabledModels)' "$P/settings.json" > "$A/settings.json"; sed 's|^model: .*|model: openai/mock|' "$P/agents/explore.md" > "$T/explore.md"
    rm "$A/agents"; mkdir "$A/agents"; mv "$T/explore.md" "$A/agents/"
    for p in $(jq -r '.packages[] | if type == "object" then .source else . end' "$P/settings.json"); do
      chk "package を取得できる: $p" install "$p"
    done
  else skip "package を入れた pi の検査（PACKAGES=1 で動かす。ネットワークが要る）"
  fi
  if [ -n "$win" ]; then jq -s '.[0] * .[1]' "$A/settings.json" "$ROOT/windows/pi/settings.json" > "$T/s.json" && mv "$T/s.json" "$A/settings.json"; fi
  # 偽の tinymemory: 引数と標準入力を saved に残す。save-fails があれば失敗する
  cat > "$H/bin/tinymemory" <<'SH'
#!/bin/sh
[ ! -e "$HOME/save-fails" ] || { echo "disk full" >&2; exit 1; }
{ echo "$*"; cat; } > "$HOME/saved"
echo "Saved 20260101-000000-abcd (session, project: x) → /x"
SH
  fake "$H/bin/tinymemory"
  (cd "$H/repo" && git init -q && git remote add origin https://example.invalid/x.git && echo SECRET_VALUE > .env)
  o="$(cd "$H/repo" && athome "$H" env PATH="$H/bin:$PATH" GIT_CONFIG_GLOBAL=/dev/null TMUX_PANE='' NODE_NO_WARNINGS=1 node "$ROOT/tests/pi/rpc.mjs" "$H/repo" "$H" 2>&1)" \
    && ok "pi を動かした振る舞い" || ng "pi を動かした振る舞い: $o"
  if [ -n "${V:-}" ]; then printf '%s\n' "$o"; else printf '%s\n' "$o" | grep '^省いた'; fi
  if [ -n "${NODE_PTY:-}" ]; then
    # パイプでは受け取らない（残った子が握っていると、いつまでも終わらない）
    if (cd "$H/repo" && athome "$H" env V=1 PATH="$H/bin:$PATH" timeout 200 node "$ROOT/tests/pi/paseo-pty.mjs" "$H/repo" "$ROOT/bin/pi-paseo" "$NODE_PTY" "$H" > "$T/pty.log" 2>&1); then ok "端末の pi と Paseo のつなぎ"
    else ng "端末の pi と Paseo のつなぎ: $(cat "$T/pty.log")"; fi
  fi
else skip "pi を動かす検査（pi か node が無い）"
fi

[ "$fail" = 0 ] && echo "acceptance pi: ok"
[ "$fail" = 0 ]
