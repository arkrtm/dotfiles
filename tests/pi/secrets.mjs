// Synthetic values are assembled at runtime, never stored as complete credentials.
const mark = '[REDACTED]';
export const sample = 'gh' + 'p_' + 'A'.repeat(36);
const tokens = [sample, ...['o','u','s','r'].map(x => 'gh' + x + '_' + x.toUpperCase().repeat(36)),
  'gh' + 's_' + '123_' + 'part-A.part_B.part-C',
  'github' + '_pat_' + 'P'.repeat(41) + '_' + 'Q'.repeat(40),
  ...['proj-', 'svcacct-', 'ant-api03-', 'Legacy1'].map(x => 'sk' + '-' + x + 'z'.repeat(24)),
  ...['AK'+'IA','AS'+'IA'].map(x => x + 'B'.repeat(16)),
  ...['b','p','a','r','s'].map(x => 'xox' + x + '-' + '12345-ABCDEF'),
  'AI' + 'za' + 'C'.repeat(35), 'lin' + '_api_' + 'D'.repeat(40), 'npm' + '_' + 'E'.repeat(36), 'glpat' + '-' + 'F'.repeat(20)];
export const begin = '-----' + 'BEGIN PRIVATE KEY' + '-----';
const end = '-----' + 'END PRIVATE KEY' + '-----';
const body = 'M'.repeat(48);
const pem = begin + '\n' + body + '\n' + end;
const url = 'git+ssh://' + 'u:' + 'pass:%40word' + '@[::1]:22/a?b#c';
const maskedUrl = 'git+ssh://u:' + mark + '@[::1]:22/a?b#c';
export const cases = [];
for (const [i, token] of tokens.entries()) {
  cases.push([`token ${i}`, `前:${token},後`, `前:${mark},後`]);
  cases.push([`token JSON ${i}`, JSON.stringify({v:token}), JSON.stringify({v:mark})]);
}
for (const [name, input, expected] of [
  ['PEM', pem, mark], ['PEM JSON', JSON.stringify({v:pem}), JSON.stringify({v:mark})],
  ['URL', url, maskedUrl], ['stateless punctuation', tokens[5] + '.', mark + '.'],
  ['adjacent PEM', pem + pem, mark + mark], ['unclosed before valid', begin + '\n' + pem, begin + '\n' + mark],
  ['escaped boundaries', JSON.stringify(sample + '\n\t' + sample), JSON.stringify(mark + '\n\t' + mark)],
  ['ANSI boundary', '\x1b[31m' + sample, '\x1b[31m' + mark],
  ['long ANSI boundary', '\x1b[38;2;255;255;255m' + sample, '\x1b[38;2;255;255;255m' + mark],
  ['empty user', 'redis://:secret@localhost:6379/0', 'redis://:' + mark + '@localhost:6379/0'],
  ['empty user IPv6', 'rediss://:secret@[::1]:6379/0', 'rediss://:' + mark + '@[::1]:6379/0'],
  ...['redis://:@localhost', 'redis://user@localhost', 'redis://user:@localhost',
    'docker://alpine:3.20@sha256:' + '0123456789abcdef'.repeat(4),
    'https://auth.example.com/authorize?redirect_uri=http://localhost:3000&login_hint=user@example.com',
    'http://localhost:3000,admin@example.com', 'http://[::1]:3000;admin@example.com',
    'https://u:123,word@host', 'https://u:123&word@host', 'https://u:123;word@host',
    'postgres://%s:%s@%s:%d/%s', ...['$(PASS)', '%PASS%', '$env:PASS', '$1', '%s'].map(p => 'https://u:' + p + '@host')]
    .map(x => ['unchanged URL boundary or template', x, x]),
  ...['x$(PASS)', '%PASS%x', '$env:PASS-extra', '$1x', '%40'].map(p => ['literal URL password', 'https://u:' + p + '@host', 'https://u:' + mark + '@host']),
  ...[
    ['parentheses', '(https://u:p@host)', '(https://u:' + mark + '@host)'],
    ['brackets', '[https://u:p@host]', '[https://u:' + mark + '@host]'],
    ['semicolons', ';https://u:p@host;', ';https://u:' + mark + '@host;'],
    ['ampersand field', 'https://u:p@host&mode=off', 'https://u:' + mark + '@host&mode=off'],
    ...['&', ';'].map(sep => ['email after URL ' + sep, 'https://u:p@host' + sep + 'login_hint=user@example.com', 'https://u:' + mark + '@host' + sep + 'login_hint=user@example.com']),
    ['encoded at and email', 'https://u:p%40q@[::1]:443&login_hint=user@example.com', 'https://u:' + mark + '@[::1]:443&login_hint=user@example.com'],
    ['semicolon adjacent URL', 'https://u:p@host;https://v:q@other', 'https://u:' + mark + '@host;https://v:' + mark + '@other'],
    ['field contains next URL', 'https://u:p@host&next=https://v:q@other', 'https://u:' + mark + '@host&next=https://v:' + mark + '@other'],
    ['no password before email', 'https://u@host&login_hint=user@example.com', 'https://u@host&login_hint=user@example.com'],
    ['invalid first host before email', 'https://u:p@host:bad&login_hint=user@example.com', 'https://u:p@host:bad&login_hint=user@example.com'],
    ['IPv6 with brackets', '[https://u:p@[::1]:443]', '[https://u:' + mark + '@[::1]:443]'],
    ['IPv6 with field', 'https://u:p@[::1]:443&mode=off', 'https://u:' + mark + '@[::1]:443&mode=off'],
    ['invalid port', '(https://u:p@host:abc)', '(https://u:p@host:abc)'],
    ['invalid IPv6 port', '[https://u:p@[::1]:bad]', '[https://u:p@[::1]:bad]'],
    ['digest with boundary', '(docker://alpine:3.20@sha256:abcdef)', '(docker://alpine:3.20@sha256:abcdef)'],
    ['separate host and field', '(http://localhost:3000,admin@example.com)', '(http://localhost:3000,admin@example.com)'],
  ].map(([name, input, expected]) => ['URL ' + name, input, expected]),
  ['numeric password', 'https://u:3000@host', 'https://u:' + mark + '@host'],
  ['URL after separate field', 'http://localhost:3000,https://u:p@host', 'http://localhost:3000,https://u:' + mark + '@host'],
  ['URL comma in password', 'https://u:pass,word@host', 'https://u:' + mark + '@host'],
  ['URL comma before next URL', 'https://u:p@host,https://h', 'https://u:' + mark + '@host,https://h'],
  ...['、', '><', '。', '|'].map(sep => ['URL separator ' + sep, 'https://u:p@h' + sep + 'https://v:q@j', 'https://u:' + mark + '@h' + sep + 'https://v:' + mark + '@j']),
  ['URL encoded password', 'https://u:p%40q%3Ar@host/path,a@b', 'https://u:' + mark + '@host/path,a@b'],
  ['URL separators JSON', JSON.stringify({v:'https://u:p@h、https://v:q@j'}), JSON.stringify({v:'https://u:' + mark + '@h、https://v:' + mark + '@j'})],
  ['fixed tokens with punctuation', sample + '、' + tokens[18] + '。', mark + '、' + mark + '。'],
  ...['gh' + 'p_' + 'A'.repeat(37), 'AI' + 'za' + 'C'.repeat(36), 'AI' + 'za' + 'C'.repeat(35) + '_', 'AI' + 'za' + 'C'.repeat(35) + '-'].map(x => ['fixed token too long', '前' + x + '、後', '前' + x + '、後']),
  ['ASCII boundary', 'prefix' + sample, 'prefix' + sample],
  ...['sk-short', 'sk-toggleable__label-arrow', 'task-list-item-checkbox-container', 'disk-encryption-configuration-name', 'npm_config_' + 'A'.repeat(40), 'a'.repeat(40), 'a'.repeat(64), 'password=ordinary', 'aws_secret_access_key=ordinary', 'https://user@host', 'https://host:443/path@x', 'https://host:443?q=a@b', begin + '\nshort', begin + '\n' + body + '\n' + '-----END RSA PRIVATE KEY-----', 'https://u:${NAME}@host', 'https://u:$NAME@host', 'https://u:{NAME}@host', 'https://u:<NAME>@host', '"' + begin + '"; code(); "' + end + '"'].map(x => ['unchanged', x, x]),
]) cases.push([name, input, expected]);
for (const label of ['RSA ', 'EC ', 'OPENSSH ', 'ENCRYPTED ', '']) {
 const b = '-----BEGIN ' + label + 'PRIVATE KEY-----', e = '-----END ' + label + 'PRIVATE KEY-----';
 cases.push(['CRLF ' + label, b + '\r\n' + body + '\r\n' + e, mark]);
}
cases.push(['URL comma', 'https://u:pass@host,https://v:word@other', 'https://u:' + mark + '@host,https://v:' + mark + '@other']);
export const raw = 'START\n' + tokens.map(x => `前:${x},後\n${JSON.stringify({v:x})}`).join('\n') + '\n' + pem + '\n' + JSON.stringify({v:pem}) + '\n' + url + '\nEND';
export const masked = 'START\n' + tokens.map(() => `前:${mark},後\n${JSON.stringify({v:mark})}`).join('\n') + '\n' + mark + '\n' + JSON.stringify({v:mark}) + '\n' + maskedUrl + '\nEND';
export const needles = [...tokens.map(x => x.slice(-20)), body, 'pass:%40word'];
