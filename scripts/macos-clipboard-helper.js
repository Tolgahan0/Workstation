#!/usr/bin/osascript -l JavaScript
// Workstation pano yardımcısı (MacBook): Mac mini ile panoyu Tailscale üzerinden eşitler.
// Metin, görsel ve dosya/klasör. Yalnızca Ekran Paylaşımı oturumu açıkken çalışır (mini aksi halde 503 verir).
// Güvenlik: yalnızca tailnet adresine (varsayılan http://studio.tail9cb433.ts.net:47831) konuşur; pano içeriği diske
// yazılmaz ve günlüğe girmez (dosyalar hariç); parola yöneticilerinin "gizli/geçici" panoları eşitlenmez.
// Ortam: WS_CLIP_URL, WS_CLIP_PASTEBOARD (yalnız test), WS_CLIP_CACHE, WS_CLIP_INTERVAL (sn).
ObjC.import('AppKit');
ObjC.import('Foundation');

var env = $.NSProcessInfo.processInfo.environment;
function envv(k, d) { var v = env.objectForKey(k); return v && !v.isNil() ? ObjC.unwrap(v) : d; }
var BASE = envv('WS_CLIP_URL', 'http://studio.tail9cb433.ts.net:47831');
var PB_NAME = envv('WS_CLIP_PASTEBOARD', '');
var INTERVAL = parseFloat(envv('WS_CLIP_INTERVAL', '0.9'));
var HOME = ObjC.unwrap($.NSHomeDirectory());
var CACHE = envv('WS_CLIP_CACHE', HOME + '/Library/Caches/WorkstationPano');
var MAX_TEXT = 5 * 1024 * 1024, MAX_IMAGE = 40 * 1024 * 1024, MAX_FILE = 1000000000, MAX_FILES = 30;
var SKIP = ['org.nspasteboard.ConcealedType', 'org.nspasteboard.TransientType', 'com.agilebits.onepassword',
            'de.petermaurer.TransientPasteboardType', 'com.typeit4me.clipping'];
var fm = $.NSFileManager.defaultManager;

function log(s) { console.log(new Date().toISOString() + ' ' + s); }
function pb() { return PB_NAME ? $.NSPasteboard.pasteboardWithName(PB_NAME) : $.NSPasteboard.generalPasteboard; }
function str(s) { return $(s).dataUsingEncoding($.NSUTF8StringEncoding); }
function mkdirs(p) { fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError($(p), true, $(), $()); }
function exists(p) { return fm.fileExistsAtPath($(p)); }
function isDir(p) { var b = Ref(); return fm.fileExistsAtPathIsDirectory($(p), b) && b[0]; }
function fsize(p) { var a = fm.attributesOfItemAtPathError($(p), $()); return a.isNil() ? -1 : Number(ObjC.unwrap(a.objectForKey('NSFileSize'))); }
function enc(s) { return ObjC.unwrap($(s).stringByAddingPercentEncodingWithAllowedCharacters($.NSCharacterSet.URLQueryAllowedCharacterSet)).replace(/&/g, '%26').replace(/\+/g, '%2B'); }

// curl çalıştır: gövde stdin'den (diske yazılmaz), yanıt stdout'tan (-i ile başlıklar dahil).
function curl(args, bodyData, toFile) {
  var t = $.NSTask.alloc.init;
  t.launchPath = '/usr/bin/curl';
  t.arguments = ['-s', toFile ? '-D' : '-i'].concat(toFile ? ['-'] : []).concat(['--max-time', '600', '-H', 'X-WS-Clip: 1', '-H', 'Expect:']).concat(args);
  var out = $.NSPipe.pipe, inp = $.NSPipe.pipe;
  t.standardOutput = out; t.standardInput = inp; t.standardError = $.NSPipe.pipe;
  t.launch;
  if (bodyData) inp.fileHandleForWriting.writeData(bodyData);
  inp.fileHandleForWriting.closeFile;
  var data = out.fileHandleForReading.readDataToEndOfFile;
  t.waitUntilExit;
  var total = Number(data.length);
  var sep = str('\r\n\r\n');
  var r = data.rangeOfDataOptionsRange(sep, 0, { location: 0, length: total });
  var loc = Number(r.location), rlen = Number(r.length);   // JXA bu değerleri metin olarak döndürür
  if (total === 0 || rlen === 0) return { code: 0, headers: {}, body: $.NSData.data };
  var head = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data.subdataWithRange({ location: 0, length: loc }), $.NSUTF8StringEncoding));
  var lines = head.split('\r\n');
  var code = parseInt((lines[0].split(' ')[1]) || '0', 10);
  var headers = {};
  for (var i = 1; i < lines.length; i++) { var c = lines[i].indexOf(':'); if (c > 0) headers[lines[i].slice(0, c).toLowerCase()] = lines[i].slice(c + 1).trim(); }
  var start = loc + rlen;
  return { code: code, headers: headers, body: data.subdataWithRange({ location: start, length: total - start }) };
}

