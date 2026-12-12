/**
 * 睡眠守護：夜間紀錄上傳入口（部署在 Kevin 個人 Google 帳號的 Apps Script，網頁應用程式）。
 * 手機 App POST JSON：{key, action, name, data(base64)}
 *   action=ping   → 測試連線，回 {ok:true}
 *   action=upload → 存進「我的雲端硬碟/睡眠守護/紀錄/<name>」（同名檔案原地更新內容，不進垃圾桶），回 {ok:true,size}
 * 錯誤一律回 {ok:false,error:'bad json'|'bad key'|'bad name'|'bad action'|'金鑰尚未設定'|'Drive 寫入失敗：…'}。
 *
 * 部署前把下面的 __KEY__ 換成自己產生的金鑰（同一組填進 App 設定）。真正的金鑰不要存進 repo。
 */
const KEY = '__KEY__';
const ROOT_NAME = '睡眠守護';
const SUB_NAME = '紀錄';
const NAME_RE = /^\d{8}-\d{4}(-[0-9a-z]{1,12})?\.csv$/;

function doPost(e) {
  let req;
  try {
    req = JSON.parse(e.postData.contents);
  } catch (err) {
    return out_({ ok: false, error: 'bad json' });
  }
  // 第 10 行忘了換金鑰時一律拒絕（範本的預設值是公開的）。
  if (/^_{2}KEY_{2}$/.test(KEY)) return out_({ ok: false, error: '金鑰尚未設定' });
  if (!req || req.key !== KEY) return out_({ ok: false, error: 'bad key' });

  if (req.action === 'ping') return out_({ ok: true });

  if (req.action === 'upload') {
    const name = String(req.name || '');
    if (!NAME_RE.test(name)) return out_({ ok: false, error: 'bad name' });
    try {
      const dir = subFolder_(subFolder_(DriveApp.getRootFolder(), ROOT_NAME), SUB_NAME);
      const blob = Utilities.newBlob(Utilities.base64Decode(String(req.data || '')), 'text/csv', name);
      const old = dir.getFilesByName(name);
      // 同名檔案原地更新：檔案 ID 不變、不在垃圾桶累積舊版本；失敗時舊內容還在。
      const f = old.hasNext() ? old.next().setContent(blob.getDataAsString('UTF-8')) : dir.createFile(blob);
      return out_({ ok: true, size: f.getSize() });
    } catch (err) {
      return out_({ ok: false, error: 'Drive 寫入失敗：' + err.message });
    }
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
