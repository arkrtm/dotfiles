#!/bin/sh
# git が古い Linux（Ubuntu 22.04 など）に、sudo なしで新しい git を入れる（dotf run git）。integrate と codex-review は git 2.39 以上が要る
# 版と checksum は config/git/mise/mise.lock。git だけを ~/.local/bin から直接リンクする（一緒に入る openssl・perl は見せない）。
# ほかの道具とは別の場所（MISE_DATA_DIR）に入れる: 同じ場所だと mise が git の shim も作り、その shim は毎回 数秒かかったうえに古い git を起動する。
# システムの git が新しくなったら、リンクを外してそちらに戻す
set -eu
[ "$(uname -s)" = Linux ] || exit 0
D="$(cd "$(dirname "$0")/.." && pwd)"
dst="$HOME/.local/bin/git"
ours() { case "$(readlink "$dst" 2>/dev/null)" in */conda-git/*) return 0 ;; *) return 1 ;; esac; }
if [ -e "$dst" ] && ! ours; then exit 0; fi # 自分で置いた git には触らない

cd / # 呼んだ場所と HOME の設定を読ませない
unset MISE_OVERRIDE_CONFIG_FILENAMES
MISE="${DOTFILES_MISE:-$HOME/.local/bin/mise}"; export MISE_CONFIG_DIR="$D/config/git/mise"
# 前の版は、ほかの道具と同じ場所に入れていた。使わなくなってから、shim ごと消す
clean_old() {
  old="$HOME/.local/share/mise"
  [ -d "$old/installs/conda-git" ] || return 0
  MISE_DATA_DIR="$old" "$MISE" uninstall --yes --all conda:git
  for n in git git-cvsserver git-receive-pack git-shell git-upload-archive git-upload-pack gitk scalar; do rm -f "$old/shims/$n"; done
}

sys=""
IFS=:; for d in $PATH; do case "$d" in "$HOME"/*) ;; *) if [ -x "$d/git" ]; then sys="$d/git"; break; fi ;; esac; done; unset IFS
if [ -n "$sys" ] && "$sys" patch-id --verbatim </dev/null >/dev/null 2>&1; then
  if ours; then rm -f "$dst"; echo "unlink: ${dst}（$sys が新しくなった）"; fi
  clean_old
  exit 0
fi

export MISE_DATA_DIR="$HOME/.local/share/dotfiles-git"
"$MISE" install --yes --locked conda:git
w="$("$MISE" where conda:git)"
# この git は自分の中の設定と証明書だけを見るので、端末のもの（/etc/gitconfig と、会社の認証局も入る証明書の束）を使わせる
ca="$w/ssl/cacert.pem"
for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt; do if [ -r "$f" ]; then ca="$f"; break; fi; done
printf '[http]\n\tsslCAInfo = %s\n[include]\n\tpath = /etc/gitconfig\n' "$ca" > "$w/etc/gitconfig.new"
mv "$w/etc/gitconfig.new" "$w/etc/gitconfig"
[ "$(readlink "$dst" 2>/dev/null)" = "$w/bin/git" ] || { ln -sfn "$w/bin/git" "$dst"; echo "link:   $dst -> $w/bin/git"; }
clean_old
