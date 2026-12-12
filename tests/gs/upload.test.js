// 執行：node --test tests/gs/　（不用安裝任何套件）
// 模擬 Apps Script 環境，測試 appsscript/Code.template.gs 的上傳端點。
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs'), vm = require('vm'), path = require('path');

const template = fs.readFileSync(path.join(__dirname, '../../appsscript/Code.template.gs'), 'utf8');
const src = template.replace("'__KEY__'", "'k'");

function folder(name, opts = {}) {
  return {
    name, folders: [], files: [],
    getName() { return this.name; },
    getFoldersByName(n) { return iter(this.folders.filter(f => f.name === n)); },
    createFolder(n) { const f = folder(n, opts); this.folders.push(f); return f; },
    getFilesByName(n) { return iter(this.files.filter(f => f.name === n && !f.trashed)); },
    createFile(blob) {
      if (opts.failCreate) throw new Error('quota');
      const f = { name: blob.name, mime: blob.mime, text: Buffer.from(blob.bytes).toString('utf8'), trashed: false,
        setTrashed(v) { this.trashed = v; },
        setContent(t) { this.text = t; return this; },
        getSize() { return Buffer.byteLength(this.text, 'utf8'); } };
      this.files.push(f);
      return f;
    },
  };
}
function iter(arr) { let i = 0; return { hasNext: () => i < arr.length, next: () => arr[i++] }; }

function load(code = src, opts = {}) {
  const root = folder('我的雲端硬碟', opts);
  const ctx = {
    DriveApp: { getRootFolder: () => root },
    Utilities: {
      base64Decode: s => Array.from(Buffer.from(s, 'base64')),
      newBlob: (bytes, mime, name) => ({ bytes, mime, name,
        getDataAsString: cs => Buffer.from(bytes).toString(cs === 'UTF-8' ? 'utf8' : cs) }),
    },
    ContentService: {
      MimeType: { JSON: 'json' },
      createTextOutput: text => ({ text, setMimeType() { return this; } }),
    },
  };
  vm.createContext(ctx);
  vm.runInContext(code, ctx);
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
  for (const name of ['../x.csv', '20261211-0302.txt', '2026121-0302.csv', '20261211-0302.csv/../a.csv',
                      '20261211-0302-ABC.csv', '20261211-0302-.csv', '20261211-0302-1234567890123.csv',
                      '20261211-0302-79/../x.csv']) {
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

test('per-machine file name (night base + machine tag) is accepted', () => {
  const { post, records } = load();
  for (const name of ['20261211-0302-791518.csv', '20261211-0302-3c2ef5f7.csv']) {
    assert.strictEqual(post({ key: 'k', action: 'upload', name, data: b64(csv) }).ok, true, name);
  }
  assert.deepStrictEqual(records().files.map((f) => f.name).sort(), ['20261211-0302-3c2ef5f7.csv', '20261211-0302-791518.csv']);
});

test('second upload updates the same file in place (nothing goes to trash)', () => {
  const { post, records } = load();
  post({ key: 'k', action: 'upload', name: '20261211-0302.csv', data: b64('a\n') });
  const r = post({ key: 'k', action: 'upload', name: '20261211-0302.csv', data: b64('a\n血氧\n') });
  assert.deepStrictEqual(r, { ok: true, size: Buffer.byteLength('a\n血氧\n', 'utf8') });
  const files = records().files;
  assert.strictEqual(files.length, 1);
  assert.strictEqual(files[0].trashed, false);
  assert.strictEqual(files[0].text, 'a\n血氧\n');
});

test('template key not replaced: every request is refused', () => {
  const { post } = load(template);
  assert.deepStrictEqual(post({ key: '__KEY__', action: 'ping' }), { ok: false, error: '金鑰尚未設定' });
  assert.deepStrictEqual(post({ key: '__KEY__', action: 'upload', name: '20261211-0302.csv', data: b64(csv) }),
    { ok: false, error: '金鑰尚未設定' });
});

test('drive failure returns a JSON error, not an HTML error page', () => {
  const { post } = load(src, { failCreate: true });
  const r = post({ key: 'k', action: 'upload', name: '20261211-0302.csv', data: b64(csv) });
  assert.strictEqual(r.ok, false);
  assert.match(r.error, /^Drive 寫入失敗/);
});
