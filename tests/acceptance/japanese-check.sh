#!/bin/sh
# japanese-check の受け入れ検査: 日本語でない応答だけ終了コード 2 と書き直しの指示を返す
#   sh tests/acceptance/japanese-check.sh
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
command -v jq >/dev/null 2>&1 || { echo "FAIL jq が無い（mise で入る）"; exit 1; }
# t <期待する終了コード> <説明> <応答> [stop_hook_active]
t() {
  err="$(jq -n --arg m "$3" --argjson s "${4:-false}" '{last_assistant_message: $m, stop_hook_active: $s}' | sh "$ROOT/bin/japanese-check" 2>&1)"; rc=$?
  if [ "$rc" = "$1" ] && { [ "$rc" = 0 ] || [ -n "$err" ]; }; then [ -z "${V:-}" ] || echo "ok   $2"; else echo "FAIL $2: rc=$rc $err"; fail=1; fi
}
en='I have finished the implementation and all of the tests are passing now, please review the change.'
unset CLAUDE_CODE_ENTRYPOINT
t 2 "英語" "$en"
t 0 "書き直しは 1 回だけ求める" "$en" true
CLAUDE_CODE_ENTRYPOINT=sdk-cli; export CLAUDE_CODE_ENTRYPOINT
t 0 "claude -p では何もしない（頼んだ英語の本文が失われるため）" "$en"
unset CLAUDE_CODE_ENTRYPOINT
t 2 "中国語" '我已经完成了所有的实现工作，测试全部通过，请检查一下这些更改，如果有问题请告诉我，我会马上修改。'
t 2 "韓国語" '구현을 모두 마쳤고 모든 테스트가 통과했습니다. 변경 사항을 검토해 주시고 문제가 있으면 알려 주세요.'
t 0 "日本語" '実装が終わり、検査もすべて通りました。変更を確認してください。'
t 0 "英語の用語が多い日本語" 'codex-review branch が PASS しました。GitHub Actions の check・linux・windows は success、mac は queued のままです。'
t 0 "短い返事" 'OK, done.'
t 0 "空の応答" ''
t 0 "コードと URL は数えない" "動かし方:
\`\`\`bash
$en
\`\`\`
https://example.com/a/very/long/path/with/many/words/in/it/for/the/check"
printf 'not json' | sh "$ROOT/bin/japanese-check" 2>/dev/null || { echo "FAIL 読めない入力で止める"; fail=1; }
[ "$fail" = 0 ] && echo "acceptance japanese-check: ok"
[ "$fail" = 0 ]