function skipTypes(types) { return types.some(function (t) { return SKIP.indexOf(t) >= 0; }); }

function fileURLs(p) {
  var arr = p.readObjectsForClassesOptions($.NSArray.arrayWithObject($.NSURL), $({ NSPasteboardURLReadingFileURLsOnlyKey: $.NSNumber.numberWithBool(true) }));
  var out = [];
  if (arr.isNil()) return out;
  for (var i = 0; i < Number(arr.count); i++) out.push(ObjC.unwrap(arr.objectAtIndex(i).path));
  return out;
}

function pngOf(p) {
  var d = p.dataForType($.NSPasteboardTypePNG);
  if (!d.isNil()) return d;
  var t = p.dataForType($.NSPasteboardTypeTIFF);
  if (t.isNil()) return null;
  var rep = $.NSBitmapImageRep.imageRepWithData(t);
  if (rep.isNil()) return null;
  var png = rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $());
  return png.isNil() ? null : png;
}

var online = false, seq = -1, lastCount = -1, ownCount = -2;

function setOnline(v) { if (v !== online) { online = v; log(v ? 'mini ile bağlandı' : 'mini yanıt vermiyor / oturum yok (bekleniyor)'); } }

function noteResult(code) {
  if (code === 0 || code === 403 || code === 503) { setOnline(false); return false; }
  setOnline(true); return true;
}

function pushLocal() {
  var p = pb();
  var types = ObjC.deepUnwrap(p.types) || [];
  if (skipTypes(types)) return;
  var urls = fileURLs(p);
  var text = ObjC.unwrap(p.stringForType($.NSPasteboardTypeString));
  var hasImg = types.indexOf('public.png') >= 0 || types.indexOf('public.tiff') >= 0;
  if (urls.length) return pushFiles(urls);
  if (text && text.length) {
    var d = str(text);
    if (Number(d.length) > MAX_TEXT) return;
    var r = curl(['-X', 'PUT', '-H', 'X-Kind: text', '--data-binary', '@-', BASE + '/v1/clip'], d);
    if (noteResult(r.code) && r.code === 204) log('metin gönderildi');
    return;
  }
  if (hasImg) {
    var png = pngOf(p);
    if (!png || Number(png.length) > MAX_IMAGE) return;
    var r2 = curl(['-X', 'PUT', '-H', 'X-Kind: image', '--data-binary', '@-', BASE + '/v1/clip'], png);
    if (noteResult(r2.code) && r2.code === 204) log('görsel gönderildi');
  }
}

function tmpName() { return ObjC.unwrap($.NSUUID.UUID.UUIDString).toLowerCase(); }

function pushFiles(paths) {
  var batch = tmpName().slice(0, 30);
  var items = [];
  var tmpDir = CACHE + '/out/' + batch;
  paths.slice(0, MAX_FILES).forEach(function (p) {
    if (!exists(p)) return;
    var name = p.split('/').pop();
    if (isDir(p)) {
      mkdirs(tmpDir);
      var zip = tmpDir + '/' + name + '.zip';
      var z = $.NSTask.alloc.init; z.launchPath = '/usr/bin/ditto'; z.arguments = ['-c', '-k', '--keepParent', p, zip];
      z.standardError = $.NSPipe.pipe; z.launch; z.waitUntilExit;
      if (Number(z.terminationStatus) !== 0 || fsize(zip) < 0 || fsize(zip) > MAX_FILE) return;
      items.push({ path: zip, name: name + '.zip' });
    } else {
      var s = fsize(p);
      if (s < 0 || s > MAX_FILE) return;
      items.push({ path: p, name: name });
    }
  });
  var ok = true;
  items.forEach(function (it, i) {
    if (!ok) return;
    var url = BASE + '/v1/file?batch=' + batch + '&i=' + i + '&of=' + items.length + '&name=' + enc(it.name);
    var r = curl(['-X', 'PUT', '-T', it.path, url], null);
    if (!noteResult(r.code) || r.code !== 204) ok = false;
  });
  if (items.length) { if (ok) log(items.length + ' dosya gönderildi'); }
  fm.removeItemAtPathError($(tmpDir), $());
}

