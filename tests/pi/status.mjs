// status.ts の通知（tmux と herdr の外）: 長い作業の完了と入力待ちだけを知らせる。引数: status.ts の場所
import { pathToFileURL } from "node:url";

delete process.env.TMUX_PANE; delete process.env.HERDR_ENV;
const { default: status } = await import(pathToFileURL(process.argv[2]));
const on = {}, ctx = { mode: "tui", hasUI: true, cwd: "/a;b\x07c" }, write = process.stdout.write, clock = Date.now;
let out = [], now = 1e12, fail = 0;
status({ on: (name, f) => (on[name] = f) });
Date.now = () => now;
const run = (name, want, ...steps) => {
	out = []; process.stdout.write = (s) => out.push(s);
	for (const s of steps) if (typeof s === "number") now += s * 1000; else on[s]({}, ctx);
	process.stdout.write = write;
	if (JSON.stringify(out) !== JSON.stringify(want.map((m) => (process.platform === "win32" ? "\x07" : `\x1b]777;notify;pi: ${m};/a?b?c\x07`)))) { fail = 1; console.log(`FAIL ${name}: ${JSON.stringify(out)}`); }
};
run("短い返事では鳴らさない", [], "session_start", "agent_start", 5, "agent_settled");
run("長い作業の完了と入力待ち", ["入力待ち", "完了"], "agent_start", 20, "ui_prompt_start", 1, "ui_prompt_end", "agent_start", "agent_settled");
run("作業の外の確認では鳴らさず、次の短い返事にも響かない", [], 60, "ui_prompt_start", "ui_prompt_end", 60, "agent_start", 5, "agent_settled");
Date.now = clock;
process.exit(fail);
