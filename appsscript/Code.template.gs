/**
 * 睡眠守護：夜間紀錄上傳入口（部署在 Kevin 個人 Google 帳號的 Apps Script，網頁應用程式）。
 * 手機 App POST JSON：{key, action, name, data(base64)}
 *   action=ping   → 測試連線，回 {ok:true}
 *   action=upload → 存進「我的雲端硬碟/睡眠守護/紀錄/<name>」（同名先丟垃圾桶再存），回 {ok:true,size}
 * 錯誤一律回 {ok:false,error:'bad json'|'bad key'|'bad name'|'bad action'}。
 *
 * 部署前把下面的 __KEY__ 換成自己產生的金鑰（同一組填進 App 設定）。真正的金鑰不要存進 repo。
 */
const KEY = '__KEY__';
const ROOT_NAME = '睡眠守護';
const SUB_NAME = '紀錄';
const NAME_RE = /^\d{8}-\d{4}\.csv$/;

function doPost(e) {
  let req;
  try {
    req = JSON.parse(e.postData.contents);
  } catch (err) {
    return out_({ ok: false, error: 'bad json' });
  }
  if (!req || req.key !== KEY) return out_({ ok: false, error: 'bad key' });

  if (req.action === 'ping') return out_({ ok: true });

  if (req.action === 'upload') {
    const name = String(req.name || '');
    if (!NAME_RE.test(name)) return out_({ ok: false, error: 'bad name' });
    const dir = subFolder_(subFolder_(DriveApp.getRootFolder(), ROOT_NAME), SUB_NAME);
    const old = dir.getFilesByName(name);
    while (old.hasNext()) old.next().setTrashed(true);
    const bytes = Utilities.base64Decode(String(req.data || ''));
    const f = dir.createFile(Utilities.newBlob(bytes, 'text/csv', name));
    return out_({ ok: true, size: f.getSize() });
  }

  return out_({ ok: false, error: 'bad action' });
}

function subFolder_(parent, name) {
  const it = parent.getFoldersByName(name);
  return it.hasNext() ? it.next() : parent.createFolder(name);
}

function out_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}
