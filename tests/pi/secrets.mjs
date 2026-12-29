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