function writeBack(kind, body, seqNow) {
  var p = pb();
  if (kind === 'text') {
    var s = $.NSString.alloc.initWithDataEncoding(body, $.NSUTF8StringEncoding);
    p.clearContents; p.setStringForType(s, $.NSPasteboardTypeString);
    log('metin alındı');
  } else if (kind === 'image') {
    p.clearContents; p.setDataForType(body, $.NSPasteboardTypePNG);
    var rep = $.NSBitmapImageRep.imageRepWithData(body);
    if (!rep.isNil()) { var tiff = rep.TIFFRepresentation; if (!tiff.isNil()) p.setDataForType(tiff, $.NSPasteboardTypeTIFF); }
    log('görsel alındı');
  } else if (kind === 'files') {
    var list = JSON.parse(ObjC.unwrap($.NSString.alloc.initWithDataEncoding(body, $.NSUTF8StringEncoding)));
    var dir = CACHE + '/in/' + seqNow;
    mkdirs(dir);
    var urls = $.NSMutableArray.alloc.init;
    var nurls = 0;
    for (var i = 0; i < list.length; i++) {
      var name = String(list[i].name).split('/').pop().replace(/^\.+/, '') || 'dosya';
      var dest = dir + '/' + name;
      var r = curl(['-o', dest, BASE + '/v1/file/' + seqNow + '/' + i], null, true);
      if (r.code !== 200 || !exists(dest)) { log('dosya alınamadı'); continue; }
      urls.addObject($.NSURL.fileURLWithPath($(dest))); nurls++;
    }
    if (!nurls) return;
    p.clearContents; p.writeObjects(urls);
    log(nurls + ' dosya alındı');
  }
  ownCount = lastCount = Number(p.changeCount);
}

function pullRemote() {
  var r = curl(['-X', 'GET', BASE + '/v1/clip?since=' + seq], null);
  if (!noteResult(r.code)) return;
  var s = parseInt(r.headers['x-seq'] || '-1', 10);
  if (r.code === 204) { if (s >= 0) seq = s; return; }
  if (r.code === 200) {
    var kind = r.headers['x-kind'];
    seq = s;
    writeBack(kind, r.body, s);
  }
}

function purgeOld() {
  ['in', 'out'].forEach(function (sub) {
    var root = CACHE + '/' + sub;
    if (!exists(root)) return;
    var items = fm.contentsOfDirectoryAtPathError($(root), $());
    if (items.isNil()) return;
    for (var i = 0; i < Number(items.count); i++) {
      var full = root + '/' + ObjC.unwrap(items.objectAtIndex(i));
      var a = fm.attributesOfItemAtPathError($(full), $());
      if (a.isNil()) continue;
      var d = a.objectForKey('NSFileModificationDate');
      if (!d.isNil() && -Number(d.timeIntervalSinceNow) > 3 * 86400) fm.removeItemAtPathError($(full), $());
    }
  });
}

purgeOld();
log('Workstation pano yardımcısı başladı → ' + BASE);
lastCount = Number(pb().changeCount);
while (true) {
  var cc = Number(pb().changeCount);
  if (cc !== lastCount) {
    lastCount = cc;
    if (cc !== ownCount) { try { pushLocal(); } catch (e) { log('gönderme hatası: ' + e); } }
  }
  try { pullRemote(); } catch (e2) { log('alma hatası: ' + e2); }
  $.NSThread.sleepForTimeInterval(online ? INTERVAL : 5);
}
