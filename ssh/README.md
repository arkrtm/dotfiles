# ssh

端末だけの Host は `~/.ssh/config.local`（先に読むので優先される）。鍵は端末ごとに別（ed25519）。

- mac と Linux では接続を使い回す（閉じた後も 10 分残る）。止めるホストには `ControlMaster no` と `ControlPath none` の両方を書く。今の接続を閉じるのは `ssh -O exit <host>`
- mac で HOME が 37 バイトを超えると、ソケットのパスが上限を超える。`config.local` に短い `ControlPath` を書く
- umask 002 の端末では `git pull` で設定が 664 になり、ssh が拒む。`install.sh` が直す
