// 執行：node --test tests/gs/　（不用安裝任何套件）
// 模擬 Apps Script 環境，測試 appsscript/Code.template.gs 的上傳端點。
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs'), vm = require('vm'), path = require('path');

const src = fs.readFileSync(path.join(__dirname, '../../appsscript/Code.template.gs'), 'utf8')
  .replace("'__KEY__'", "'k'");

function folder(name) {
  return {
    name, folders: [], files: [],
    getName() { return this.name; },
    getFoldersByName(n) { return iter(this.folders.filter(f => f.name === n)); },
    createFolder(n) { const f = folder(n); this.folders.push(f); return f; },
    getFilesByName(n) { return iter(this.files.filter(f => f.name === n && !f.trashed)); },
    createFile(blob) {
      const f = { name: blob.name, mime: blob.mime, text: Buffer.from(blob.bytes).toString('utf8'), trashed: false,
        setTrashed(v) { this.trashed = v; }, getSize() { return blob.bytes.length; } };
      this.files.push(f);
      return f;
    },
  };
}
function iter(arr) { let i = 0; return { hasNext: () => i < arr.length, next: () => arr[i++] }; }

function load() {
  const root = folder('我的雲端硬碟');
  const ctx = {
    DriveApp: { getRootFolder: () => root },
    Utilities: {
      base64Decode: s => Array.from(Buffer.from(s, 'base64')),
      newBlob: (bytes, mime, name) => ({ bytes, mime, name }),
    },
    ContentService: {
      MimeType: { JSON: 'json' },
      createTextOutput: text => ({ text, setMimeType() { return this; } }),
    },
  };
  vm.createContext(ctx);
  vm.runInContext(src, ctx);
  const post = body => JSON.parse(ctx.doPost({ postData: { contents: typeof body === 'string' ? body : JSON.stringify(body) } }).text);
  const records = () => {
    const a = root.folders.find(f => f.name === '睡眠守護');
    return a && a.folders.find(f => f.name === '紀錄');
  };
  return { post, records };
}

const csv = 'time,spo2,hr,motion,state,watts,event\n2026-12-11T03:02:47+08:00,,,,,10.9,呼吸器\n';
const b64 = s => Buffer.from(s, 'utf8').toString('base64');

test('ping ok', () => {
  assert.deepStrictEqual(load().post({ key: 'k', action: 'ping' }), { ok: true });
});

test('bad key', () => {
  assert.deepStrictEqual(load().post({ key: 'x', action: 'ping' }), { ok: false, error: 'bad key' });
});

test('bad json', () => {
  assert.deepStrictEqual(load().post('{nope'), { ok: false, error: 'bad json' });
});

test('bad action', () => {
  assert.deepStrictEqual(load().post({ key: 'k', action: 'delete' }), { ok: false, error: 'bad action' });
});

test('rejects bad names', () => {
  const { post, records } = load();
  for (const name of ['../x.csv', '20261211-0302.txt', '2026121-0302.csv', '20261211-0302.csv/../a.csv']) {
    assert.deepStrictEqual(post({ key: 'k', action: 'upload', name, data: b64(csv) }), { ok: false, error: 'bad name' }, name);
  }
  assert.ok(!records() || records().files.length === 0);
});

test('upload creates folders and file with decoded content', () => {
  const { post, records } = load();
  const r = post({ key: 'k', action: 'upload', name: '20261211-0302.csv', data: b64(csv) });
  assert.strictEqual(r.ok, true);
  assert.strictEqual(r.size, Buffer.byteLength(csv, 'utf8'));
  const files = records().files;
  assert.strictEqual(files.length, 1);
  assert.strictEqual(files[0].name, '20261211-0302.csv');
  assert.strictEqual(files[0].mime, 'text/csv');
  assert.strictEqual(files[0].text, csv);
});

test('second upload trashes old file of same name', () => {
  const { post, records } = load();
  post({ key: 'k', action: 'upload', name: '20261211-0302.csv', data: b64('a\n') });
  post({ key: 'k', action: 'upload', name: '20261211-0302.csv', data: b64('a\nb\n') });
  const files = records().files;
  assert.strictEqual(files.length, 2);
  assert.strictEqual(files[0].trashed, true);
  assert.strictEqual(files[1].trashed, false);
  assert.strictEqual(files[1].text, 'a\nb\n');
});
