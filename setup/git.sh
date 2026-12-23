#!/bin/sh
# git が古い Linux（Ubuntu 22.04 など）に、sudo なしで新しい git を入れる（dotf run git）。integrate と codex-review は git 2.39 以上が要る
# 版と checksum は config/git/mise/mise.lock。mise の shim を通すと git の呼び出しが毎回遅くなり、一緒に入る openssl・perl も hook の PATH に入るので、
# git だけを ~/.local/bin から直接リンクする。システムの git が新しくなったら、リンクを外してそちらに戻す
set -eu
[ "$(uname -s)" = Linux ] || exit 0
D="$(cd "$(dirname "$0")/.." && pwd)"
dst="$HOME/.local/bin/git"
ours() { case "$(readlink "$dst" 2>/dev/null)" in */conda-git/*) return 0 ;; *) return 1 ;; esac; }
if [ -e "$dst" ] && ! ours; then exit 0; fi # 自分で置いた git には触らない

sys=""
IFS=:; for d in $PATH; do case "$d" in "$HOME"/*) ;; *) if [ -x "$d/git" ]; then sys="$d/git"; break; fi ;; esac; done; unset IFS
if [ -n "$sys" ] && "$sys" patch-id --verbatim </dev/null >/dev/null 2>&1; then
  if ours; then rm -f "$dst"; echo "unlink: $dst（$sys が新しくなった）"; fi
  exit 0
fi

cd / # 呼んだ場所と HOME の設定を読ませない
unset MISE_OVERRIDE_CONFIG_FILENAMES
MISE="${DOTFILES_MISE:-$HOME/.local/bin/mise}"; export MISE_CONFIG_DIR="$D/config/git/mise"
"$MISE" install --yes --locked conda:git
w="$("$MISE" where conda:git)"
# この git は自分の中の設定と証明書だけを見るので、端末のもの（/etc/gitconfig と、会社の認証局も入る証明書の束）を使わせる
ca="$w/ssl/cacert.pem"
for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt; do if [ -r "$f" ]; then ca="$f"; break; fi; done
printf '[http]\n\tsslCAInfo = %s\n[include]\n\tpath = /etc/gitconfig\n' "$ca" > "$w/etc/gitconfig.new"
mv "$w/etc/gitconfig.new" "$w/etc/gitconfig"
[ "$(readlink "$dst" 2>/dev/null)" = "$w/bin/git" ] || { ln -sfn "$w/bin/git" "$dst"; echo "link:   $dst -> $w/bin/git"; }
